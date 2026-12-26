#!/bin/sh
# platform: macOS-only -- pkgbuild, productbuild and PlistBuddy build and read the two archives
set -eu
R="$(cd "$(dirname "$0")/.." && pwd)"
: "${SHIPYARD_SCRIPTS:=$R/../mavergreen-shipyard/scripts}"
[ -f "$SHIPYARD_SCRIPTS/stage_product.sh" ] || { echo "no shipyard with stage_product.sh at $SHIPYARD_SCRIPTS -- skipping" >&2; exit 77; }
command -v pkgbuild >/dev/null 2>&1 || { echo "no pkgbuild -- skipping" >&2; exit 77; }
export SHIPYARD_SCRIPTS
W="$(mktemp -d "${TMPDIR:-/tmp}/package-manifest.XXXXXX")"
keep=""; [ ! -f "$R/VERSION" ] || keep=yes
trap 'rm -rf "$W"; [ -n "$keep" ] || rm -f "$R/VERSION"' EXIT
fail() { echo "FAIL: $1"; exit 1; }
export MAVERICKS_WORK="$W/work" DIST="$W/dist" UPD_APP=""
. "$R/build/versions.sh"
mk() { mkdir -p "$(dirname "$1")"; printf '#!/bin/sh\n' > "$1"; chmod 755 "$1"; }
for t in "$WORK/stage-native$NATIVE_PREFIX" "$WORK/stage$CROSS_PREFIX"; do
  for f in bin/clang "bin/clang-$CLANG_LINE" bin/clang++ bin/clang.cfg bin/clang++.cfg bin/portable-ld bin/llvm-ar bin/strip bin/lipo; do mk "$t/$f"; done
  mkdir -p "$t/SDKs" "$t/share/man/man1"; : > "$t/share/man/man1/scan-build.1"
