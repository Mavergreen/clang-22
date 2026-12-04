#!/bin/bash
# Build and package a diagnostic candidate on a fresh Linux runner.
set -euo pipefail
arch=$1
export REPO_ROOT=$PWD MAVERICKS_ROOT=$PWD
export MAVERICKS_WORK="$RUNNER_TEMP/mav-work" DIST="$PWD/dist"
mkdir -p "$MAVERICKS_WORK" "$DIST"
printf '22.1.8-mavericks.37\n' > VERSION
. build/versions.sh
[ "$LLVM_VERSION" = 22.1.8 ]
[ "$RECAULK_VERSION" = 20261201.1 ]
[ "$(cat components/longboat/version)" = 20261202.2 ]

bootstrap=clang22-22.1.8-mavericks.37-linux-x86_64.tar.gz
archive="$RUNNER_TEMP/$bootstrap"
. "$SHIPYARD_SCRIPTS/mavericks_fetch.sh"
shipyard_curl "https://github.com/Mavergreen/clang-22/releases/download/22.1.8-mavericks.37/$bootstrap" "$archive"
printf '%s  %s\n' 033b2939df63be33680ce776ff9ed3c94bea770b12bcc4b1f09323d92deb6d26 "$archive" | sha256sum -c -
boot="$RUNNER_TEMP/clang-bootstrap"
mkdir "$boot"
tar -xf "$archive" -C "$boot"
rm "$archive"
export CLANG22_LINUX_BOOTSTRAP="$boot/opt/mavergreen/clang22"
tools="$CLANG22_LINUX_BOOTSTRAP/bin"
export OTOOL="$tools/llvm-otool" NM="$tools/llvm-nm" LIPO="$tools/llvm-lipo"
export MAVERICKS_SDK_CACHE="$RUNNER_TEMP/mavericks-sdk"

updater() {
  local variant=$1 target=$2
  cmake -G Ninja -S . -B "$RUNNER_TEMP/updater-$variant" \
    -DCLANG_VARIANT="$variant" -DMAVERICKS_ALLOW_GENERIC_ICON=ON \
    -DMAVERICKS_CLANG22="$CLANG22_LINUX_BOOTSTRAP" \
    -DCMAKE_TOOLCHAIN_FILE="$MavericksShipyard_DIR/MavericksToolchain.cmake"
  cmake --build "$RUNNER_TEMP/updater-$variant" --target "$target"
  UPD_APP="$RUNNER_TEMP/updater-$variant/$target.app"
  export UPD_APP
  "$OTOOL" -L "$UPD_APP/Contents/MacOS/$target" | sed '1d' | tee "$RUNNER_TEMP/$target.deps"
  if grep -iF '/usr/local/mavergreen/' "$RUNNER_TEMP/$target.deps"; then
    echo "FAIL: updater links an installed product" >&2
    exit 1
  fi
}

case "$arch" in
arm64)
  sh build/build-cross.sh
  sh build/build-libcxx.sh
  sh tests/libcxx-shape-test.sh
  sh build/verify-relocatable.sh "$MAVERICKS_WORK/stage$CROSS_PREFIX"
  sh build/export-target.sh "$MAVERICKS_WORK/stage$CROSS_PREFIX" "$MAVERICKS_WORK/target-export"
  sh build/package-llvm-dev.sh "$MAVERICKS_WORK/stage$CROSS_PREFIX" arm64 "$DIST"
  # The native Linux leg needs the target payload and a verified source handoff.
  # Preserve executability and relative links in the tar, including the cross driver alias.
  tar -I 'zstd -T2 -3' -cf "$RUNNER_TEMP/clang-stage.tar.zst" -C "$MAVERICKS_WORK" \
    stage target-export "llvm-project-$LLVM_VERSION.src.tar.xz" "llvm-project-$LLVM_VERSION.src.tar.xz.sig"
  subset="$RUNNER_TEMP/libcxxabi-src"
  mkdir "$subset"
  src="llvm-project-$LLVM_VERSION.src"
  tar -xJf "$MAVERICKS_WORK/$src.tar.xz" -C "$subset" "$src/libcxxabi" "$src/libcxx/test/support" "$src/libcxx/src/include"
  tar -cf "$DIST/libcxxabi-tests.tar" -C "$subset/$src" libcxxabi libcxx
  # These compiler outputs have already been staged. Reclaim their build trees before packaging.
  rm -rf "$MAVERICKS_WORK/llvm-build" "$MAVERICKS_WORK/native-tblgen-build"
  updater cross clang22-cross-updater
  sh build/package-cross-pkg.sh
  updater libcxx libcxx22-updater
  sh build/package-libcxx-pkg.sh
  ;;
x86_64)
  tar --zstd -xf "$RUNNER_TEMP/handoff/clang-stage.tar.zst" -C "$MAVERICKS_WORK"
  sh build/target-manifest.sh verify "$MAVERICKS_WORK/target-export"
  tb="$MAVERICKS_WORK/llvm-project-$LLVM_VERSION.src.tar.xz"
  export GNUPGHOME
  GNUPGHOME="$(mktemp -d "$RUNNER_TEMP/clang-gpg.XXXXXX")"
  gpg --batch --import keys/llvm-release.asc
  gpg --batch --verify "$tb.sig" "$tb"
  tar -xf "$tb" -C "$MAVERICKS_WORK"
  sh build/build-native.sh
  sh build/verify-relocatable.sh "$MAVERICKS_WORK/stage-native$NATIVE_PREFIX"
  sh build/package-llvm-dev.sh "$MAVERICKS_WORK/stage-native$NATIVE_PREFIX" x86_64 "$DIST"
  rm -rf "$MAVERICKS_WORK/native-build" "$MAVERICKS_WORK/native-tblgen-build"
  updater native clang22-updater
  sh build/package-native-pkg.sh
  ;;
*) echo "Unsupported build architecture: $arch" >&2; exit 2 ;;
esac
(
  cd "$DIST"
  sha256sum ./*.pkg ./*.tar.gz > "SHA256SUMS-$arch"
  cat "SHA256SUMS-$arch"
)
