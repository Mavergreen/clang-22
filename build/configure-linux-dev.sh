#!/bin/sh
# platform: host-agnostic
#   usage: configure-linux-dev.sh SOURCE BUILD PREFIX CLANG22 LIBCXX
#          Configures the llvm22-dev linux-x86_64 libraries: LLVM, clang and lld built by the pinned
#          clang22 (CLANG22, a prefix) against a Linux-host libc++ 22.1.8 (LIBCXX, fetch_host_libcxx.sh's
#          prefix, libc++abi merged into libc++.a), so the archives link with zig's bundled libc++
#          (std::__1, ABI v1); g++'s libstdc++ ones would not. Position-independent, no _FORTIFY_SOURCE,
#          and the targets of the clang22 Linux archive (configure-linux.sh).
set -eu
[ $# -eq 5 ] || { echo 'usage: configure-linux-dev.sh SOURCE BUILD PREFIX CLANG22 LIBCXX' >&2; exit 2; }
CL="$4"; LX="$5"
# platform: --no-default-config drops clang22's Darwin cfgs; libgcc is Linux's unwinder and builtins,
#           since clang22 ships compiler-rt only for Darwin targets
base="--no-default-config -rtlib=libgcc --unwindlib=libgcc -U_FORTIFY_SOURCE"
cxx="$base -stdlib=libc++ -nostdinc++ -isystem $LX/include/c++/v1"
ld="-fuse-ld=lld --ld-path=$CL/bin/ld.lld -stdlib=libc++ -L$LX/lib -pthread"
exec cmake -G Ninja -S "$1/llvm" -B "$2" \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$3" \
  "-DCMAKE_C_COMPILER=$CL/bin/clang" "-DCMAKE_CXX_COMPILER=$CL/bin/clang++" \
  -DCMAKE_C_COMPILER_TARGET=x86_64-unknown-linux-gnu -DCMAKE_CXX_COMPILER_TARGET=x86_64-unknown-linux-gnu \
  -DCMAKE_ASM_COMPILER_TARGET=x86_64-unknown-linux-gnu \
  "-DCMAKE_C_FLAGS=$base" "-DCMAKE_CXX_FLAGS=$cxx" "-DCMAKE_ASM_FLAGS=$base" \
  "-DCMAKE_EXE_LINKER_FLAGS=$ld" "-DCMAKE_SHARED_LINKER_FLAGS=$ld" "-DCMAKE_MODULE_LINKER_FLAGS=$ld" \
  "-DCMAKE_AR=$CL/bin/llvm-ar" "-DCMAKE_RANLIB=$CL/bin/llvm-ranlib" \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DLLVM_ENABLE_PIC=ON \
  '-DLLVM_ENABLE_PROJECTS=clang;lld' -DLLVM_ENABLE_RUNTIMES= \
  '-DLLVM_TARGETS_TO_BUILD=X86;AArch64' -DLLVM_PARALLEL_LINK_JOBS=2 \
  -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF \
  -DLLVM_INCLUDE_DOCS=OFF -DCLANG_BUILD_TOOLS=OFF -DLLD_BUILD_TOOLS=OFF \
  -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF \
  -DLLVM_ENABLE_LIBEDIT=OFF -DLLVM_ENABLE_LIBPFM=OFF -DLLVM_ENABLE_CURL=OFF -DLLVM_ENABLE_HTTPLIB=OFF \
  -DLLVM_LINK_LLVM_DYLIB=OFF -DLLVM_BUILD_LLVM_DYLIB=OFF -DCLANG_LINK_CLANG_DYLIB=OFF \
  -DLLVM_ENABLE_LIBCXX=ON
