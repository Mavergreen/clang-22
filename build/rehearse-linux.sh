#!/bin/sh
# platform: host-agnostic
#   usage: rehearse-linux.sh EXPORT TEST_LIBCXX -- inside the baseline build container
set -eu
[ $# -eq 2 ] || exit 2
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/versions.sh"
export CLANG22_SPLIT_ROOT="$WORK/relocated compiler"
TC="$CLANG22_SPLIT_ROOT/clang22"; export TC
mkdir "$CLANG22_SPLIT_ROOT"
mv "$WORK/host/llvm22" "$CLANG22_SPLIT_ROOT/"
tar xzf "$WORK"/libcxx22-*-linux-x86_64.tar.gz -C "$CLANG22_SPLIT_ROOT" --strip-components=2
echo "$PKG_VERSION $(cat "$REPO_ROOT/components/llvm22/version") $PKG_VERSION" >"$CLANG22_SPLIT_ROOT/siblings"
sh "$HERE/assemble-linux.sh" "$WORK/host/clang22" "$1" "$TC"
sh "$HERE/verify-linux-host.sh" --siblings "$CLANG22_SPLIT_ROOT"
sh "$HERE/probe-linux-tools.sh" "$TC"
"$TC/bin/setup-sdk" "$(sh "$SHIPYARD_SCRIPTS/fetch_sdk.sh")"
NM="$TC/bin/llvm-nm"; LIPO="$TC/bin/llvm-lipo"; OTOOL="$TC/bin/llvm-otool"; STRINGS="$TC/bin/llvm-strings"
export NM LIPO OTOOL STRINGS
sh "$HERE/../tests/smoke-target.sh"
sh "$HERE/../tests/tbd-arch-test.sh"
sh "$HERE/../tests/libclang-test.sh"
sh "$HERE/../tests/libLTO-test.sh"
sh "$HERE/../tests/reexport-referenced-test.sh"
sh "$HERE/../tests/arm64-link-test.sh"
sh "$HERE/../tests/asm-sdk-version-test.sh"
sh "$HERE/../tests/filecheck-test.sh"
sh "$HERE/../tests/otool-arch-test.sh"
TEST_PHASE=build; TEST_OUT="$WORK/witnesses"; LIBCXX_LIB=$2
export TEST_PHASE TEST_OUT LIBCXX_LIB
for test in catch-align weak-bind-order cxxabi-interop unused-cxxabi profile-runtime; do
  sh "$HERE/../tests/$test-test.sh"
done
[ "$(cat "$TEST_OUT/cxxabi/shapes")" = 'static dylib' ] || { echo 'missing required dylib interop shape' >&2; exit 1; }
sh "$HERE/render-linux-manifest.sh" "$TC"
sh "$HERE/package-linux.sh" "$TC" "$WORK/linux-dist"

llvm="$CLANG22_SPLIT_ROOT/llvm22/x86_64-unknown-linux-gnu"
sh "$HERE/../tests/static-inputs-test.sh" "$TC" "$llvm"
sh "$HERE/../tests/static-linux-abi-test.sh" "$llvm" /bootstrap "$TC"
