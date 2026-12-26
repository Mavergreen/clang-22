#!/bin/sh
# platform: host-agnostic -- links Mach-O dylibs with a host-runnable clang and reads archives with NM
#   usage: build-libcxx.sh [TARGET_STAGE [HOST_CLANG]]
# build-libcxx.sh -- relink libcxx22, the runtime dylibs installed at $LIBCXX_PREFIX/lib, from what
# build-cross.sh already staged. No compile: the bytes in libc++.a that clang22 users link statically
# are the bytes in libcxx22.
#
# ONE C++ ABI, the system's (build-cross.sh step 3). libc++.1.dylib is LLVM's libc++, built on
# /usr/lib/libc++abi.dylib. libc++abi.1.dylib is not LLVM's libc++abi: it re-exports the system's and
# adds what 10.9's lacks and Wowfunhappy's libc++abi.1.dylib exported (Recaulk's libc++abi back-fills),
# so a program built against his still finds every name, and still only one libc++abi runs.
#
# What each link line decides:
#   -force_load               every member of libc++.a goes in, used or not -- it is a library.
#   librecaulk.a (plain)      back-fills only what libc++ references (clock_gettime &c), linked IN,
#                             never exported: libRecaulkSystem stays the one exporter of back-fills,
#                             or two images would offer clock_gettime to one process. The exception
#                             is libc++abi.1.dylib's, which exports the libc++abi back-fills (-u pulls
#                             each in by name): those are names his libc++abi.1.dylib exported, so a
#                             program bound to it looks for them here.
#   librecaulk-cxxabi-exports.a  libc++abi.1.dylib's alone: the __pointer_type_info and
#                             __pointer_to_member_type_info vtables, public, with LLVM 22's catch rules.
#                             Linked AHEAD of the re-export of the system's, so they are its own and every
#                             program that reaches the C++ ABI through libcxx22 catches by them; one
#                             linked statically gets librecaulk.a's hidden copies instead.
#   -exported_symbols_list    each dylib's own interface and nothing else.
#   -application_extension    marks both MH_APP_EXTENSION_SAFE, as Apple's libc++ is, so an extension or
#                             an extension-safe library (libswiftCore) links them on a macOS that has
#                             extensions without a warning; libc++ calls no extension-unavailable API.
#                             lld warns that 10.9's own libraries are not so marked: they predate
#                             extensions (10.10), so the warning is expected and harmless.
#   -reexport_library         libc++ re-exports libc++abi.1, as Apple's and Wowfunhappy's do, by
#                             @loader_path/libc++abi.1.dylib: ld64.lld resolves a re-export only by its
#                             recorded path, so an absolute one failed every link against a libcxx22
#                             not installed at its prefix (a fetched one on CI),
#                             and @loader_path is beside libc++ wherever it sits. dyld has it since
#                             10.4. lld records the re-exported dylib's install name and has no
#                             -dylib_file, so libc++ links against a scratch libc++abi.1 named so;
#                             the shipped one keeps its absolute install name. And
#   -reexport-lc++abi         both re-export the system's /usr/lib/libc++abi.dylib, libc++ directly
#                             too, so its one C++ ABI is visible in its own load commands.
#   --no-default-config       keeps the toolchain's clang.cfg (its deployment flags and its own
#                             librecaulk.a) out. The C driver adds -lSystem and the builtins, never
#                             libc++, and nothing names libunwind: exceptions unwind through the
#                             system unwinder in libSystem.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/versions.sh"
: "${SHIPYARD_SCRIPTS:?mavericks-shipyard not found; install it -- see its README}"

[ "$#" -le 2 ] || { echo "usage: build-libcxx.sh [TARGET_STAGE [HOST_CLANG]]" >&2; exit 2; }
CROSS_STAGE="${1:-$WORK/stage$CROSS_PREFIX}"
CC="${2:-$CROSS_STAGE/bin/clang}"
if [ "$(uname -s)" = Linux ]; then
  if [ "$#" -lt 2 ] && [ -n "${CLANG22_LINUX_BOOTSTRAP:-}" ]; then
    CC="$CLANG22_LINUX_BOOTSTRAP/bin/clang"
  fi
  export NM="${NM:-$(dirname "$CC")/llvm-nm}"
fi
[ -x "$CC" ] || { echo "FATAL: need a host-runnable clang at $CC" >&2; exit 1; }
SDK="$(sh "$SHIPYARD_SCRIPTS/fetch_sdk.sh")"
[ -d "$SDK" ] || { echo "FATAL: 10.9 SDK not found: '$SDK'" >&2; exit 1; }

