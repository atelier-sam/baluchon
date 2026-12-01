//! Racine du portable, profils, et construction UNIQUE des chemins.
//!
//! Pourquoi un seul constructeur : sous macOS le nom de service du Trousseau est
//! un hash du chemin EXACT donné à Claude dans `CLAUDE_CONFIG_DIR`. Si le wizard,
//! `run`, `purge` et `status` fabriquaient chacun leur chaîne (slash final,
//! canonicalisation, `/c/…` contre `C:\…`), on lirait un autre item que Claude.
//! Tout passe donc par [`Root::profile`].

use crate::error::{CcpError, Result};
use std::path::{Path, PathBuf};

/// Style de chemin. `Windows` sert aussi sur les autres OS dans les tests.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum PathStyle {
    Unix,
    Windows,
}

impl PathStyle {
    pub fn native() -> Self {
        if cfg!(windows) {
            PathStyle::Windows
        } else {
            PathStyle::Unix
        }
    }
    pub fn sep(self) -> char {
        match self {
            PathStyle::Unix => '/',
            PathStyle::Windows => '\\',
        }
    }
}

/// Convertit les formes de chemins vues dans le bash de Git for Windows en chemin
/// Windows natif : `/c/Users/x`, `/cygdrive/c/x`, `C:/Users/x`, `C:\Users\x`,
/// `//srv/share`. Une forme inconnue est rendue inchangée (on ne devine pas).
pub fn to_windows_path(input: &str) -> String {
    let b = input.as_bytes();
    // `\\?\C:\…` et `\\srv\share` : déjà en forme Windows.
    if input.starts_with("\\\\") {
        return input.to_string();
    }
    // `C:` ou `C:/…` ou `C:\…`
    if b.len() >= 2 && b[0].is_ascii_alphabetic() && b[1] == b':' {
        let drive = (b[0] as char).to_ascii_uppercase();
        return format!("{drive}:{}", input[2..].replace('/', "\\"));
    }
    // `//srv/share/x` → `\\srv\share\x`
    if input.starts_with("//") {
        return input.replace('/', "\\");
    }
    // `/cygdrive/c/x` ou `/c/x` (une lettre puis `/` ou fin de chaîne)
    for prefix in ["/cygdrive", ""] {
        if let Some(rest) = input.strip_prefix(prefix) {
            let rb = rest.as_bytes();
            if rb.len() >= 2
                && rb[0] == b'/'
                && rb[1].is_ascii_alphabetic()
                && (rb.len() == 2 || rb[2] == b'/')
            {
                let drive = (rb[1] as char).to_ascii_uppercase();
                let tail = &rest[2..];
                return format!("{drive}:{}", tail.replace('/', "\\"));
            }
        }
    }
    input.to_string()
}

/// Dossiers de `config/` qui appartiennent au portable lui-même et ne sont JAMAIS des comptes.
/// `remote` : fichiers ssh de « Parler à mes agents » (`remote/connect.rs`). Passe complète du
/// menu Mac du 01/12 : ce dossier était lu comme un compte, le menu basculait en mode comptes et
/// « Lancer le compte par défaut (1) » créait un profil vide. Comparaison sans casse : le disque
/// d'un Mac ou d'une clé exFAT ne distingue pas `Remote` de `remote`.
/// Même liste dans le wizard : `reserved_name` de `Claude.command`.
pub const RESERVED_PROFILE_NAMES: &[&str] = &["remote"];

/// Nom de profil validé : jamais de séparateur, de `..` ni de point initial, jamais un nom réservé.
#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct Profile(String);

