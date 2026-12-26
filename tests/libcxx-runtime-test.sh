#!/bin/sh
# platform: macOS-only -- compiles against the 10.9 SDK and runs x86_64 binaries
# SKIP (77) until libcxx22 is staged, or when this host cannot execute x86_64 at all. Then prove a real
# C++ program runs against the relinked dylibs: an exception thrown in one image and caught in another,
# iostreams, threads, futures, steady_clock, and the system /usr/lib/libc++.1.dylib loaded into the same
# process (spec Review Focus 1 and 4).
#
# Configured by environment:
#   TC         toolchain prefix (bin/clang++, include/c++/v1, include/recaulk)
#              default $WORK/stage$CROSS_PREFIX
#   LIBCXX_LIB directory holding libc++.1.dylib and libc++abi.1.dylib, default $LIBCXX_STAGE/lib.
#              When it is $LIBCXX_PREFIX/lib (an installed product) no DYLD_* is set at all.
#   LIBCXX_ARCH x86_64 (default: 10.9 with the 10.9 SDK, run under Rosetta on Apple Silicon) or arm64
#              (HOST_MACOS_MIN with the 11.3 SDK, the fat dylibs' arm64 slice; needs an arm64 host).
#              arm64 leaves out include/recaulk, whose back-fills are for 10.9.
#
# The installed-layout check: on a 10.9 box with clang22 and libcxx22 installed,
#   TC=/usr/local/mavergreen/clang22 LIBCXX_LIB=/usr/local/mavergreen/libcxx22/lib sh tests/libcxx-runtime-test.sh
# proves the program runs with no DYLD_*. Every run links with no -syslibroot of its own: libc++
# re-exports libc++abi.1 as @loader_path/libc++abi.1.dylib, which lld resolves beside libc++ wherever it
# is, so a staged or fetched libcxx22 links as an installed one does.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/.." && pwd)"
. "$ROOT/build/versions.sh"
: "${SHIPYARD_SCRIPTS:?need shipyard}"
TC="${TC:-$WORK/stage$CROSS_PREFIX}"
LIBCXX_LIB="${LIBCXX_LIB:-$LIBCXX_STAGE/lib}"
NM="${NM:-nm}"; OTOOL="${OTOOL:-otool}"
[ -x "$TC/bin/clang++" ] || { echo "no toolchain at $TC -- skipping"; exit 77; }
[ -f "$LIBCXX_LIB/libc++.1.dylib" ] && [ -f "$LIBCXX_LIB/libc++abi.1.dylib" ] \
  || { echo "libcxx22 not staged at $LIBCXX_LIB -- skipping"; exit 77; }

RECAULK_INC="$TC/include/recaulk"
case "${LIBCXX_ARCH:-x86_64}" in
  x86_64) SDK="$(sh "$SHIPYARD_SCRIPTS/fetch_sdk.sh")" ;;
  arm64)
    [ "$(uname -m)" = arm64 ] || { echo "LIBCXX_ARCH=arm64 needs an arm64 host -- skipping"; exit 77; }
    SDK="$(sh "$SHIPYARD_SCRIPTS/fetch_sdk.sh" --arch arm64)"
    TARGET_TRIPLE="arm64-apple-macos$HOST_MACOS_MIN"; MACOS_MIN="$HOST_MACOS_MIN"; RECAULK_INC="" ;;
  *) echo "FAIL: LIBCXX_ARCH must be x86_64 or arm64, not '$LIBCXX_ARCH'" >&2; exit 1 ;;
esac
[ -d "$SDK" ] || { echo "FAIL: 10.9 SDK not found: '$SDK'" >&2; exit 1; }

t="$(mktemp -d "${TMPDIR:-/tmp}/libcxx-runtime.XXXXXX")"; trap 'rm -rf "$t"' EXIT   # template: 10.9 BSD mktemp requires one


cxx() {
  "$TC/bin/clang++" --no-default-config --target="$TARGET_TRIPLE" -isysroot "$SDK" \
    -mmacosx-version-min="$MACOS_MIN" -fuse-ld=lld -nostdinc++ \
    -isystem "$TC/include/c++/v1" ${RECAULK_INC:+-isystem} ${RECAULK_INC:+"$RECAULK_INC"} \
    -nostdlib++ "$LIBCXX_LIB/libc++.1.dylib" -Wl,-rpath,"$LIBCXX_LIB" "$@"
}

