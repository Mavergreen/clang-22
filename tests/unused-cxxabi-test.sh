#!/bin/sh
# platform: host-agnostic -- links x86_64 Mach-O and reads its load commands anywhere; runs it only on Darwin
# spec: build/build-cross.sh portable-ld -- libc++abi comes by autolink, so a program that binds nothing
#       in it does not load it, and nothing else a link names is dropped (tests/foundation-tollfree-test.sh).
#
#   TC=<toolchain prefix> sh tests/unused-cxxabi-test.sh     (default: the cross stage)
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/.." && pwd)"
. "$ROOT/build/versions.sh"
TC="${TC:-$WORK/stage$CROSS_PREFIX}"
[ -x "$TC/bin/clang" ] || { echo "not built -- skipping"; exit 77; }
fail() { echo "FAIL: unused-cxxabi: $*"; exit 1; }
t="$(mktemp -d "${TMPDIR:-/tmp}/unused-cxxabi.XXXXXX")"; trap 'rm -rf "$t"' EXIT
OTOOL="$TC/bin/llvm-otool"; [ -x "$OTOOL" ] || OTOOL=otool
loads() { "$OTOOL" -L "$1" | tail -n +2 | awk '{ print $1 }' | tr '\n' ' ' | sed 's/ $//'; }
run() { # BINARY WANT
  [ "$(uname -s)" = Darwin ] || return 0
  got="$("$1" 2>&1)" || fail "${1##*/} failed: $got"
  [ "$got" = "$2" ] || fail "${1##*/} printed '$got', wanted '$2'"
}
echo 'int main(void) { return 0; }' > "$t/empty.c"
echo 'int main() { return 0; }' > "$t/empty.cc"
for drv in clang:empty.c clang++:empty.cc clang++:empty.c; do
  d="${drv%%:*}"; src="${drv#*:}"; out="$t/$d-$src"
  "$TC/bin/$d" -x "$( [ "${src##*.}" = c ] && echo c || echo c++ )" "$t/$src" -o "$out"
  [ "$(loads "$out")" = /usr/lib/libSystem.B.dylib ] || fail "$d $src loads $(loads "$out"), wanted only libSystem"
  run "$out" ''
done
cat > "$t/throw.cc" <<'SRC'
#include <cstdio>
#include <stdexcept>
int main() {
  try { throw std::runtime_error("caught"); } catch (const std::exception &e) { std::puts(e.what()); }
  return 0;
}
SRC
"$TC/bin/clang++" "$t/throw.cc" -o "$t/throw"
loads "$t/throw" | grep -q /usr/lib/libc++abi.dylib || fail "a program that throws does not load libc++abi: $(loads "$t/throw")"
run "$t/throw" caught
"$TC/bin/clang++" "$t/empty.cc" -lc++abi -o "$t/named"
loads "$t/named" | grep -q /usr/lib/libc++abi.dylib || fail "a link that names -lc++abi itself dropped it"
echo "PASS unused-cxxabi-test"
