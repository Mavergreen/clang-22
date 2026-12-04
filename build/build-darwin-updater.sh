#!/bin/sh
# platform: host-agnostic -- builds a clang updater using the Linux-hosted Darwin compiler in CI.
set -eu
variant=$1
target=$2
out=$3
shipyard-cmake -G Ninja -S . -B "$out" \
  -DCLANG_VARIANT="$variant" -DMAVERICKS_ALLOW_GENERIC_ICON=ON \
  -DMAVERICKS_CLANG22="${CLANG22_LINUX_BOOTSTRAP:?}" \
  -DCMAKE_TOOLCHAIN_FILE="${MavericksShipyard_DIR:?}/MavericksToolchain.cmake"
shipyard-cmake --build "$out" --target "$target"

# Discard the binary's own path. A dependency on a product being updated would
# make the updater unable to replace that product.
"${OTOOL:?}" -L "$out/$target.app/Contents/MacOS/$target" > "$out/updater.otool"
cat "$out/updater.otool"
sed '1d' "$out/updater.otool" > "$out/updater.deps"
if grep -qiF '/usr/local/mavergreen/' "$out/updater.deps"; then
  echo "FAIL: $target links an installed product" >&2
  exit 1
fi
