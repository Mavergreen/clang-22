#!/bin/sh
# platform: host-agnostic -- llvm-otool reads Mach-O anywhere
# SKIP (77) until a toolchain is staged. llvm-otool -arch must read the slice it names, and end as cctools'
# otool does when the file has no such slice. LLVM 22.1.8 took -arch and read the host's slice whatever it
# said (patches/0013).
#
#   TC=<toolchain prefix> sh tests/otool-arch-test.sh     (default: the cross stage)
#   OTOOL=<llvm-otool> overrides the tool under test.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/.." && pwd)"
. "$ROOT/build/versions.sh"
TC="${TC:-$WORK/stage$CROSS_PREFIX}"
[ -x "$TC/bin/clang" ] && [ -x "$TC/bin/ld64.lld" ] || { echo "not built -- skipping"; exit 77; }
OTOOL="${OTOOL:-$TC/bin/llvm-otool}"; LIPO="$TC/bin/llvm-lipo"
[ -x "$OTOOL" ] && [ -x "$LIPO" ] || { echo "FAIL: no llvm-otool or llvm-lipo in $TC/bin"; exit 1; }
t="$(mktemp -d "${TMPDIR:-/tmp}/otool-arch.XXXXXX")"; trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: otool-arch: $*"; exit 1; }

# platform: 10.9's clang22 has no AArch64 target, so the arm64 slice is an x86_64 dylib with its
#           mach_header's cputype and cpusubtype rewritten; -h, -l, -L and -D never decode instructions.
echo 'int f(void) { return 1; }' > "$t/f.c"
for a in x86_64 arm64; do
  "$TC/bin/clang" --no-default-config --target=x86_64-apple-macos10.9 -c "$t/f.c" -o "$t/$a.o"
  "$TC/bin/ld64.lld" -arch x86_64 -platform_version macos 10.9 10.9 -dylib -undefined dynamic_lookup \
    -no_adhoc_codesign -install_name "/$a/libf.dylib" -rpath "/$a/rpath" "$t/$a.o" -o "$t/$a.dylib"
done
printf '\014\000\000\001\000\000\000\000' | dd of="$t/arm64.dylib" bs=1 seek=4 conv=notrunc 2>/dev/null
"$LIPO" -create "$t/x86_64.dylib" "$t/arm64.dylib" -output "$t/fat"
"$LIPO" "$t/fat" -verify_arch x86_64 arm64 || fail "the fixture is not x86_64 and arm64"

# run ARGS...: rc, $t/out, $t/err
run() { rc=0; "$OTOOL" "$@" > "$t/out" 2> "$t/err" || rc=$?; }
other() { [ "$1" = arm64 ] && echo x86_64 || echo arm64; }
for a in arm64 x86_64; do
  for opt in -h -l -L -D; do
    run "$opt" "$t/$a.dylib"; [ "$rc" = 0 ] && [ -s "$t/out" ] || fail "$opt on the thin $a file: exit $rc"
    sed "s|$t/$a.dylib|FILE|" "$t/out" > "$t/want"
    run -arch "$a" "$opt" "$t/fat"
    [ "$rc" = 0 ] || fail "$opt -arch $a exits $rc: $(cat "$t/err")"
    sed "s|$t/fat|FILE|" "$t/out" > "$t/got"
    cmp -s "$t/want" "$t/got" || { diff "$t/want" "$t/got" || true; fail "$opt -arch $a does not print the $a slice"; }
  done
  run -arch "$a" -D "$t/fat"; grep -qx "/$a/libf.dylib" "$t/out" || fail "-D -arch $a prints $(cat "$t/out")"
  # A thin file of another arch: nothing on stdout and exit 0, as cctools' otool; and a warning, which it lacks.
  run -arch "$(other $a)" -h "$t/$a.dylib"
  [ "$rc" = 0 ] && [ ! -s "$t/out" ] && grep -q "does not contain architecture: $(other $a)" "$t/err" \
    || fail "-arch $(other $a) on a thin $a file: exit $rc, $(cat "$t/out" "$t/err")"
done

for opt in -h -l -L -D; do
  run -arch all "$opt" "$t/fat"; [ "$rc" = 0 ] || fail "$opt -arch all exits $rc"
  cp "$t/out" "$t/all"; run -arch x86_64 -arch arm64 "$opt" "$t/fat"; [ "$rc" = 0 ] || fail "$opt with two -arch exits $rc"
  cmp -s "$t/all" "$t/out" || fail "$opt: -arch all and both arches differ"
done
run -arch all -D "$t/fat"
[ "$(grep -c '^/.*/libf\.dylib$' "$t/out")" = 2 ] || fail "-arch all -D prints $(cat "$t/out")"

# A slice the fat file lacks, and an unknown arch, are errors, exit 1.
run -arch i386 -h "$t/fat"
[ "$rc" = 1 ] && [ ! -s "$t/out" ] && grep -q 'does not contain architecture: i386' "$t/err" \
  || fail "-arch i386, which the file lacks: exit $rc, $(cat "$t/out" "$t/err")"
