#!/bin/sh
# platform: host-agnostic
# usage: configure-darwin-runtimes.sh ARCH SOURCE BUILD STAGE SDK BOOTSTRAP [RECAULK]
# SOURCE is the patched LLVM tree with the Darwin builtins floor pinned by mav_pin_builtins_min_ver.
set -eu
if [ "$#" -lt 6 ] || [ "$#" -gt 7 ]; then
  echo 'usage: configure-darwin-runtimes.sh ARCH SOURCE BUILD STAGE SDK BOOTSTRAP [RECAULK]' >&2
  exit 2
fi
arch=$1; source=$2; build=$3; stage=$4; sdk=$5; tools="$6/bin"; recaulk=${7:-}
set -- '-DCMAKE_CXX_FLAGS=-stdlib=libc++' \
  -DCMAKE_EXE_LINKER_FLAGS=-fuse-ld=lld -DCMAKE_SHARED_LINKER_FLAGS=-fuse-ld=lld
case "$arch" in
  x86_64)
    floor=10.9
    sdk_version=10.9
    triple=x86_64-apple-macos10.9
    runtimes='libcxx;compiler-rt'
    if [ -z "$recaulk" ] || [ ! -f "$recaulk/lib/librecaulk.a" ] || [ ! -d "$recaulk/include/recaulk" ]; then
      echo 'configure-darwin-runtimes: x86_64 needs the pinned Recaulk archive and headers' >&2
      exit 1
    fi
    # compiler-rt's Darwin bfloat16 probe tries to link a program without main.
    # Confirm target code generation directly before overriding that probe.
    if ! printf '%s\n' '__bf16 probe(__bf16 value) { return value; }' |
      "$tools/clang" --no-default-config --target="$triple" -isysroot "$sdk" -x c -c -o /dev/null -; then
      echo 'configure-darwin-runtimes: x86_64 bootstrap cannot compile bfloat16 builtins' >&2
      exit 1
    fi
    flags="-isystem \"$recaulk/include/recaulk\" -fno-jump-tables"
    link="-fuse-ld=lld \"$recaulk/lib/librecaulk.a\""
    set -- "-DCMAKE_C_FLAGS=$flags" "-DCMAKE_CXX_FLAGS=$flags" \
      "-DCMAKE_EXE_LINKER_FLAGS=$link" "-DCMAKE_SHARED_LINKER_FLAGS=$link" \
      -DLIBCXX_CXX_ABI=system-libcxxabi "-DLIBCXX_CXX_ABI_INCLUDE_PATHS=$source/libcxxabi/include" \
      -DCOMPILER_RT_HAS_x86_64_BFLOAT16=ON \
      -DLIBCXX_ENABLE_NEW_DELETE_DEFINITIONS=ON -DLIBCXX_USE_COMPILER_RT=ON -DLIBCXX_INCLUDE_TESTS=OFF
    ;;
  arm64)
    floor=11.0
    sdk_version=11.3
    triple=arm64-apple-macos11
    runtimes='libcxx;compiler-rt'
    # platform: libcxx22's arm64 slice (QUEUE 371): libc++.a only, on the system's libc++abi like x86_64's.
    # build-libcxx.sh links the dylib, with Recaulk's arm64 back-fills, so no shared libc++ is built here.
    set -- "$@" -DLIBCXX_CXX_ABI=system-libcxxabi "-DLIBCXX_CXX_ABI_INCLUDE_PATHS=$source/libcxxabi/include" \
      -DLIBCXX_ENABLE_NEW_DELETE_DEFINITIONS=ON -DLIBCXX_USE_COMPILER_RT=ON -DLIBCXX_INCLUDE_TESTS=OFF \
      -DLIBCXX_ENABLE_SHARED=OFF
    ;;
  *)
    echo "configure-darwin-runtimes: unsupported target architecture: $arch" >&2
    exit 2
    ;;
esac

# compiler-rt clears CMAKE_C_FLAGS when composing Darwin builtins commands. The compiler's first
# argument disables the bootstrap's driver cfg even there, so it cannot select a different SDK.
exec shipyard-cmake -G Ninja -S "$source/runtimes" -B "$build" \
  -DCMAKE_BUILD_TYPE=Release "-DCMAKE_INSTALL_PREFIX=$stage" \
  -DCMAKE_SYSTEM_NAME=Darwin "-DCMAKE_SYSTEM_PROCESSOR=$arch" \
  "-DCMAKE_OSX_SYSROOT=$sdk" "-DCMAKE_OSX_ARCHITECTURES=$arch" "-DCMAKE_OSX_DEPLOYMENT_TARGET=$floor" \
  "-DCMAKE_C_COMPILER=$tools/clang" "-DCMAKE_CXX_COMPILER=$tools/clang++" \
  "-DCMAKE_C_COMPILER_TARGET=$triple" "-DCMAKE_CXX_COMPILER_TARGET=$triple" \
  -DCMAKE_C_COMPILER_ARG1=--no-default-config -DCMAKE_CXX_COMPILER_ARG1=--no-default-config \
  "-DCMAKE_AR=$tools/llvm-ar" "-DCMAKE_RANLIB=$tools/llvm-ranlib" \
  "-DCMAKE_LIBTOOL=$tools/llvm-libtool-darwin" "-DCMAKE_LIPO=$tools/llvm-lipo" \
  "-DLLVM_ENABLE_RUNTIMES=$runtimes" -DLLVM_INCLUDE_TESTS=OFF -DCOMPILER_RT_INCLUDE_TESTS=OFF \
  "-DDARWIN_macosx_CACHED_SYSROOT=$sdk" "-DDARWIN_macosx_OVERRIDE_SDK_VERSION=$sdk_version" \
  "-DDARWIN_osx_ARCHS=$arch" "-DDARWIN_osx_BUILTIN_ARCHS=$arch" \
  -DCOMPILER_RT_ENABLE_IOS=OFF -DCOMPILER_RT_ENABLE_WATCHOS=OFF -DCOMPILER_RT_ENABLE_TVOS=OFF \
  -DCOMPILER_RT_ENABLE_XROS=OFF -DCOMPILER_RT_ENABLE_MACCATALYST=OFF \
  -DCOMPILER_RT_BUILD_BUILTINS=ON -DCOMPILER_RT_BUILD_PROFILE=ON \
  -DCOMPILER_RT_BUILD_SANITIZERS=OFF -DCOMPILER_RT_BUILD_XRAY=OFF -DCOMPILER_RT_BUILD_LIBFUZZER=OFF \
  -DCOMPILER_RT_BUILD_MEMPROF=OFF -DCOMPILER_RT_BUILD_ORC=OFF -DCOMPILER_RT_BUILD_CTX_PROFILE=OFF \
  -DCOMPILER_RT_BUILD_GWP_ASAN=OFF "$@"
