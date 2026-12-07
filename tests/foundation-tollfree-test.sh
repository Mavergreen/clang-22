#!/bin/sh
# platform: host-agnostic -- links x86_64 Mach-O and reads its load commands anywhere; runs it only on Darwin
# SKIP (77) until a toolchain is staged. An Objective-C program whose only direct references are
# toll-free bridged classes (NSString literals, NSArray: their symbols live in CoreFoundation) must still
# load the Foundation it names, or Foundation's categories are missing at run time:
# -[__NSCFString UTF8String] raises "unrecognized selector". The cfgs once passed -dead_strip_dylibs,
# which dropped Foundation's load command in both ld64.lld and cctools ld64 (pi, 2026-12-07);
# Apple's clang passes no such flag. Each driver's cfg must leave it out, and the program must work.
#
#   TC=<toolchain prefix> sh tests/foundation-tollfree-test.sh     (default: the cross stage)
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/.." && pwd)"
. "$ROOT/build/versions.sh"
TC="${TC:-$WORK/stage$CROSS_PREFIX}"
[ -x "$TC/bin/clang" ] || { echo "not built -- skipping"; exit 77; }
fail() { echo "FAIL: foundation-tollfree: $*"; exit 1; }
t="$(mktemp -d "${TMPDIR:-/tmp}/foundation-tollfree.XXXXXX")"; trap 'rm -rf "$t"' EXIT
OTOOL="$TC/bin/llvm-otool"; [ -x "$OTOOL" ] || OTOOL=otool
for cfg in clang.cfg clang++.cfg; do
  [ -f "$TC/bin/$cfg" ] || fail "no $TC/bin/$cfg"
  if grep -n 'dead_strip_dylibs' "$TC/bin/$cfg"; then fail "$cfg passes -dead_strip_dylibs"; fi
done
cat > "$t/t.m" <<'SRC'
#import <Foundation/Foundation.h>
#include <stdio.h>
int main(void) {
  NSArray *a = @[@"a", @"b"];
  printf("%s %s\n", [@"hello" UTF8String], [[a componentsJoinedByString:@","] UTF8String]);
  return 0;
}
SRC
cp "$t/t.m" "$t/t.mm"
for drv in clang:t.m clang++:t.mm; do
  d="${drv%%:*}"; src="${drv#*:}"; out="$t/$d.out"
  "$TC/bin/$d" "$t/$src" -framework Foundation -o "$out"
  "$OTOOL" -L "$out" | grep -q '/Foundation.framework/' || fail "$d: the program does not load Foundation"
  if [ "$(uname -s)" = Darwin ]; then
    got="$("$out" 2>&1)" || fail "$d: the program failed: $got"
    [ "$got" = 'hello a,b' ] || fail "$d: printed '$got', wanted 'hello a,b'"
  fi
done
echo "PASS foundation-tollfree-test"
