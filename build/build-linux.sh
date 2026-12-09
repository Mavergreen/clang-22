#!/bin/sh
# platform: host-agnostic
#   usage: build-linux.sh -- run inside the locked baseline container
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/versions.sh"
[ "$(uname -s)/$(uname -m)" = Linux/x86_64 ] || { echo 'build-linux: requires Linux x86_64' >&2; exit 1; }
SRC="$(sh "$HERE/fetch-llvm-source.sh" "$WORK")"
BLD="$WORK/linux-build"; PREFIX="$WORK/linux-host"
sh "$HERE/configure-linux.sh" "$SRC" "$BLD" "$PREFIX"
if [ -n "${MAVERICKS_JOBS:-}" ]; then jobs=$MAVERICKS_JOBS
else
  cores="$(getconf _NPROCESSORS_ONLN)"
  memory="$(awk '/MemAvailable:/ { print $2 }' /proc/meminfo)"
  jobs="$(sh "$HERE/linux-jobs.sh" "$cores" "$memory")"
fi
case "$jobs" in ''|*[!0-9]*|0) echo "build-linux: invalid job count '$jobs'" >&2; exit 2 ;; esac
TOOLS='clang lld llvm-ar llvm-ranlib llvm-lipo llvm-otool llvm-nm llvm-strings llvm-strip llvm-install-name-tool llvm-objdump llvm-readobj llvm-profdata llvm-cov llvm-dwarfdump dsymutil llvm-libtool-darwin'
# platform: upstream install targets bring executable aliases and clang resource headers too
set --
for tool in $TOOLS; do set -- "$@" "install-$tool"; done
# platform: libclang and its clang-c headers ship as the Mac pkgs ship them; shipyard's
#           objc-source-inventory builds against them on Linux (tests/libclang-test.sh)
set -- "$@" install-libclang install-libclang-headers
# platform: libLTO and lto.h ship as the Mac pkgs ship them; cctools' ld64 dlopens it for LTO
#           on Linux (tests/libLTO-test.sh)
set -- "$@" install-LTO
cmake --build "$BLD" --parallel "$jobs" --target "$@"
# platform: install-LTO brings lto.h alone; the headers it and llvm-c users reach for come beside it
install -m 644 "$SRC/llvm/include/llvm-c/ExternC.h" "$SRC/llvm/include/llvm-c/Visibility.h" "$PREFIX/include/llvm-c/"
mkdir -p "$PREFIX/include/llvm/Config"
install -m 644 "$BLD/include/llvm/Config/llvm-config.h" "$PREFIX/include/llvm/Config/"
# platform: FileCheck has no install target without LLVM_INSTALL_UTILS; the Mac pkgs ship it the same way
cmake --build "$BLD" --parallel "$jobs" --target FileCheck
install -m 755 "$BLD/bin/FileCheck" "$PREFIX/bin/FileCheck"
# platform: clang's Darwin driver and Go's darwin external link ask for strip and lipo by bare name
#           ($CC --print-prog-name=strip), finding them beside clang; the LLVM tools are linked under them
ln -sf llvm-strip "$PREFIX/bin/strip"
ln -sf llvm-lipo "$PREFIX/bin/lipo"
for file in lib/libclang.so include/clang-c/Index.h lib/libLTO.so include/llvm-c/lto.h \
  include/llvm-c/ExternC.h include/llvm-c/Visibility.h include/llvm/Config/llvm-config.h; do
  [ -e "$PREFIX/$file" ] || { echo "build-linux: missing installed $file" >&2; exit 1; }
done
for tool in FileCheck clang clang++ ld64.lld llvm-ar llvm-ranlib llvm-lipo llvm-otool llvm-nm llvm-strings llvm-strip llvm-install-name-tool llvm-objdump llvm-readobj llvm-profdata llvm-cov llvm-dwarfdump dsymutil llvm-libtool-darwin strip lipo; do
  [ -x "$PREFIX/bin/$tool" ] || { echo "build-linux: missing installed $tool" >&2; exit 1; }
done
sh "$HERE/verify-linux-host.sh" "$PREFIX"
sh "$HERE/probe-linux-tools.sh" "$PREFIX"
sh "$HERE/target-manifest.sh" record "$PREFIX"
echo "OK: staged Linux tools at $PREFIX"
