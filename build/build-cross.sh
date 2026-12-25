#!/bin/sh
# platform: host-agnostic -- builds an arm64 Darwin toolchain with Apple clang or the Linux bootstrap
# build-cross.sh -- cross-build a RELOCATABLE, batteries-included clang that runs on arm64 and
# targets x86_64 Mavericks (10.9). Host tools native arm64 (macOS 11.0, 11.3 SDK); target runtimes
# via LLVM_RUNTIME_TARGETS.
#
# This is the EASY direction. Wowfunhappy's native-bootstrap/build.sh climbs 3.9 -> 6 -> 14 -> 22
# only because the stock 10.9 seed (Apple clang-3.5) cannot build modern LLVM; on a modern host the
# seed is a modern Apple clang and one CMake build does the whole job.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/versions.sh"
: "${SHIPYARD_SCRIPTS:?mavericks-shipyard not found; install it -- see its README}"
JOBS="$(mavericks_build_jobs)"

STAGE="$WORK/stage$CROSS_PREFIX"          # DESTDIR-style staging at the install prefix
SRC="$WORK/llvm-project-$LLVM_VERSION.src"
BLD="$WORK/llvm-build"
mkdir -p "$WORK"
BOOTSTRAP=
LIPO="${LIPO:-lipo}"
if [ "$(uname -s)" = Linux ]; then
  BOOTSTRAP="${CLANG22_LINUX_BOOTSTRAP:?set CLANG22_LINUX_BOOTSTRAP to the verified Linux clang22 prefix}"
  export LIPO="$BOOTSTRAP/bin/llvm-lipo" OTOOL="$BOOTSTRAP/bin/llvm-otool" NM="$BOOTSTRAP/bin/llvm-nm"
fi

echo "==> 1. pinned SDKs (10.9 for the target, 11.3 for the arm64 host) + Recaulk"
SDK="$(sh "$SHIPYARD_SCRIPTS/fetch_sdk.sh")"; export SDK
[ -d "$SDK" ] || { echo "FATAL: 10.9 SDK not found: '$SDK'" >&2; exit 1; }
HOST_SDK="$(sh "$SHIPYARD_SCRIPTS/fetch_sdk.sh" --arch arm64)"
[ -d "$HOST_SDK" ] || { echo "FATAL: arm64 host SDK not found: '$HOST_SDK'" >&2; exit 1; }
RECAULK_A="$(sh "$HERE/fetch-recaulk.sh" | tail -1)"
RECAULK_INC="$(dirname "$(dirname "$RECAULK_A")")/include"
[ -f "$RECAULK_A" ] || { echo "FATAL: librecaulk.a missing" >&2; exit 1; }

echo "==> 2. fetch + GPG-verify LLVM source"
# The signature -- not a pinned hash -- is what makes a Renovate bump of UPSTREAM_VERSION
# self-contained: it vouches for a tarball nobody has seen yet. See keys/llvm-release.asc.
command -v gpg >/dev/null 2>&1 \
  || { echo "FATAL: gpg not found; it verifies the LLVM source tarball (brew install gnupg)" >&2; exit 1; }
tb="$WORK/llvm-project-$LLVM_VERSION.src.tar.xz"
. "$SHIPYARD_SCRIPTS/mavericks_fetch.sh"
[ -f "$tb" ]     || shipyard_curl "$LLVM_SRC_URL" "$tb"
[ -f "$tb.sig" ] || shipyard_curl "$LLVM_SIG_URL" "$tb.sig"
GNUPGHOME="$WORK/gpg"; export GNUPGHOME; mkdir -p "$GNUPGHOME"; chmod 700 "$GNUPGHOME"
gpg --batch --quiet --import "$HERE/../keys/llvm-release.asc"
gpg --batch --quiet --verify "$tb.sig" "$tb" || { echo "FATAL: LLVM source signature failed" >&2; exit 1; }
rm -rf "$SRC"; tar -xf "$tb" -C "$WORK"
[ -d "$SRC/llvm" ] || { echo "FATAL: tarball did not unpack to $SRC" >&2; exit 1; }
# patches/: upstream LLVM fixes this version lacks, each rebased onto it and naming its upstream
# commit in its header. build-native.sh applies them too, for the tree it may unpack itself.
sh "$SHIPYARD_SCRIPTS/apply_patches.sh" "$SRC" "$REPO_ROOT/patches" || exit 1
# The one edit besides patches/; "THE BUILTINS ARE x86_64/10.9 ONLY" in step 3 says why.
mav_pin_builtins_min_ver "$SRC/compiler-rt/cmake/builtin-config-ix.cmake" "$MACOS_MIN" \
  || { echo "FATAL: could not pin the compiler-rt builtins' macOS minimum to $MACOS_MIN" >&2; exit 1; }

RT64="$WORK/compiler-rt-arm64"
if [ -n "$BOOTSTRAP" ]; then
  "$BOOTSTRAP/bin/setup-sdk" "$SDK"
  sh "$HERE/build-darwin-host.sh" arm64 "$SRC" "$BLD" "$HOST_SDK" "$BOOTSTRAP" \
    "$WORK/native-tblgen-build" "$CROSS_PREFIX" "$WORK/stage" "$JOBS"
  for arch in x86_64 arm64; do
    case "$arch" in x86_64) runtime_sdk=$SDK ;; arm64) runtime_sdk=$HOST_SDK ;; esac
    sh "$HERE/configure-darwin-runtimes.sh" "$arch" "$SRC" "$WORK/runtimes-$arch" \
      "$WORK/runtimes-stage-$arch" "$runtime_sdk" "$BOOTSTRAP" "$WORK/recaulk"
    shipyard-cmake --build "$WORK/runtimes-$arch" --parallel "$JOBS" --target install
  done
  sh "$HERE/stage-darwin-runtimes.sh" "$SRC" "$WORK/runtimes-stage-x86_64" \
    "$WORK/runtimes-stage-arm64" "$STAGE" "$BOOTSTRAP"
  ARM64_RT_LIBCXX="$WORK/runtimes-stage-arm64/lib/libc++.a"
  mkdir -p "$RT64"
  BUILD_CC="$BOOTSTRAP/bin/clang"
  BUILD_TOOLS="$BOOTSTRAP/bin"
