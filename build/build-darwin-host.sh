#!/bin/sh
# platform: host-agnostic
# usage: build-darwin-host.sh ARCH SOURCE BUILD SDK BOOTSTRAP TABLEGEN_BUILD PREFIX DESTDIR JOBS
set -eu
[ "$#" -eq 9 ] || { echo 'usage: build-darwin-host.sh ARCH SOURCE BUILD SDK BOOTSTRAP TABLEGEN_BUILD PREFIX DESTDIR JOBS' >&2; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
arch=$1; source=$2; build=$3; sdk=$4; bootstrap=$5; native=$6; prefix=$7; dest=$8; jobs=$9

shipyard-cmake -G Ninja -S "$source/llvm" -B "$native" -DCMAKE_BUILD_TYPE=Release \
  -DLLVM_ENABLE_PROJECTS=clang '-DLLVM_TARGETS_TO_BUILD=X86;AArch64' \
  -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF \
  -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF
shipyard-cmake --build "$native" --parallel "$jobs" --target llvm-tblgen clang-tblgen llvm-min-tblgen

sh "$here/configure-darwin-host.sh" "$arch" "$source" "$build" "$sdk" "$bootstrap" "$native/bin" \
  "-DCMAKE_INSTALL_PREFIX=$prefix"
shipyard-cmake --build "$build" --parallel "$jobs" --target all FileCheck
DESTDIR="$dest" shipyard-cmake --install "$build"
# Match the executable modes of the Darwin-built host dylibs in the release.
find "$dest$prefix/lib" -maxdepth 1 -type f -name '*.dylib' -exec chmod a+x {} +
install -m 755 "$build/bin/FileCheck" "$dest$prefix/bin/FileCheck"
