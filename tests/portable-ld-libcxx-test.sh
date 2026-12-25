#!/bin/sh
# platform: host-agnostic -- runs build/write-portable-ld.sh's wrapper against a stand-in ld64.lld
# spec: build/write-portable-ld.sh -- libc++.a goes in load_hidden unless the link takes libc++ from a
#       dylib other than the system's (QUEUE 379); cxxabi-autolink.o always goes in, last.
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
own="$t/x y/lib"; sys="$t/MacOSX10.9.sdk"; root="$t/root"; st="$t/static"
mkdir -p "$own" "$sys/usr/lib" "$root/usr/lib" "$st" "$t/link"
: > "$own/libc++.1.dylib"; : > "$sys/usr/lib/libc++.tbd"; : > "$root/usr/lib/libc++.1.dylib"; : > "$st/libc++.a"
ln -s "$own/libc++.1.dylib" "$t/link/libc++.dylib"
# No libc++ named, or the system's: the private copy goes in.
check "$hidden" -o a.out main.o
check "$hidden" -o a.out main.o -lc++
check "$hidden" main.o /usr/lib/libc++.1.dylib
check "$hidden" main.o "$sys/usr/lib/libc++.1.dylib"
check "$hidden" -syslibroot "$root" main.o "$t/link/../root/usr/lib/libc++.1.dylib"
check "$hidden" main.o "-L$sys/usr/lib" -lc++
check "$hidden" main.o "-L$own" -lc++                    # libcxx22 has no libc++.dylib, so the SDK's
check "$hidden" main.o "-L$st" "-L$t/link" -lc++         # an archive found first
check "$hidden" main.o /opt/x/libc++.1.dylib.bak
# An option's value is not an input.
check "$hidden" -o out/libc++.1.dylib main.o
check "$hidden" -install_name @rpath/libc++.1.dylib -map x/libc++.1.dylib main.o
check "$hidden" main.o @absent/libc++.rsp
# Another libc++, however it is named: no private copy.
check "$plain" main.o "$own/libc++.1.dylib"
check "$plain" main.o libc++.1.dylib
check "$plain" main.o /dest/usr/lib/libc++.1.dylib
check "$plain" main.o "$t/link/libc++.dylib"
check "$plain" main.o -needed_library "$own/libc++.1.dylib"
check "$plain" main.o /usr/lib/libc++.1.dylib "$own/libc++.1.dylib"
check "$plain" main.o "-L$own" -lc++.1
check "$plain" main.o -lc++.1 -L "$own"
check "$plain" main.o "-L$own" -needed-lc++.1
check "$plain" main.o "-L$t/link" -lc++
printf '%s\n' main.o "$own/libc++.1.dylib" > "$t/own.list"
check "$plain" -filelist "$t/own.list"
printf '%s\n' main.o /usr/lib/libc++.1.dylib > "$t/sys.list"
check "$hidden" -filelist "$t/sys.list"
printf '%s\n' main.o libc++.1.dylib > "$t/dir.list"
check "$plain" -filelist "$t/dir.list,$own"
# clang writes a response file as one line of quoted arguments.
rsp() { f="$1"; shift; for a in "$@"; do printf '"%s" ' "$a"; done > "$f"; }
rsp "$t/a.rsp" -o a.out 'q\"\\.o' /usr/lib/libc++.1.dylib; check "$hidden" "@$t/a.rsp"
rsp "$t/b.rsp" 'q\"\\.o' /usr/lib/libc++.1.dylib "$own/libc++.1.dylib"; check "$plain" "@$t/b.rsp"
rsp "$t/c.rsp" -o x/libc++.1.dylib main.o; check "$hidden" "@$t/c.rsp"
rsp "$t/d.rsp" main.o "-L$own" -lc++.1; check "$plain" "@$t/d.rsp"
echo "PASS portable-ld-libcxx-test"