else
echo "==> 3. configure (arm64 host tools + x86_64/10.9 runtimes)"
# THE RUNTIMES TARGET IS NOT THE PRODUCT TARGET, and it cannot be. LLVM's runtimes/CMakeLists.txt
# check_apple_target() hard-rejects any platform-specific Apple triple in LLVM_RUNTIME_TARGETS --
# "x86_64-apple-macos10.9" fails with FATAL_ERROR and has no opt-out, because compiler-rt on Darwin
# builds every platform/arch from one configuration and so must be named by a bare darwin triple.
# (The check runs for every LLVM_RUNTIME_TARGETS entry, so dropping compiler-rt does not avoid it.)
# So the runtimes are built as x86_64-apple-darwin with RUNTIMES_BUILD_ALLOW_DARWIN, and 10.9 is
# imposed the way compiler-rt expects: deployment target + the pinned 10.9 sysroot + osx-only archs.
# $TARGET_TRIPLE stays the PRODUCT's default target (what clang.cfg selects); tests/smoke-target.sh
# is what proves the pairing actually yields a 10.9 binary.
RUNTIME_TARGET="x86_64-apple-darwin"
# Per-runtime-target flags use the RUNTIMES_<triple>_<var> prefix. -fno-jump-tables is
# belt-and-suspenders for old-linker relocation quirks.
#
# compiler-rt is BUILTINS + PROFILE, which takes seven explicit OFFs rather than the three obvious ones.
# The profile runtime (libclang_rt.profile_osx.a: -fprofile-instr-generate, --coverage) is plain C
# over POSIX and needs nothing past 10.9; tests/profile-runtime-test.sh proves it links, runs and
# reads back. Everything else in compiler-rt pulls in sanitizer_common, which needs os/log.h (10.12+) that neither
# the 10.9 SDK nor Recaulk has -- Recaulk carries os/lock.h, not os/log.h. Turning
# off SANITIZERS alone leaves CTX_PROFILE and GWP_ASAN at their default ON, and the build still dies
# in sanitizer_mac.cpp with a missing header that looks nothing like "you forgot a switch".
#
# HOST-LIBRARY HYGIENE -- three settings, all load-bearing for a SHIPPED toolchain. LLVM opportunis-
# tically links whatever optional libraries the BUILD HOST happens to have, bakes the absolute path
# into every binary's load commands, and the result installs fine and dies at first launch on a user's
# machine. Measured, not theorised: before these, verify-relocatable.sh found 94 of 97 staged Mach-O
# depending on /opt/pkg/lib/libz.1.dylib and /opt/pkg/lib/libedit.0.dylib.
#
#   ZSTD=OFF                 -- no libzstd on a stock macOS at all, so there is nothing to link but a
#                               package manager's copy.
#   CMAKE_IGNORE_PREFIX_PATH -- keeps find_package/find_library out of every package-manager prefix
#                               (pkgsrc, Homebrew, MacPorts, Fink), so zlib resolves to the SDK's
#                               libz.tbd => a dependency on /usr/lib/libz.1.dylib, present everywhere.
#   LIBEDIT=OFF              -- LLVM's FindLibEdit goes through pkg-config, which ignores
#                               CMAKE_IGNORE_PREFIX_PATH entirely, so the prefix guard cannot reach
#                               it. The shipped product is a compiler and linker; libedit only serves
#                               interactive line editing (clang-repl/clang-query), so dropping it
#                               removes a host-dependent dependency rather than a feature we ship.
#
# ncurses is left alone: it resolves to /usr/lib on macOS and the audit confirms it. libxml2 is OFF
# for the same class of reason (llvm-mt is not part of this product).
#
# -isystem the directory that DIRECTLY CONTAINS the wrapper headers, not its parent. This is the
# whole mechanism: Recaulk ships shadow headers (time.h, stdlib.h, dirent.h, ...) that
# #include_next the SDK header and add the newer-than-10.9 declarations, so they only work when they
# shadow the real header name. Pointed at the parent (.../include) they are merely reachable as
# <recaulk/time.h>, which nothing includes -- and libc++ then fails to compile with
# "use of undeclared identifier 'CLOCK_REALTIME'" / 'CLOCK_MONOTONIC_RAW', because on Apple its
# steady_clock calls clock_gettime unconditionally. Same wiring native-bootstrap/build.sh proved.
#
# THE HOST TOOLS RECORD THE ARM64 PIN. With no CMAKE_OSX_* the host compiler targets the runner's own
# macOS and SDK, and every clang/lld binary and host library in the cross pkg recorded minos 26.0 sdk
# 26.5. The three CMAKE_OSX_* settings below reach the host build and nothing else: LLVM configures
# the runtimes and builtins sub-builds through llvm_ExternalProject_Add, which forwards CMAKE_SYSROOT
# (unset here) but none of CMAKE_OSX_*, so those see only their own RUNTIMES_/BUILTINS_<triple>_
# values.
#
# THE BUILTINS ARE x86_64/10.9 ONLY, the one target this toolchain promises. Left alone, LLVM builds
# compiler-rt's builtins (lib/clang/<N>/lib/darwin/libclang_rt.*.a) in a separate "default" sub-build
# for the HOST triple, which receives none of the RUNTIMES_<triple>_ values -- the runtimes sub-build
# itself is configured with COMPILER_RT_BUILD_BUILTINS=OFF. That default build asked xcrun for an SDK
# and built every Apple platform and arch it could: i386, x86_64h, arm64, arm64e, the iOS and simulator
# libraries, and x86_64 at macOS 10.7 against the runner's SDK. LLVM_BUILTIN_TARGETS names the runtimes
# triple instead, so the builtins get their own sub-build that takes BUILTINS_<triple>_ values
# (RUNTIMES_BUILD_ALLOW_DARWIN admits the bare darwin triple there too):
#
#   DARWIN_macosx_CACHED_SYSROOT   -- the SDK compiler-rt passes as -isysroot to every builtins
#                                     compile; unset, it asks xcrun. CMAKE_OSX_SYSROOT keeps the
#                                     sub-build's own configure checks on the same SDK.
#   DARWIN_osx_BUILTIN_ARCHS       -- a preset list is taken as already probed, so x86_64 is the only
#                                     macOS arch built.
#   COMPILER_RT_ENABLE_IOS         -- defaults ON whenever the runner has an iOS SDK.
#   COMPILER_RT_ENABLE_MACCATALYST -- defaults ON when the compiler accepts -darwin-target-variant,
#                                     and then compiles the macOS builtins for Mac Catalyst as well.
#
# The minimum is not a setting at all. compiler-rt clears CMAKE_OSX_DEPLOYMENT_TARGET for the builtins
# and hardcodes DARWIN_osx_BUILTIN_MIN_VER 10.7, so step 2 rewrites that one line of the unpacked
# source (mav_pin_builtins_min_ver in build/lib.sh).
#
# ONE C++ ABI: THE SYSTEM'S. libc++ is built on /usr/lib/libc++abi.dylib (LIBCXX_CXX_ABI
# system-libcxxabi, as Apple builds it), and neither libc++abi nor libunwind is built. A libc++abi of
# our own put two in any process that also loads Foundation (libobjc uses the system's), and catching
# an exception the other copy threw freed the wrong pointer and crashed: the copies' exception headers
# differ. LLVM's own cxxabi.h is the interface libc++ compiles against; libc++ itself defines the new
# and delete operators 10.9's libc++abi lacks; and Recaulk back-fills the rest of what 10.9's lacks
# (__cxa_uncaught_exceptions, __cxa_init_primary_exception, __cxa_call_terminate,
# __cxa_throw_bad_array_new_length, type_info for char8_t &c), reaching libc++ through the
# CMAKE_SHARED_LINKER_FLAGS below and every program through clang++.cfg. The unwinder is the system's,
# in libSystem. tests/cxxabi-interop-test.sh is the gate.
RC="-isystem $RECAULK_INC/recaulk -fno-jump-tables"
rm -rf "$BLD"
shipyard-cmake -G Ninja -S "$SRC/llvm" -B "$BLD" \
  $(mav_ccache_args) \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$CROSS_PREFIX" \
  -DCMAKE_C_COMPILER=/usr/bin/clang -DCMAKE_CXX_COMPILER=/usr/bin/clang++ \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET="$HOST_MACOS_MIN" \
  -DCMAKE_OSX_SYSROOT="$HOST_SDK" \
  -DLLVM_ENABLE_PROJECTS="clang;lld" \
  -DLLVM_ENABLE_RUNTIMES="libcxx;compiler-rt" \
  -DLLVM_RUNTIME_TARGETS="$RUNTIME_TARGET" -DRUNTIMES_BUILD_ALLOW_DARWIN=ON \
  -DLLVM_BUILTIN_TARGETS="$RUNTIME_TARGET" \
  "-DBUILTINS_${RUNTIME_TARGET}_CMAKE_OSX_SYSROOT=$SDK" \
  "-DBUILTINS_${RUNTIME_TARGET}_DARWIN_macosx_CACHED_SYSROOT=$SDK" \
  "-DBUILTINS_${RUNTIME_TARGET}_DARWIN_osx_BUILTIN_ARCHS=x86_64" \
  "-DBUILTINS_${RUNTIME_TARGET}_COMPILER_RT_ENABLE_IOS=OFF" \
  "-DBUILTINS_${RUNTIME_TARGET}_COMPILER_RT_ENABLE_MACCATALYST=OFF" \
  -DLLVM_TARGETS_TO_BUILD="X86;AArch64" \
  -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF \
  -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBEDIT=OFF \
  "-DCMAKE_IGNORE_PREFIX_PATH=/opt/pkg;/opt/homebrew;/usr/local;/opt/local;/sw" \
  -DCLANG_DEFAULT_CXX_STDLIB=libc++ -DCLANG_DEFAULT_LINKER=lld \
  -DCLANG_DEFAULT_RTLIB=compiler-rt \
  "-DRUNTIMES_${RUNTIME_TARGET}_CMAKE_OSX_SYSROOT=$SDK" \
  "-DRUNTIMES_${RUNTIME_TARGET}_CMAKE_OSX_DEPLOYMENT_TARGET=$MACOS_MIN" \
  "-DRUNTIMES_${RUNTIME_TARGET}_CMAKE_OSX_ARCHITECTURES=x86_64" \
  "-DRUNTIMES_${RUNTIME_TARGET}_CMAKE_C_FLAGS=$RC" \
  "-DRUNTIMES_${RUNTIME_TARGET}_CMAKE_CXX_FLAGS=$RC" \
  "-DRUNTIMES_${RUNTIME_TARGET}_CMAKE_EXE_LINKER_FLAGS=$RECAULK_A" \
  "-DRUNTIMES_${RUNTIME_TARGET}_CMAKE_SHARED_LINKER_FLAGS=$RECAULK_A" \
  "-DRUNTIMES_${RUNTIME_TARGET}_LIBCXX_CXX_ABI=system-libcxxabi" \
  "-DRUNTIMES_${RUNTIME_TARGET}_LIBCXX_CXX_ABI_INCLUDE_PATHS=$SRC/libcxxabi/include" \
  "-DRUNTIMES_${RUNTIME_TARGET}_LIBCXX_ENABLE_NEW_DELETE_DEFINITIONS=ON" \
  "-DRUNTIMES_${RUNTIME_TARGET}_LIBCXX_USE_COMPILER_RT=ON" \
  "-DRUNTIMES_${RUNTIME_TARGET}_COMPILER_RT_ENABLE_IOS=OFF" \
  "-DRUNTIMES_${RUNTIME_TARGET}_COMPILER_RT_ENABLE_WATCHOS=OFF" \
  "-DRUNTIMES_${RUNTIME_TARGET}_COMPILER_RT_ENABLE_TVOS=OFF" \
  "-DRUNTIMES_${RUNTIME_TARGET}_DARWIN_osx_ARCHS=x86_64" \
  "-DRUNTIMES_${RUNTIME_TARGET}_COMPILER_RT_BUILD_SANITIZERS=OFF" \
  "-DRUNTIMES_${RUNTIME_TARGET}_COMPILER_RT_BUILD_XRAY=OFF" \
  "-DRUNTIMES_${RUNTIME_TARGET}_COMPILER_RT_BUILD_LIBFUZZER=OFF" \
  "-DRUNTIMES_${RUNTIME_TARGET}_COMPILER_RT_BUILD_PROFILE=ON" \
  "-DRUNTIMES_${RUNTIME_TARGET}_COMPILER_RT_BUILD_MEMPROF=OFF" \
  "-DRUNTIMES_${RUNTIME_TARGET}_COMPILER_RT_BUILD_ORC=OFF" \
  "-DRUNTIMES_${RUNTIME_TARGET}_COMPILER_RT_BUILD_CTX_PROFILE=OFF" \
  "-DRUNTIMES_${RUNTIME_TARGET}_COMPILER_RT_BUILD_GWP_ASAN=OFF" \
  "-DRUNTIMES_${RUNTIME_TARGET}_DARWIN_macosx_CACHED_SYSROOT=$SDK"

