#!/bin/sh
# platform: host-agnostic -- builds libcxx22's universal Sparkle updater with shipyard's build_updater.sh.
#   usage: build-libcxx-updater.sh OUT_DIR
#          Writes OUT_DIR/libcxx<line>-updater.app: x86_64 at 10.9 and arm64 at 11.0, merged, so the pkg
#          (--host-arch x86_64,arm64, QUEUE 371) installs and updates on Apple Silicon with no Rosetta.
#          The clang22 that builds it is this repo's bootstrap pin, components/clang22.
set -eu
[ $# -eq 1 ] || { echo 'usage: build-libcxx-updater.sh OUT_DIR' >&2; exit 2; }
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"; export REPO_ROOT
. "$REPO_ROOT/build/versions.sh"
VER="${PKG_VERSION:?}"   # versions.sh: VERSION, which release.yml writes from version-check's tag
P="libcxx$CLANG_LINE"
# No icon: the standard macOS app icon, on purpose (updater/ICON-CREDIT.txt).
app="$(sh "${SHIPYARD_SCRIPTS:?}/build_updater.sh" --product "$P" \
  --display-name "Mavericks libc++ $CLANG_LINE" \
  --confirm-title "Mavericks libc++ $CLANG_LINE updated" \
  --confirm-body "The C++ runtime in /usr/local/mavergreen/$P was updated." \
  --pubkey "$REPO_ROOT/updater/ed25519_key.pub" --version "$VER" \
  --clang22-pin "$REPO_ROOT/components/clang22" --arch x86_64 --arch arm64 --generic-icon \
  --log-prefix MavLibcxxUpdater --relaunch-marker /tmp/.mavericks-libcxx-updater-relaunched \
  --out-dir "$1")"

# Discard the binary's own path. A dependency on a product being updated would
# make the updater unable to replace that product.
exe="$app/Contents/MacOS/$P-updater"
for a in x86_64 arm64; do
  # llvm-otool ignores -arch (tests/libcxx-shape-test.sh), so read a thinned copy.
  "${LIPO:?}" -thin "$a" "$exe" -output "$1/updater-$a"
  "${OTOOL:?}" -L "$1/updater-$a" | sed '1d' > "$1/updater-$a.deps"; rm -f "$1/updater-$a"
  cat "$1/updater-$a.deps"
  if grep -qiF '/usr/local/mavergreen/' "$1/updater-$a.deps"; then
    echo "FAIL: the $a $P-updater links an installed product" >&2; exit 1
  fi
done
echo "$app"
