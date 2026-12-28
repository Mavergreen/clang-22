#!/bin/sh
# platform: host-agnostic
# spec: build/shared-host.md -- verify a split Linux host without running the binaries.
set -eu
[ "$(uname -s)" = Linux ] || { echo 'SKIP: ELF fixtures require Linux'; exit 77; }
root="$(cd "$(dirname "$0")/.." && pwd)"
audit="$root/build/verify-linux-host.sh"
work="$(mktemp -d "${TMPDIR:-/tmp}/split-elf.XXXXXX")"
trap 'rm -rf "$work"' EXIT
cd "$work"
t=x86_64-unknown-linux-gnu
llvm=llvm22/$t/lib
runtime=libcxx22/lib/$t
mkdir -p clang22/bin clang22/lib "$llvm" "$runtime"
echo 'int value(void) { return 42; }' > value.c
echo 'extern int value(void); int main(void) { return value() != 42; }' > main.c
so=libLLVM.so.22.1
cc -shared -fPIC value.c -Wl,-soname,"$so" -o "$llvm/$so"
cc -shared -fPIC value.c -Wl,-soname,libc++.so.1 -o "$runtime/libc++.so.1"
cc -shared -fPIC value.c -Wl,-soname,libc++abi.so.1 -o "$runtime/libc++abi.so.1"
cc -shared -fPIC value.c -Wl,-soname,libclang-cpp.so.22.1 -o clang22/lib/libclang-cpp.so.22.1
cc -shared -fPIC value.c -Wl,-soname,libLTO.so -o "$llvm/libLTO.so"
for lib in "$so" libLTO.so; do ln -s "../../$llvm/$lib" "clang22/lib/$lib"; done
for lib in libc++.so.1 libc++abi.so.1; do ln -s "../../$runtime/$lib" "clang22/lib/$lib"; done
link() { cc main.c "$llvm/$so" -Wl,-rpath,"$1" -o clang22/bin/clang; }
reject() {
  if sh "$audit" --siblings "$PWD" > out 2>&1; then echo "FAIL: accepted $1"; exit 1; fi
  grep -F "$2" out || { cat out; exit 1; }
}
paths='$ORIGIN/../lib:$ORIGIN/../../llvm22/'"$t"'/lib:$ORIGIN/../../libcxx22/lib/'"$t"
link "$paths"
sh "$audit" --siblings "$PWD"
if sh "$audit" "$PWD/clang22"; then echo 'FAIL: legacy audit accepted a split prefix'; exit 1; fi
cp "$llvm/$so" clang22/lib/libc.so.6
reject 'system library shadow' libc.so.6
mv clang22/lib/libc.so.6 discard
mv clang22/bin/clang tool
ln -s ../../tool clang22/bin/clang
reject 'driver outside audit' 'clang driver'
unlink clang22/bin/clang
mv tool clang22/bin/clang
link '$ORIGIN/missing/../../../llvm22/'"$t"'/lib'
reject 'missing component in search path' 'missing'
link '$ORIGIN/../../libcxx22/lib/'"$t"
reject 'unreachable library' "$so"
link "$paths"
unlink "clang22/lib/$so"
reject 'missing libLTO forwarder' "$so"
cp "$llvm/$so" "clang22/lib/$so"
reject 'shadow copy' "$so"
mv "clang22/lib/$so" spare
ln -s "../../$llvm/$so" "clang22/lib/$so"
mv "$llvm/$so" actual
ln -s ../../../actual "$llvm/$so"
reject 'escaped provider' "$so"
mv -f actual "$llvm/$so"
echo fake > "$llvm/$so"
reject 'non-ELF provider' "$so"
mv spare "$llvm/$so"
link "$paths:/usr/local/lib"
reject 'absolute search path' '/usr/local/lib'
link "$paths"
echo 'extern unsigned arc4random(void); unsigned newer(void) { return arc4random(); }' > newer.c
if cc -shared -fPIC newer.c -Wl,-z,defs -o "$runtime/libc++abi.so.1" 2>/dev/null; then
  reject 'glibc above the floor in a sibling' GLIBC_2.36
fi
echo 'PASS: Linux sibling layout and ABI'
