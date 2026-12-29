#!/bin/sh
# platform: host-agnostic
# Packages a fake install tree and checks the llvm22-dev ingredient tarball's exact contents,
# reproducibility and argument handling.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/.." && pwd)"
FIX="$HERE/fixtures/llvm-dev-stage"
PKG="$ROOT/build/package-llvm-dev.sh"
: "${SHIPYARD_SCRIPTS:=/usr/local/mavergreen/shipyard/share/cmake/MavericksShipyard/scripts}"; export SHIPYARD_SCRIPTS
SOURCE_DATE_EPOCH=1700000000; export SOURCE_DATE_EPOCH
T="$(mktemp -d "${TMPDIR:-/tmp}/llvm-dev-test.XXXXXX")"; trap 'rm -rf "$T"' EXIT
FULL="$(. "$ROOT/build/versions.sh" >/dev/null; echo "$PKG_VERSION")"
LLVMV="$(. "$ROOT/build/versions.sh" >/dev/null; echo "$LLVM_VERSION")"
fail() { echo "FAIL: $*" >&2; exit 1; }

[ -f "$PKG" ] || fail "build/package-llvm-dev.sh is missing"

sh "$PKG" "$FIX" darwin-arm64 "$T/a" >/dev/null
TB="$T/a/llvm22-dev-$FULL-darwin-arm64.tar.gz"
[ -f "$TB" ] || fail "no $TB"
tar -tzf "$TB" | LC_ALL=C sort > "$T/arm64.list"
cat > "$T/arm64.want" <<'WANT'
llvm22-dev/
llvm22-dev/BUILD-INFO
llvm22-dev/bin/
llvm22-dev/bin/llvm-config
llvm22-dev/include/
llvm22-dev/include/c++/
llvm22-dev/include/c++/v1/
llvm22-dev/include/c++/v1/vector
llvm22-dev/include/clang-c/
llvm22-dev/include/clang-c/Index.h
llvm22-dev/include/clang/
llvm22-dev/include/clang/Basic/
llvm22-dev/include/clang/Basic/Version.h
llvm22-dev/include/lld/
llvm22-dev/include/lld/Common/
llvm22-dev/include/lld/Common/Driver.h
llvm22-dev/include/llvm-c/
llvm22-dev/include/llvm-c/Core.h
llvm22-dev/include/llvm/
llvm22-dev/include/llvm/ADT/
llvm22-dev/include/llvm/ADT/StringRef.h
llvm22-dev/lib/
llvm22-dev/lib/cmake/
llvm22-dev/lib/cmake/clang/
llvm22-dev/lib/cmake/clang/ClangConfig.cmake
llvm22-dev/lib/cmake/lld/
llvm22-dev/lib/cmake/lld/LLDConfig.cmake
llvm22-dev/lib/cmake/llvm/
llvm22-dev/lib/cmake/llvm/LLVMConfig.cmake
llvm22-dev/lib/libLLVMCore.a
llvm22-dev/lib/libLLVMSupport.a
llvm22-dev/lib/libclangBasic.a
llvm22-dev/lib/libclangFrontend.a
llvm22-dev/lib/liblldCommon.a
llvm22-dev/lib/x86_64-apple-darwin/
llvm22-dev/lib/x86_64-apple-darwin/libc++.a
WANT
LC_ALL=C sort "$T/arm64.want" > "$T/arm64.want.s"
diff "$T/arm64.want.s" "$T/arm64.list" || fail "arm64 file list differs from the contract"
for absent in bin/clang bin/ld64.lld lib/libclang_rt.osx.a lib/libLLVM.dylib; do
  if grep -q "^llvm22-dev/$absent\$" "$T/arm64.list"; then fail "$absent must not be packaged"; fi
done
if grep -q 'libclang_rt' "$T/arm64.list"; then fail "compiler-rt leaked in"; fi
tar -xzOf "$TB" llvm22-dev/BUILD-INFO > "$T/info"
[ "$(cat "$T/info")" = "llvm=$LLVMV clang22=$FULL targets=AArch64;X86 arch=arm64 os=darwin" ] || fail "BUILD-INFO: $(cat "$T/info")"
tar -xzOf "$TB" llvm22-dev/lib/x86_64-apple-darwin/libc++.a | grep -q 'x86_64-apple-macos10.9/libc++.a' || fail "libc++.a not taken from the discovered runtime dir"

