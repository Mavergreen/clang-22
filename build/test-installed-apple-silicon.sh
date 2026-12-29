#!/bin/bash
# platform: macOS-only -- installs and exercises the release candidate on an Apple Silicon runner.
set -euo pipefail
sw_vers
[ "$(uname -m)" = arm64 ]
version=$1
longboat=$2
id=dev.mavergreen.clang.clang22-cross
if pkgutil --pkg-info "$id" >/dev/null 2>&1; then
  echo "Existing receipt: $id" >&2
  exit 1
fi
sudo -n installer -pkg "deps/longboat-$longboat.pkg" -target /
sudo -n /usr/local/mavergreen/longboat/bin/longboat sdk install 10.9
sudo -n installer -pkg "dist/libcxx22-$version.pkg" -target /
sudo -n installer -pkg "deps/llvm22-$(cat components/llvm22/version).pkg" -target /
sudo -n installer -pkg "dist/mavericks-clang-22-cross-$version.pkg" -target /
pkgutil --pkg-info "$id"
[ "$(/usr/local/mavergreen/clang22-cross/bin/clang --no-default-config -print-target-triple)" = x86_64-apple-macos10.9 ]
[ "$(pkgutil --pkg-info "$id" | sed -n 's/^version: //p')" = "$version" ]
export TC=/usr/local/mavergreen/clang22-cross
export OTOOL="$TC/bin/llvm-otool" NM="$TC/bin/llvm-nm" LIPO="$TC/bin/llvm-lipo"
[ "$(cd "$TC/SDKs/MacOSX10.9.sdk" && pwd -P)" = /usr/local/mavergreen/sdk10-9/SDKs/MacOSX10.9.sdk ]
for binary in clang ld64.lld; do
  "$TC/bin/$binary" --version
  codesign --verify --verbose=2 "$TC/bin/$binary"
done

signature_check="$(mktemp -d "${TMPDIR:-/tmp}/clang22-updater.XXXXXX")"
trap 'rm -rf "$signature_check"' EXIT
# platform: llvm22 .7's llvm-nm has LC_CODE_SIGNATURE only on arm64
#           (llvm-lipo -thin for each arch, then llvm-otool -l on each output).
"$NM" --version
"$LIPO" "$NM" -verify_arch x86_64 arm64
"$LIPO" -thin arm64 "$NM" -output "$signature_check/llvm-nm"
codesign --verify --verbose=2 "$signature_check/llvm-nm"

# libcxx22's pkg is universal (QUEUE 371): it installs with no Rosetta, so before it is ensured below,
# and its updater carries an arm64 slice at 11.0 that runs natively.
lid=dev.mavergreen.clang.libcxx22
[ "$(pkgutil --pkg-info "$lid" | sed -n 's/^version: //p')" = "$version" ]
lupd='/Library/Application Support/Mavergreen/libcxx22-updater.app/Contents/MacOS/libcxx22-updater'
# llvm-lipo takes everything after -verify_arch as an arch, so the file comes first.
"$LIPO" "$lupd" -verify_arch x86_64 arm64
# llvm-otool ignores -arch (tests/libcxx-shape-test.sh), so read a thinned copy of the arm64 slice.
larm="$(mktemp "${TMPDIR:-/tmp}/libcxx22-updater-arm64.XXXXXX")"
"$LIPO" -thin arm64 "$lupd" -output "$larm"
larm_lc="$("$OTOOL" -l "$larm")"; printf "%s\n" "$larm_lc" | grep -A4 LC_BUILD_VERSION | grep -q "minos 11\\.0$"
# The linker signed the slice; the bundle has no resource seal, so the slice is checked by itself.
codesign --verify --verbose=2 "$larm"
"$OTOOL" -L "$larm" | sed '1d' | tee installed-libcxx-updater.deps
rm -f "$larm"
if grep -qiF '/usr/local/mavergreen/' installed-libcxx-updater.deps; then exit 1; fi
for l in libc++.1.dylib libc++abi.1.dylib; do
  "$LIPO" "/usr/local/mavergreen/libcxx22/lib/$l" -verify_arch x86_64 arm64
done

# Retain the cross compiler's x86_64 runtime checks. Failure to execute under
# Rosetta also fails this job, as it did for the cross build's coverage test.
if ! arch -x86_64 /usr/bin/true; then
  sudo -n softwareupdate --install-rosetta --agree-to-license
  arch -x86_64 /usr/bin/true
fi
sh tests/smoke-target.sh
for test in tbd-arch asm-sdk-version filecheck weak-bind-order reexport-referenced \
  catch-align arc-link own-cxxabi-link recaulk-libsystem-order recaulk-autolink \
  headerpad cxx-modules install-name-reexport otool-arch profile-runtime libcxx-runtime cxxabi-interop unused-cxxabi; do
  sh "tests/$test-test.sh"
done
REQUIRE_DARWIN_EXECUTION=1 sh tests/arm64-link-test.sh
# libcxx22's arm64 slice (QUEUE 371) runs natively here: the only arm64 runtime proof before publish.
LIBCXX_ARCH=arm64 LIBCXX_LIB=/usr/local/mavergreen/libcxx22/lib sh tests/libcxx-runtime-test.sh

updater='/Library/Application Support/Mavergreen/clang22-cross-updater.app/Contents/MacOS/clang22-cross-updater'
# Check the linker's Mach-O signature outside the bundle resource-seal context.
cp "$updater" "$signature_check/"
codesign --verify --verbose=2 "$signature_check/${updater##*/}"
"$OTOOL" -L "$updater" | sed '1d' | tee installed-updater.deps
if grep -qiF '/usr/local/mavergreen/' installed-updater.deps; then exit 1; fi
