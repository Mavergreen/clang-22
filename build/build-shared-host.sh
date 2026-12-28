#!/bin/bash
# platform: host-agnostic -- Linux builder, Linux or Darwin output
# usage: build-shared-host.sh ACTION HOST SOURCE BUILD BOOTSTRAP ROOT JOBS
# ROOT is a private staging parent with verified llvm22 and libcxx22 siblings.
# Use a common BUILD directory across hosts, with linux built first for clang-tblgen.
set -eu
[ "$#" = 7 ] || { echo "usage: $0 configure|generator|build|install linux|x86_64|arm64 SOURCE BUILD BOOTSTRAP ROOT JOBS" >&2; exit 2; }
[ -z "${DESTDIR:-}" ] || { echo "unset DESTDIR for private staging" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
action=$1 host=$2 src=$3 build=$4 bootstrap=$5 root=$6 jobs=$7
case "$action" in configure|generator|build|install) ;; *) echo "unknown action: $action" >&2; exit 2;; esac
case "$jobs" in ''|0*|*[!0-9]*) echo "invalid job count: $jobs" >&2; exit 2;; esac
for dir in "$src" "$build" "$bootstrap" "$root"; do
  case "$dir" in *[[:space:]]*) echo "compiler flags require paths without whitespace: $dir" >&2; exit 2;;
    /*) ;; *) echo "expected absolute path: $dir" >&2; exit 2;; esac
done
python3 "$here/stage-shared-llvm.py" "$host" "$root" --check-only
triple=x86_64-unknown-linux-gnu
llvm=$root/llvm22
cxx=$root/libcxx22
bin=$bootstrap/bin
product=clang22
[ "$host" != arm64 ] || product=clang22-cross
if [ "$host" = linux ]; then llvm=$llvm/$triple; fi
config=$llvm/lib/cmake/llvm
grep -qx 'set(LLVM_LINK_LLVM_DYLIB ON)' "$config/LLVMConfig.cmake" &&
  grep -qx 'set(LLVM_ENABLE_ASSERTIONS OFF)' "$config/LLVMConfig.cmake" ||
  { echo "expected release LLVM with shared linkage in $config" >&2; exit 1; }
targets=$(sed -n 's/^set(LLVM_TARGETS_TO_BUILD \(.*\))$/\1/p' "$config/LLVMConfig.cmake")
for backend in X86 AArch64; do
  case ";$targets;" in
    *";$backend;"*) ;;
    *) echo "missing LLVM backend $backend in $config" >&2; exit 1 ;;
  esac
done

configure() {
  local project=$1 tree=$2 flags link headers rpath native
  local args=(-G Ninja -S "$src/$project" -B "$tree" -DCMAKE_BUILD_TYPE=Release
    "-DCMAKE_INSTALL_PREFIX=/usr/local/mavergreen/$product" "-DLLVM_DIR=$config"
    "-DCMAKE_C_COMPILER=$bin/clang" "-DCMAKE_CXX_COMPILER=$bin/clang++"
    "-DCMAKE_AR=$bin/llvm-ar" "-DCMAKE_RANLIB=$bin/llvm-ranlib"
    -DLLVM_INCLUDE_TESTS=OFF -DCLANG_INCLUDE_TESTS=OFF -DLLD_INCLUDE_TESTS=OFF
    -DCLANG_INCLUDE_DOCS=OFF -DLLVM_PARALLEL_LINK_JOBS=2 -DLLVM_ENABLE_ASSERTIONS=OFF
    -DCLANG_DEFAULT_LINKER=lld -DCLANG_DEFAULT_CXX_STDLIB=libc++ -DCLANG_DEFAULT_RTLIB=compiler-rt
    '-DCMAKE_IGNORE_PREFIX_PATH=/opt/pkg;/opt/homebrew;/usr/local;/opt/local;/sw')
  # Include clang-tblgen in the installed Clang CMake exports.
  if [ "$project" = clang ]; then args+=(-DLLVM_BUILD_UTILS=ON); fi
  if [ "$host" = linux ]; then
    local lib=$cxx/lib/$triple
    flags="--no-default-config -mcx16"
    headers="-nostdinc++ -isystem $cxx/include/$triple/c++/v1 -isystem $cxx/include/c++/v1"
    link="-fuse-ld=lld --ld-path=$bin/ld.lld -rtlib=libgcc --unwindlib=libgcc -nostdlib++ $lib/libc++.so.1 $lib/libc++abi.so.1 -pthread"
    rpath="\$ORIGIN/../lib;\$ORIGIN/../../llvm22/$triple/lib;\$ORIGIN/../../libcxx22/lib/$triple"
    args+=(-DCMAKE_{C,CXX,ASM}_COMPILER_TARGET="$triple" "-DCMAKE_ASM_FLAGS=$flags"
      "-DCMAKE_BUILD_RPATH=$lib;$llvm/lib")
  else
    # Nested CMake try-compiles may omit languages other than the one under test.
    export CC=$bin/clang CXX=$bin/clang++ OBJC=$bin/clang OBJCXX=$bin/clang++
    native=$build/linux-clang/bin
    local tblgen=$root/llvm22/$triple/bin/llvm-tblgen
    for tool in "$tblgen" "$native/clang-tblgen"; do
      [ -x "$tool" ] || { echo "missing Linux generator $tool" >&2; exit 1; }
    done
    flags= headers=
    link="--ld-path=$bin/ld64.lld $cxx/lib/libc++.1.dylib"
    if [ "$host" = arm64 ]; then
      flags="--no-default-config --target=arm64-apple-macos11"
      headers="-nostdinc++ -isystem $bootstrap/include/c++/v1"
      link="$flags -fuse-ld=lld -nostdlib++ $link"
    fi
    rpath='@loader_path/../lib;@loader_path/../../llvm22/lib;@loader_path/../../libcxx22/lib'
    args+=("-DLLVM_ROOT=$llvm" "-DLLVM_MAIN_SRC_DIR=$src/llvm"
      "-DCMAKE_TOOLCHAIN_FILE=${SHIPYARD_SCRIPTS:?}/../MavericksToolchain.cmake"
      "-DCMAKE_OSX_ARCHITECTURES=$host" "-DCMAKE_OBJC_COMPILER=$bin/clang" "-DCMAKE_OBJCXX_COMPILER=$bin/clang++"
      "-DCMAKE_NM=$bin/llvm-nm" "-DCMAKE_STRIP=$bin/llvm-strip" "-DCMAKE_LIBTOOL=$bin/llvm-libtool-darwin"
      "-DCMAKE_LIPO=$bin/llvm-lipo" "-DCMAKE_INSTALL_NAME_TOOL=$bin/llvm-install-name-tool"
      "-DLD64_EXECUTABLE=$bin/ld64.lld" "-DLLVM_NATIVE_TOOL_DIR=$native"
      "-DLLVM_TABLEGEN=$tblgen" "-DLLVM_TABLEGEN_EXE=$tblgen"
      "-DCLANG_TABLEGEN=$native/clang-tblgen" "-DCLANG_TABLEGEN_EXE=$native/clang-tblgen")
  fi
  shipyard-cmake "${args[@]}" "-DCMAKE_C_FLAGS=$flags" "-DCMAKE_CXX_FLAGS=$flags $headers" \
    "-DCMAKE_INSTALL_RPATH=$rpath" "-DCMAKE_EXE_LINKER_FLAGS=$link" \
    "-DCMAKE_SHARED_LINKER_FLAGS=$link" "-DCMAKE_MODULE_LINKER_FLAGS=$link"
}

check_cache() {
  local key=$1 expected=$2 actual
  actual=$(sed -n "s/^$key:[^=]*=//p" "$tree/CMakeCache.txt")
  if [ "$actual" != "$expected" ] && ! [ "$actual" -ef "$expected" ]; then
    echo "$tree: expected $key=$expected, got $actual" >&2
    exit 1
  fi
}

for project in clang lld; do
  tree=$build/$host-$project
  if [ "$action" = install ] || [ -f "$tree/CMakeCache.txt" ]; then
    check_cache CMAKE_HOME_DIRECTORY "$src/$project"
    check_cache LLVM_DIR "$config"
    check_cache CMAKE_C_COMPILER "$bin/clang"
    check_cache CMAKE_CXX_COMPILER "$bin/clang++"
    if [ "$host" = linux ]; then
      check_cache CMAKE_C_COMPILER_TARGET "$triple"
      check_cache CMAKE_CXX_COMPILER_TARGET "$triple"
    else
      check_cache CMAKE_OSX_ARCHITECTURES "$host"
    fi
  fi
  if [ "$action" != install ]; then
    configure "$project" "$tree"
    if [ "$action" = generator ]; then
      [ "$host" = linux ] || exit 2
      shipyard-cmake --build "$tree" --parallel "$jobs" --target clang-tblgen
      exit 0
    fi
    [ "$action" != build ] || shipyard-cmake --build "$tree" --parallel "$jobs"
  fi
done
[ "$action" != configure ] || exit 0
# Install into a new host prefix only. No writes to either dependency.
mkdir "$root/$product"
for project in clang lld; do
  DESTDIR="$root" shipyard-cmake --install "$build/$host-$project" --prefix "/$product"
done
python3 "$here/stage-shared-llvm.py" "$host" "$root"