echo "==> 4. build + install into staging"
ninja -C "$BLD" -j "$JOBS"
rm -rf "$WORK/stage"; DESTDIR="$WORK/stage" ninja -C "$BLD" install
# FileCheck, alone of LLVM's test utilities, for lit-style checks on 10.9 (asked by swift). Not
# LLVM_INSTALL_UTILS: that also installs `not` and `count`, generic names the link farm would take.
ninja -C "$BLD" FileCheck && install -m 755 "$BLD/bin/FileCheck" "$STAGE/bin/FileCheck"

# ARM64 SLICES OF THE ARCHIVES EVERY LINK NAMES. The toolchain targets AArch64 too,
# and a project may link arm64-apple-macos11.0 with it (-arch arm64, its own 11.x SDK). Every such link
# gets the builtins and, through the cfgs, librecaulk.a; x86_64-only archives made each link warn, and
# @available (___isPlatformVersionAtLeast) and outlined atomics failed to link. The 10.9 SDK has no arm
# headers, so the arm64 builtins and profile runtime are their own compiler-rt build against the pinned
# 11.3 SDK, compiled by the clang just staged (no cfg exists yet, so none applies), and lipo'd into the
# x86_64 archives. The patched DARWIN_osx_BUILTIN_MIN_VER (10.9) reaches arm64 as 11.0, the minimum
# LLVM writes for arm64 macOS; the compat guard (step 6) checks each slice's pin.
echo "==> 4b. arm64 compiler-rt (builtins + profile) against the 11.3 SDK"
rm -rf "$RT64"
shipyard-cmake -G Ninja -S "$SRC/runtimes" -B "$RT64/build" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$RT64/install" \
  -DCMAKE_C_COMPILER="$STAGE/bin/clang" -DCMAKE_CXX_COMPILER="$STAGE/bin/clang++" \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET="$HOST_MACOS_MIN" \
  -DCMAKE_OSX_SYSROOT="$HOST_SDK" \
  -DLLVM_ENABLE_RUNTIMES='libcxx;compiler-rt' \
  -DLIBCXX_CXX_ABI=system-libcxxabi "-DLIBCXX_CXX_ABI_INCLUDE_PATHS=$SRC/libcxxabi/include" \
  -DLIBCXX_ENABLE_NEW_DELETE_DEFINITIONS=ON -DLIBCXX_USE_COMPILER_RT=ON -DLIBCXX_INCLUDE_TESTS=OFF \
  -DLIBCXX_ENABLE_SHARED=OFF \
  -DLLVM_INCLUDE_TESTS=OFF -DCOMPILER_RT_INCLUDE_TESTS=OFF \
  "-DCMAKE_IGNORE_PREFIX_PATH=/opt/pkg;/opt/homebrew;/usr/local;/opt/local;/sw" \
  -DDARWIN_macosx_CACHED_SYSROOT="$HOST_SDK" \
  -DDARWIN_osx_ARCHS=arm64 -DDARWIN_osx_BUILTIN_ARCHS=arm64 \
  -DCOMPILER_RT_ENABLE_IOS=OFF -DCOMPILER_RT_ENABLE_WATCHOS=OFF -DCOMPILER_RT_ENABLE_TVOS=OFF \
  -DCOMPILER_RT_ENABLE_XROS=OFF -DCOMPILER_RT_ENABLE_MACCATALYST=OFF \
  -DCOMPILER_RT_BUILD_BUILTINS=ON -DCOMPILER_RT_BUILD_PROFILE=ON \
  -DCOMPILER_RT_BUILD_SANITIZERS=OFF -DCOMPILER_RT_BUILD_XRAY=OFF -DCOMPILER_RT_BUILD_LIBFUZZER=OFF \
  -DCOMPILER_RT_BUILD_MEMPROF=OFF -DCOMPILER_RT_BUILD_ORC=OFF -DCOMPILER_RT_BUILD_CTX_PROFILE=OFF \
  -DCOMPILER_RT_BUILD_GWP_ASAN=OFF
