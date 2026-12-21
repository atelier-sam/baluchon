#!/usr/bin/env bash
# Porte de publication, sous Linux. Usage : verifier-git-portable.sh [archive déjà téléchargée].
# L'archive est toujours vérifiée avant sa lecture. bsdtar sait lire ce SFX 7z sans l'exécuter.
set -euo pipefail

racine="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
installeur="$racine/install.ps1"
refuser() { printf 'Git portable : %s\n' "$*" >&2; exit 1; }

url="$(sed -n "s/^\\\$PortableGitUrl = '\([^']*\)'$/\1/p" "$installeur")"
sha="$(sed -n "s/^\\\$PortableGitSha256 = '\([^']*\)'$/\1/p" "$installeur")"
[[ "$url" =~ ^https://github\.com/git-for-windows/git/releases/download/v[0-9.]+\.windows\.[0-9]+/PortableGit-[0-9.]+-64-bit\.7z\.exe$ ]] \
  || refuser "adresse d'actif versionné absente ou invalide dans install.ps1"
[[ "$sha" =~ ^[0-9a-f]{64}$ ]] || refuser "empreinte SHA-256 absente ou invalide dans install.ps1"
command -v bsdtar >/dev/null || refuser "bsdtar est requis pour inventorier l'archive"

tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
archive="${1:-$tmp/portable.exe}"
if [ "$#" = 0 ]; then
  curl -fsSL --retry 2 --connect-timeout 15 --max-time 180 --proto '=https' --proto-redir '=https' "$url" -o "$archive" \
    || refuser "téléchargement de ${url##*/} impossible"
fi
printf '%s  %s\n' "$sha" "$archive" | sha256sum --check --status || refuser "empreinte incorrecte pour ${url##*/}"
bsdtar -tf "$archive" >"$tmp/fichiers" || refuser "impossible de lire le contenu de ${url##*/}"

# Entrées Git Bash et Git natif. Outils appelés par install.sh, lib/common.sh, uninstall.sh,
# Claude.command, les crochets de couche et les lancements de l’amorce et de l’app. Sur Windows,
# tar et PowerShell sont ceux de System32. shasum et unzip ont un repli obligatoire.
requis=(bin/bash.exe usr/bin/msys-2.0.dll cmd/git.exe ucrt64/bin/git.exe ucrt64/bin/curl.exe)
for nom in awk basename bash cat chmod clear cmp cp cut cygpath date df dirname env find grep head hostname id kill ln ls \
  mkdir mktemp mv nohup od ps readlink rm rmdir sed sha256sum sh sleep sort ssh ssh-keygen stat stty tail tee tput tr uname wc xargs; do
  requis+=("usr/bin/$nom.exe")
done
absents=0
for chemin in "${requis[@]}"; do
  if ! grep -Fxq -- "$chemin" "$tmp/fichiers"; then
    printf 'Git portable : outil requis absent (%s)\n' "$chemin" >&2
    absents=$((absents + 1))
  fi
done
[ "$absents" = 0 ] || exit 1
printf 'Git portable : %s vérifié, %s fichiers requis présents\n' "${url##*/}" "${#requis[@]}"
if ! grep -Fxq usr/bin/unzip.exe "$tmp/fichiers"; then
  printf '%s\n' 'Git portable : unzip absent, extraction par Windows requise'
fi