sh "$PKG" "$FIX" darwin-arm64 "$T/b" >/dev/null
cmp "$TB" "$T/b/llvm22-dev-$FULL-darwin-arm64.tar.gz" || fail "two builds of the same stage differ"

sh "$PKG" "$FIX" darwin-x86_64 "$T/x" >/dev/null
TX="$T/x/llvm22-dev-$FULL-darwin-x86_64.tar.gz"
[ -f "$TX" ] || fail "no $TX"
tar -tzf "$TX" > "$T/x.list"
if grep -q 'c++' "$T/x.list"; then fail "x86_64 tarball must carry no libc++"; fi
grep -q '^llvm22-dev/bin/llvm-config$' "$T/x.list" || fail "x86_64 tarball lacks llvm-config"
tar -xzOf "$TX" llvm22-dev/BUILD-INFO | grep -qx "llvm=$LLVMV clang22=$FULL targets=AArch64;X86 arch=x86_64 os=darwin" || fail "x86_64 BUILD-INFO"

sh "$PKG" "$FIX" linux-x86_64 "$T/l" >/dev/null
TL="$T/l/llvm22-dev-$FULL-linux-x86_64.tar.gz"
[ -f "$TL" ] || fail "no $TL"
tar -tzf "$TL" > "$T/l.list"
if grep -q 'c++' "$T/l.list"; then fail "linux-x86_64 tarball must carry no libc++"; fi
grep -q '^llvm22-dev/lib/cmake/llvm/LLVMConfig.cmake$' "$T/l.list" || fail "linux-x86_64 tarball lacks LLVMConfig.cmake"
tar -xzOf "$TL" llvm22-dev/BUILD-INFO | grep -qx "llvm=$LLVMV clang22=$FULL targets=AArch64;X86 arch=x86_64 os=linux" || fail "linux-x86_64 BUILD-INFO"

for bad in ppc arm64 x86_64 linux-arm64; do
  rc=0; sh "$PKG" "$FIX" "$bad" "$T/p" >/dev/null 2>&1 || rc=$?
  [ "$rc" = 2 ] || fail "unknown platform $bad exited $rc, wanted 2"
done

# missing_lib_group_fails / missing_cmake_dir_fails / targets_from_llvmconfig
for case_ in "lib/libLLVMCore.a lib/libLLVMSupport.a:libLLVM" "lib/libclangBasic.a lib/libclangFrontend.a:libclang*" "lib/liblldCommon.a:liblld" "lib/cmake/clang:cmake/clang" "include/lld:include/lld"; do
  rm -rf "$T/inc"; cp -R "$FIX" "$T/inc"
  for g in ${case_%%:*}; do rm -rf "$T/inc/$g"; done
  rc=0; sh "$PKG" "$T/inc" darwin-arm64 "$T/i" >"$T/i.out" 2>&1 || rc=$?
  [ "$rc" = 1 ] || fail "incomplete stage (${case_%%:*}) exited $rc, wanted 1"
  grep -q "${case_%%:*}" "$T/i.out" 2>/dev/null || grep -q "missing" "$T/i.out" || fail "no diagnosis for ${case_%%:*}"
done
rm -rf "$T/inc"; cp -R "$FIX" "$T/inc"; sed '/LLVM_TARGETS_TO_BUILD/d' "$FIX/lib/cmake/llvm/LLVMConfig.cmake" > "$T/inc/lib/cmake/llvm/LLVMConfig.cmake"
rc=0; sh "$PKG" "$T/inc" darwin-arm64 "$T/i" >/dev/null 2>&1 || rc=$?
[ "$rc" = 1 ] || fail "stage without LLVM_TARGETS_TO_BUILD exited $rc, wanted 1"

# A split stage forwards headers and tools by relative links. They must become
# real files inside the archive, including llvm-config's host runtime.
mkdir "$T/split"
cp -R "$FIX" "$T/split/clang22"
stage=$T/split/clang22
llvm=$T/split/llvm22
mkdir -p "$llvm/bin" "$llvm/include" "$llvm/lib/cmake" "$T/split/libcxx22/lib/x86_64-unknown-linux-gnu"
mv "$stage"/lib/libLLVM*.a "$llvm/lib/"
mv "$stage/lib/cmake/llvm" "$llvm/lib/cmake/"
mv "$stage/bin/llvm-config" "$llvm/bin/"
ln -s ../../llvm22/bin/llvm-config "$stage/bin/llvm-config"
for h in llvm llvm-c; do
  mv "$stage/include/$h" "$llvm/include/"
  ln -s "../../llvm22/include/$h" "$stage/include/$h"
