#!/bin/sh
# platform: host-agnostic
# usage: shared-host-test.sh HOST ROOT -- run on the matching host after staging
set -eu
if [ "$#" = 0 ]; then
  here=$(cd "$(dirname "$0")" && pwd)
  python3 "$here/shared-llvm-test.py"
  exec python3 "$here/shared-package-test.py"
fi
[ $# = 2 ] || { echo "usage: $0 linux|arm64|x86_64 ROOT" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$2" && pwd)
TC=$root/clang22
llvm=$root/llvm22
case "$1" in
  linux) llvm=$llvm/x86_64-unknown-linux-gnu ;;
  arm64) TC=$root/clang22-cross ;;
  x86_64) ;;
  *) exit 2 ;;
esac
export TC
unset LD_LIBRARY_PATH DYLD_LIBRARY_PATH DYLD_FALLBACK_LIBRARY_PATH
if [ "$1" != linux ] && [ -e "$TC/lib/libc++.1.dylib" ]; then
  echo "$TC/lib/libc++.1.dylib shadows libcxx22" >&2
  exit 1
fi
[ -x "$TC/bin/clang-tblgen" ] ||
  { echo "missing host generator: $TC/bin/clang-tblgen" >&2; exit 1; }
[ "$("$TC/bin/clang" --no-default-config -print-target-triple)" = x86_64-apple-macos10.9 ] ||
  { echo 'unexpected default compiler target' >&2; exit 1; }
"$TC/bin/clang-tblgen" --version
"$TC/bin/ld64.lld" --version
if [ "$1" = linux ]; then sh "$here/../build/probe-linux-tools.sh" "$TC"; fi
sh "$here/libLTO-test.sh"

work=$(mktemp -d "${TMPDIR:-/tmp}/shared-host.XXXXXX")
trap 'rm -rf "$work"' EXIT
cat > "$work/CMakeLists.txt" <<'CMAKE'
cmake_minimum_required(VERSION 3.20)
project(shared_host_client LANGUAGES C)
find_package(Clang CONFIG REQUIRED NO_DEFAULT_PATH)
find_package(LLD CONFIG REQUIRED NO_DEFAULT_PATH)
foreach(tool IN ITEMS clang-tblgen libclang lldMachO LLVM)
  if(NOT TARGET ${tool})
    message(FATAL_ERROR "Missing imported target ${tool}")
  endif()
endforeach()
add_executable(client client.c)
target_include_directories(client PRIVATE ${CLANG_INCLUDE_DIRS})
target_link_libraries(client PRIVATE libclang)
CMAKE
cat > "$work/client.c" <<'C'
#include <clang-c/Index.h>
#include <stdio.h>
int main(void) {
    CXString version = clang_getClangVersion();
    puts(clang_getCString(version));
    clang_disposeString(version);
    return 0;
}
C
CC=${HOST_CC:-cc} cmake -G Ninja -S "$work" -B "$work/build" \
  "-DClang_DIR=$TC/lib/cmake/clang" "-DLLD_DIR=$TC/lib/cmake/lld" \
  "-DLLVM_DIR=$llvm/lib/cmake/llvm"
cmake --build "$work/build"
version=$("$work/build/client")
case "$version" in
  *"clang version $(cat "$here/../UPSTREAM_VERSION")"*) echo "PASS: $version" ;;
  *) echo "unexpected libclang: $version" >&2; exit 1 ;;
esac
