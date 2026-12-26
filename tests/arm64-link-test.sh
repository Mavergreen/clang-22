#!/bin/sh
# platform: host-agnostic -- REQUIRE_DARWIN_EXECUTION=1 also runs the result on arm64 macOS
# SKIP (77) until a toolchain is staged. A program for arm64-apple-macos11.0 must link with no warning:
# the cfgs add librecaulk.a and the builtins to every link, so each must carry an
# arm64 slice; a link warned "has architecture x86_64 which is incompatible" without Recaulk's. Recaulk's holds
# the one back-fill arm64 needs, __cxa_init_primary_exception, which std::make_exception_ptr calls and macOS 11
# to 14 lack: a program that calls it links Recaulk's, and one that does not loads no member of it. The builtins' is the real compiler-rt,
# against the 11.3 SDK; without it @available's ___isPlatformVersionAtLeast failed to link.
#
#   TC=<toolchain prefix> [ARM64_SDK=<MacOSX11.3.sdk>] sh tests/arm64-link-test.sh
#   (default TC: the cross stage; default ARM64_SDK: shipyard's fetch_sdk.sh --arch arm64)
set -eu
if [ "${REQUIRE_DARWIN_EXECUTION:-0}" = 1 ] &&
   { [ "$(uname -s)" != Darwin ] || [ "$(uname -m)" != arm64 ]; }; then
  echo 'FAIL: arm64 smoke requires execution on an arm64 Mac' >&2
  exit 1
fi
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/.." && pwd)"
. "$ROOT/build/versions.sh"
TC="${TC:-$WORK/stage$CROSS_PREFIX}"
if [ ! -x "$TC/bin/clang" ]; then
  [ "${REQUIRE_DARWIN_EXECUTION:-0}" != 1 ] || { echo "FAIL: no arm64 toolchain at $TC" >&2; exit 1; }
  echo "not built -- skipping"; exit 77
fi
fail() { echo "FAIL: $*"; exit 1; }
"$TC/bin/clang" --print-targets 2>/dev/null | grep -qw aarch64 || fail "$TC/bin/clang cannot target arm64"
ARM64_SDK="${ARM64_SDK:-$(sh "$SHIPYARD_SCRIPTS/fetch_sdk.sh" --arch arm64)}"
[ -d "$ARM64_SDK" ] || fail "no arm64 SDK at '$ARM64_SDK'"
t="$(mktemp -d "${TMPDIR:-/tmp}/arm64-link.XXXXXX")"; trap 'rm -rf "$t"' EXIT

cat > "$t/main.c" <<'EOF'
int main(void) {
  if (__builtin_available(macOS 12.0, *)) return 0;
  return 1;
}
EOF
# -arch as rustc and the cc crate pass it; -fatal_warnings turns either wrong-arch archive into a failure.
"$TC/bin/clang" -arch arm64 -mmacosx-version-min=11.0 -isysroot "$ARM64_SDK" "$t/main.c" -o "$t/main" \
  -Wl,-fatal_warnings -Wl,-t > "$t/link.log" 2>&1 \
  || { cat "$t/link.log"; fail "an arm64 program using @available does not link cleanly"; }
archs="$("$TC/bin/llvm-lipo" -info "$t/main" | sed -n 's/.*: //p' | xargs)"
[ "$archs" = arm64 ] || fail "linked archs '$archs', want arm64"
grep -q 'libclang_rt\.osx\.a(os_version_check\.c\.o)' "$t/link.log" \
  || { cat "$t/link.log"; fail "___isPlatformVersionAtLeast did not come from the arm64 builtins"; }
! grep -q 'librecaulk[a-z-]*\.a(' "$t/link.log" || { cat "$t/link.log"; fail "an arm64 link that needs no back-fill loaded a Recaulk member"; }

# The 11.3 SDK's libc++abi lacks this name, so only Recaulk's slice can satisfy it. With -all_load too: every
# member of both cfg archives' arm64 slices links, each name once.
cat > "$t/mep.c" <<'EOF'
#include <stdlib.h>
void *__cxa_allocate_exception(size_t);
void __cxa_free_exception(void *);
void *__cxa_init_primary_exception(void *, void *, void (*)(void *));
extern void *_ZTIi;
int main(void) {
  void *e = __cxa_allocate_exception(sizeof(int));
  if (!__cxa_init_primary_exception(e, &_ZTIi, 0)) return 1;
  __cxa_free_exception(e);
  return 0;
}
EOF
for opt in '' -Wl,-all_load; do
  "$TC/bin/clang" -arch arm64 -mmacosx-version-min=11.0 -isysroot "$ARM64_SDK" "$t/mep.c" -lc++abi -o "$t/mep" \
    -Wl,-fatal_warnings $opt > "$t/mep.log" 2>&1 \
    || { cat "$t/mep.log"; fail "an arm64 program calling __cxa_init_primary_exception does not link${opt:+ with $opt}"; }
  "$TC/bin/llvm-nm" -gU "$t/mep" | grep -q ' ___cxa_init_primary_exception$' \
    || fail "__cxa_init_primary_exception${opt:+ with $opt} is not Recaulk's, linked in"
done
if [ "${REQUIRE_DARWIN_EXECUTION:-0}" = 1 ]; then
  # platform: guarded macOS-only call -- strict mode requires an arm64 Mac above.
  codesign --verify "$TC/bin/clang" "$t/main" || fail 'invalid arm64 code signature'
  for tool in dsymutil strip lipo; do
    [ "$("$TC/bin/clang" --print-prog-name="$tool")" -ef "$TC/bin/$tool" ] || fail "driver cannot find its $tool"
  done
  # platform: guarded macOS-only call -- strict mode requires an arm64 Mac above.
  major="$(sw_vers -productVersion | cut -d. -f1)"
  want=0
  [ "$major" -ge 12 ] || want=1
  actual=0
  "$t/main" || actual=$?
  [ "$actual" -eq "$want" ] || fail "arm64 availability probe exited $actual, expected $want"
  "$t/mep" || fail "the arm64 __cxa_init_primary_exception program exited $?"
  echo 'PASS: arm64 compiler and output executed on target'
fi
echo "PASS: arm64 links take the builtins' arm64 slice, and Recaulk's back-fill only when they need it"
