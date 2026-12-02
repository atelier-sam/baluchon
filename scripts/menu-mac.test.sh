#!/usr/bin/env bash
# ============================================================
#  menu-mac.test.sh <dossier-vide-absolu>
#
#  Épreuves des correctifs de la passe complète du menu Mac (01/12/2026) :
#   A. « remote » (fichiers ssh de « Parler à mes agents ») n'est jamais un compte, ni un nom de compte possible ;
#   B. la commande « baluchon » : bloc balisé posé une fois dans ~/.zprofile, jamais en double, relu par
#      cc_path_restes, retiré par uninstall.sh (même balises) sans toucher au reste du fichier ;
#   C. « Configurer ce Mac comme poste distant » : seule la clé et la ligne CRÉÉES par l'appel sont notées ;
#      uninstall.sh retire exactement cela, jamais une clé qui existait avant.
#  Tout se joue dans un domicile JETABLE (HOME = <dossier>/home) : jamais le vrai ~/.zprofile ni ~/.ssh.
# ============================================================
set -uo pipefail
T="${1:-}"
case "$T" in /*) ;; *) echo "usage : menu-mac.test.sh <dossier-vide-absolu>" >&2; exit 2 ;; esac
[ -d "$T" ] && [ -z "$(ls -A "$T" 2>/dev/null)" ] || { echo "le dossier doit exister et être vide : $T" >&2; exit 2; }
SRC="$(cd -P -- "$(dirname "$0")/.." && pwd -P)"
OK=0; KO=0
verdict() { if [ "$1" = vrai ]; then OK=$((OK+1)); printf 'ok   %s\n' "$2"; else KO=$((KO+1)); printf 'KO   %s\n' "$2"; [ -z "${3:-}" ] || printf '       %s\n' "$3"; fi; }
egal() { if [ "$2" = "$3" ]; then verdict vrai "$1"; else verdict faux "$1" "attendu « $2 », obtenu « $3 »"; fi; }
vrai_si() { local n="$1"; shift; if "$@"; then verdict vrai "$n"; else verdict faux "$n"; fi; }

export HOME="$T/home"; mkdir -p "$HOME"
ROOT="$T/inst"; mkdir -p "$ROOT/config"
export ROOT CC_OS=darwin SHELL=/bin/zsh
PATH_ORIG="$PATH"; export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
# shellcheck source=../lib/common.sh
. "$SRC/lib/common.sh"
# Les deux fonctions du menu, prises telles quelles dans Claude.command (le menu lui-même ne se source pas).
eval "$(grep -E '^(reserved_name|accounts|valid_name)\(\)' "$SRC/Claude.command")"

# ── A. « remote » n'est jamais un compte ──
mkdir -p "$ROOT/config/remote" "$ROOT/config/1" "$ROOT/config/.hosts" "$ROOT/config/Remote2"
egal "A1. accounts() : « remote » écarté, les vrais comptes restent" "1 Remote2" "$(accounts | tr '\n' ' ' | sed 's/ $//')"
refuses=0; valid_name remote || refuses=$((refuses+1)); valid_name REMOTE || refuses=$((refuses+1))
egal "A2. « remote » et « REMOTE » refusés comme nom de compte" 2 "$refuses"
vrai_si "A3. « travail » accepté" valid_name travail
rm -rf "$ROOT/config/1" "$ROOT/config/Remote2"
egal "A4. seul « remote » présent : le portable est vu VIDE (menu « Ajouter un compte »)" "" "$(accounts)"

# ── B. la commande « baluchon » ──
printf 'export EDITOR=vim' > "$HOME/.zprofile"   # sans saut de ligne final, exprès
cc_path_pose; cc_path_pose
egal "B1. bloc posé UNE fois malgré deux appels" 1 "$(grep -cF "$CC_PATH_DEBUT" "$HOME/.zprofile")"
egal "B2. la ligne d'origine est intacte (saut de ligne ajouté avant la balise)" "export EDITOR=vim" "$(head -n 1 "$HOME/.zprofile")"
egal "B3. un shell de connexion trouve ~/.local/bin" yes "$(HOME="$HOME" /bin/zsh -c ". \"\$HOME/.zprofile\"; case :\$PATH: in *:\$HOME/.local/bin:*) echo yes;; *) echo no;; esac")"
egal "B4. cc_path_restes le voit" "$HOME/.zprofile" "$(cc_path_restes)"
PATH="$HOME/.local/bin:$PATH" cc_path_pose
rm -f "$HOME/.bash_profile"; SHELL=/bin/bash PATH="$HOME/.local/bin:$PATH" cc_path_pose
vrai_si "B5. ~/.local/bin déjà dans le PATH : rien de posé ailleurs" test ! -e "$HOME/.bash_profile"
CC_OS=win32 SHELL=/bin/bash cc_path_pose
vrai_si "B6. Windows : rien de posé (install.ps1 règle le PATH)" test ! -e "$HOME/.bash_profile"

# ── C. poste distant : seulement ce que l'appel a créé ──
mkdir -p "$HOME/.ssh"
printf 'ssh-ed25519 AAAAEXISTANTE autre\n' > "$HOME/.ssh/authorized_keys"
avant="$(cc_poste_etat)"
egal "C1. avant : ni clé ni ligne" "" "$avant"
# Ce que fait `remote setup-mac` (core/src/remote/setup_mac.rs) : la clé, puis la ligne restreinte.
printf 'cle-privee\n' > "$CC_POSTE_CLE"; printf 'ssh-ed25519 AAAANEUVE ccp-agents\n' > "$CC_POSTE_CLE.pub"
printf 'from="127.0.0.1,::1",no-agent-forwarding,no-X11-forwarding ssh-ed25519 AAAANEUVE ccp-agents\n' >> "$HOME/.ssh/authorized_keys"
# Une AUTRE entrée restreinte dont le commentaire contient le blob : jamais prise pour la nôtre (revue du 01/12).
AUTRE='from="127.0.0.1,::1",no-agent-forwarding,no-X11-forwarding ssh-ed25519 AAAAAUTRE note-AAAANEUVE'
printf '%s\n' "$AUTRE" >> "$HOME/.ssh/authorized_keys"
cc_poste_noter "$avant"; cc_poste_noter "$avant"
egal "C2. la note dit la clé (par son blob) et la ligne créées, une fois chacune" "cle AAAANEUVE|ligne AAAANEUVE" "$(paste -sd'|' "$ROOT/config/.poste-distant")"
vrai_si "C3. la note peut s'écrire : configuration autorisée" cc_poste_note_prete
ln -s /dev/null "$T/note-lien"; cp -p "$ROOT/config/.poste-distant" "$T/note-sauve"
rm -f "$ROOT/config/.poste-distant"; ln -s "$T/note-lien" "$ROOT/config/.poste-distant"
r4=0; cc_poste_note_prete && r4=1; cc_poste_noter "" && r4=1
egal "C4. note remplacée par un lien : configuration refusée, rien n'est noté à travers" "0 vide" "$r4 $([ -s "$T/note-lien" ] && echo ecrit || echo vide)"
rm -f "$ROOT/config/.poste-distant"; cp -p "$T/note-sauve" "$ROOT/config/.poste-distant"

# ── D. uninstall.sh retire le bloc et le poste distant noté, rien d'autre ──
# On joue le passage d'uninstall.sh qui les retire (entre « Hors du dossier » et le geste sur le dossier), extrait tel
# quel : le script entier exige une installation signée, que les épreuves de depart/uninstall.test.sh montent déjà.
DIR="$ROOT"; incomplet() { printf 'INCOMPLET %s\n' "$2" >> "$T/incomplet"; }
eval "$(awk '/^# Hors du dossier, ce que le menu a posé lui-même/ {p=1} /^# On efface le dossier PHYSIQUE/ {p=0} p' "$SRC/uninstall.sh")"
egal "D1. ~/.zprofile : bloc retiré, ligne d'origine gardée" "export EDITOR=vim" "$(cat "$HOME/.zprofile")"
vrai_si "D2. clé des agents supprimée" test ! -e "$CC_POSTE_CLE" -a ! -e "$CC_POSTE_CLE.pub"
egal "D3. authorized_keys : seule NOTRE ligne est partie (l'autre entrée qui cite le blob reste)" \
  "ssh-ed25519 AAAAEXISTANTE autre|$AUTRE" "$(paste -sd'|' "$HOME/.ssh/authorized_keys")"
vrai_si "D4. aucun échec signalé" test ! -e "$T/incomplet"
CC_DEP_POSTE="$(printf 'cle AAAANEUVE\nligne AAAANEUVE\n')"; CC_DEP_DIRS=""; CC_DEP_SERVICES=""; CC_DEP_HOTES=""; CC_DEP_CACHES=""
vrai_si "D5. cc_depart_verifie : rien ne reste" cc_depart_verifie

# Clé qui existait AVANT : jamais notée, jamais touchée.
printf 'ancienne\n' > "$CC_POSTE_CLE"; printf 'ssh-ed25519 AAAAANCIENNE ccp-agents\n' > "$CC_POSTE_CLE.pub"
rm -f "$ROOT/config/.poste-distant"
avant="$(cc_poste_etat)"; cc_poste_noter "$avant"
vrai_si "D6. clé déjà là avant l'appel : rien n'est noté" test ! -s "$ROOT/config/.poste-distant"
# Fichier qui ne contenait QUE le bloc : supprimé (c'est le menu qui l'avait créé).
rm -f "$HOME/.zprofile"; cc_path_pose
eval "$(awk '/^# Hors du dossier, ce que le menu a posé lui-même/ {p=1} /^# On efface le dossier PHYSIQUE/ {p=0} p' "$SRC/uninstall.sh")"
vrai_si "D7. ~/.zprofile créé par le menu : supprimé avec le bloc" test ! -e "$HOME/.zprofile"
vrai_si "D8. la clé d'avant est toujours là" test -e "$CC_POSTE_CLE"

# ── E. Le portable voyage : note écrite sur le Mac A, « Partir » sur le Mac B ──
# La clé du Mac B porte le même NOM, pas le même blob : jamais effacée, et cc_depart_verifie ne la compte pas.
printf 'cle-du-mac-b\n' > "$CC_POSTE_CLE"; printf 'ssh-ed25519 AAAAMACB ccp-agents\n' > "$CC_POSTE_CLE.pub"
printf 'cle AAAANEUVE\nligne AAAANEUVE\n' > "$ROOT/config/.poste-distant"
eval "$(awk '/^# Hors du dossier, ce que le menu a posé lui-même/ {p=1} /^# On efface le dossier PHYSIQUE/ {p=0} p' "$SRC/uninstall.sh")"
vrai_si "E1. clé d'un autre Mac (blob différent) : jamais touchée" test -e "$CC_POSTE_CLE" -a -e "$CC_POSTE_CLE.pub"
CC_DEP_POSTE="$(printf 'cle AAAANEUVE\n')"
vrai_si "E2. cc_depart_verifie ne la signale pas comme un reste de Baluchon" cc_depart_verifie

# ── F. Bloc PATH retouché ou coupé : jamais retiré (awk aurait tout effacé jusqu'à la fin), et c'est dit ──
printf 'export A=1\n%s\nexport PATH=/x:$PATH\nexport B=2\n' "$CC_PATH_DEBUT" > "$HOME/.zprofile"
cp -p "$HOME/.zprofile" "$T/zprofile-coupe"; rm -f "$T/incomplet"
eval "$(awk '/^# Hors du dossier, ce que le menu a posé lui-même/ {p=1} /^# On efface le dossier PHYSIQUE/ {p=0} p' "$SRC/uninstall.sh")"
vrai_si "F1. bloc sans balise de fin : ~/.zprofile intact, octet pour octet" cmp -s "$HOME/.zprofile" "$T/zprofile-coupe"
vrai_si "F2. …et l'échec est signalé (code 12)" grep -q 'modifié à la main' "$T/incomplet"
rm -f "$HOME/.zprofile"

# ── G. Linux avec seulement ~/.profile : bash le lit, on n'y crée pas de ~/.bash_profile qui le masquerait ──
printf 'export LANG=fr_FR.UTF-8\n' > "$HOME/.profile"; rm -f "$HOME/.bash_profile" "$HOME/.bash_login"
CC_OS=linux SHELL=/bin/bash cc_path_pose
vrai_si "G1. Linux, bash + ~/.profile seul : bloc posé dans ~/.profile ; ni ~/.bash_profile ni ~/.zprofile créés" \
  sh -c 'grep -qF "# >>> baluchon >>>" "$1/.profile" && [ ! -e "$1/.bash_profile" ] && [ ! -e "$1/.zprofile" ]' _ "$HOME"
egal "G2. cc_path_restes le voit" "$HOME/.profile" "$(cc_path_restes)"
rm -f "$T/incomplet"
eval "$(awk '/^# Hors du dossier, ce que le menu a posé lui-même/ {p=1} /^# On efface le dossier PHYSIQUE/ {p=0} p' "$SRC/uninstall.sh")"
egal "G3. « Partir » le retire de ~/.profile, le reste intact" "export LANG=fr_FR.UTF-8" "$(cat "$HOME/.profile")"

# ── G'. Re-revue du 01/12 ──
# Un ~/.bash_login vide qui existait AVANT : il reçoit le bloc (bash le lit), et « Partir » le laisse en place, vide
# (le supprimer ferait lire ~/.profile à bash). Seuls les fichiers créés par le menu (config/.path-cree) partent.
rm -f "$HOME/.profile" "$HOME/.zprofile" "$ROOT/config/.path-cree"; : > "$HOME/.bash_login"
CC_OS=linux SHELL=/bin/bash cc_path_pose
vrai_si "G4. ~/.bash_login préexistant : bloc posé dedans, rien noté comme créé" \
  sh -c 'grep -qF "# >>> baluchon >>>" "$1/.bash_login" && [ ! -s "$2" ]' _ "$HOME" "$ROOT/config/.path-cree"
eval "$(awk '/^# Hors du dossier, ce que le menu a posé lui-même/ {p=1} /^# On efface le dossier PHYSIQUE/ {p=0} p' "$SRC/uninstall.sh")"
vrai_si "G5. « Partir » : ~/.bash_login vidé du bloc mais GARDÉ" sh -c '[ -e "$1" ] && [ ! -s "$1" ]' _ "$HOME/.bash_login"
rm -f "$HOME/.bash_login"
# Domicile à espaces : le relevé de « Partir » voit le bloc.
H_ESP="$T/dom ici"; mkdir -p "$H_ESP"; printf '%s\n' "$CC_PATH_DEBUT" > "$H_ESP/.zprofile"
egal "G6. domicile à espaces : cc_path_restes trouve le bloc" "$H_ESP/.zprofile" "$(HOME="$H_ESP" cc_path_restes)"
# ~/.ssh lié et une note de poste distant : rien n'est suivi, mais c'est signalé.
mkdir -p "$T/ssh-ailleurs"; mv "$HOME/.ssh" "$T/ssh-vrai"; ln -s "$T/ssh-ailleurs" "$HOME/.ssh"
printf 'cle AAAANEUVE\n' > "$ROOT/config/.poste-distant"; rm -f "$T/incomplet"
eval "$(awk '/^# Hors du dossier, ce que le menu a posé lui-même/ {p=1} /^# On efface le dossier PHYSIQUE/ {p=0} p' "$SRC/uninstall.sh")"
vrai_si "G7. ~/.ssh lié : rien n'est suivi, et c'est signalé (code 12)" grep -q 'est un lien' "$T/incomplet"
rm -f "$HOME/.ssh"; mv "$T/ssh-vrai" "$HOME/.ssh"
# Une FIFO à la place de la note ne bloque pas le relevé de « Partir ».
rm -f "$ROOT/config/.poste-distant"; mkfifo "$ROOT/config/.poste-distant"
( cc_depart_releve >/dev/null 2>&1; printf 'fini[%s]\n' "$CC_DEP_POSTE" > "$T/releve-fifo" ) & p=$!
n=0; while kill -0 "$p" 2>/dev/null && [ "$n" -lt 30 ]; do sleep 0.1; n=$((n + 1)); done
# Bloqué (régression) : l'enfant qui lit la FIFO est arrêté avec le sous-shell, sinon il garderait la sortie ouverte.
pkill -P "$p" 2>/dev/null || true; kill "$p" 2>/dev/null || true; wait "$p" 2>/dev/null || true
egal "G8. note remplacée par une FIFO : le relevé de « Partir » finit, sans rien lire" "fini[]" "$(cat "$T/releve-fifo" 2>/dev/null)"
rm -f "$ROOT/config/.poste-distant"

# ── I. Ce que la première installation a trouvé absent (config/.hors-crees, passe VM du 02/12) ──
partir_hors() { eval "$(awk '/^# Hors du dossier, ce que le menu a posé lui-même/ {p=1} /^# On efface le dossier PHYSIQUE/ {p=0} p' "$SRC/uninstall.sh")"; }
APP="$HOME/Applications/Claude Code URL Handler.app"
rm -f "$ROOT/config/.poste-distant" "$T/incomplet"
printf '.cloudflared\nApplications\nApplications/Claude Code URL Handler.app\n.local\n.local/bin\n' > "$ROOT/config/.hors-crees"
mkdir -p "$HOME/.cloudflared" "$APP/Contents"
partir_hors
vrai_si "I1. appli de Claude, ~/.cloudflared et ~/Applications vides, notés : retirés" \
  sh -c '[ ! -e "$1/Applications" ] && [ ! -e "$1/.cloudflared" ]' _ "$HOME"
mkdir -p "$HOME/.cloudflared" "$APP/Contents"; : > "$HOME/.cloudflared/config.yml"; : > "$HOME/Applications/autre.txt"
partir_hors
vrai_si "I2. dossiers NON vides : gardés, avec leur contenu (l'appli notée part seule)" \
  sh -c '[ -f "$1/.cloudflared/config.yml" ] && [ -f "$1/Applications/autre.txt" ] && [ ! -e "$2" ]' _ "$HOME" "$APP"
rm -rf "$HOME/.cloudflared" "$HOME/Applications"; mkdir -p "$APP/Contents" "$HOME/.cloudflared"
printf '.local\n' > "$ROOT/config/.hors-crees"
partir_hors
vrai_si "I3. absents de la note (existaient avant) : jamais touchés" sh -c '[ -d "$1/Contents" ] && [ -d "$2/.cloudflared" ]' _ "$APP" "$HOME"
rm -rf "$HOME/Applications" "$HOME/.cloudflared"; mkdir -p "$T/apps-ailleurs/Claude Code URL Handler.app"; ln -s "$T/apps-ailleurs" "$HOME/Applications"
printf 'Applications/Claude Code URL Handler.app\nApplications\n' > "$ROOT/config/.hors-crees"
partir_hors
vrai_si "I4. ~/Applications lié : rien n'est suivi" sh -c '[ -L "$1/Applications" ] && [ -d "$2/Claude Code URL Handler.app" ]' _ "$HOME" "$T/apps-ailleurs"
rm -f "$HOME/Applications"; rm -f "$ROOT/config/.hors-crees"; mkdir -p "$HOME/.cloudflared"
partir_hors
vrai_si "I5. sans note (installation d'avant 3.1.5) : rien n'est retiré" test -d "$HOME/.cloudflared"
rmdir "$HOME/.cloudflared"

# ── H. « Lancer le compte par défaut » : seulement un compte de l'inventaire ──
defaut_offert() { local active="$1"; [ -n "$active" ] && accounts | grep -qxF -- "$active"; }
mkdir -p "$ROOT/config/1"; ln -s "$T" "$ROOT/config/lien"
r=""; defaut_offert "" && r="${r}vide "; defaut_offert lien && r="${r}lien "; defaut_offert remote && r="${r}remote "
defaut_offert 1 && r="${r}1"
egal "H1. ACTIVE vide, lien ou réservé : pas d'entrée « par défaut » ; un vrai compte : oui" "1" "$r"
vrai_si "H2. la condition du menu est bien celle-là" grep -qF 'if [ -n "$active" ] && accounts | grep -qxF -- "$active"' "$SRC/Claude.command"

export PATH="$PATH_ORIG"
printf '\n%d ok, %d ko\n' "$OK" "$KO"
[ "$KO" = 0 ]
