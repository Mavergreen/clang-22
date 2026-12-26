#!/bin/sh
# platform: macOS-only -- otool and nm read the staged dylibs
# SKIP (77) until libcxx22 is staged. Then assert its shape: install names at $LIBCXX_PREFIX; one C++ ABI,
# the system's (libc++abi.1 re-exports /usr/lib/libc++abi.dylib and libc++ re-exports libc++abi.1), with
# libSystem as the only other dependency; no rpath and no libunwind; of Recaulk's symbols, exactly its
# libc++abi back-fills and the two pointer catch vtables exported, by libc++abi.1 alone; every parity
# name reachable; 10.9-safe;
# relocatable.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/.." && pwd)"
. "$ROOT/build/versions.sh"
: "${SHIPYARD_SCRIPTS:?need shipyard}"
L="$LIBCXX_STAGE/lib"
[ -f "$L/libc++.1.dylib" ] || { echo "libcxx22 not staged at $LIBCXX_STAGE -- skipping"; exit 77; }
CROSS_STAGE="$WORK/stage$CROSS_PREFIX"
RECAULK_A="${RECAULK_A:-$CROSS_STAGE/lib/librecaulk.a}"
[ -f "$RECAULK_A" ] || { echo "FAIL: $RECAULK_A missing"; exit 1; }
NM="${NM:-nm}"; OTOOL="${OTOOL:-otool}"; LIPO="${LIPO:-lipo}"
# llvm-otool 22 ignores -arch and reads the host slice of a fat file (measured on 10.9:
# llvm-otool -arch i386 -l /usr/lib/libobjc.A.dylib prints the x86_64 slice), so each slice is thinned
# out with LIPO and otool reads the thin copy. llvm-nm honours -arch.
fail() { echo "FAIL: $*"; exit 1; }
T="$(mktemp -d "${TMPDIR:-/tmp}/libcxx-shape.XXXXXX")"; trap 'rm -rf "$T"' EXIT

# Defined exports of one slice, one name per line, LC_ALL=C sort -u (for comm). Not a pipeline, so a
# reader that fails fails the test instead of yielding an empty list.
exports() {  # $1 Mach-O, $2 out, $3 arch
  "$NM" -gUj -arch "$3" "$1" > "$2.raw" || fail "$NM -gUj -arch $3 $1"
  LC_ALL=C sort -u "$2.raw" > "$2"
}

# Both dylibs are fat: x86_64 at 10.9 on the 10.9 SDK, arm64 at 11.0 on the 11.3 SDK (QUEUE 371).
. "$SHIPYARD_SCRIPTS/sdk-pins.sh"
for lib in libc++abi.1 libc++.1; do
  d="$L/$lib.dylib"
  slices="$(sh "$SHIPYARD_SCRIPTS/macho-slices.sh" "$d")" || fail "$d is not a readable Mach-O"
  [ "$(printf '%s\n' "$slices" | awk '{print $1}' | LC_ALL=C sort | xargs)" = "arm64 x86_64" ] \
    || fail "$lib slices, want x86_64 and arm64:
$slices"
  while read -r s_arch s_ft s_minos s_sdk; do
    why="$(shipyard_sdk_rule "$s_arch" "$s_ft" "$s_minos" "$s_sdk")" || fail "$lib $s_arch: $why"
  done <<SLICES
$slices
SLICES
done
echo "ok slices: x86_64 at $MACOS_MIN and arm64 at $HOST_MACOS_MIN in both dylibs"