done
sh "$R/build/package-native-pkg.sh" > "$W/native.log" 2>&1 || { cat "$W/native.log"; fail "the native archive must package from a staged tree"; }
sh "$R/build/package-cross-pkg.sh" > "$W/cross.log" 2>&1 || { cat "$W/cross.log"; fail "the cross archive must package from a staged tree"; }
L="libcxx$CLANG_LINE"
mk_lib() { mkdir -p "$(dirname "$1")"; printf 'placeholder\n' > "$1"; }
# Staged somewhere other than the default: the pkg must carry what LIBCXX_STAGE names, not $WORK/stage-libcxx.
LS="$W/elsewhere$LIBCXX_PREFIX"
mk_lib "$LS/lib/libc++.1.dylib"
mk_lib "$LS/lib/libc++abi.1.dylib"
LIBCXX_STAGE="$LS" sh "$R/build/package-libcxx-pkg.sh" > "$W/libcxx.log" 2>&1 || { cat "$W/libcxx.log"; fail "the libcxx archive must package from a staged tree"; }
VER="$(ls "$DIST"/mavericks-clang-*-native-*.pkg | sed -n "s|.*/mavericks-clang-$CLANG_LINE-native-\(.*\)\.pkg|\1|p")"
[ -f "$DIST/$L-$VER.pkg" ] || fail "no $L-$VER.pkg in dist"
[ "$(ls "$DIST"/libcxx*.pkg | wc -l | tr -d ' ')" = 1 ] || fail "$L-$VER.pkg is the only libcxx pkg"
LX="$W/x-libcxx"; pkgutil --expand "$DIST/$L-$VER.pkg" "$LX"
[ "$(sed -n 's/.*<line choice="\([^"]*\)".*/\1/p' "$LX/Distribution" | grep -v '^default$' | head -1)" = dev.mavergreen.base ] \
  || fail "$L: the base component comes first"
grep -q 'os-version min="10.9.5"' "$LX/Distribution" || fail "$L: the floor is 10.9.5"
LV="$W/vol-libcxx"; mkdir -p "$LV"
for comp in "$LX"/*.pkg; do (cd "$LV" && gzip -dc "$comp/Payload" | cpio -id --quiet); done
for d in libc++.1.dylib libc++abi.1.dylib; do
  cmp -s "$LS/lib/$d" "$LV$LIBCXX_PREFIX/lib/$d" || fail "$L's payload carries the staged lib/$d"
done
lpb() { /usr/libexec/PlistBuddy -c "Print :$1" "$LV/usr/local/mavergreen/$L/mavergreen.plist"; }
[ "$(lpb group)/$(lpb line)/$(lpb identifier)" = "libcxx/$CLANG_LINE/$LIBCXX_IDENTIFIER" ] \
  || fail "$L manifest: group libcxx, line $CLANG_LINE, identifier $LIBCXX_IDENTIFIER"
PRE="$LX/libcxx$CLANG_LINE-component.pkg/Scripts/preinstall"
[ -f "$PRE" ] || fail "$L's component carries a preinstall (so the no-requirement check below is not vacuous)"
if grep -qi 'requires' "$PRE"; then fail "$L's preinstall carries no requirement refusal"; fi
LMG() { sh "$SHIPYARD_SCRIPTS/mavergreen.sh" --root "$LV" "$@"; }
LMG link "$L" || fail "linking $L must succeed"
LMG check || fail "a box with only $L must pass mavergreen check"
if find "$LV/usr/local/mavergreen" -type l | while read -r l; do readlink "$l"; done | grep -q "\.\./$L/"; then
  fail "$L exports nothing into the farm"
fi
for k in llvm recaulk target; do
  a="$(sed -n "s/^$k=//p" "$DIST/build-info-libcxx.txt")"; b="$(sed -n "s/^$k=//p" "$DIST/build-info-native.txt")"
  [ -n "$a" ] && [ "$a" = "$b" ] || fail "build-info-libcxx.txt's $k agrees with the native record"
done
V="$W/vol"; mkdir -p "$V"
for p in "$DIST"/mavericks-clang-*-native-*.pkg "$DIST"/mavericks-clang-*-cross-*.pkg; do
  [ -f "$p" ] || fail "no archive at $p"
  x="$W/x-$(basename "$p")"; pkgutil --expand "$p" "$x"
  [ "$(sed -n 's/.*<line choice="\([^"]*\)".*/\1/p' "$x/Distribution" | grep -v '^default$' | head -1)" = dev.mavergreen.base ] \
    || fail "$(basename "$p"): the base component comes first"
  for comp in "$x"/*.pkg; do (cd "$V" && gzip -dc "$comp/Payload" | cpio -id --quiet); done
  if grep -q 'var/clang' "$x"/mavericks-clang-*-component.pkg/Scripts/postinstall; then
    fail "$(basename "$p"): the postinstall creates no var/ SDKs directory; Longboat's sdk10-9 holds the SDK"
  fi
  pre="$(ls "$x"/mavericks-clang-*-component.pkg/Scripts/preinstall)"
  E="$W/empty-vol-$(basename "$p")"; mkdir -p "$E"
  # The toolchains need the SDK, not Longboat itself: they require Longboat's sdk10-9, which
  # `longboat sdk install 10.9` installs, and a volume with Longboat but no SDK is refused.
  mkdir -p "$E/usr/local/mavergreen/longboat"; : > "$E/usr/local/mavergreen/longboat/mavergreen.plist"
  if sh "$pre" x x "$E" > "$W/pre.out" 2>&1; then fail "$(basename "$p"): the preinstall refuses a volume without Longboat's sdk10-9"; fi
  grep -q 'sdk10-9.*longboat' "$W/pre.out" || { cat "$W/pre.out"; fail "$(basename "$p"): the refusal names sdk10-9 and where Longboat is"; }
  mkdir -p "$E/usr/local/mavergreen/sdk10-9"; : > "$E/usr/local/mavergreen/sdk10-9/mavergreen.plist"
  sh "$pre" x x "$E" > "$W/pre.out" 2>&1 || { cat "$W/pre.out"; fail "$(basename "$p"): the preinstall proceeds once sdk10-9 is installed"; }
done
grep -q 'os-version min="11.0"' "$W"/x-mavericks-clang-*-cross-*.pkg/Distribution || fail "the cross archive's floor is 11.0 (R3)"
N="clang$CLANG_LINE"; X="clang$CLANG_LINE-cross"
[ "$(readlink "$V/usr/local/mavergreen/$N/SDKs")" = "../sdk10-9/SDKs" ] || fail "the native tree's SDKs is a link into Longboat's sdk10-9, where the pinned SDK is installed"
[ "$(readlink "$V/usr/local/mavergreen/$X/SDKs")" = "../sdk10-9/SDKs" ] || fail "the cross tree's SDKs is a link into Longboat's sdk10-9 too"
pb() { /usr/libexec/PlistBuddy -c "Print :$2" "$V/usr/local/mavergreen/$1/mavergreen.plist"; }
[ "$(pb "$N" group)/$(pb "$N" line)" = "clang/$CLANG_LINE" ] || fail "$N is group clang, line $CLANG_LINE"
[ "$(pb "$X" group)/$(pb "$X" line)" = "clang/$CLANG_LINE-cross" ] || fail "$X is group clang, line $CLANG_LINE-cross"
MG() { sh "$SHIPYARD_SCRIPTS/mavergreen.sh" --root "$V" "$@"; }
MG link "$N" || fail "linking the native toolchain must succeed"
MG link "$X" || fail "linking the cross toolchain beside the native one must succeed"
MG check || fail "a box with both toolchains installed must pass mavergreen check"
F="$V/usr/local/mavergreen"
[ "$(MG select clang)" = "$N" ] || fail "the first member installed keeps the selection; installing the second never takes it"
[ "$(readlink "$F/bin/clang")" = "../$N/bin/clang" ] || fail "bare clang belongs to the selected member, the native toolchain"
[ "$(readlink "$F/bin/clang-$CLANG_LINE")" = "../$N/bin/clang" ] || fail "clang-$CLANG_LINE is the native driver, not the real binary bin/clang-$CLANG_LINE"
[ "$(readlink "$F/bin/clang-$CLANG_LINE-cross")" = "../$X/bin/clang" ] || fail "clang-$CLANG_LINE-cross is the cross driver, selected or not"
[ "$(readlink "$F/share/man/man1/scan-build-$CLANG_LINE.1")" = "../../../$N/share/man/man1/scan-build.1" ] || fail "scan-build's manpage is exported with its line"
MG select clang "$X" || fail "select must move the clang group to the cross toolchain"
[ "$(readlink "$F/bin/clang")" = "../$X/bin/clang" ] && [ "$(readlink "$F/bin/llvm-ar")" = "../$X/bin/llvm-ar" ] \
  || fail "after select, every bare name belongs to the cross toolchain"
[ "$(readlink "$F/bin/clang-$CLANG_LINE")" = "../$N/bin/clang" ] \
  || fail "select must leave clang-$CLANG_LINE on the native driver (R4 excludes the cross tree's real bin/clang-$CLANG_LINE; Task A6 refuses the takeover anyway)"
MG check || fail "mavergreen check must stay clean after select"
for gone in "clang.cfg-$CLANG_LINE" "portable-ld-$CLANG_LINE" "clang-$CLANG_LINE-$CLANG_LINE" "clang-$CLANG_LINE-$CLANG_LINE-cross" clang.cfg portable-ld "clang.cfg-$CLANG_LINE-cross" "portable-ld-$CLANG_LINE-cross" strip lipo "strip-$CLANG_LINE" "lipo-$CLANG_LINE" "strip-$CLANG_LINE-cross" "lipo-$CLANG_LINE-cross" setup-sdk "setup-sdk-$CLANG_LINE" "setup-sdk-$CLANG_LINE-cross"; do
  [ ! -e "$F/bin/$gone" ] && [ ! -L "$F/bin/$gone" ] || fail "$gone must not be exported"
done
# Archive first: each toolchain's standalone archive is published beside its pkg, carrying bin/setup-sdk
# and no SDKs link, manifest or updater; the pkg's tree is the archive's plus the SDKs link.
for a in "$N-$VER-macos-x86_64" "$X-$VER-macos-arm64"; do
  [ -f "$DIST/$a.tar.gz" ] || fail "no standalone archive $a.tar.gz in dist"
  tar -tzf "$DIST/$a.tar.gz" > "$W/$a.list"
  top="${a%-macos-*}"
  grep -qx "$top/bin/setup-sdk" "$W/$a.list" || fail "$a carries bin/setup-sdk"
  if grep -E "^$top/(SDKs|mavergreen\.plist)(/|\$)" "$W/$a.list"; then fail "$a carries no SDKs link and no manifest"; fi
  if grep -v "^$top/" "$W/$a.list" | grep -q .; then fail "$a has one top directory, $top/"; fi
done
tar -tzf "$DIST/$L-$VER-macos-universal.tar.gz" | sort > "$W/lx.list"
printf '%s\n' "$L-$VER/" "$L-$VER/lib/" "$L-$VER/lib/libc++.1.dylib" "$L-$VER/lib/libc++abi.1.dylib" | sort > "$W/lx.want"
sed 's|/$||' "$W/lx.list" > "$W/lx.a"; sed 's|/$||' "$W/lx.want" > "$W/lx.b"
cmp -s "$W/lx.a" "$W/lx.b" || { diff "$W/lx.b" "$W/lx.a"; fail "$L's standalone archive is the pkg's tree, the two dylibs alone"; }
[ -x "$V/usr/local/mavergreen/$N/bin/setup-sdk" ] || fail "the native pkg's tree is the archive's, setup-sdk included"
echo "PASS: package-manifest"