impl Profile {
    pub fn parse(s: &str) -> Result<Profile> {
        let bad = s.is_empty()
            || s.len() > 100
            || s.starts_with('.')
            || s.contains(['/', '\\', '\0', ':'])
            || s.chars().any(|c| c.is_control());
        if bad {
            return Err(CcpError::Usage(format!("nom de profil invalide : « {s} »")));
        }
        if RESERVED_PROFILE_NAMES
            .iter()
            .any(|r| r.eq_ignore_ascii_case(s))
        {
            return Err(CcpError::Usage(format!(
                "« {s} » est réservé au portable, choisis un autre nom de compte"
            )));
        }
        Ok(Profile(s.to_string()))
    }
    pub fn as_str(&self) -> &str {
        &self.0
    }
    /// Un compte au nom RÉSERVÉ créé avant la réservation (3.1.4 et avant acceptaient « remote »). Jamais montré
    /// au menu, mais toujours PURGÉ : sur un poste invité, « Quitter » ne doit pas laisser ses identifiants
    /// (revue du 01/12). Seule `Root::legacy_reserved_profiles` le construit.
    fn legacy_reserved(s: &str) -> Option<Profile> {
        RESERVED_PROFILE_NAMES
            .iter()
            .any(|r| r.eq_ignore_ascii_case(s))
            .then(|| Profile(s.to_string()))
    }
}

impl std::fmt::Display for Profile {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.0)
    }
}

/// Dossier d'un profil et tous les fichiers qu'on y pose.
#[derive(Clone, Debug)]
pub struct ProfileDir {
    pub name: Profile,
    /// La chaîne EXACTE donnée à Claude dans `CLAUDE_CONFIG_DIR` (et hashée
    /// pour le Trousseau).
    pub cfg: String,
    pub dir: PathBuf,
}

impl ProfileDir {
    pub fn credentials_file(&self) -> PathBuf {
        self.dir.join(".credentials.json")
    }
    pub fn token_file(&self) -> PathBuf {
        self.dir.join("oauth.token")
    }
    /// Sauvegarde laissée par le wizard (`mv oauth.token oauth.token.bak`) pendant
    /// un remplacement : elle contient le MÊME secret que `oauth.token`.
    pub fn token_backup(&self) -> PathBuf {
        self.dir.join("oauth.token.bak")
    }
    pub fn plan_file(&self) -> PathBuf {
        self.dir.join("plan")
    }
    pub fn claude_json(&self) -> PathBuf {
        self.dir.join(".claude.json")
    }
    pub fn status_file(&self) -> PathBuf {
        self.dir.join(".status.json")
    }
    pub fn session_lock(&self) -> PathBuf {
        self.dir.join(".ccp-session.lock")
    }
    pub fn renewing_marker(&self) -> PathBuf {
        self.dir.join(".ccp-renewing")
    }
    pub fn pending_journal(&self) -> PathBuf {
        self.dir.join(".ccp-pending")
    }
    /// Place réservée AVANT un renouvellement pour y écrire le journal ; le noyau ne la
    /// crée pas (c'est l'édition qui renouvelle), il la nomme pour que la purge l'efface.
    pub fn pending_reserve(&self) -> PathBuf {
        self.dir.join(".ccp-pending.reserve")
    }
    pub fn revoked_marker(&self) -> PathBuf {
        self.dir.join(".ccp-revoked")
    }
}

#[derive(Clone, Debug)]
pub struct Root {
    raw: String,
    style: PathStyle,
}

const PROFILES_DIR: &str = "config";

impl Root {
    /// `raw` est pris TEL QUEL (ni canonicalisation, ni résolution de lien) : seul
    /// le slash final est retiré, et la forme MSYS convertie sous Windows.
    pub fn new(raw: &str, style: PathStyle) -> Result<Root> {
        if raw.trim().is_empty() {
            return Err(CcpError::Usage("racine du portable vide".into()));
        }
        let converted = if style == PathStyle::Windows {
            to_windows_path(raw)
        } else {
            raw.to_string()
        };
        let trimmed = converted.trim_end_matches(['/', '\\']);
        Ok(Root {
            raw: trimmed.to_string(),
            style,
        })
    }

    /// `--root` > `$CCP_ROOT` > dossier parent du dossier `bin/` qui contient
    /// l'exécutable (`<root>/bin/<plat>/baluchon-core`).
    pub fn resolve(arg: Option<&str>) -> Result<Root> {
        let style = PathStyle::native();
        if let Some(a) = arg {
            return Root::new(a, style);
        }
        if let Ok(v) = std::env::var("CCP_ROOT") {
            if !v.trim().is_empty() {
                return Root::new(&v, style);
            }
        }
        let exe = std::env::current_exe().map_err(|e| {
            CcpError::Usage(format!(
                "racine introuvable (--root absent) : exécutable illisible : {e}"
            ))
        })?;
        for anc in exe.ancestors().skip(1) {
            if anc.file_name().is_some_and(|n| n == "bin") {
                if let Some(parent) = anc.parent() {
                    return Root::new(&parent.to_string_lossy(), style);
                }
            }
        }
        Err(CcpError::Usage(
            "racine du portable introuvable : passe --root <dossier>, ou définis CCP_ROOT, \
             ou lance baluchon-core depuis <racine>/bin/<plateforme>/"
                .into(),
        ))
    }

