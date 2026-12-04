#!/bin/bash
set -euo pipefail
sw_vers
[ "$(uname -m)" = arm64 ]
id=dev.mavergreen.clang.clang22-cross
if pkgutil --pkg-info "$id" >/dev/null 2>&1; then echo "Existing receipt: $id" >&2; exit 1; fi
sudo -n installer -pkg deps/longboat-20261202.2.pkg -target /
sudo -n /usr/local/mavergreen/longboat/bin/longboat sdk install 10.9
sudo -n installer -pkg dist/mavericks-clang-22-cross-22.1.8-mavericks.37.pkg -target /
pkgutil --pkg-info "$id" | tee installed.receipt
grep -Fx 'version: 22.1.8-mavericks.37' installed.receipt
export TC=/usr/local/mavergreen/clang22-cross
export OTOOL="$TC/bin/llvm-otool" NM="$TC/bin/llvm-nm" LIPO="$TC/bin/llvm-lipo"
[ "$(cd "$TC/SDKs/MacOSX10.9.sdk" && pwd -P)" = /usr/local/mavergreen/sdk10-9/SDKs/MacOSX10.9.sdk ]
for binary in clang ld64.lld llvm-nm; do
  "$TC/bin/$binary" --version
  codesign --verify --verbose=2 "$TC/bin/$binary"
done
sh tests/smoke-target.sh
REQUIRE_DARWIN_EXECUTION=1 sh tests/arm64-link-test.sh
updater='/Library/Application Support/Mavergreen/clang22-cross-updater.app/Contents/MacOS/clang22-cross-updater'
# The linker signs the Mach-O. Inside the app, codesign also expects a bundle
# resource seal. Check the installed Mach-O in a temporary standalone copy.
signature_check="$(mktemp -d "${TMPDIR:-/tmp}/clang22-updater.XXXXXX")"
trap 'rm -rf "$signature_check"' EXIT
cp "$updater" "$signature_check/"
codesign --verify --verbose=2 "$signature_check/${updater##*/}"
"$OTOOL" -L "$updater" | sed '1d' | tee installed-updater.deps
if grep -iF '/usr/local/mavergreen/' installed-updater.deps; then exit 1; fi
