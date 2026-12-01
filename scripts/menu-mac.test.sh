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
cc_poste_noter "$avant"; cc_poste_noter "$avant"
egal "C2. la note dit la clé et la ligne créées, une fois chacune" "cle|ligne AAAANEUVE" "$(paste -sd'|' "$ROOT/config/.poste-distant")"

# ── D. uninstall.sh retire le bloc et le poste distant noté, rien d'autre ──
# On joue le passage d'uninstall.sh qui les retire (entre « Hors du dossier » et le geste sur le dossier), extrait tel
# quel : le script entier exige une installation signée, que les épreuves de depart/uninstall.test.sh montent déjà.
DIR="$ROOT"; incomplet() { printf 'INCOMPLET %s\n' "$2" >> "$T/incomplet"; }
eval "$(awk '/^# Hors du dossier, ce que le menu a posé lui-même/ {p=1} /^# On efface le dossier PHYSIQUE/ {p=0} p' "$SRC/uninstall.sh")"
egal "D1. ~/.zprofile : bloc retiré, ligne d'origine gardée" "export EDITOR=vim" "$(cat "$HOME/.zprofile")"
vrai_si "D2. clé des agents supprimée" test ! -e "$CC_POSTE_CLE" -a ! -e "$CC_POSTE_CLE.pub"
egal "D3. authorized_keys : seule la ligne restreinte est partie" "ssh-ed25519 AAAAEXISTANTE autre" "$(cat "$HOME/.ssh/authorized_keys")"
vrai_si "D4. aucun échec signalé" test ! -e "$T/incomplet"
CC_DEP_POSTE="$(printf 'cle\nligne AAAANEUVE\n')"; CC_DEP_DIRS=""; CC_DEP_SERVICES=""; CC_DEP_HOTES=""; CC_DEP_CACHES=""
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

export PATH="$PATH_ORIG"
printf '\n%d ok, %d ko\n' "$OK" "$KO"
[ "$KO" = 0 ]
