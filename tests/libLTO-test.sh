#!/bin/sh
# platform: host-agnostic
#   usage: TC=PREFIX libLTO-test.sh
# Builds a host program against PREFIX's llvm-c/lto.h alone and dlopens PREFIX's libLTO the way
# cctools' ld64 does: the library must load, be this clang's, and match the header's API version.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
# SKIP (77) until a toolchain is staged; rehearse-linux.sh sets TC, and a skip fails it there.
[ -n "${TC:-}" ] && [ -x "$TC/bin/clang" ] || { echo "not built -- skipping"; exit 77; }
fail() { echo "FAIL: libLTO: $*" >&2; exit 1; }
case "$(uname -s)" in
  Linux) lib=libLTO.so; cc=${HOST_CC:-gcc-12}; dl=-ldl ;;
  Darwin) lib=libLTO.dylib; cc=${HOST_CC:-/usr/bin/clang}; dl= ;;
  *) fail "unsupported host $(uname -s)" ;;
esac
[ -r "$TC/include/llvm-c/lto.h" ] || fail 'missing include/llvm-c/lto.h'
[ -e "$TC/lib/$lib" ] || fail "missing lib/$lib"
T="$(mktemp -d "${TMPDIR:-/tmp}/libLTO.XXXXXX")"; trap 'rm -rf "$T"' EXIT
# shellcheck disable=SC2086 # $dl is empty or one flag
"$cc" -std=c99 -Wall -Wextra -Werror -I"$TC/include" "$HERE/libLTO/lto-version.c" $dl \
  -o "$T/lto-version" || fail 'host program did not build against lto.h'
out="$("$T/lto-version" "$TC/lib/$lib")" || fail "dlopen or API check failed: $out"
printf '%s\n' "$out"
case "$out" in *"LLVM version 22."*) ;; *) fail 'not a clang 22 libLTO' ;; esac
echo 'PASS: a host program dlopens libLTO and matches its lto.h'