ninja -C "$RT64/build" -j "$JOBS" install
for a in libclang_rt.osx.a libclang_rt.profile_osx.a; do
  x86="$(find "$STAGE/lib/clang" -path '*/lib/darwin/'"$a")"
  arm="$(find "$RT64/install" -name "$a")"
  [ -f "$x86" ] && [ -f "$arm" ] || { echo "FATAL: $a: x86_64 '$x86', arm64 '$arm'" >&2; exit 1; }
  "$LIPO" -create "$x86" "$arm" -output "$RT64/$a"
  mv "$RT64/$a" "$x86"
  echo "    $a: $("$LIPO" -info "$x86" | sed -n 's/.*: //p')"
done
ARM64_RT_LIBCXX="$RT64/install/lib/libc++.a"

BUILD_CC="$STAGE/bin/clang"
BUILD_TOOLS="$STAGE/bin"
fi

echo "==> 5. assemble: Recaulk + clang.cfg (default target = x86_64 Mavericks)"
install -d "$STAGE/lib" "$STAGE/include" "$STAGE/libexec" "$STAGE/SDKs"
# librecaulk.a gains an arm64 stub slice, so the cfgs' tail argument holds for an arm64 link (step 4b).
# arm64 targets 11.0, which has everything Recaulk back-fills, so the slice defines one hidden symbol
# nothing references and no arm64 link loads a member. -Xarch_x86_64 cannot scope the cfg line instead:
# clang drops it from a cfg tail, and on a command line it moves the archive ahead of the program's inputs.
printf '%s\n' '__attribute__((visibility("hidden"))) const char mavergreen_recaulk_arm64_stub = 0;' \
  > "$RT64/recaulk-arm64-stub.c"
set --
if [ -n "$BOOTSTRAP" ]; then set -- --no-default-config --target=arm64-apple-macos11; fi
"$BUILD_CC" "${1+"$@"}" -arch arm64 -mmacosx-version-min="$HOST_MACOS_MIN" -isysroot "$HOST_SDK" \
  -c "$RT64/recaulk-arm64-stub.c" -o "$RT64/recaulk-arm64-stub.o"
rm -f "$RT64/librecaulk-arm64.a"
"$BUILD_TOOLS/llvm-ar" rcs "$RT64/librecaulk-arm64.a" "$RT64/recaulk-arm64-stub.o"
"$LIPO" -create "$RECAULK_A" "$RT64/librecaulk-arm64.a" -output "$STAGE/lib/librecaulk.a"
# librecaulk-libsystem.a and librecaulk-rest.a: Recaulk's own split of librecaulk.a (its README, "The libSystem
# pair"). librecaulk-libsystem.a holds the members that define a name 10.9's libSystem exports
# (pthread_get_stacksize_np, sysconf, close, posix_spawn and the rest), librecaulk-rest.a every other member, and
# no member is in both, so a link under -Wl,-all_load or -ObjC loads each once (tests/recaulk-all-load-test.sh).
# ld64.lld binds each name to whichever of an archive and a dylib it reaches first, so with these only at the
# tail a link that names -lSystem itself, as rustc's does, bound libSystem's: pthread_get_stacksize_np reported
# 512 KB for the main thread of a program 10.9 gives 8 MB. The cfgs put librecaulk-libsystem.a AHEAD of the
# program's inputs (tests/recaulk-libsystem-order-test.sh) and librecaulk-rest.a at the tail, so a program's own
# definitions of the C++ ABI names still win (tests/own-cxxabi-link-test.sh). Recaulk decides the split, so the
# toolchain copies it; refused without pthread_get_stacksize_np, the reason it exists.
RECAULK_LIB="$(dirname "$RECAULK_A")"
RECAULK_OVERRIDES="$(dirname "$RECAULK_LIB")/share/recaulk/libsystem-overrides.txt"
grep -qx '_pthread_get_stacksize_np' "$RECAULK_OVERRIDES" \
  || { echo "FATAL: Recaulk's libsystem-overrides.txt does not name pthread_get_stacksize_np" >&2; exit 1; }