    pub fn as_str(&self) -> &str {
        &self.raw
    }
    pub fn path(&self) -> PathBuf {
        PathBuf::from(&self.raw)
    }
    pub fn style(&self) -> PathStyle {
        self.style
    }

    /// LE constructeur de chemin de profil (cf. documentation du module).
    pub fn profile(&self, name: &Profile) -> ProfileDir {
        let sep = self.style.sep();
        let cfg = format!("{}{sep}{PROFILES_DIR}{sep}{}", self.raw, name.as_str());
        ProfileDir {
            name: name.clone(),
            dir: PathBuf::from(&cfg),
            cfg,
        }
    }

    /// Chemin du dossier `config/` (celui qui porte les profils).
    pub fn profiles_dir(&self) -> PathBuf {
        PathBuf::from(format!("{}{}{PROFILES_DIR}", self.raw, self.style.sep()))
    }

    /// `config/` est-il lui-même un LIEN (lu sans le suivre) ? Un lien à cet endroit
    /// redirigerait toute la purge hors de l'installation.
    pub fn profiles_dir_is_link(&self) -> bool {
        std::fs::symlink_metadata(self.profiles_dir()).is_ok_and(|m| m.file_type().is_symlink())
    }

    /// Noms des entrées de `config/` qui sont des LIENS (jamais suivis, jamais des
    /// profils : `list_profiles` les ignore). La purge les consigne en échec au lieu
    /// de suivre leur cible, qui peut être un dossier hors de l'installation.
    pub fn linked_entries(&self) -> Vec<String> {
        let mut out: Vec<String> = std::fs::read_dir(self.profiles_dir())
            .into_iter()
            .flatten()
            .flatten()
            .filter(|e| e.file_type().is_ok_and(|t| t.is_symlink()))
            .filter_map(|e| e.file_name().to_str().map(str::to_string))
            .filter(|n| !n.starts_with('.'))
            .collect();
        out.sort();
        out
    }

    /// Profils présents sur disque, triés (numérique d'abord : 1, 2, 10, puis noms).
    ///
    /// Un LIEN n'est pas un profil : `DirEntry::file_type` ne suit pas les liens
    /// (là où `Path::is_dir` les suivait), donc `config/pro -> ~/.claude` n'apparaît
    /// plus, et ce qui l'utilise pour purger ne sort plus de l'installation.
    pub fn list_profiles(&self) -> Vec<Profile> {
        let dir = format!("{}{}{PROFILES_DIR}", self.raw, self.style.sep());
        let mut out: Vec<Profile> = std::fs::read_dir(&dir)
            .into_iter()
            .flatten()
            .flatten()
            .filter(|e| e.file_type().is_ok_and(|t| t.is_dir()))
            .filter_map(|e| e.file_name().to_str().map(str::to_string))
            .filter(|n| !n.starts_with('.'))
            .filter_map(|n| Profile::parse(&n).ok())
            .collect();
        out.sort_by_key(|p| match p.as_str().parse::<u64>() {
            Ok(n) => (0, n, String::new()),
            Err(_) => (1, 0, p.as_str().to_string()),
        });
        out
    }

