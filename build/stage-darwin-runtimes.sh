#!/bin/sh
# platform: host-agnostic
# usage: stage-darwin-runtimes.sh SOURCE X86_STAGE ARM_STAGE TOOLCHAIN_STAGE BOOTSTRAP
# TOOLCHAIN_STAGE holds the resource headers installed by the matching clang build.
set -eu
if [ "$#" -ne 5 ]; then
  echo 'usage: stage-darwin-runtimes.sh SOURCE X86_STAGE ARM_STAGE TOOLCHAIN_STAGE BOOTSTRAP' >&2
  exit 2
fi
here="$(cd "$(dirname "$0")" && pwd)"
source=$1; x86=$2; arm=$3; stage=$4; tools="$5/bin"
line="$(sh "$here/clang-line.sh")"
resource="$stage/lib/clang/$line"
[ -d "$resource/include" ] || { echo "stage-darwin-runtimes: missing clang resource headers at $resource" >&2; exit 1; }
[ -f "$x86/lib/libc++.a" ] && [ -d "$x86/include/c++/v1" ] || {
  echo 'stage-darwin-runtimes: missing x86_64 libc++ library or headers' >&2
  exit 1
}
modules="$x86/share/libc++"
for interface in std std.compat; do
  [ -f "$modules/v1/$interface.cppm" ] || {
    echo "stage-darwin-runtimes: missing libc++ module interface $interface" >&2
    exit 1
  }
done
for private in libc++abi.a libunwind.a; do
  [ ! -e "$x86/lib/$private" ] || {
    echo "stage-darwin-runtimes: unexpected private runtime $private" >&2
    exit 1
  }
done

work="$(mktemp -d "${TMPDIR:-/tmp}/darwin-runtimes-stage.XXXXXX")"
trap 'rm -rf "$work"' EXIT
# compiler-rt uses lipo internally for builtins even for a single slice. LLVM lipo needs the
# individual archives as inputs when creating the two-slice output.
for arch in x86_64 arm64; do
  case "$arch" in x86_64) input=$x86 ;; arm64) input=$arm ;; esac
  "$tools/llvm-lipo" "$input/lib/darwin/libclang_rt.osx.a" -thin "$arch" -output "$work/$arch.a"
done
# Preserve the x86_64 bfloat16 entry points in both shipped .37 builtins archives.
for archive in "$work/x86_64.a" "$x86/lib/darwin/libclang_rt.cc_kext.a"; do
  "$tools/llvm-nm" --quiet --extern-only --defined-only --just-symbol-name "$archive" > "$work/symbols"
  for symbol in ___extendbfsf2 ___truncdfbf2 ___truncsfbf2; do
    grep -Fxq "$symbol" "$work/symbols" || {
      echo "stage-darwin-runtimes: $archive lacks $symbol" >&2
      exit 1
    }
  done
done
"$tools/llvm-lipo" -create "$work/x86_64.a" "$work/arm64.a" -output "$work/libclang_rt.osx.a"
"$tools/llvm-lipo" -create "$x86/lib/darwin/libclang_rt.profile_osx.a" "$arm/lib/darwin/libclang_rt.profile_osx.a" \
  -output "$work/libclang_rt.profile_osx.a"
cp -p "$x86/lib/darwin/libclang_rt.cc_kext.a" "$work/"

mkdir -p "$stage/include" "$stage/share" "$resource/lib/darwin"
cp -Rp "$modules" "$stage/share/"
cp -Rp "$x86/include/c++" "$stage/include/"
cp -p "$source/libcxxabi/include/cxxabi.h" "$source/libcxxabi/include/__cxxabi_config.h" "$stage/include/c++/v1/"
cp -Rp "$x86/include/profile" "$resource/include/"
for file in "$x86"/lib/libc++*.a "$x86"/lib/libc++.modules.json; do
  [ -e "$file" ] || continue
  cp -pP "$file" "$stage/lib/"
done
if [ ! -d "$stage/../llvm22" ]; then
  cp -pP "$x86"/lib/libc++*.dylib "$stage/lib/"
# Standalone LLVM runtimes put the build directory in the dylib ID. Match the published
# clang22 runtime ID before handing the stage to either installer or standalone archive.
libcxx="$stage/lib/libc++.1.0.dylib"
[ -f "$libcxx" ] || { echo "stage-darwin-runtimes: missing $libcxx" >&2; exit 1; }
"$tools/llvm-install-name-tool" -id '@rpath/libc++.1.dylib' "$libcxx"
fi
cp -p "$work"/libclang_rt.*.a "$resource/lib/darwin/"
