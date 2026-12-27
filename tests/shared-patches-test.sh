#!/bin/sh
# platform: host-agnostic
set -eu
repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/shared-patches.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/apply_patches.sh" <<'CHECK'
set -eu
[ "$1" = "$SHIPYARD_SCRIPTS" ]
cd "$2"
set -- *.patch
[ "$#" -eq 9 ]
for n in 0001 0002 0003 0004 0005 0006 0007 0009 0010; do
  test -s "$n"-*.patch
done
grep -q '^+++ b/lld/test/MachO/arm64-x1.s$' 0001-*.patch
if grep -E '^(diff --git |--- |\+\+\+ )[ab]/llvm/' *.patch; then exit 1; fi
touch "$SHIPYARD_SCRIPTS/ok"
CHECK
SHIPYARD_SCRIPTS=$tmp sh "$repo/build/apply-shared-patches.sh" "$tmp"
test -f "$tmp/ok"
echo 'PASS: only clang, lld and runtime patches staged'