# Each archive's arm64 slice is its own stub, defining its own hidden name, so the two never collide.
for part in libsystem rest; do
  printf '%s\n' "__attribute__((visibility(\"hidden\"))) const char mavergreen_recaulk_${part}_arm64_stub = 0;" \
    > "$RT64/recaulk-$part-arm64-stub.c"
  "$BUILD_CC" "${1+"$@"}" -arch arm64 -mmacosx-version-min="$HOST_MACOS_MIN" -isysroot "$HOST_SDK" \
    -c "$RT64/recaulk-$part-arm64-stub.c" -o "$RT64/recaulk-$part-arm64-stub.o"
  rm -f "$RT64/librecaulk-$part-arm64.a"
  "$BUILD_TOOLS/llvm-ar" rcs "$RT64/librecaulk-$part-arm64.a" "$RT64/recaulk-$part-arm64-stub.o"
done
"$LIPO" -create "$RECAULK_LIB/librecaulk-libsystem.a" "$RT64/librecaulk-libsystem-arm64.a" -output "$STAGE/lib/librecaulk-libsystem.a"
"$LIPO" -create "$RECAULK_LIB/librecaulk-rest.a" "$RT64/librecaulk-rest-arm64.a" -output "$STAGE/lib/librecaulk-rest.a"
# The names librecaulk-libsystem.a's members override, one per line, for shipyard's conformance check: a product
# binary that imports one of them from libSystem was linked without Recaulk's copy.
install -d "$STAGE/share/recaulk"
cp "$RECAULK_OVERRIDES" "$STAGE/share/recaulk/libsystem-overrides.txt"
echo "    librecaulk-libsystem.a: $("$BUILD_TOOLS/llvm-ar" t "$RECAULK_LIB/librecaulk-libsystem.a" | grep -v '^__\.SYMDEF' | tr '\n' ' ')"
rm -rf "$STAGE/include/recaulk"; cp -R "$RECAULK_INC/recaulk" "$STAGE/include/"

# Where LLVM actually put the x86_64/10.9 C++ runtime. DISCOVERED, not assumed: LLVM lays per-target
# runtimes under lib/<triple>/ with LLVM_ENABLE_PER_TARGET_RUNTIME_DIR (the runtimes-build default)
# but has moved this before, and a stale hardcoded path would produce a clang++ that links against
# nothing and fails only at the first user's link step.
RTDIR="$(dirname "$(find "$STAGE/lib" -name 'libc++.a' -print 2>/dev/null | head -1)")"
[ -d "$RTDIR" ] || { echo "FATAL: no libc++.a under $STAGE/lib -- did the runtimes build run?" >&2; exit 1; }
[ -f "$RTDIR/libc++.a" ] || { echo "FATAL: libc++.a missing from $RTDIR" >&2; exit 1; }
# One C++ ABI, the system's (step 3): a libc++abi or libunwind of our own here would be linked in.
for lib in libc++abi.a libunwind.a; do
  [ ! -e "$RTDIR/$lib" ] || { echo "FATAL: $RTDIR has $lib; the C++ ABI and unwinder must be the system's" >&2; exit 1; }
done
# The ABI headers libc++ compiles against (step 3), which a system-libcxxabi build keeps private, are
# shipped as the libc++abi build used to install them: code includes <cxxabi.h> for abi::__cxa_demangle
# and the rest, and it declares what Recaulk back-fills. libunwind.h is the SDK's, the system unwinder's.
[ -d "$STAGE/include/c++/v1" ] || { echo "FATAL: no libc++ headers at $STAGE/include/c++/v1" >&2; exit 1; }
cp "$SRC/libcxxabi/include/cxxabi.h" "$SRC/libcxxabi/include/__cxxabi_config.h" "$STAGE/include/c++/v1/"
# ONE C++ ABI, held every build (step 3). What libc++ needs from a libc++abi beyond 10.9's must be on
# build/cxxabi-backfills.txt, the list Recaulk back-fills, and Recaulk's set must be exactly that list:
# an LLVM that needs one more fails here, naming it, rather than at a user's link. And libc++.a must
# define none of the ABI library's own exception machinery, which a flag change bundling a libc++abi
# into it again would bring back.
ABI_CHECK="$WORK/abi-check"; rm -rf "$ABI_CHECK"; mkdir -p "$ABI_CHECK"
grep -v '^#' "$HERE/cxxabi-backfills.txt" > "$ABI_CHECK/allowed"
mav_libcxx_abi_needs "$BUILD_CC" "$SDK" "$RTDIR/libc++.a" "$ABI_CHECK" "$STAGE/lib/clang/$CLANG_LINE" > "$ABI_CHECK/needs" || exit 1
extra="$(LC_ALL=C comm -23 "$ABI_CHECK/needs" "$ABI_CHECK/allowed")"
[ -z "$extra" ] || { echo "FATAL: libc++ needs C++ ABI entry points that 10.9's libc++abi lacks and build/cxxabi-backfills.txt does not list (back-fill them in Recaulk, then list them): $extra" >&2; exit 1; }
mav_export_list "$RECAULK_A" | grep -E '^(___cxa_|__ZT[IS])' > "$ABI_CHECK/recaulk" || true
cmp -s "$ABI_CHECK/allowed" "$ABI_CHECK/recaulk" \
  || { echo "FATAL: Recaulk $RECAULK_VERSION's libc++abi back-fills differ from build/cxxabi-backfills.txt:" >&2; diff "$ABI_CHECK/allowed" "$ABI_CHECK/recaulk" >&2; exit 1; }