    /// Dossiers au nom réservé qui ont servi de COMPTE Claude avant la réservation : ils portent `.claude.json`
    /// (que Claude pose dans tout `CLAUDE_CONFIG_DIR`), `.credentials.json` ou `oauth.token` (jeton seul, format
    /// pris en charge). Les fichiers ssh de « Parler à mes agents » (le vrai usage de `remote`) n'en ont aucun : ils
    /// ne sont jamais pris pour un compte. Jamais un lien. Pour la purge seulement.
    pub fn legacy_reserved_profiles(&self) -> Vec<Profile> {
        let dir = format!("{}{}{PROFILES_DIR}", self.raw, self.style.sep());
        std::fs::read_dir(&dir)
            .into_iter()
            .flatten()
            .flatten()
            .filter(|e| e.file_type().is_ok_and(|t| t.is_dir()))
            .filter_map(|e| e.file_name().to_str().and_then(Profile::legacy_reserved))
            .filter(|p| {
                let pd = self.profile(p);
                [pd.claude_json(), pd.credentials_file(), pd.token_file()]
                    .iter()
                    .any(|f| f.is_file())
            })
            .collect()
    }

    /// Profil actif : `$CC_PROFILE` > fichier `ACTIVE` > "1" (comme le wizard).
    pub fn active_profile(&self) -> String {
        if let Ok(v) = std::env::var("CC_PROFILE") {
            let v = v.trim();
            if !v.is_empty() {
                return v.to_string();
            }
        }
        let f = Path::new(&self.raw).join("ACTIVE");
        if let Ok(s) = std::fs::read_to_string(f) {
            let s: String = s.chars().filter(|c| !c.is_whitespace()).collect();
            if !s.is_empty() {
                return s;
            }
        }
        "1".to_string()
    }
}

/// Nom de plateforme des binaires CLAUDE (même nomenclature que `cc_detect_platform`).
pub fn claude_platform() -> String {
    let os = if cfg!(target_os = "macos") {
        "darwin"
    } else if cfg!(windows) {
        "win32"
    } else {
        "linux"
    };
    let arch = if cfg!(target_arch = "aarch64") {
        "arm64"
    } else {
        "x64"
    };
    let mut plat = format!("{os}-{arch}");
    if os == "linux" && is_musl_system() {
        plat.push_str("-musl");
    }
    plat
}

fn is_musl_system() -> bool {
    std::fs::read_dir("/lib")
        .into_iter()
        .flatten()
        .flatten()
        .any(|e| e.file_name().to_string_lossy().starts_with("ld-musl-"))
}