# How to execute an x86_64 binary: directly, never through /usr/bin/arch, since SIP strips DYLD_*
# across a protected binary. libc++.1.dylib is @rpath/libc++.1.dylib and the program's LC_RPATH names
# LIBCXX_LIB, so the copy there loads, and libc++abi.1.dylib beside it (libc++ re-exports it by
# @loader_path), even with libcxx22 installed: no DYLD path is needed. ONE env invocation sets any DYLD_*
# and execs the program itself. Usage: run [VAR=val ...] program
run() { env "$@"; }

echo "==> compile"
cxx -dynamiclib -install_name @executable_path/libthrower.dylib "$HERE/libcxx/thrower.cpp" -o "$t/libthrower.dylib" \
  || { echo "FAIL: cannot compile the thrower dylib" >&2; exit 1; }
cxx "$HERE/libcxx/runtime.cpp" "$t/libthrower.dylib" -o "$t/runtime" \
  || { echo "FAIL: cannot compile the runtime program" >&2; exit 1; }

echo "==> the program links the dylibs, not a static runtime"
deps="$("$OTOOL" -L "$t/runtime")"
printf '%s\n' "$deps" | grep -q "@rpath/libc++.1.dylib" \
  || { echo "FAIL: does not link @rpath/libc++.1.dylib" >&2; printf '%s\n' "$deps" >&2; exit 1; }
"$OTOOL" -l "$t/runtime" | grep -A2 LC_RPATH | grep -q " path $LIBCXX_LIB " \
  || { echo "FAIL: no LC_RPATH to $LIBCXX_LIB, so @rpath/libc++.1.dylib cannot load" >&2; exit 1; }
if printf '%s\n' "$deps" | grep -q '/usr/lib/libc++\.1\.dylib '; then
  echo "FAIL: links the system /usr/lib/libc++.1.dylib" >&2; exit 1
fi
# The brief's blanket "defines no __ZNSt3__1 symbol" cannot hold: header-only template instantiations
# (vector<thread>'s allocator_traits, __thread_specific_ptr, ...) are legitimately defined in the
# program. What a static runtime would add is the out-of-line, non-template entities, so assert none of
# those is defined, and that the program imports libc++ symbols from the dylib instead.
syms="$("$NM" -g "$t/runtime")"
if printf '%s\n' "$syms" | grep -E ' [A-Za-z] __ZNSt3__1(8ios_base|6locale|6thread|5mutex|18condition_variable|12system_error|17bad_function_call)[0-9A-Z]' \
    | grep -v ' [Uu] ' | grep -q .; then
  echo "FAIL: the program defines out-of-line libc++ symbols itself (static runtime)" >&2; exit 1
fi
printf '%s\n' "$syms" | grep -q ' U __ZNSt3__1' \
  || { echo "FAIL: the program imports no libc++ symbols" >&2; exit 1; }

if [ "${LIBCXX_ARCH:-x86_64}" = x86_64 ]; then
echo "==> can this host execute x86_64?"
# A fresh arm64 runner may not have Rosetta yet; prime it as tests/smoke-native.sh does.
if [ "$(uname -m)" != x86_64 ]; then
  softwareupdate --install-rosetta --agree-to-license >/dev/null 2>&1 || true
fi
# SKIP only when this host has no way to run x86_64 at all (no Rosetta). Where it can, a probe that
# will not run is a broken product, so it fails.
if [ "$(uname -m)" != x86_64 ] && ! arch -x86_64 /usr/bin/true >/dev/null 2>&1; then
  echo "    SKIP: cannot execute an x86_64/10.9 binary here (no Rosetta)"; exit 77
fi
printf 'int main(void){return 0;}\n' > "$t/probe.c"
"$TC/bin/clang" --no-default-config --target="$TARGET_TRIPLE" -isysroot "$SDK" -mmacosx-version-min="$MACOS_MIN" \
  -fuse-ld=lld "$t/probe.c" -o "$t/probe" || { echo "FAIL: cannot compile the probe" >&2; exit 1; }
"$t/probe" >/dev/null 2>&1 || { echo "FAIL: this host runs x86_64, but not the x86_64/10.9 probe" >&2; exit 1; }
fi

echo "==> run"
run "$t/runtime" > "$t/out" 2> "$t/err" || { echo "FAIL: the program exited non-zero" >&2; cat "$t/out" "$t/err" >&2; exit 1; }
cat > "$t/want" <<'WANT'
caught across images: from thrower 7
iostream: 3.14 0x2a
threads: 400000
future exception: from worker
steady_clock: monotonic
after system libc++: caught from thrower 9
WANT
cmp -s "$t/want" "$t/out" || { echo "FAIL: unexpected output" >&2; cat "$t/out" >&2; exit 1; }