"${NM:-nm}" -m "$RTDIR/libc++.a" > "$ABI_CHECK/libcxx.nm" 2>/dev/null || { echo "FATAL: ${NM:-nm} -m failed on $RTDIR/libc++.a" >&2; exit 1; }
own="$(grep -v '(undefined)' "$ABI_CHECK/libcxx.nm" | awk '{ print $NF }' | grep -E "$MAV_CXXABI_MACHINERY" | LC_ALL=C sort -u || true)"
[ -z "$own" ] || { echo "FATAL: libc++.a defines C++ ABI machinery, so a second libc++abi would ship:" >&2; printf '%s\n' "$own" >&2; exit 1; }
echo "    C++ ABI: libc++ needs $(wc -l < "$ABI_CHECK/needs" | tr -d ' ') back-filled name(s) beyond 10.9's libc++abi, defines none of its own"
# spec: one definition per builtin (INGREDIENTS.md, "libc++ takes its builtins from compiler-rt").
# LIBCXX_USE_COMPILER_RT=ON leaves int128_builtins.cpp (an external ___muloti4) out of libc++, because
# the driver links compiler-rt's copy into every program; with it in, -all_load over a C++ link defined
# ___muloti4 twice (PR #79's 10.9 guest, 2026-12-23). This holds any builtin to one definition.
mav_defined_externals "$RTDIR/libc++.a" > "$ABI_CHECK/libcxx.defs" || exit 1
mav_defined_externals "$STAGE/lib/clang/$CLANG_LINE/lib/darwin/libclang_rt.osx.a" > "$ABI_CHECK/builtins.defs" || exit 1
[ -s "$ABI_CHECK/builtins.defs" ] || { echo "FATAL: libclang_rt.osx.a defines nothing, so the clash check would check nothing" >&2; exit 1; }
clash="$(LC_ALL=C comm -12 "$ABI_CHECK/libcxx.defs" "$ABI_CHECK/builtins.defs")"
[ -z "$clash" ] || { echo "FATAL: libc++.a defines what libclang_rt.osx.a defines, so -all_load links fail:" >&2; printf '%s\n' "$clash" >&2; exit 1; }
echo "    builtins: libc++.a defines none of libclang_rt.osx.a's $(wc -l < "$ABI_CHECK/builtins.defs" | tr -d ' ') symbols"
# libcxx22's arm64 slice (QUEUE 371, INGREDIENTS.md "libcxx22 for arm64"): LLVM's libc++ for
# arm64-apple-macos11, kept out of the toolchain, on macOS 11's libc++abi. Held to arm64 alone at 11.0 on the
# 11.3 SDK, to no Recaulk reference (a leaked x86_64 cfg once compiled Recaulk's headers into it), to no
# builtin compiler-rt defines, and to C++ ABI needs exactly build/cxxabi-backfills-arm64.txt.
LIBCXX_ARM64="$WORK/libcxx-arm64"; rm -rf "$LIBCXX_ARM64"; mkdir -p "$LIBCXX_ARM64"
[ -f "$ARM64_RT_LIBCXX" ] || { echo "FATAL: the arm64 runtimes build made no libc++.a at $ARM64_RT_LIBCXX" >&2; exit 1; }
cp "$ARM64_RT_LIBCXX" "$LIBCXX_ARM64/libc++.a"
. "$SHIPYARD_SCRIPTS/sdk-pins.sh"
slices="$(sh "$SHIPYARD_SCRIPTS/macho-slices.sh" "$LIBCXX_ARM64/libc++.a")" || { echo "FATAL: the arm64 libc++.a is not a readable Mach-O" >&2; exit 1; }
while read -r s_arch s_ft s_minos s_sdk; do
  [ "$s_arch" = arm64 ] || { echo "FATAL: the arm64 libc++.a has a $s_arch slice" >&2; exit 1; }
  why="$(shipyard_sdk_rule "$s_arch" "$s_ft" "$s_minos" "$s_sdk")" || { echo "FATAL: the arm64 libc++.a: $why" >&2; exit 1; }
done <<SLICES
$slices
SLICES
"${NM:-nm}" -u -arch arm64 "$LIBCXX_ARM64/libc++.a" > "$ABI_CHECK/libcxx-arm64.undef" 2>/dev/null \
  || { echo "FATAL: ${NM:-nm} -u -arch arm64 failed on $LIBCXX_ARM64/libc++.a" >&2; exit 1; }
[ -s "$ABI_CHECK/libcxx-arm64.undef" ] || { echo "FATAL: the arm64 libc++.a references nothing, so the Recaulk check would pass vacuously" >&2; exit 1; }
recaulk_refs="$(grep -E '^_+recaulk_' "$ABI_CHECK/libcxx-arm64.undef" | LC_ALL=C sort -u || true)"
[ -z "$recaulk_refs" ] || { echo "FATAL: the arm64 libc++.a references Recaulk, so an x86_64 cfg reached its build:" >&2; printf '%s\n' "$recaulk_refs" >&2; exit 1; }
mav_defined_externals "$LIBCXX_ARM64/libc++.a" arm64 > "$ABI_CHECK/libcxx-arm64.defs" || exit 1
mav_defined_externals "$STAGE/lib/clang/$CLANG_LINE/lib/darwin/libclang_rt.osx.a" arm64 > "$ABI_CHECK/builtins-arm64.defs" || exit 1
[ -s "$ABI_CHECK/builtins-arm64.defs" ] || { echo "FATAL: libclang_rt.osx.a's arm64 slice defines nothing" >&2; exit 1; }
clash="$(LC_ALL=C comm -12 "$ABI_CHECK/libcxx-arm64.defs" "$ABI_CHECK/builtins-arm64.defs")"
[ -z "$clash" ] || { echo "FATAL: the arm64 libc++.a defines what libclang_rt.osx.a defines:" >&2; printf '%s\n' "$clash" >&2; exit 1; }
mkdir -p "$ABI_CHECK/arm64"
mav_libcxx_abi_needs "$BUILD_CC" "$HOST_SDK" "$LIBCXX_ARM64/libc++.a" "$ABI_CHECK/arm64" "$STAGE/lib/clang/$CLANG_LINE" \
  "arm64-apple-macos$HOST_MACOS_MIN" "$HOST_MACOS_MIN" > "$ABI_CHECK/arm64/needs" || exit 1
grep -v '^#' "$HERE/cxxabi-backfills-arm64.txt" > "$ABI_CHECK/arm64/allowed"
cmp -s "$ABI_CHECK/arm64/allowed" "$ABI_CHECK/arm64/needs" \
  || { echo "FATAL: the arm64 libc++ needs other C++ ABI names than build/cxxabi-backfills-arm64.txt lists:" >&2; diff "$ABI_CHECK/arm64/allowed" "$ABI_CHECK/arm64/needs" >&2; exit 1; }