run -arch bogus -h "$t/fat"
[ "$rc" = 1 ] && [ ! -s "$t/out" ] && grep -q 'unknown architecture.*bogus' "$t/err" || fail "-arch bogus: exit $rc, $(cat "$t/out" "$t/err")"

# A slice missing from one input, or one of several asked for, does not stop the rest from printing.
run -arch i386 -arch arm64 -D "$t/fat"
[ "$rc" = 1 ] && grep -qx /arm64/libf.dylib "$t/out" || fail "a missing slice, then arm64: exit $rc, $(cat "$t/out" "$t/err")"
"$LIPO" -create "$t/x86_64.dylib" -output "$t/fat1"
run -arch arm64 -D "$t/fat1" "$t/fat"
[ "$rc" = 1 ] && grep -qx /arm64/libf.dylib "$t/out" || fail "a file without the slice, then one with it: exit $rc, $(cat "$t/out" "$t/err")"

# A plain family name takes another subtype of its CPU when nothing matches exactly; a named subtype does
# not. Subtypes: x86_64h is 8, arm64e 2, and 1 is one LLVM has no name for.
subtype() { cp "$t/$1.dylib" "$t/$2"; printf "\\$3" | dd of="$t/$2" bs=1 seek=8 conv=notrunc 2>/dev/null; }
subtype x86_64 x86_64h 010; subtype arm64 arm64e 002; subtype arm64 arm64v8 001
"$LIPO" -create "$t/x86_64h" "$t/arm64e" -output "$t/fat-sub"
"$LIPO" -create "$t/x86_64.dylib" "$t/x86_64h" -output "$t/fat-both"
sub() { awk '/0xfeedfac/ { printf "%s ", $3 }' "$t/out"; }
expect() { want="$1"; shift; run "$@"; got="$rc $(sub)"; [ "$got" = "$want" ] || fail "otool $*: '$got', wanted '$want'; $(cat "$t/err")"; }
expect '0 8 ' -arch x86_64 -h "$t/fat-sub"
expect '0 2 ' -arch arm64 -h "$t/fat-sub"
expect '0 3 ' -arch x86_64 -h "$t/fat-both"
expect '0 8 ' -arch x86_64h -h "$t/fat-both"
expect '1 ' -arch x86_64h -h "$t/fat"
expect '0 1 ' -arch arm64 -h "$t/arm64v8"
expect '0 ' -arch x86_64 -h "$t/arm64v8"

# An archive with the arch prints; one without it is an error.
"$TC/bin/llvm-ar" rc "$t/lib.a" "$t/x86_64.o"
expect '0 3 ' -arch x86_64 -h "$t/lib.a"
expect '1 ' -arch arm64 -h "$t/lib.a"
# Members of another arch are passed over, wherever they stand.
cp "$t/x86_64.o" "$t/arm64-hdr.o"
printf '\014\000\000\001\000\000\000\000' | dd of="$t/arm64-hdr.o" bs=1 seek=4 conv=notrunc 2>/dev/null
"$TC/bin/llvm-ar" rcS "$t/mixed1.a" "$t/arm64-hdr.o" "$t/x86_64.o"
"$TC/bin/llvm-ar" rcS "$t/mixed2.a" "$t/x86_64.o" "$t/arm64-hdr.o"
for m in mixed1 mixed2; do
  expect '0 3 ' -arch x86_64 -h "$t/$m.a"
  expect '0 0 ' -arch arm64 -h "$t/$m.a"
  expect '1 ' -arch i386 -h "$t/$m.a"
done
echo text > "$t/text"; "$TC/bin/llvm-ar" rc "$t/none.a" "$t/text"
expect '1 ' -arch x86_64 -h "$t/none.a"

# With no -arch: the host's slice, as before.
case "$(uname -m)" in arm64|aarch64) host=arm64 ;; *) host=x86_64 ;; esac
run -D "$t/fat"; [ "$(tail -1 "$t/out")" = "/$host/libf.dylib" ] || fail "with no -arch: $(cat "$t/out"), wanted the host's slice"

# platform: only 10.9's own clang22 lacks the AArch64 target.
disassembly='-tV not checked: no AArch64 target here'
if "$TC/bin/clang" -print-targets | grep -q ' aarch64 '; then
  "$TC/bin/clang" --no-default-config --target=arm64-apple-macos11 -c "$t/f.c" -o "$t/arm64-real.o"
  "$LIPO" -create "$t/x86_64.o" "$t/arm64-real.o" -output "$t/fat.o"
  run -arch arm64 -tV "$t/fat.o"
  [ "$rc" = 0 ] && grep -qw ret "$t/out" && ! grep -q '%[a-z]' "$t/out" || fail "-tV -arch arm64: exit $rc, $(cat "$t/out" "$t/err")"
  disassembly='-tV too'
elif [ "$(uname -sm)" != 'Darwin x86_64' ]; then fail "$TC has no AArch64 target, so -tV -arch arm64 went unchecked"
fi
run -arch x86_64 -tV "$t/fat"
[ "$rc" = 0 ] && grep -q '%rbp' "$t/out" || fail "-tV -arch x86_64: exit $rc, $(cat "$t/out" "$t/err")"
echo "PASS: llvm-otool -arch reads the slice it names (-h -l -L -D; arm64 $disassembly)"