for arch in x86_64 arm64; do
  case "$arch" in
    x86_64) sdk="$(sh "$SHIPYARD_SCRIPTS/fetch_sdk.sh")"; backfills="$ROOT/build/cxxabi-backfills.txt"
            # ...and the two pointer catch vtables, public, from librecaulk-cxxabi-exports.a, so a program
            # on libcxx22 catches by LLVM 22's rules, not 10.9's. macOS 11's libc++abi already does.
            catch="__ZTVN10__cxxabiv119__pointer_type_infoE __ZTVN10__cxxabiv129__pointer_to_member_type_infoE" ;;
    arm64)  sdk="$(sh "$SHIPYARD_SCRIPTS/fetch_sdk.sh" --arch arm64)"; backfills="$ROOT/build/cxxabi-backfills-arm64.txt"
            catch= ;;
  esac
  A="$T/$arch"; mkdir -p "$A"
  "$NM" -gUj -arch "$arch" "$RECAULK_A" > "$A/recaulk.raw" || fail "$NM -gUj -arch $arch $RECAULK_A"
  LC_ALL=C sort -u "$A/recaulk.raw" > "$A/recaulk"
  # Recaulk's libc++abi back-fills for this arch: the names this arch's system libc++abi lacks.
  grep -E '^(___cxa_|__ZT[IS])' "$A/recaulk" > "$A/recaulk-cxxabi" || true
  [ -s "$A/recaulk-cxxabi" ] || fail "no $arch libc++abi back-fills in $RECAULK_A (arm64: QUEUE 378)"
  printf '%s\n' $catch | LC_ALL=C sort -u - "$A/recaulk-cxxabi" | grep . > "$A/libc++abi-want"
  # Allowed ABI-library names: the back-fills, and the catch vtables, which only answer can_catch for
  # the system's runtime and hold no exception state of their own.
  { grep -v '^#' "$backfills"; printf '%s\n' $catch; } | grep . | LC_ALL=C sort -u > "$A/allowed"
  for f in "$sdk/usr/lib/libc++abi.dylib" "$sdk/usr/lib/libc++abi.tbd"; do [ -f "$f" ] && "$NM" -gUj "$f" > "$A/sys.raw" 2>/dev/null && break; done
  LC_ALL=C sort -u "$A/sys.raw" > "$A/sys"
  [ -s "$A/sys" ] || fail "no exports read from the $arch SDK's libc++abi"

  for lib in libc++abi.1 libc++.1; do
    d="$L/$lib.dylib"; want_id="$LIBCXX_PREFIX/lib/$lib.dylib"
    t="$A/$lib-$arch.dylib"
    "$LIPO" -thin "$arch" "$d" -output "$t" || fail "$LIPO -thin $arch $d"
    # libc++ is found by rpath (build-libcxx.sh); libc++abi keeps its absolute name, so it stays single.
    [ "$lib" != libc++.1 ] || want_id=@rpath/libc++.1.dylib
    "$OTOOL" -D "$t" > "$A/id" || fail "$OTOOL -D $t"
    id="$(tail -n +2 "$A/id")"
    [ "$id" = "$want_id" ] || fail "$arch $lib install name '$id', want '$want_id'"

    "$OTOOL" -L "$t" > "$A/L" || fail "$OTOOL -L $t"
    deps="$(tail -n +2 "$A/L" | sed 's/^[[:space:]]*//' | grep -v -F "$want_id " || true)"
    case "$lib" in
      # libc++abi.1 by @loader_path, so lld finds it beside libc++ wherever libcxx22 sits.
      libc++.1) want_deps="@loader_path/libc++abi.1.dylib /usr/lib/libSystem.B.dylib /usr/lib/libc++abi.dylib"
                reexp="@loader_path/libc++abi.1.dylib /usr/lib/libc++abi.dylib" ;;
      libc++abi.1) want_deps="/usr/lib/libSystem.B.dylib /usr/lib/libc++abi.dylib"; reexp=/usr/lib/libc++abi.dylib ;;
    esac
    [ "$(printf '%s\n' "$deps" | awk '{print $1}' | LC_ALL=C sort)" = "$(printf '%s\n' $want_deps | LC_ALL=C sort)" ] \
      || fail "$arch $lib dependencies:
$deps"
    for r in $reexp; do
      printf '%s\n' "$deps" | grep -F "$r " | grep -q 'reexport)$' \
        || fail "$arch $lib does not reexport $r:
$deps"
    done
    # One C++ ABI: neither dylib defines the ABI library's exception machinery, exported or not, but for
    # the __cxa_ functions Recaulk back-fills, which libc++abi.1 exports.
    "$NM" -m -arch "$arch" "$d" > "$A/nm" || fail "$NM -m -arch $arch $d"
    grep -v '(undefined)' "$A/nm" | awk '{ print $NF }' | grep -E "$MAV_CXXABI_MACHINERY" | LC_ALL=C sort -u > "$A/machinery" || true
    own="$(LC_ALL=C comm -23 "$A/machinery" "$A/allowed")"
    [ -z "$own" ] || fail "$arch $lib defines C++ ABI machinery of its own:
$own"

    # Extension-safe, as Apple's libc++ is, so an app extension or an extension-safe library (libswiftCore
    # links -application_extension) may link it on a macOS that has extensions, without a warning.
    "$OTOOL" -hv "$t" > "$A/hv" || fail "$OTOOL -hv $t"
    grep -q 'APP_EXTENSION_SAFE' "$A/hv" || fail "$arch $lib is not marked MH_APP_EXTENSION_SAFE"
    "$OTOOL" -l "$t" > "$A/lc" || fail "$OTOOL -l $t"
    # The two greps below pass on empty input, so first prove otool printed the load commands.
    grep -q 'LC_ID_DYLIB' "$A/lc" || fail "$OTOOL -l $d printed no LC_ID_DYLIB for $arch, so no load commands were read"
    if grep -q LC_RPATH "$A/lc"; then fail "$arch $lib has an LC_RPATH"; fi
    # Its own install name is checked above (libc++.1's is @rpath/libc++.1.dylib); every other load
    # command names no @rpath and no libunwind.
    awk '/cmd LC_ID_DYLIB/ { skip = 1 } skip && / name / { skip = 0; next } !skip' "$A/lc" > "$A/lc-loads"
    if grep -E '@rpath|libunwind' "$A/lc-loads"; then fail "$arch $lib names @rpath or libunwind in a load command"; fi

    exports "$d" "$A/$lib" "$arch"
    # libRecaulkSystem stays the one exporter of Recaulk's back-fills, but for those a program built
    # against Wowfunhappy's libc++abi.1.dylib binds to it by name: libc++abi.1 exports exactly them.
    case "$lib" in
      libc++.1)
        both="$(LC_ALL=C comm -12 "$A/$lib" "$A/recaulk")"
        [ -z "$both" ] || fail "$arch $lib exports Recaulk symbols:
$both" ;;
      libc++abi.1)
        cmp -s "$A/$lib" "$A/libc++abi-want" || fail "$arch $lib exports other than Recaulk's libc++abi back-fills and the catch vtables:
$(diff "$A/libc++abi-want" "$A/$lib")" ;;
    esac
    echo "ok $arch $lib: $(wc -l < "$A/$lib" | tr -d ' ') exports"
  done
done

# Parity, through x86_64 libc++.1.dylib, as every program linked with -lc++ binds: its own exports, libc++abi.1's
# it re-exports, and the system libc++abi that one re-exports. The aligned and sized new and delete moved
# from libc++abi.1 to libc++.1, which defines them when built on the system's libc++abi. Wowfunhappy's
# libc++ was x86_64, so the parity references are x86_64's.
cat "$T/x86_64/libc++.1" "$T/x86_64/libc++abi.1" "$T/x86_64/sys" | LC_ALL=C sort -u > "$T/closure"
for lib in libc++.1 libc++abi.1; do
  missing="$(LC_ALL=C comm -23 "$HERE/fixtures/parity/$lib.exports" "$T/closure")"
  [ -z "$missing" ] || fail "$(printf '%s\n' "$missing" | wc -l | tr -d ' ') of $lib's parity export(s) are not reachable:
$missing"
done
echo "ok parity: every reference name reachable through libc++.1.dylib"
# One libc++ for both arches: arm64's libc++.1.dylib exports what x86_64's does, but for names only one
# arch's ABI has, which tests/fixtures/libcxx-arch-only.txt lists ("<arch> <name>").
for arch in x86_64 arm64; do
  other=arm64; [ "$arch" = x86_64 ] || other=x86_64
  only="$(LC_ALL=C comm -23 "$T/$arch/libc++.1" "$T/$other/libc++.1" | sed "s/^/$arch /")"
  want="$(grep "^$arch " "$HERE/fixtures/libcxx-arch-only.txt" | LC_ALL=C sort || true)"
  [ "$only" = "$want" ] || fail "libc++.1.dylib exports only on $arch differ from tests/fixtures/libcxx-arch-only.txt; got:
$only"
done
echo "ok slices agree: libc++.1.dylib exports the same names on both arches, less the listed arch-only ones"

MAVERICKS_ALLOW_ARCHS="x86_64 arm64" MAVERICKS_DEVIATIONS_ROOT="$ROOT" sh "$SHIPYARD_SCRIPTS/assert_binary_compatible.sh" "$L/libc++.1.dylib" "$L/libc++abi.1.dylib"
sh "$ROOT/build/verify-relocatable.sh" "$LIBCXX_STAGE"
echo "PASS: libcxx shape"
