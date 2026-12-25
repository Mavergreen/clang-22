#!/bin/sh
# platform: host-agnostic -- runs build/write-portable-ld.sh's wrapper against a stand-in ld64.lld
# spec: build/write-portable-ld.sh -- libc++.a goes in load_hidden unless the link names a libc++.1.dylib
#       other than the system's (QUEUE 379); cxxabi-autolink.o always goes in, last.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/.." && pwd)"
fail() { echo "FAIL: portable-ld-libcxx: $*"; exit 1; }
t="$(mktemp -d "${TMPDIR:-/tmp}/portable-ld.XXXXXX")"; trap 'rm -rf "$t"' EXIT
mkdir -p "$t/tc/bin" "$t/tc/lib/rt" "$t/x y"
sh "$ROOT/build/write-portable-ld.sh" lib/rt "$t/tc/bin/portable-ld"
printf '#!/bin/sh\nfor a in "$@"; do printf "%%s\\n" "$a"; done\n' > "$t/tc/bin/ld64.lld"; chmod +x "$t/tc/bin/ld64.lld"
RT="$(cd "$t/tc/bin" && pwd)/../lib/rt"
hidden="-load_hidden
$RT/libc++.a
$RT/cxxabi-autolink.o"
plain="$RT/cxxabi-autolink.o"
check() { # WANT_TAIL ARGS...
  want="$1"; shift
  got="$("$t/tc/bin/portable-ld" "$@")"
  args="$(printf '%s\n' "$@")"
  [ "$got" = "$args
$want" ] || fail "portable-ld $*:
$got"
}
check "$hidden" -o a.out main.o
check "$hidden" -o a.out main.o /usr/lib/libc++.1.dylib
check "$hidden" -o a.out main.o -lc++
check "$hidden" -o a.out main.o /opt/x/libc++.1.dylib.bak
check "$plain" -o a.out main.o /usr/local/mavergreen/libcxx22/lib/libc++.1.dylib
check "$plain" -o a.out main.o "$t/x y/libc++.1.dylib"
check "$plain" -o a.out main.o libc++.1.dylib
printf '%s\n' -o a.out main.o /usr/lib/libc++.1.dylib > "$t/sys.rsp"
check "$hidden" "@$t/sys.rsp"
printf '%s\n' -o a.out main.o '"/usr/local/mavergreen/libcxx22/lib/libc++.1.dylib"' > "$t/own.rsp"
check "$plain" "@$t/own.rsp"
check "$hidden" "@$t/absent.rsp"
echo "PASS portable-ld-libcxx-test"
