#!/bin/sh
# platform: host-agnostic -- writes a POSIX sh wrapper; runs where build-cross.sh runs
#   usage: write-portable-ld.sh RTREL OUT
#          Writes OUT, the cfg's --ld-path: the real ld64.lld beside it, then the x86_64 libc++ (RTREL,
#          relative to the toolchain prefix) appended LAST, load_hidden, then cxxabi-autolink.o.
#          A link that takes libc++ from a dylib other than the system's (libcxx22's) gets no private copy
#          beside it: two libc++ in one image crashed iostream on 10.9 (QUEUE 379). The dylib counts
#          however it is named: a path, -l found under -L, a -filelist, or clang's response file. An
#          option's value (-o, -install_name) names no input. The system's is the one in /usr/lib, in the
#          -syslibroot's or in an SDK's. tests/portable-ld-libcxx-test.sh holds the cases.
set -eu
[ $# -eq 2 ] || { echo 'usage: write-portable-ld.sh RTREL OUT' >&2; exit 2; }
{
  printf '%s\n' '#!/bin/sh' 'DIR="$(cd "$(dirname "$0")" && pwd)"' 'RT="$DIR/../'"$1"'"'
  cat <<'LD'
# Prints the link's libc++ inputs and where they are looked for: "R root", "L dir", "l name", "P path".
inputs() {
  printf '%s\n' "$@" | awk '
    function lib(p) { return p ~ /(^|\/)libc\+\+(\.1(\.0)?)?\.(dylib|tbd)$/ }
    function arg(a) {
      if (want == "skip") { want = ""; return }
      if (want == "R" || want == "L") { print want " " a; want = ""; return }
      if (want == "list") { want = ""; list(a); return }
      if (a == "-syslibroot") want = "R"
      else if (a == "-L") want = "L"
      else if (a == "-filelist") want = "list"
      else if (a ~ /^-(o|install_name|dylib_install_name|final_output|map|rpath|dependency_info|object_path_lto|umbrella|executable_path|bundle_loader)$/) want = "skip"
      else if (a ~ /^-L/) print "L " substr(a, 3)
      else if (a ~ /^-((needed|weak|reexport|upward)-)?lc\+\+(\.1(\.0)?)?$/) { sub(/^.*lc/, "c", a); print "l " a }
      else if (lib(a)) print "P " a
    }
    function list(f,   p, d) {
      if (match(f, /,[^,]*$/)) { d = substr(f, RSTART + 1) "/"; f = substr(f, 1, RSTART - 1) }
      while ((getline p < f) > 0) if (lib(p)) print "P " d p
      close(f)
    }
    # clang writes every argument as "...", all on one line, with \" and \\ escaped.
    function response(f,   s, n, q, i, w, k, j, inq, tok, found) {
      while ((getline s < f) > 0) {
        found = 1; n = split(s, q, "\""); inq = 0; tok = ""
        for (i = 1; i <= n; i++) {
          if (!inq) { k = split(q[i], w, /[ \t]+/); for (j = 1; j <= k; j++) if (w[j] != "") arg(w[j]); inq = 1; continue }
          tok = tok q[i]
          if (match(q[i], /\\+$/) && RLENGTH % 2) { tok = substr(tok, 1, length(tok) - 1) "\""; continue }
          gsub(/\\\\/, "\\", tok); arg(tok); tok = ""; inq = 0
        }
      }
      close(f); return found
    }
    { if ($0 ~ /^@/ && response(substr($0, 2))) next; arg($0) }'
}
# A libc++ in /usr/lib, the syslibroot or an SDK is the system's.
system() {
  case "$1" in /usr/lib/*|*.sdk/usr/lib/*) return 0 ;; esac
  [ -n "$root" ] && [ "$(dirname "$1")" -ef "$root/usr/lib" ]
}
own_libcxx() {
  found="$(inputs "$@")"
  root="$(printf '%s\n' "$found" | sed -n 's/^R //p' | tail -n 1)"
  printf '%s\n' "$found" | sed -n 's/^P //p' | { while IFS= read -r p; do system "$p" || exit 0; done; exit 1; } && return 0
  for n in $(printf '%s\n' "$found" | sed -n 's/^l //p'); do
    # The first directory holding the library wins, as in ld64.lld; none means the SDK's.
    printf '%s\n' "$found" | sed -n 's/^L //p' | {
      while IFS= read -r d; do
        for e in tbd dylib a; do
          [ -f "$d/lib$n.$e" ] || continue
          [ "$e" != a ] && ! system "$d/lib$n.$e"; exit
        done
      done
      exit 1
    } && return 0
  done
  return 1
}
hidden=1
case " $*" in *c++*|*-filelist*|*' @'*) if own_libcxx "$@"; then hidden=; fi ;; esac
[ -z "$hidden" ] || set -- "$@" -load_hidden "$RT/libc++.a"
exec "$DIR/ld64.lld" "$@" "$RT/cxxabi-autolink.o"
LD
} > "$2"
chmod +x "$2"
