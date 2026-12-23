#!/bin/sh
# platform: host-agnostic -- CI's collect job runs it (python3 writes the archive), never a 10.9 build
#   usage: package-libcxx-linux.sh DIST PART_TGZ
#          Writes libcxx22's Linux archive, DIST/libcxx<line>-VERSION-linux-x86_64.tar.gz: the libcxx<line>
#          pkg's tree (its mavergreen.plist and the Darwin dylibs, a host-agnostic payload) at
#          opt/mavergreen/libcxx<line>/, with the Linux part build-libcxx-linux.sh packed (PART_TGZ) laid
#          over it. On Linux, install-products.sh installs this archive in place of the pkg's payload, so
#          the archive keeps everything the pkg's tree has. A part path the tree already has is refused.
#          VERSION is the pkg's own. Checks the result with tests/libcxx-linux-test.sh when CLANG22 is set.
set -eu
[ $# -eq 2 ] || { echo 'usage: package-libcxx-linux.sh DIST PART_TGZ' >&2; exit 2; }
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/versions.sh" >/dev/null
: "${SHIPYARD_SCRIPTS:?need shipyard}"
die() { echo "package-libcxx-linux: $*" >&2; exit 1; }
DIST="$(cd "$1" && pwd)"; PART="$2"
P="libcxx${CLANG_LINE}"
set -- "$DIST/$P"-*.pkg; [ $# -eq 1 ] && [ -f "$1" ] || die "want exactly one $P-*.pkg in $DIST, found: $*"
pkg="$1"
[ -f "$PART" ] || die "no Linux part at $PART"
VER="$(sh "$SHIPYARD_SCRIPTS/pkg_read.sh" plist "$pkg" version)" || die "cannot read the version of $pkg"
t="$(mktemp -d "${TMPDIR:-/tmp}/libcxx-linux-pack.XXXXXX")"; trap 'rm -rf "$t"' EXIT
sh "$SHIPYARD_SCRIPTS/pkg_read.sh" payload "$pkg" "$LIBCXX_IDENTIFIER" "$t/x" "./usr/local/mavergreen/$P/*" \
  || die "cannot unpack usr/local/mavergreen/$P from $pkg"
tree="$t/root/opt/mavergreen/$P"; mkdir -p "${tree%/*}"
mv "$t/x/usr/local/mavergreen/$P" "$tree" || die "$pkg holds no usr/local/mavergreen/$P"
for f in mavergreen.plist lib/libc++.1.dylib lib/libc++abi.1.dylib; do
  [ -f "$tree/$f" ] || die "$pkg's tree has no $f"
done
mkdir "$t/part"; tar -xzf "$PART" -C "$t/part"
(cd "$t/part" && find . ! -type d) > "$t/part-files" || die "cannot list the Linux part"
while IFS= read -r f; do
  [ ! -e "$tree/$f" ] && [ ! -h "$tree/$f" ] || die "the Linux part's $f is already in $pkg's tree"
done < "$t/part-files"
cp -R "$t/part/." "$tree/"
find "$tree" -type d -exec chmod 0755 {} +
chmod 0755 "$tree/lib/x86_64-unknown-linux-gnu/"*.so.*
out="$DIST/$P-$VER-linux-x86_64.tar.gz"
PYTHONDONTWRITEBYTECODE=1 python3 -c 'import sys; from pathlib import Path; sys.path.insert(0, sys.argv[1]); from package import write_archive
write_archive(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]))' \
  "$HERE/linux" "$t/root" "$tree" "$t/out.tar.gz"
mv "$t/out.tar.gz" "$out"
if [ -n "${CLANG22:-}" ]; then
  mkdir "$t/check"; tar -xzf "$out" -C "$t/check"
  sh "$REPO_ROOT/tests/libcxx-linux-test.sh" "$t/check/opt/mavergreen/$P" "$CLANG22"
fi
echo "built $out"
