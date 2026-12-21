#!/usr/bin/env bash
# Banc Linux : bsdtar représente System32/tar.exe. Passer le chemin d'un
# pwsh de test en argument pour jouer aussi le vrai lecteur .NET.
set -euo pipefail
racine="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export RACINE_TEST="$racine"
base="$(mktemp -d "${TMPDIR:-/tmp}/gum reçu.XXXXXX")"
trap 'rm -rf -- "$base"' EXIT
export BASE_TEST="$base"
export SYSTEMROOT="$base/Windows essai"
export TMPDIR="$base"
mkdir -p "$SYSTEMROOT/System32" "$base/bin"
# PATH contrôlé : unzip et tar ne peuvent pas arriver du reste du serveur.
for cmd in awk basename cat chmod cut date dirname head mkdir mktemp mv rm sed sha256sum tr; do
  ln -s "$(command -v "$cmd")" "$base/bin/$cmd"
done
v="$(sed -n 's/^CC_GUM_VER="\([^"]*\)"/\1/p' "$racine/lib/common.sh")"
export MEMBRE_TEST="gum_${v}_Windows_x86_64/gum.exe"
python3 - <<'PY'
import os
from pathlib import Path
from zipfile import ZipFile
base = Path(os.environ["BASE_TEST"])
gum = b"#!/bin/sh\nexit 0\n"
(base / "attendu").write_bytes(gum)
with ZipFile(base / "gum.zip", "w") as archive:
    archive.writestr(os.environ["MEMBRE_TEST"], gum)
    archive.writestr("ailleurs/gum.exe", b"ce membre ne doit pas etre extrait")
with ZipFile(base / "sans-membre.zip", "w") as archive:
    archive.writestr("ailleurs/gum.exe", gum)
PY
cat > "$base/essai.sh" <<'BASH'
set -eu
export PATH="$BASE_TEST/bin"
ROOT="$BASE_TEST/${1}"
PLAT=win32-x64 CC_OS=win32 CC_ARCH=x64 EXE=.exe
. "$RACINE_TEST/lib/common.sh"
cygpath() { printf '%s\n' "$2"; } # les chemins Linux représentent ceux déjà convertis par MSYS
# La source ne s'intéresse qu'à l'archive de gum ; les vraies primitives de référence restent actives.
curl() { cat "$BASE_TEST/$ARCHIVE_TEST" > "$4"; }
cc_gum_sha() { printf '%s\n' "$SHA_TEST"; }
mkdir -p "$ROOT"
printf 'baluchon-install 1\n' > "$ROOT/.baluchon-install"
rc=0
cc_ensure_gum || rc=$?
if [ "$2" = ok ]; then
  [ "$rc" = 0 ] && cc_ref_ok "tools/gum/$PLAT/gum.exe" &&
    [ "$(cc_sha256 "$CC_GUM")" = "$(cc_sha256 "$BASE_TEST/attendu")" ] &&
    [ ! -e "$(cc_gum_fichier_raison)" ]
else
  [ "$rc" = 1 ] && [ "$(cc_gum_raison)" = "$2" ] && [ ! -e "$CC_GUM" ]
fi
BASH
jouer() {
  export ARCHIVE_TEST="${3:-gum.zip}"
  SHA_TEST="$(sha256sum "$base/$ARCHIVE_TEST" | cut -d' ' -f1)"
  export SHA_TEST="${4:-$SHA_TEST}"
  bash "$base/essai.sh" "$1" "$2"
  printf 'ok %s\n' "$1"
}

jouer sans-extracteur unzip-absent
ln -s "$(command -v bsdtar)" "$SYSTEMROOT/System32/tar.exe"
jouer tar-systeme ok
jouer tar-membre-absent extraction sans-membre.zip
jouer sha-invalide empreinte gum.zip "$(printf '%064d' 0)"
ln -s "$(command -v unzip)" "$base/bin/unzip"
# Unzip est prioritaire même si Windows possède tar.
rm "$SYSTEMROOT/System32/tar.exe"
ln -s /bin/false "$SYSTEMROOT/System32/tar.exe"
jouer unzip-prioritaire ok
rm "$base/bin/unzip" "$SYSTEMROOT/System32/tar.exe"
if [ "$#" -gt 0 ]; then
  ps="$SYSTEMROOT/System32/WindowsPowerShell/v1.0"
  mkdir -p "$ps"
  ln -s "$1" "$ps/powershell.exe"
  jouer dotnet ok
  jouer dotnet-membre-absent extraction sans-membre.zip
fi
