#!/bin/sh
# platform: host-agnostic
# usage: apply-shared-patches.sh SOURCE -- pristine verified llvm-project tree
set -eu
[ "$#" = 1 ] || { echo "usage: $0 SOURCE" >&2; exit 2; }
patches=$(cd "$(dirname "$0")/../patches" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/clang-patches.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
# 0001 spans LLVM and lld. The shared build only owns the regression test.
awk '/^diff --git / { keep = ($3 == "a/lld/test/MachO/arm64-x1.s") }
     keep { print }' "$patches/0001-arm64e-x1-tbd.patch" > "$tmp/0001-arm64e-x1-tbd.patch"
test -s "$tmp/0001-arm64e-x1-tbd.patch"
cp "$patches"/000[2-79]-*.patch "$patches"/0010-*.patch "$tmp/"
sh "${SHIPYARD_SCRIPTS:?}/apply_patches.sh" "$1" "$tmp"
