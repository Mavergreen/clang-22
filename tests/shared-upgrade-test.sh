#!/bin/sh
# platform: host-agnostic
# spec: build/shared-host.md -- use Shipyard's resolver and generated preinstall on disposable volumes.
# No system installer, launch agent or Sparkle feed is invoked.
set -eu
R="$(cd "$(dirname "$0")/.." && pwd)"
. "$R/build/msc.sh"
S=$SHIPYARD_SCRIPTS
w="$(mktemp -d "${TMPDIR:-/tmp}/clang-upgrade.XXXXXX")"
trap 'rm -rf "$w"' EXIT
export SOURCE_DATE_EPOCH=1700000000 INSTALL_PRODUCTS_HOST=mac SHIPYARD_FETCH_TRIES=1
export MAVERGREEN_RELEASES="file://$w/releases" MAVERGREEN_PKG_CACHE="$w/downloads"
STEVEDORE="$(sh "$S/fetch_stevedore.sh")"; export STEVEDORE
base="$(cat "$R/UPSTREAM_VERSION")-mavericks"
VER="$base.53"; llvm="$base.5"; CLANG_LINE=22; HERE="$R/build"
vol="$w/volume"; mg="$vol/usr/local/mavergreen"
export CLANG22_SPLIT_ROOT="$w/input"
mkdir -p "$mg/sdk10-9/SDKs/MacOSX10.9.sdk" "$mg/clang22/bin" "$CLANG22_SPLIT_ROOT"
echo '{}' > "$mg/sdk10-9/SDKs/MacOSX10.9.sdk/SDKSettings.json"
echo old > "$mg/clang22/bin/clang"
sh "$S/render-manifest.sh" --stage "$vol" --product sdk10-9 --name sdk --version 10.9
sh "$S/render-manifest.sh" --stage "$vol" --product clang22 --name clang --version "$base.52"
echo "$VER $llvm $VER" > "$CLANG22_SPLIT_ROOT/siblings"
fail() { echo "FAIL: $*" >&2; exit 1; }
release() {
  name=$1; v=$2; shift 2
  repo="$(sh "$S/product-name.sh" repo "$name")"
  id="$(sh "$S/product-name.sh" identifier "$name")"
  rel="$w/releases/Mavergreen/$repo/releases/download/$v"
  st="$w/$name"
  tree="$st/usr/local/mavergreen/$name"
  mkdir -p "$tree/lib" "$tree/bin" "$rel"
  case "$name" in
    llvm22)
      echo library > "$tree/lib/libLLVM.dylib"
      for tool in llvm-nm llvm-lipo llvm-otool llvm-strings; do
        echo tool > "$tree/bin/$tool"; chmod +x "$tree/bin/$tool"
      done ;;
    libcxx22)
      echo runtime > "$tree/lib/libc++.1.dylib"
      echo abi > "$tree/lib/libc++abi.1.dylib" ;;
    clang22)
      echo new > "$tree/bin/clang"
      . "$HERE/clang-manifest-args.sh"
      set -- "$@" --preflight-hook "$HERE/split-preflight.sh" ;;
  esac
  if [ "$name" != clang22 ]; then set -- --product "$name" --version "$v" --name "$name" "$@"; fi
  sh "$S/stage_product.sh" --stage "$st" --scripts-out "$w/scripts-$name" "$@"
  if [ "$name" != clang22 ]; then cp -Rp "$tree" "$CLANG22_SPLIT_ROOT/"; fi
  sh "$S/build_component_pkg.sh" --root "$st" --scripts "$w/scripts-$name" --identifier "$id" \
    --version "$v" --install-location / --out "$w/$name.pkg" >/dev/null
  cat > "$w/$name.xml" <<XML
<installer-gui-script minSpecVersion="1">
  <pkg-ref id="$id" version="$v">$name.pkg</pkg-ref>
  <choices-outline><line choice="$id"/></choices-outline>
  <choice id="$id"><pkg-ref id="$id"/></choice>
</installer-gui-script>
XML
  "$STEVEDORE" product --distribution "$w/$name.xml" --package "$w/$name.pkg" --mtime 1700000000 --out "$rel/$name.pkg" >/dev/null
  printf '<rss><channel><item>\n<enclosure url="https://github.com/Mavergreen/%s/releases/download/%s/%s.pkg" type="application/octet-stream" length="1" />\n</item></channel></rss>\n' \
    "$repo" "$v" "$name" > "$rel/$name.xml"
  (cd "$rel" && shasum -a 256 "$name.pkg" "$name.xml" >> SHA256SUMS) || exit 1
  echo "$v" > "$rel/../../latest"
}
plan() { sh "$S/install-products.sh" --root "$vol" --dry-run "clang22@$VER"; }
refused() {
  if sh "$w/scripts-clang22/preinstall" x x "$vol" > "$w/refused" 2>&1; then fail "accepted $1"; fi
  grep -q "$1" "$w/refused" || { cat "$w/refused"; fail "refusal missed $1"; }
  grep -qx old "$mg/clang22/bin/clang" || fail 'lost old compiler'
}
release libcxx22 "$VER"
release llvm22 "$llvm" --requires "libcxx22>=$base.52"
release clang22 "$VER"
refused libcxx22
grep -q llvm22 "$w/refused" || fail 'both missing products must be reported'
plan > "$w/plan"
printf 'keep sdk10-9 10.9\ninstall libcxx22 %s\ninstall llvm22 %s\ninstall clang22 %s\n' "$VER" "$llvm" "$VER" | cmp - "$w/plan"
broken="$w/releases/Mavergreen/llvm-22/releases/download/$llvm/llvm22.pkg"
mv "$broken" "$broken.good"; echo incomplete > "$broken"
if MAVERGREEN_PKG_CACHE="$w/fresh" plan > "$w/bad" 2>&1; then fail 'accepted incomplete LLVM'; fi
grep -qx old "$mg/clang22/bin/clang"
mv "$broken.good" "$broken"
cp -Rp "$CLANG22_SPLIT_ROOT/libcxx22" "$mg/"
refused llvm22
cp -Rp "$CLANG22_SPLIT_ROOT/llvm22" "$mg/"
mv "$mg/llvm22/lib/libLLVM.dylib" "$w/saved"
refused libLLVM
mv "$w/saved" "$mg/llvm22/lib/libLLVM.dylib"
sh "$S/render-manifest.sh" --stage "$vol" --product llvm22 --name llvm --version "$base.4"
refused 'or newer'
sh "$S/render-manifest.sh" --stage "$vol" --product llvm22 --name llvm --version "$base.6"
sh "$S/render-manifest.sh" --stage "$vol" --product libcxx22 --name libcxx --version "$base.54"
plan > "$w/newer"
grep -qx "keep llvm22 $base.6" "$w/newer"
grep -qx "keep libcxx22 $base.54" "$w/newer"
cp -Rp "$mg/clang22" "$w/before"
sh "$w/scripts-clang22/preinstall" x x "$vol"
test ! -e "$mg/clang22"
# Simulate interruption after preinstall, before extraction. Only our backup can restore this.
cp -Rp "$w/before" "$mg/clang22"
diff -r "$w/before" "$mg/clang22"
sh "$w/scripts-clang22/preinstall" x x "$vol"
sh "$S/pkg_read.sh" payload "$rel/clang22.pkg" dev.mavergreen.clang.clang22 "$vol"
grep -qx new "$mg/clang22/bin/clang"
echo 'PASS: dependency resolution, refusal before removal, manual rollback, and retry'
