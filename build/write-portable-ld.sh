#!/bin/sh
# platform: host-agnostic -- writes a POSIX sh wrapper; runs where build-cross.sh runs
#   usage: write-portable-ld.sh RTREL OUT
#          Writes OUT, the cfg's --ld-path: the real ld64.lld beside it, then the x86_64 libc++ (RTREL,
#          relative to the toolchain prefix) appended LAST, load_hidden, then cxxabi-autolink.o.
#          A link that names a libc++.1.dylib other than the system's (libcxx22's, by path; also inside a
#          response file) takes libc++ from it and gets no private copy beside it: two libc++ in one image
#          crashed iostream on 10.9 (QUEUE 379). tests/portable-ld-libcxx-test.sh holds both cases.
set -eu
[ $# -eq 2 ] || { echo 'usage: write-portable-ld.sh RTREL OUT' >&2; exit 2; }
printf '%s\n' '#!/bin/sh' \
  'DIR="$(cd "$(dirname "$0")" && pwd)"' \
  'RT="$DIR/../'"$1"'"' \
  'hidden=1' \
  'for a in "$@"; do' \
  '  case "$a" in' \
  '    /usr/lib/libc++.1.dylib) ;;' \
  '    libc++.1.dylib|*/libc++.1.dylib) hidden= ;;' \
  '    @*) [ -f "${a#@}" ] && grep '"'"'libc++\.1\.dylib'"'"' "${a#@}" | grep -qv '"'"'/usr/lib/libc++\.1\.dylib'"'"' && hidden= ;;' \
  '  esac' \
  'done' \
  '[ -z "$hidden" ] || set -- "$@" -load_hidden "$RT/libc++.a"' \
  'exec "$DIR/ld64.lld" "$@" "$RT/cxxabi-autolink.o"' \
  > "$2"
chmod +x "$2"