done
for lib in libc++ libc++abi; do
  echo "$lib" > "$T/split/libcxx22/lib/$lib.1.dylib"
  echo "$lib" > "$T/split/libcxx22/lib/x86_64-unknown-linux-gnu/$lib.so.1"
done
cat > "$T/lipo" <<'LIPO'
#!/bin/sh
set -eu
if [ "$1" = -info ]; then
  printf "Non-fat file: %s is architecture: " "$2"
  case "$2" in */arm64-apple-darwin/*) echo arm64 ;; *) echo x86_64 ;; esac
  exit 0
fi
[ "$2" = -thin ] && [ "$3" = arm64 ] && [ "$4" = -output ] || exit 1
cp "$1" "$5"
echo "$3" >> "$5"
LIPO
chmod +x "$T/lipo"
linux=$llvm/x86_64-unknown-linux-gnu
mkdir "$linux"
cp -R "$llvm/bin" "$llvm/lib" "$llvm/include" "$linux/"
if sh "$PKG" "$stage" linux-x86_64 "$T/invalid" "$llvm" > "$T/error" 2>&1; then
  fail "accepted Darwin LLVM in Linux archive"
fi
grep -q x86_64-unknown-linux-gnu "$T/error" || fail "expected Linux prefix diagnosis"
mkdir -p "$T/candidate/libcxx22/lib"
cp -R "$llvm" "$T/candidate/llvm22"
for lib in libc++ libc++abi; do
  echo "candidate $lib" > "$T/candidate/libcxx22/lib/$lib.1.dylib"
done
for platform in linux-x86_64 darwin-arm64; do
  prefix=$T/candidate/llvm22
  if [ "$platform" = linux-x86_64 ]; then prefix=$linux; fi
  LLVM_LIPO="$T/lipo" sh "$PKG" "$stage" "$platform" "$T/out" "$prefix" >/dev/null
  mkdir "$T/$platform"
  tar xzf "$T/out/llvm22-dev-$FULL-$platform.tar.gz" -C "$T/$platform"
  tree=$T/$platform/llvm22-dev
  [ -z "$(find "$tree" -type l -print)" ] || fail "split archive retained sibling links"
  for path in bin/llvm-config include/llvm-c/Core.h include/llvm/ADT/StringRef.h lib/libLLVMCore.a lib/cmake/llvm/LLVMConfig.cmake; do
    [ -f "$tree/$path" ] || fail "missing $path"
  done
  [ -x "$tree/bin/llvm-config" ] || fail "llvm-config lost execute permission"
done
grep -q arm64 "$tree/lib/libLLVMCore.a" || fail "universal LLVM library was not thinned"
for lib in libc++ libc++abi; do
  grep -Fxq "candidate $lib" "$tree/lib/$lib.1.dylib" || fail "wrong Darwin $lib input"
  [ -f "$T/linux-x86_64/llvm22-dev/lib/$lib.so.1" ] || fail "missing Linux $lib"
done
ln -s "$llvm/include/llvm-c/Core.h" "$stage/include/clang-c/escape.h"
if sh "$PKG" "$stage" linux-x86_64 "$T/invalid" "$linux" > "$T/error" 2>&1; then
  fail "archive accepted a link outside the payload"
fi
grep -q 'external or dangling' "$T/error" || fail "missing archive link diagnosis"
unlink "$stage/include/clang-c/escape.h"
mv "$stage/lib/x86_64-apple-macos10.9/libc++.a" "$T/target.a"
if LLVM_LIPO="$T/lipo" sh "$PKG" "$stage" darwin-arm64 "$T/invalid" "$llvm" > "$T/error" 2>&1; then
  fail "missing target runtime accepted"
fi
grep -q 'no libc++.a' "$T/error" || fail "expected missing target runtime diagnosis"

mkdir "$stage/lib/arm64-apple-darwin"
cp "$T/target.a" "$stage/lib/arm64-apple-darwin/libc++.a"
for problem in wrong-arch ambiguous; do
  if LLVM_LIPO="$T/lipo" sh "$PKG" "$stage" darwin-arm64 "$T/invalid" "$llvm" > "$T/error" 2>&1; then
    fail "accepted $problem target libc++.a"
  fi
  grep -q 'one x86_64 libc++.a' "$T/error" || fail "expected target architecture diagnosis"
  cp "$T/target.a" "$stage/lib/x86_64-apple-macos10.9/libc++.a"
done

echo "PASS llvm-dev-tarball-test"
