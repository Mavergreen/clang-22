#!/bin/sh
# platform: host-agnostic
#   usage: build-libcxx-linux.sh -- run inside the locked baseline container
#          Builds this release's libc++ and libc++abi for x86_64 Linux as shared libraries with the pinned
#          clang22 (fetch_host_libcxx.sh's flags, upstream's per-target layout), checks them
#          (tests/libcxx-linux-test.sh) and packs the Linux part of libcxx22's Linux archive,
#          $WORK/libcxx-linux-dist/libcxx-linux-part.tar.gz:
#            lib/x86_64-unknown-linux-gnu/libc++.so.1, libc++abi.so.1   (regular files, named by soname)
#            include/c++/v1/                                            (generic headers, no __config_site)
#            include/x86_64-unknown-linux-gnu/c++/v1/__config_site
#          package-libcxx-linux.sh lays it over the libcxx22 pkg's tree.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/versions.sh"
[ "$(uname -s)/$(uname -m)" = Linux/x86_64 ] || { echo 'build-libcxx-linux: requires Linux x86_64' >&2; exit 1; }
: "${SHIPYARD_SCRIPTS:?need shipyard}"
T=x86_64-unknown-linux-gnu
PIN="$REPO_ROOT/components/clang22"
# platform: a per-user cache, never /usr/local: the clang22 this repo builds must not meet its N-1
MAVERGREEN_CLANG22_CACHE="${MAVERGREEN_CLANG22_CACHE:-$WORK/clang22-cache}"; export MAVERGREEN_CLANG22_CACHE
CL="$(sh "$SHIPYARD_SCRIPTS/fetch_clang22.sh" "$PIN")"
SRC="$(sh "$HERE/fetch-llvm-source.sh" "$WORK")"
BLD="$WORK/libcxx-linux-build"; INST="$WORK/libcxx-linux-install"; PART="$WORK/libcxx-linux-part"
rm -rf "$BLD" "$INST" "$PART"
flags="--no-default-config -rtlib=libgcc --unwindlib=libgcc -stdlib=libstdc++"
# platform: LIBCXX_HAS_ATOMIC_LIB=OFF: with it on, libc++.so.1 records NEEDED libatomic.so.1 while importing no
#           atomic symbol, a run-time dependency on GCC's libatomic for nothing; __config_site is the same either way.
cmake -S "$SRC/runtimes" -B "$BLD" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
  -DCMAKE_INSTALL_PREFIX="$INST" \
  -DLLVM_ENABLE_RUNTIMES="libcxx;libcxxabi" -DLLVM_ENABLE_PER_TARGET_RUNTIME_DIR=ON -DLLVM_DEFAULT_TARGET_TRIPLE=$T \
  -DLLVM_INCLUDE_TESTS=OFF \
  -DCMAKE_C_COMPILER="$CL/bin/clang" -DCMAKE_CXX_COMPILER="$CL/bin/clang++" \
  -DCMAKE_C_COMPILER_TARGET=$T -DCMAKE_CXX_COMPILER_TARGET=$T \
  -DCMAKE_C_FLAGS="$flags" -DCMAKE_CXX_FLAGS="$flags" \
  -DCMAKE_EXE_LINKER_FLAGS="-fuse-ld=lld --ld-path=$CL/bin/ld.lld" \
  -DCMAKE_SHARED_LINKER_FLAGS="-fuse-ld=lld --ld-path=$CL/bin/ld.lld" \
  -DCMAKE_AR="$CL/bin/llvm-ar" -DCMAKE_RANLIB="$CL/bin/llvm-ranlib" \
  -DLIBCXX_ENABLE_SHARED=ON -DLIBCXXABI_ENABLE_SHARED=ON -DLIBCXX_ENABLE_STATIC=OFF -DLIBCXXABI_ENABLE_STATIC=OFF \
  -DLIBCXX_ENABLE_STATIC_ABI_LIBRARY=OFF -DLIBCXX_HAS_ATOMIC_LIB=OFF -DLIBCXX_ENABLE_ABI_LINKER_SCRIPT=OFF \
  -DCMAKE_INSTALL_RPATH='$ORIGIN' -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON \
  -DLIBCXXABI_USE_LLVM_UNWINDER=OFF -DLIBCXX_INCLUDE_TESTS=OFF -DLIBCXXABI_INCLUDE_TESTS=OFF \
  -DLIBCXX_INCLUDE_BENCHMARKS=OFF
if [ -n "${MAVERICKS_JOBS:-}" ]; then jobs=$MAVERICKS_JOBS
else jobs="$(sh "$HERE/linux-jobs.sh" "$(getconf _NPROCESSORS_ONLN)" "$(awk '/MemAvailable:/ { print $2 }' /proc/meminfo)")"
fi
case "$jobs" in ''|*[!0-9]*|0) echo "build-libcxx-linux: invalid job count '$jobs'" >&2; exit 2 ;; esac
cmake --build "$BLD" --target install-cxx install-cxxabi --parallel "$jobs"
mkdir -p "$PART/lib/$T" "$PART/include/$T/c++/v1"
for so in libc++.so.1 libc++abi.so.1; do
  [ -f "$INST/lib/$T/$so" ] || { echo "build-libcxx-linux: the build installed no lib/$T/$so" >&2; exit 1; }
  cp -L "$INST/lib/$T/$so" "$PART/lib/$T/$so"
done
cp -R "$INST/include/c++" "$PART/include/c++"
cp "$INST/include/$T/c++/v1/__config_site" "$PART/include/$T/c++/v1/__config_site"
sh "$REPO_ROOT/tests/libcxx-linux-test.sh" --self "$PART" "$CL"
sh "$REPO_ROOT/tests/libcxx-linux-test.sh" "$PART" "$CL"
mkdir -p "$WORK/libcxx-linux-dist"
tar -czf "$WORK/libcxx-linux-dist/libcxx-linux-part.tar.gz" -C "$PART" lib include
echo "built $WORK/libcxx-linux-dist/libcxx-linux-part.tar.gz"
