#!/bin/sh
# platform: host-agnostic -- links Mach-O dylibs with a host-runnable clang and reads archives with NM
#   usage: build-libcxx.sh [TARGET_STAGE [HOST_CLANG]]
# build-libcxx.sh -- relink libcxx22, the runtime dylibs installed at $LIBCXX_PREFIX/lib, from what
# build-cross.sh already staged. No compile: the bytes in libc++.a that clang22 users link statically
# are the bytes in libcxx22, less the int128 builtins clang22's copy drops (build-cross.sh keeps the
# full archive at $WORK/libcxx-full for this link, so the dylib keeps exporting ___muloti4).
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
LIBCXX_A="$WORK/libcxx-full/libc++.a"
[ -f "$LIBCXX_A" ] || { echo "FATAL: $LIBCXX_A missing -- run build-cross.sh first" >&2; exit 1; }
# The full archive and the stage's must be one build's: the same members, less the one build-cross.sh drops.
AR="$(dirname "$CC")/llvm-ar"
full_members="$("$AR" t "$LIBCXX_A" | grep -vx int128_builtins.cpp.o)" || { echo "FATAL: $AR t failed on $LIBCXX_A" >&2; exit 1; }
stage_members="$("$AR" t "$RTDIR/libc++.a")" || { echo "FATAL: $AR t failed on $RTDIR/libc++.a" >&2; exit 1; }
[ "$full_members" = "$stage_members" ] \
  || { echo "FATAL: $LIBCXX_A is not the full archive of $RTDIR/libc++.a -- rerun build-cross.sh" >&2; exit 1; }

EXP="$WORK/libcxx-exports"
OUT="$LIBCXX_STAGE/lib"
# Only the two products are replaced: LIBCXX_STAGE may be pointed at a tree that holds more.
rm -rf "$EXP"; mkdir -p "$EXP" "$OUT"
rm -f "$OUT/libc++.1.dylib" "$OUT/libc++abi.1.dylib"

echo "==> export lists"
# llvm-nm warns "<archive>:<member>: no symbols" for each empty member (fstream.cpp.o, ...): expected,
# so it is dropped; anything else nm says still reaches the log.
mav_export_list "$LIBCXX_A" > "$EXP/libc++.exp" 2> "$EXP/libc++.err" || { cat "$EXP/libc++.err" >&2; exit 1; }
grep -v ': no symbols$' "$EXP/libc++.err" >&2 || true
# Recaulk's libc++abi back-fills: its __cxa_ functions and the type_info objects (__ZTI/__ZTS).
mav_export_list "$RECAULK_A" > "$EXP/recaulk.all" || exit 1
grep -E '^(___cxa_|__ZT[IS])' "$EXP/recaulk.all" > "$EXP/libc++abi.exp" || true
mav_export_list "$RECAULK_EXPORTS_A" > "$EXP/recaulk-cxxabi-exports" || exit 1
[ "$(wc -l < "$EXP/recaulk-cxxabi-exports" | tr -d ' ')" = 2 ] \
  || { echo "FATAL: $RECAULK_EXPORTS_A defines other than the two catch vtables:" >&2; cat "$EXP/recaulk-cxxabi-exports" >&2; exit 1; }
cat "$EXP/recaulk-cxxabi-exports" >> "$EXP/libc++abi.exp"
for lib in libc++ libc++abi; do
  [ -s "$EXP/$lib.exp" ] || { echo "FATAL: nothing for $lib.1.dylib to export (is Recaulk older than 20261019.1?)" >&2; exit 1; }
  echo "    $lib.exp: $(wc -l < "$EXP/$lib.exp" | tr -d ' ') symbols"
done
set --
while read -r sym; do set -- "$@" "-Wl,-u,$sym"; done < "$EXP/libc++abi.exp"

echo "==> link"
link() {
  "$CC" --no-default-config "--target=$TARGET_TRIPLE" -isysroot "$SDK" "-mmacosx-version-min=$MACOS_MIN" \
    -resource-dir "$RESOURCE_DIR" -fuse-ld=lld -dynamiclib -compatibility_version 1.0.0 \
    -current_version 1.0.0 -Wl,-application_extension "$@"
}
link -install_name "$LIBCXX_PREFIX/lib/libc++abi.1.dylib" \
  "$@" "$RECAULK_EXPORTS_A" -Wl,-reexport-lc++abi "$RECAULK_A" \
  -Wl,-exported_symbols_list,"$EXP/libc++abi.exp" -o "$OUT/libc++abi.1.dylib"
link -install_name @loader_path/libc++abi.1.dylib \
  "$@" "$RECAULK_EXPORTS_A" -Wl,-reexport-lc++abi "$RECAULK_A" \
  -Wl,-exported_symbols_list,"$EXP/libc++abi.exp" -o "$EXP/libc++abi.1-reexported-as.dylib"
# libc++.1.dylib is @rpath/libc++.1.dylib, at the same path: a program names the directory with an
# LC_RPATH (-Wl,-rpath,$LIBCXX_PREFIX/lib) or bundles it beside itself, and one already linked by the old
# absolute name still loads this same file, so one copy runs in any load order (swift's 10.9.5 proof,
# 2026-11-23). libc++abi.1.dylib keeps its absolute name, which keeps libc++abi single.
link -install_name @rpath/libc++.1.dylib \
  -Wl,-force_load,"$LIBCXX_A" -Wl,-reexport_library,"$EXP/libc++abi.1-reexported-as.dylib" -Wl,-reexport-lc++abi "$RECAULK_A" \
  -Wl,-exported_symbols_list,"$EXP/libc++.exp" -o "$OUT/libc++.1.dylib"

echo "OK: libcxx22 staged at $LIBCXX_STAGE"