echo "    arm64 libc++.a: arm64 at $HOST_MACOS_MIN, no Recaulk, needs $(wc -l < "$ABI_CHECK/arm64/needs" | tr -d ' ') back-filled name(s) beyond macOS 11's libc++abi"
RTREL="${RTDIR#"$STAGE"/}"          # e.g. lib/x86_64-apple-macos10.9
echo "    target C++ runtime: $RTREL"

# -Wl,-U,__availability_version_check is a PRODUCT-level flag, not a build workaround. Any 10.9-targeted
# program using @available/__builtin_available pulls compiler-rt's os_version_check.c.o, which
# references that symbol. compiler-rt declares it __attribute__((weak_import)) and NULL-checks it
# before use, falling back to parsing /System/Library/CoreServices/SystemVersion.plist -- precisely
# because it is absent before macOS 10.15. But weak_import only gets the linker off the hook when some
# library DECLARES the symbol, and the 10.9 SDK naturally does not, so ld64.lld fails the link outright:
#
#   ld64.lld: error: undefined symbol: _availability_version_check
#   >>> referenced by libclang_rt.osx.a(os_version_check.c.o)
#
# -U names that one symbol as legitimately-undefined, restoring the behaviour compiler-rt was written
# for. Scoped to a single symbol, and in the cfgs rather than this build alone so that USERS of either
# toolchain get it too -- LLVM's own sources hit this, and so will anyone else's.
#
# MIND THE UNDERSCORES: -U takes the MACH-O symbol, which carries the leading underscore C symbols
# get, so the C name `_availability_version_check` is `__availability_version_check` here. lld's
# diagnostic prints the C spelling, so copying the name out of the error message yields a -U that
# matches nothing and silently does not fix the link. `nm -m` on the archive member is what settles it.
#
# NOT -undefined dynamic_lookup, which also links but switches OFF undefined-symbol checking for the
# whole binary -- a real missing symbol would then ship and fail at launch. The reference is already
# `weak external` in the object (compiler-rt declares it __attribute__((weak_import))), so with -U it
# stays weak and dynamically-looked-up: 10.9's dyld binds it to NULL, compiler-rt's own NULL check
# fires, and the plist path runs. Verified on a built binary, not assumed.
#
# clang.cfg / clang++.cfg -- ported from native-bootstrap/build.sh wire_clang22, retargeted to
# x86_64/10.9. clang >= 12 auto-loads <driver>.cfg from its own bin dir, so the polyfill applies with
# zero per-project flags. Wired the NON-INVASIVE way: -isystem header shadows (which #include_next the
# SDK header and only take effect when code includes the normal header, so a bare -E or an .s file is
# untouched) plus a static archive resolved at link time. Deliberately NO -include force-header: that
# breaks build systems that probe the compiler and pollutes assembly.
#
# The target names no OS version, so 10.9 is only the default: a versioned --target overrides any
# -mmacosx-version-min, which silently discarded a project's own deployment target (and so
# CMAKE_OSX_DEPLOYMENT_TARGET). With the version in -mmacosx-version-min, a project's later one wins.
CFG_TARGET="${TARGET_TRIPLE%"$MACOS_MIN"}"
# --mavergreen-own-libcxx (patches/0007) tells clang the C++ library linked is the toolchain's
# libc++, as clang++.cfg's portable-ld makes it, so the aligned and sized operators 10.9's own lacks are
# available; without the cfgs, clang keeps its gates for the system's libc++.
# librecaulk-rest.a goes at the TAIL of the link, after every input the program names (clang's `$` config
# options are appended there, and only to a link), so it fills only what is still undefined: a program
# that brings its own definitions, as rusty_v8's static libc++abi does for codex-cli, keeps them, with no
# Recaulk member loaded beside them to collide (tests/own-cxxabi-link-test.sh). It still precedes
# portable-ld's -lc++abi, so the pointer catch rules still beat the system's. A link that names the
# system's -lc++ or -lc++abi itself now gets those vtables from it, and 10.9's catch rules.
# The members that override a libSystem name are in librecaulk-libsystem.a instead, which goes AHEAD of the
# inputs (no `$`), so a link naming -lSystem itself still binds them (step 5). lib/librecaulk.a, the two
# together, stays for a link that names it; one that also relies on the cfgs duplicates under -all_load.
# No system library follows it: each Recaulk member names the frameworks and libraries it needs
# (LC_LINKER_OPTION), so a link gets them only by loading that member (tests/recaulk-autolink-test.sh).
# A program that calls CoreFoundation, Security or the objc runtime itself names them, as with any cc.
# -headerpad_max_install_names leaves room for install names and rpaths changed after the link, as
# Apple's ld users expect: ld64.lld's default pad left a dylib 40 bytes, too few for one rpath.
# -fno-cxx-modules: libc++'s per-header C modules and the 10.9 SDK's single Darwin module include each
# other, so -fmodules on C++ or Objective-C++ failed with a cyclic dependency; Xcode 5 left C++ modules
# off for this SDK too. C and Objective-C keep theirs; a later -fcxx-modules still overrides it
# (tests/cxx-modules-test.sh).
printf '%s\n' \
  "--target=$CFG_TARGET" \
  '-isysroot <CFGDIR>/../SDKs/MacOSX10.9.sdk' \
  "-mmacosx-version-min=$MACOS_MIN" \
  '-isystem <CFGDIR>/../include/recaulk' \
  '--mavergreen-own-libcxx' \
  '-Wl,-headerpad_max_install_names' \
  '-fno-cxx-modules' \
  '-Wl,-U,__availability_version_check' \
  '-Wl,<CFGDIR>/../lib/librecaulk-libsystem.a' \
  '$-Wl,<CFGDIR>/../lib/librecaulk-rest.a' \
  > "$STAGE/bin/clang.cfg"
# The C++ driver additionally links the toolchain's libc++ STATICALLY but GAP-FILLING, so every C++
# executable is portable with no rpath: -nostdlib++ (don't pull the libc++ dylib) plus a portable-ld
# wrapper that appends libc++.a and the system's libc++abi at the END of the link line. A static
# archive supplies only what is still undefined when reached, so a normal program gets the whole STL
# while a program bundling its own libc++ resolves that first and gets no duplicate-symbol error.
# Plain C++ depends on libSystem alone, and on /usr/lib/libc++abi.dylib once it binds to it, both on every
# macOS since 10.7.
printf '%s\n' \
  "--target=$CFG_TARGET" \
  '-isysroot <CFGDIR>/../SDKs/MacOSX10.9.sdk' \
  "-mmacosx-version-min=$MACOS_MIN" \
  '-isystem <CFGDIR>/../include/recaulk' \
  '-nostdlib++' \
  '--mavergreen-own-libcxx' \
  '-Wl,-headerpad_max_install_names' \
  '-fno-cxx-modules' \
  '-Wl,-U,__availability_version_check' \
  '-Wl,<CFGDIR>/../lib/librecaulk-libsystem.a' \
  '$-Wl,<CFGDIR>/../lib/librecaulk-rest.a' \
  '--ld-path=<CFGDIR>/portable-ld' \
  > "$STAGE/bin/clang++.cfg"
