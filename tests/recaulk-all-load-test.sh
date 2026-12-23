#!/bin/sh
# platform: host-agnostic -- links anywhere; runs nothing it links
# SKIP (77) until a toolchain is staged. Under the default cfgs a program links with -Wl,-all_load and with -ObjC:
# librecaulk-libsystem.a ahead and librecaulk-rest.a at the tail share no member, so loading every member of both
# defines each name once. When the cfgs named librecaulk.a beside a librecaulk-libsystem.a holding copies of its
# members, -all_load failed with 20 duplicate symbols (llvm22's libLLVM.dylib, 2026-12-23).
#
#   TC=<toolchain prefix> sh tests/recaulk-all-load-test.sh     (default: the cross stage)
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/.." && pwd)"
. "$ROOT/build/versions.sh"
: "${SHIPYARD_SCRIPTS:?need shipyard}"
TC="${TC:-$WORK/stage$CROSS_PREFIX}"
[ -x "$TC/bin/clang" ] || { echo "not built -- skipping"; exit 77; }
t="$(mktemp -d "${TMPDIR:-/tmp}/recaulk-all-load.XXXXXX")"; trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

if [ ! -e "$TC/SDKs/MacOSX10.9.sdk" ]; then
  SDK="$(sh "$SHIPYARD_SCRIPTS/fetch_sdk.sh")"
  [ -d "$SDK" ] || fail "10.9 SDK not found: '$SDK'"
  [ ! -L "$TC/SDKs" ] || rm -f "$TC/SDKs"
  mkdir -p "$TC/SDKs"; ln -sfn "$SDK" "$TC/SDKs/MacOSX10.9.sdk"
fi

printf 'int main(void) { return 0; }\n' > "$t/m.c"
"$TC/bin/clang" -c "$t/m.c" -o "$t/m.o"
for drv in clang clang++; do
  for opt in -Wl,-all_load -ObjC; do
    "$TC/bin/$drv" "$opt" "$t/m.o" -o "$t/m" > "$t/log" 2>&1 \
      || fail "$drv $opt: the default cfg's link failed: $(grep -m3 -e error -e duplicate "$t/log" | tr '\n' ' ')"
  done
done
echo "PASS: -Wl,-all_load and -ObjC link under both default cfgs"