echo "==> which images loaded"
run DYLD_PRINT_LIBRARIES=1 "$t/runtime" > /dev/null 2> "$t/libs" || { echo "FAIL: rerun failed" >&2; exit 1; }
for l in libc++.1.dylib libc++abi.1.dylib; do
  # dyld may print the directory normalized (no ".." components) or physical, so accept LIBCXX_LIB as given (10.9 dyld keeps
  # "..") and its logical and physical canonical spellings; fixed-string suffix match, dots are not wildcards.
  # The path goes in through ENVIRON, not awk -v, which would interpret backslash escapes in it.
  ok=""
  for d in "$LIBCXX_LIB" "$(cd "$LIBCXX_LIB" && pwd)" "$(cd "$LIBCXX_LIB" && pwd -P)"; do
    p="$d/$l" awk '{ p = ENVIRON["p"]; n = length($0) - length(p) + 1; if (n > 1 && substr($0, n) == p && substr($0, n - 1, 1) ~ /[ :]/) f = 1 } END { exit !f }' "$t/libs" && ok=1
  done
  [ -n "$ok" ] \
    || { echo "FAIL: $l not loaded from $LIBCXX_LIB" >&2; cat "$t/libs" >&2; exit 1; }
done
# libcxx22 ships no libunwind: the system one (/usr/lib/system/libunwind.dylib, part of libSystem) is
# the unwinder, and anything else would be a libunwind of ours.
if grep 'libunwind' "$t/libs" | grep -qv '[ :]/usr/lib/system/libunwind\.dylib$'; then
  echo "FAIL: a libunwind other than the system's was loaded" >&2; grep libunwind "$t/libs" >&2; exit 1
fi
# The dlopen really loaded the system libc++, so the coexistence claim is a fact, not a no-op.
grep -q '[ :]/usr/lib/libc++\.1\.dylib$' "$t/libs" \
  || { echo "FAIL: the system /usr/lib/libc++.1.dylib never loaded into the process" >&2; exit 1; }

# The default cfg below targets x86_64 only.
[ "${LIBCXX_ARCH:-x86_64}" = x86_64 ] || { echo "OK libcxx-runtime ($LIBCXX_ARCH)"; exit 0; }

# The default cfg (QUEUE 379): a link that names libcxx22's libc++.1.dylib takes libc++ from it alone.
# Its portable-ld used to append a load_hidden libc++.a anyway, and with two libc++ in the image
# iostream died of SIGBUS on 10.9.
echo "==> the default cfg links libcxx22 with no private libc++ beside it"
printf '#include <iostream>\nint main() { std::cout << "iostream ok" << std::endl; return 0; }\n' > "$t/cfg.cc"
default_cfg() { # how the link names libcxx22
"$TC/bin/clang++" "$t/cfg.cc" -nostdlib++ "$@" -Wl,-rpath,"$LIBCXX_LIB" -o "$t/cfg" \
  || { echo "FAIL: the default cfg cannot link a program against libcxx22" >&2; exit 1; }
rep="$(NM="$NM" OTOOL="$OTOOL" sh "$SHIPYARD_SCRIPTS/macho-libcxx.sh" "$t/cfg")" \
  || { echo "FAIL: macho-libcxx.sh cannot read the default-cfg program" >&2; exit 1; }
printf '%s\n' "$rep" | grep -q '^x86_64 loads @rpath/libc++\.1\.dylib$' \
  || { echo "FAIL: the default-cfg program does not load libcxx22's libc++:" >&2; printf '%s\n' "$rep" >&2; exit 1; }
printf '%s\n' "$rep" | grep -q '^x86_64 image .* no-guard ' \
  || { echo "FAIL: the default-cfg program carries a libc++ of its own beside libcxx22's:" >&2; printf '%s\n' "$rep" >&2; exit 1; }
got="$(run "$t/cfg" 2>&1)" || { echo "FAIL: the default-cfg program failed: $got" >&2; exit 1; }
[ "$got" = "iostream ok" ] || { echo "FAIL: the default-cfg program printed '$got'" >&2; exit 1; }
}
default_cfg "$LIBCXX_LIB/libc++.1.dylib"
default_cfg -L"$LIBCXX_LIB" -lc++.1
echo "OK libcxx-runtime"