# portable-ld: the real ld64.lld, then the x86_64 libc++ appended LAST, then the system's libc++abi it
# is built on (step 3), found under the -syslibroot the driver passes. Resolves its own dir, so the
# toolchain stays relocatable. libc++abi comes by autolink from cxxabi-autolink.o, an object holding
# only LC_LINKER_OPTION -lc++abi, never by -lc++abi on the line: ld64.lld drops an autolinked dylib
# nothing binds to, so a program that uses no C++ ABI loads only libSystem, with no -dead_strip_dylibs
# to drop the frameworks Objective-C names only for their categories (tests/foundation-tollfree-test.sh,
# tests/unused-cxxabi-test.sh). A link that names -lc++abi itself still gets it.
# Keep the static C++ library private to each image:
# a dlopened plugin otherwise initializes a stream with its own locale singleton,
# then a coalesced destructor in the executable tries to free that static singleton.
# The system libc++abi remains shared; tests/cxxabi-interop-test.sh covers both.
printf '%s\n' '#!/bin/sh' \
  'DIR="$(cd "$(dirname "$0")" && pwd)"' \
  'RT="$DIR/../'"$RTREL"'"' \
  'exec "$DIR/ld64.lld" "$@" -load_hidden "$RT/libc++.a" "$RT/cxxabi-autolink.o"' \
  > "$STAGE/bin/portable-ld"
chmod +x "$STAGE/bin/portable-ld"
printf '\t.linker_option "-lc++abi"\n' \
  | "$BUILD_CC" -target "$TARGET_TRIPLE" -c -x assembler - -o "$RTDIR/cxxabi-autolink.o"
# platform: clang's Darwin driver and Go's darwin external link ask for strip and lipo by bare name
#           ($CC --print-prog-name=strip), finding them beside clang before PATH; without these a link
#           falls back to the CLT's tools, or fails on a box without them. The pkgs keep both names out
#           of the shared bin/, where they would shadow cctools' or Apple's own strip and lipo.
ln -sf llvm-strip "$STAGE/bin/strip"
ln -sf llvm-lipo "$STAGE/bin/lipo"
for tool in dsymutil strip lipo; do
  [ -x "$STAGE/bin/$tool" ] || { echo "FATAL: $STAGE/bin/$tool missing" >&2; exit 1; }
  # On Linux the arm64 driver lookup is proved when the staged compiler runs on its target.
  if [ -z "$BOOTSTRAP" ]; then
    [ "$("$STAGE/bin/clang" --print-prog-name="$tool")" -ef "$STAGE/bin/$tool" ] \
      || { echo "FATAL: clang --print-prog-name=$tool does not name $STAGE/bin/$tool" >&2; exit 1; }
  fi
done

echo "==> 6. compat guard: the toolchain's own Mach-O record their SDK pins"
# The host tools -- every Mach-O in bin/ and the host libraries in lib/ -- run on arm64, so they must be
# arm64 only and record the arm64 pin. The builtins are linked into every program this toolchain
# emits, so they must be exactly x86_64 and arm64 (step 4b), each slice recording its arch's pin.
# Symlinks are skipped: each names a
# file checked here.
# ${1+"$@"} rather than "$@" while the list may be empty: macOS's /bin/sh is bash 3.2, whose set -u
# calls an empty "$@" unbound.
set --
for f in "$STAGE"/bin/* "$STAGE"/lib/*.a "$STAGE"/lib/*.dylib; do
  [ -f "$f" ] && [ ! -L "$f" ] || continue
  case "${f##*/}" in libc++*|libunwind*|librecaulk.a|librecaulk-libsystem.a|librecaulk-rest.a) continue ;; esac
  if "$LIPO" -info "$f" >/dev/null 2>&1; then set -- ${1+"$@"} "$f"; fi
done
[ "$#" -gt 0 ] || { echo "FATAL: no host Mach-O found under $STAGE" >&2; exit 1; }
MAVERICKS_ALLOW_ARCHS=arm64 sh "$SHIPYARD_SCRIPTS/assert_binary_compatible.sh" "$@"
# libclang_rt.cc_kext.a links only into kexts, which are x86_64 (sdk-pins.sh), so it gets no arm64 slice.
for a in "$STAGE"/lib/clang/*/lib/darwin/*.a; do
  case "${a##*/}" in libclang_rt.cc_kext.a) archs=x86_64 ;; *) archs='x86_64 arm64' ;; esac
  MAVERICKS_ALLOW_ARCHS="$archs" sh "$SHIPYARD_SCRIPTS/assert_binary_compatible.sh" "$a"
done

# The C++ runtime archive is linked into every C++ program too, so they are held to the same arch
# and pins -- but not through assert_binary_compatible.sh, whose import check reads every archive
# member's undefined symbols. libc++'s chrono.o imports clock_gettime (10.12+) by design, and the
# Recaulk archive defines it in the final link; tests/smoke-target.sh proves that link on the
# binary it builds. So these get only the per-slice rule the guard itself applies (sdk-pins.sh).
# librecaulk.a, librecaulk-libsystem.a and librecaulk-rest.a are left out: they are the prebuilt Recaulk
# release, checked where it is built.
. "$SHIPYARD_SCRIPTS/sdk-pins.sh"
for a in "$RTDIR/libc++.a"; do
  slices="$(sh "$SHIPYARD_SCRIPTS/macho-slices.sh" "$a")" || { echo "FATAL: $a is not a readable Mach-O" >&2; exit 1; }
  while read -r s_arch s_ft s_minos s_sdk; do
    [ "$s_arch" = x86_64 ] || { echo "FATAL: $a has a slice for $s_arch; the target runtime is x86_64 only" >&2; exit 1; }
    why="$(shipyard_sdk_rule "$s_arch" "$s_ft" "$s_minos" "$s_sdk")" || { echo "FATAL: $a: $why" >&2; exit 1; }
  done <<EOF
$slices
EOF
done

sh "$HERE/target-manifest.sh" record "$STAGE"
echo "OK: staged cross toolchain at $STAGE"
