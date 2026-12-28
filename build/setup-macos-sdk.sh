#!/bin/sh
# platform: macOS-only -- shipped as bin/setup-sdk in the standalone Mac archives; plain sh, runs on 10.9
#   usage: setup-sdk [SDK]
#          Wires a Mac OS X 10.9 SDK into this toolchain, which clang.cfg finds at
#          <toolchain>/SDKs/MacOSX10.9.sdk. SDK is a MacOSX10.9.sdk directory: shipyard's fetch_sdk.sh
#          prints the pinned one's path. With no SDK, the one the sdk10-9 product installs is used.
#          The Linux archive's setup-sdk does the same (build/setup-linux-sdk.py). The pkgs need no
#          setup: they link SDKs to the sdk10-9 product's.
set -eu
usage() { echo 'usage: setup-sdk [SDK] -- SDK is a MacOSX10.9.sdk directory (shipyard fetch_sdk.sh prints the pinned one)' >&2; exit 2; }
[ $# -le 1 ] || usage
case "${1:-}" in -*) usage ;; esac
SDK="${1:-/usr/local/mavergreen/sdk10-9/SDKs/MacOSX10.9.sdk}"
[ -d "$SDK" ] || { echo "setup-sdk: no SDK at $SDK -- give a MacOSX10.9.sdk directory" >&2; exit 1; }
SDK="$(cd "$SDK" && pwd -P)"
grep -A1 '<key>Version</key>' "$SDK/SDKSettings.plist" 2>/dev/null | grep -q '<string>10\.9</string>' \
  && [ -e "$SDK/usr/lib/libSystem.dylib" ] \
  || { echo "setup-sdk: $SDK is not a Mac OS X 10.9 SDK (SDKSettings.plist Version 10.9 and usr/lib/libSystem.dylib)" >&2; exit 1; }
here="$(cd "$(dirname "$0")/.." && pwd -P)"
# The split archive exposes bin/setup-sdk as a link to its compiler sibling.
case "$(readlink "$0" 2>/dev/null || :)" in
  ../clang22/bin/setup-sdk) here="$here/clang22" ;;
  ../clang22-cross/bin/setup-sdk) here="$here/clang22-cross" ;;
esac
link="$here/SDKs/MacOSX10.9.sdk"
if [ -L "$link" ] && [ "$(cd "$link" 2>/dev/null && pwd -P)" = "$SDK" ]; then echo "$link"; exit 0; fi
# platform: an SDKs that links to an SDK product (the pkgs, fetch_clang22.sh) is already set up: a
#           second setup is a no-op, as long as that product holds a 10.9 SDK.
if [ -L "$here/SDKs" ]; then
  if grep -A1 '<key>Version</key>' "$link/SDKSettings.plist" 2>/dev/null | grep -q '<string>10\.9</string>' \
     && [ -e "$link/usr/lib/libSystem.dylib" ]; then echo "$link"; exit 0; fi
  echo "setup-sdk: $here/SDKs links to $(readlink "$here/SDKs"), which holds no Mac OS X 10.9 SDK" >&2; exit 1
fi
[ ! -e "$link" ] || [ -L "$link" ] || { echo "setup-sdk: refusing to replace the SDK directory $link" >&2; exit 1; }
mkdir -p "$here/SDKs"
# platform: -n replaces an existing link to a directory instead of following it into the directory
ln -sfn "$SDK" "$link"
echo "$link"
