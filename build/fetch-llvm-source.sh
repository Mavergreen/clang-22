#!/bin/sh
# platform: host-agnostic
#   usage: fetch-llvm-source.sh WORK
#          Fetches this release's llvm-project source into WORK (kept across runs), verifies its LLVM
#          release signature, unpacks it fresh, applies patches/, and prints the source directory.
#          build-linux.sh and build-linux-dev.sh both build from it.
set -eu
[ $# -eq 1 ] || { echo 'usage: fetch-llvm-source.sh WORK' >&2; exit 2; }
WORK="$1"
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/versions.sh" >/dev/null
. "$SHIPYARD_SCRIPTS/mavericks_fetch.sh"
mkdir -p "$WORK"
tb="$WORK/llvm-project-$LLVM_VERSION.src.tar.xz"
[ -f "$tb" ] || shipyard_curl "$LLVM_SRC_URL" "$tb" >&2
[ -f "$tb.sig" ] || shipyard_curl "$LLVM_SIG_URL" "$tb.sig" >&2
GNUPGHOME="$WORK/gpg"; export GNUPGHOME
mkdir -p "$GNUPGHOME"; chmod 700 "$GNUPGHOME"
gpg --batch --quiet --import "$HERE/../keys/llvm-release.asc" >&2
gpg --batch --quiet --verify "$tb.sig" "$tb" >&2
SRC="$WORK/llvm-project-$LLVM_VERSION.src"
rm -rf "$SRC"; tar -xf "$tb" -C "$WORK"
sh "$SHIPYARD_SCRIPTS/apply_patches.sh" "$SRC" "$REPO_ROOT/patches" >&2
echo "$SRC"