# Where LLVM put the x86_64/10.9 C++ runtime: discovered exactly as build-cross.sh discovers it.
RTDIR="$(dirname "$(find "$CROSS_STAGE/lib" -name 'libc++.a' -print 2>/dev/null | head -1)")"
[ -d "$RTDIR" ] || { echo "FATAL: no libc++.a under $CROSS_STAGE/lib -- did the runtimes build run?" >&2; exit 1; }
[ -f "$RTDIR/libc++.a" ] || { echo "FATAL: libc++.a missing from $RTDIR" >&2; exit 1; }
# Nothing below links the builtins: each dylib gets them from clang's own driver, which links
# lib/clang/*/lib/darwin/libclang_rt.osx.a by default. The check is a guard that the cross stage is
# whole, so a broken runtimes build fails here, by name, instead of as unresolved ___muloti4 & co.
set -- "$CROSS_STAGE"/lib/clang/*/lib/darwin/libclang_rt.osx.a
[ "$#" -eq 1 ] && [ -f "$1" ] || {
  echo "FATAL: expected one Darwin compiler-rt builtins archive under $CROSS_STAGE" >&2
  exit 1
}
RESOURCE_DIR="$(cd "$(dirname "$1")/../.." && pwd)"
RECAULK_A="$CROSS_STAGE/lib/librecaulk.a"
[ -f "$RECAULK_A" ] || { echo "FATAL: $RECAULK_A missing -- run build-cross.sh first" >&2; exit 1; }
RECAULK_EXPORTS_A="$WORK/recaulk/lib/librecaulk-cxxabi-exports.a"
[ -f "$RECAULK_EXPORTS_A" ] || { echo "FATAL: $RECAULK_EXPORTS_A missing -- run build-cross.sh first" >&2; exit 1; }
echo "==> runtimes archives: ${RTDIR#"$CROSS_STAGE"/}"

# platform: the arm64 slice (QUEUE 371) is LLVM's libc++ for arm64-apple-macos11 on the 11.3 SDK,
# staged by build-cross.sh outside the toolchain, on macOS 11's libc++abi plus Recaulk's arm64 back-fills.
ARM64_LIBCXX_A="$WORK/libcxx-arm64/libc++.a"
[ -f "$ARM64_LIBCXX_A" ] || { echo "FATAL: $ARM64_LIBCXX_A missing -- run build-cross.sh first" >&2; exit 1; }
HOST_SDK="$(sh "$SHIPYARD_SCRIPTS/fetch_sdk.sh" --arch arm64)"
[ -d "$HOST_SDK" ] || { echo "FATAL: 11.3 SDK not found: '$HOST_SDK'" >&2; exit 1; }
LIPO_TOOL="$(dirname "$CC")/llvm-lipo"

EXP="$WORK/libcxx-exports"
OUT="$LIBCXX_STAGE/lib"
# Only the two products are replaced: LIBCXX_STAGE may be pointed at a tree that holds more.
rm -rf "$EXP"; mkdir -p "$EXP" "$OUT"
rm -f "$OUT/libc++.1.dylib" "$OUT/libc++abi.1.dylib"

# relink ARCH TRIPLE MIN SDK LIBCXX_A BACKFILLS [CATCH_EXPORTS_A]: one slice of each dylib, in $EXP/ARCH.
relink() {
  _arch=$1 _triple=$2 _min=$3 _sdk=$4 _libcxx_a=$5 _backfills=$6 _catch_a=${7:-}
  _x="$EXP/$_arch"; mkdir -p "$_x"
  echo "==> $_arch: export lists"
  # llvm-nm warns "<archive>:<member>: no symbols" for each empty member (fstream.cpp.o, ...): expected,
  # so it is dropped; anything else nm says still reaches the log.
  mav_export_list "$_libcxx_a" "$_arch" > "$_x/libc++.exp" 2> "$_x/libc++.err" || { cat "$_x/libc++.err" >&2; exit 1; }
  grep -v ': no symbols$' "$_x/libc++.err" >&2 || true
  # Recaulk's libc++abi back-fills for this arch: its __cxa_ functions and the type_info objects
  # (__ZTI/__ZTS), which must be exactly BACKFILLS, the names this arch's system libc++abi lacks.
  mav_export_list "$RECAULK_A" "$_arch" > "$_x/recaulk.all" || exit 1
  grep -E '^(___cxa_|__ZT[IS])' "$_x/recaulk.all" > "$_x/libc++abi.exp" || true
  grep -v '^#' "$_backfills" | LC_ALL=C sort -u > "$_x/want"
  cmp -s "$_x/want" "$_x/libc++abi.exp" || {
    echo "FATAL: Recaulk's $_arch libc++abi back-fills differ from ${_backfills#"$REPO_ROOT"/} (arm64: QUEUE 378):" >&2
    diff "$_x/want" "$_x/libc++abi.exp" >&2; exit 1; }
  if [ -n "$_catch_a" ]; then
    mav_export_list "$_catch_a" "$_arch" > "$_x/catch" || exit 1
    [ "$(wc -l < "$_x/catch" | tr -d ' ')" = 2 ] \
      || { echo "FATAL: $_catch_a defines other than the two catch vtables:" >&2; cat "$_x/catch" >&2; exit 1; }
    cat "$_x/catch" >> "$_x/libc++abi.exp"
  fi
  for _lib in libc++ libc++abi; do
    [ -s "$_x/$_lib.exp" ] || { echo "FATAL: nothing for $_arch $_lib.1.dylib to export" >&2; exit 1; }
    echo "    $_lib.exp: $(wc -l < "$_x/$_lib.exp" | tr -d ' ') symbols"
  done
  set --
  while read -r _sym; do set -- "$@" "-Wl,-u,$_sym"; done < "$_x/libc++abi.exp"
  [ -z "$_catch_a" ] || set -- "$@" "$_catch_a"
  echo "==> $_arch: link"
  _link() {
    "$CC" --no-default-config "--target=$_triple" -isysroot "$_sdk" "-mmacosx-version-min=$_min" \
      -resource-dir "$RESOURCE_DIR" -fuse-ld=lld -dynamiclib -compatibility_version 1.0.0 \
      -current_version 1.0.0 -Wl,-application_extension "$@"
  }
  _link -install_name "$LIBCXX_PREFIX/lib/libc++abi.1.dylib" \
    "$@" -Wl,-reexport-lc++abi "$RECAULK_A" \
    -Wl,-exported_symbols_list,"$_x/libc++abi.exp" -o "$_x/libc++abi.1.dylib"
  _link -install_name @loader_path/libc++abi.1.dylib \
    "$@" -Wl,-reexport-lc++abi "$RECAULK_A" \
    -Wl,-exported_symbols_list,"$_x/libc++abi.exp" -o "$_x/libc++abi.1-reexported-as.dylib"
  # libc++.1.dylib is @rpath/libc++.1.dylib, at the same path: a program names the directory with an
  # LC_RPATH (-Wl,-rpath,$LIBCXX_PREFIX/lib) or bundles it beside itself, and one already linked by the old
  # absolute name still loads this same file, so one copy runs in any load order (swift's 10.9.5 proof,
  # 2026-11-23). libc++abi.1.dylib keeps its absolute name, which keeps libc++abi single.
  _link -install_name @rpath/libc++.1.dylib \
    -Wl,-force_load,"$_libcxx_a" -Wl,-reexport_library,"$_x/libc++abi.1-reexported-as.dylib" -Wl,-reexport-lc++abi "$RECAULK_A" \
    -Wl,-exported_symbols_list,"$_x/libc++.exp" -o "$_x/libc++.1.dylib"
}

# x86_64 at 10.9 carries the two catch vtables (LLVM 22's catch rules over 10.9's runtime); macOS 11's
# libc++abi already catches by those rules, so arm64 exports its back-fills alone.
relink x86_64 "$TARGET_TRIPLE" "$MACOS_MIN" "$SDK" "$RTDIR/libc++.a" "$REPO_ROOT/build/cxxabi-backfills.txt" "$RECAULK_EXPORTS_A"
relink arm64 "arm64-apple-macos$HOST_MACOS_MIN" "$HOST_MACOS_MIN" "$HOST_SDK" "$ARM64_LIBCXX_A" "$REPO_ROOT/build/cxxabi-backfills-arm64.txt"

echo "==> merge"
for lib in libc++.1.dylib libc++abi.1.dylib; do
  "$LIPO_TOOL" -create "$EXP/x86_64/$lib" "$EXP/arm64/$lib" -output "$OUT/$lib"
  echo "    $lib: $("$LIPO_TOOL" -archs "$OUT/$lib")"
done

echo "OK: libcxx22 staged at $LIBCXX_STAGE"
