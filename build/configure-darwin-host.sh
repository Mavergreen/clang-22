#!/bin/sh
# platform: host-agnostic
# usage: configure-darwin-host.sh ARCH SOURCE BUILD SDK BOOTSTRAP TABLEGEN_DIR [CMAKE_ARG...]
# BOOTSTRAP is the wired Linux clang22 prefix. TABLEGEN_DIR contains host-native generators.
set -eu
if [ "$#" -lt 6 ]; then
  echo 'usage: configure-darwin-host.sh ARCH SOURCE BUILD SDK BOOTSTRAP TABLEGEN_DIR [CMAKE_ARG...]' >&2
  exit 2
fi
arch="$1"; source="$2"; build="$3"; sdk="$4"; tools="$5/bin"; tablegen="$6"
shift 6

case "$arch" in
  x86_64)
    floor=10.9
    host=x86_64-apple-macos10.9
    targets=X86
    set -- "$@" -DLLVM_ENABLE_ZLIB=OFF
    # Keep the bootstrap's cfg for the 10.9 static libc++ and Recaulk link.
    ;;
  arm64)
    floor=11.0
    host=arm64-apple-darwin20
    targets='X86;AArch64'
    # The 11.3 SDK supplies the C++ library and matching headers for the arm64 compiler itself.
    # The bootstrap cfg is for Mavericks and would select its x86_64 C++ runtime.
    set -- "$@" \
      -DLLVM_ENABLE_ZLIB=FORCE_ON "-DZLIB_LIBRARY=$sdk/usr/lib/libz.tbd" "-DZLIB_INCLUDE_DIR=$sdk/usr/include" \
      '-DCMAKE_C_FLAGS=--no-default-config' \
-DCMAKE_C_COMPILER_TARGET=arm64-apple-macos11 -DCMAKE_CXX_COMPILER_TARGET=arm64-apple-macos11 \
      "-DCMAKE_CXX_FLAGS=--no-default-config -stdlib=libc++ -nostdinc++ -isystem \"$sdk/usr/include/c++/v1\""
    ;;
  *)
    echo "configure-darwin-host: unsupported host architecture: $arch" >&2
    exit 2
    ;;
esac

for generator in llvm-tblgen clang-tblgen llvm-min-tblgen; do
  if [ ! -x "$tablegen/$generator" ]; then
    echo "configure-darwin-host: missing native generator: $tablegen/$generator" >&2
    exit 1
  fi
done

exec shipyard-cmake -G Ninja -S "$source/llvm" -B "$build" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_SYSTEM_NAME=Darwin "-DCMAKE_SYSTEM_PROCESSOR=$arch" \
  "-DCMAKE_OSX_ARCHITECTURES=$arch" "-DCMAKE_OSX_DEPLOYMENT_TARGET=$floor" "-DCMAKE_OSX_SYSROOT=$sdk" \
  "-DCMAKE_C_COMPILER=$tools/clang" "-DCMAKE_CXX_COMPILER=$tools/clang++" \
  "-DCMAKE_AR=$tools/llvm-ar" "-DCMAKE_RANLIB=$tools/llvm-ranlib" \
  "-DCMAKE_LIBTOOL=$tools/llvm-libtool-darwin" "-DCMAKE_LIPO=$tools/llvm-lipo" \
  "-DCMAKE_INSTALL_NAME_TOOL=$tools/llvm-install-name-tool" \
  -DCMAKE_EXE_LINKER_FLAGS=-fuse-ld=lld -DCMAKE_SHARED_LINKER_FLAGS=-fuse-ld=lld \
  -DCMAKE_MODULE_LINKER_FLAGS=-fuse-ld=lld \
  "-DLLVM_HOST_TRIPLE=$host" "-DLLVM_DEFAULT_TARGET_TRIPLE=$host" "-DLLVM_TARGETS_TO_BUILD=$targets" \
  "-DLLVM_NATIVE_TOOL_DIR=$tablegen" -DLLVM_PARALLEL_LINK_JOBS=1 \
  '-DLLVM_ENABLE_PROJECTS=clang;lld' -DLLVM_ENABLE_RUNTIMES= \
  -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF \
  -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_ZSTD=OFF \
  -DLLVM_ENABLE_TERMINFO=OFF -DLLVM_ENABLE_LIBEDIT=OFF \
  '-DCMAKE_IGNORE_PREFIX_PATH=/opt/pkg;/opt/homebrew;/usr/local;/opt/local;/sw' \
  -DCLANG_DEFAULT_LINKER=lld -DCLANG_DEFAULT_CXX_STDLIB=libc++ -DCLANG_DEFAULT_RTLIB=compiler-rt \
  "$@"