pub fn claude_exe_name() -> &'static str {
    if cfg!(windows) {
        "claude.exe"
    } else {
        "claude"
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn trailing_slash_is_removed_and_cfg_built_once() {
        let r = Root::new("/Volumes/Cle/portable/", PathStyle::Unix).unwrap();
        let p = Profile::parse("2").unwrap();
        assert_eq!(r.profile(&p).cfg, "/Volumes/Cle/portable/config/2");
        let r = Root::new("/Volumes/Cle/portable///", PathStyle::Unix).unwrap();
        assert_eq!(r.profile(&p).cfg, "/Volumes/Cle/portable/config/2");
    }

    #[test]
    fn root_slash_is_kept_logically() {
        let r = Root::new("/", PathStyle::Unix).unwrap();
        assert_eq!(r.profile(&Profile::parse("a").unwrap()).cfg, "/config/a");
    }

    #[test]
    fn spaces_and_accents_are_verbatim() {
        let r = Root::new("/Volumes/Ma clé/Écran été", PathStyle::Unix).unwrap();
        assert_eq!(
            r.profile(&Profile::parse("p").unwrap()).cfg,
            "/Volumes/Ma clé/Écran été/config/p"
        );
    }

    #[test]
    fn windows_forms_are_all_accepted() {
        assert_eq!(
            to_windows_path("/c/Users/x y/portable"),
            "C:\\Users\\x y\\portable"
        );
        assert_eq!(to_windows_path("/cygdrive/d/cle"), "D:\\cle");
        assert_eq!(to_windows_path("C:/Users/x"), "C:\\Users\\x");
        assert_eq!(to_windows_path("c:\\Users\\x"), "C:\\Users\\x");
        assert_eq!(to_windows_path("/d"), "D:");
        assert_eq!(to_windows_path("//srv/share/x"), "\\\\srv\\share\\x");
        assert_eq!(to_windows_path("\\\\srv\\share\\x"), "\\\\srv\\share\\x");
        assert_eq!(to_windows_path("/tmp/x"), "/tmp/x");
        assert_eq!(to_windows_path("/cx/y"), "/cx/y");
    }

    #[test]
    fn windows_cfg_uses_backslashes() {
        let r = Root::new("/c/Users/Alice/Baluchon Portable/", PathStyle::Windows).unwrap();
        assert_eq!(
            r.profile(&Profile::parse("1").unwrap()).cfg,
            "C:\\Users\\Alice\\Baluchon Portable\\config\\1"
        );
        let r = Root::new("C:/Users/Alice/", PathStyle::Windows).unwrap();
        assert_eq!(
            r.profile(&Profile::parse("1").unwrap()).cfg,
            "C:\\Users\\Alice\\config\\1"
        );
        let r = Root::new("D:\\", PathStyle::Windows).unwrap();
        assert_eq!(
            r.profile(&Profile::parse("1").unwrap()).cfg,
            "D:\\config\\1"
        );
    }

    #[test]
    fn profile_names_are_validated() {
        for bad in [
            "", ".", "..", ".x", "a/b", "a\\b", "a:b", "a\0b", "remote", "Remote", "REMOTE",
        ] {
            assert!(Profile::parse(bad).is_err(), "{bad:?}");
        }
        for good in ["1", "compte-pro-longue-duree", "mon compte", "a.b", "é"] {
            assert!(Profile::parse(good).is_ok(), "{good:?}");
        }
    }

    #[test]
    fn list_profiles_sorts_numbers_first_and_skips_hidden() {
        let t = tempfile::tempdir().unwrap();
        for d in [
            "10", "2", "1", "zeta", "alpha", ".cache", "._junk", "remote",
        ] {
            std::fs::create_dir_all(t.path().join("config").join(d)).unwrap();
        }
        std::fs::write(t.path().join("config").join("fichier"), b"x").unwrap();
        let r = Root::new(t.path().to_str().unwrap(), PathStyle::Unix).unwrap();
        let names: Vec<String> = r.list_profiles().iter().map(|p| p.to_string()).collect();
        assert_eq!(names, ["1", "2", "10", "alpha", "zeta"]);
    }

    /// Revue Codex 4e passe : `config/pro -> ~/.claude` était listé (`is_dir` suit les
    /// liens) donc purgé. Un lien n'est jamais un profil ; il est listé à part.
    #[cfg(unix)]
    #[test]
    fn list_profiles_never_follows_links_and_reports_them_apart() {
        let t = tempfile::tempdir().unwrap();
        let cible = t.path().join("hors-installation");
        std::fs::create_dir_all(&cible).unwrap();
        let inst = t.path().join("inst");
        std::fs::create_dir_all(inst.join("config").join("1")).unwrap();
        std::os::unix::fs::symlink(&cible, inst.join("config").join("pro")).unwrap();
        std::os::unix::fs::symlink(&cible, inst.join("config").join(".cache")).unwrap();
        let r = Root::new(inst.to_str().unwrap(), PathStyle::Unix).unwrap();
        let names: Vec<String> = r.list_profiles().iter().map(|p| p.to_string()).collect();
        assert_eq!(names, ["1"], "le lien pro n'est pas un profil");
        assert_eq!(
            r.linked_entries(),
            ["pro"],
            "les liens sont signalés à part"
        );
        assert!(!r.profiles_dir_is_link());
    }

    #[cfg(unix)]
    #[test]
    fn config_dir_that_is_a_link_is_detected() {
        let t = tempfile::tempdir().unwrap();
        let cible = t.path().join("ailleurs");
        std::fs::create_dir_all(cible.join("1")).unwrap();
        let inst = t.path().join("inst");
        std::fs::create_dir_all(&inst).unwrap();
        std::os::unix::fs::symlink(&cible, inst.join("config")).unwrap();
        let r = Root::new(inst.to_str().unwrap(), PathStyle::Unix).unwrap();
        assert!(r.profiles_dir_is_link());
    }

    #[test]
    fn active_profile_reads_file() {
        let t = tempfile::tempdir().unwrap();
        std::fs::write(t.path().join("ACTIVE"), "work \n").unwrap();
        let r = Root::new(t.path().to_str().unwrap(), PathStyle::Unix).unwrap();
        if std::env::var("CC_PROFILE").is_err() {
            assert_eq!(r.active_profile(), "work");
        }
    }
}
