#!/bin/sh
# platform: host-agnostic
#   usage: package-llvm-dev.sh STAGE_PREFIX PLATFORM OUTDIR [LLVM_PREFIX]
#          Packs the LLVM/clang/lld static libraries, headers, cmake modules and llvm-config out of
#          an installed clang-22 stage (the directory a build's `DESTDIR=... ninja install` leaves
#          at the product prefix) as OUTDIR/llvm22-dev-<FULL_VERSION>-<PLATFORM>.tar.gz, for
#          products that link LLVM statically. PLATFORM is darwin-x86_64 (build-native.sh's stage),
#          darwin-arm64 (build-cross.sh's stage, which also carries the x86_64/10.9 libc++.a and its
#          headers) or linux-x86_64 (build-linux-dev.sh's stage, built against libc++).
#          The archive is byte-reproducible: sorted entries, uid/gid 0, every mtime
#          $SOURCE_DATE_EPOCH (shipyard's source-date-epoch.sh). It is written by python3's
#          tarfile because bsdtar and GNU tar spell owner and mtime overrides differently, so it
#          runs only in CI, where python3 is available. It refuses a stage missing any library
#          group, cmake module or include directory.
set -eu
[ $# -eq 3 ] || [ $# -eq 4 ] || { echo 'usage: package-llvm-dev.sh STAGE_PREFIX PLATFORM OUTDIR [LLVM_PREFIX]' >&2; exit 2; }
STAGE="$1"; PLATFORM="$2"; OUT="$3"; LLVM_PREFIX=${4-"$1"}
[ -d "$LLVM_PREFIX/lib" ] || { echo "invalid LLVM prefix: $LLVM_PREFIX" >&2; exit 1; }
case "$PLATFORM" in
  darwin-x86_64|darwin-arm64|linux-x86_64) : ;;
  *) echo "package-llvm-dev: unknown PLATFORM '$PLATFORM' (darwin-x86_64, darwin-arm64 or linux-x86_64)" >&2; exit 2 ;;
esac
OS="${PLATFORM%%-*}"; ARCH="${PLATFORM#*-}"
[ -d "$STAGE/lib" ] || { echo "package-llvm-dev: no lib/ under $STAGE -- run the build first" >&2; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/versions.sh"
: "${SHIPYARD_SCRIPTS:?need shipyard}"
EPOCH="$(sh "$SHIPYARD_SCRIPTS/source-date-epoch.sh")"
NAME="llvm22-dev-$PKG_VERSION-$PLATFORM"

W="$(mktemp -d "${TMPDIR:-/tmp}/llvm-dev.XXXXXX")"; trap 'rm -rf "$W"' EXIT
D="$W/llvm22-dev"; mkdir -p "$D/lib" "$D/include" "$D/bin"
missing=""
nllvm=0; nclang=0; nlld=0
# Split builds use the published LLVM prefix directly. Never copy a forwarding
# symlink from clang22 into a standalone development archive.
split=no
if [ "$#" = 4 ]; then split=yes; fi
if [ "$split" = yes ] && [ "$OS" = linux ] &&
   [ "$(basename "$(cd "$LLVM_PREFIX" && pwd -P)")" != x86_64-unknown-linux-gnu ]; then
  echo "package-llvm-dev: use the x86_64-unknown-linux-gnu LLVM prefix on Linux" >&2
  exit 1
fi
copy_llvm() {
  if [ "$split" = yes ] && [ "$OS" = darwin ]; then
    "${LLVM_LIPO:-llvm-lipo}" "$1" -thin "$ARCH" -output "$2"
  else
    cp -P "$1" "$2"
  fi
}
for f in "$LLVM_PREFIX"/lib/libLLVM*.a "$STAGE"/lib/libclang*.a "$STAGE"/lib/liblld*.a; do
  case "$f" in */libclang_rt*) continue ;; esac
  [ -f "$f" ] || continue
  case "$f" in
    */libLLVM*) nllvm=$((nllvm + 1)); copy_llvm "$f" "$D/lib/${f##*/}"; continue ;;
    */libclang*) nclang=$((nclang + 1)) ;;
    */liblld*) nlld=$((nlld + 1)) ;;
  esac
  cp -P "$f" "$D/lib/"
done
[ "$nllvm" -gt 0 ] || missing="$missing lib/libLLVM*.a"
[ "$nclang" -gt 0 ] || missing="$missing lib/libclang*.a"
[ "$nlld" -gt 0 ] || missing="$missing lib/liblld*.a"
mkdir -p "$D/lib/cmake"
for m in llvm clang lld; do
  prefix=$STAGE
  if [ "$m" = llvm ]; then prefix=$LLVM_PREFIX; fi
  if [ -d "$prefix/lib/cmake/$m" ]; then cp -RP "$prefix/lib/cmake/$m" "$D/lib/cmake/"; else missing="$missing lib/cmake/$m"; fi
done
for h in llvm llvm-c clang clang-c lld; do
  case "$h" in llvm|llvm-c) prefix=$LLVM_PREFIX ;; *) prefix=$STAGE ;; esac
  if [ -d "$prefix/include/$h" ]; then cp -RP "$prefix/include/$h" "$D/include/"; else missing="$missing include/$h"; fi
done
[ -f "$LLVM_PREFIX/bin/llvm-config" ] || missing="$missing bin/llvm-config"
[ -z "$missing" ] || { echo "package-llvm-dev: $STAGE is incomplete, missing:$missing" >&2; exit 1; }
copy_llvm "$LLVM_PREFIX/bin/llvm-config" "$D/bin/llvm-config"
if [ "$split" = yes ]; then
  [ ! -L "$D/bin/llvm-config" ] || { echo "expected a regular llvm-config" >&2; exit 1; }
  chmod 755 "$D/bin/llvm-config"
  # spec: tests/llvm-dev-tarball-test.sh -- the Mac package inputs pair
  #       LLVM with this release's runtime. The build stage holds the bootstrap.
  if [ "$OS" = darwin ]; then
    runtime=$LLVM_PREFIX/../libcxx22/lib
  else
    runtime=$STAGE/../libcxx22/lib
  fi
  for lib in libc++ libc++abi; do
    if [ "$OS" = darwin ]; then
      copy_llvm "$runtime/$lib.1.dylib" "$D/lib/$lib.1.dylib"
    else
      cp "$runtime/x86_64-unknown-linux-gnu/$lib.so.1" "$D/lib/"
    fi
  done
fi
TARGETS="$(sed -n 's/^set(LLVM_TARGETS_TO_BUILD \(.*\))[[:space:]]*$/\1/p' "$LLVM_PREFIX/lib/cmake/llvm/LLVMConfig.cmake" | head -1)"
[ -n "$TARGETS" ] || { echo "package-llvm-dev: no set(LLVM_TARGETS_TO_BUILD ...) in $LLVM_PREFIX/lib/cmake/llvm/LLVMConfig.cmake" >&2; exit 1; }

if [ "$PLATFORM" = darwin-arm64 ]; then
  archives="$(find "$STAGE/lib" -name 'libc++.a' -print | LC_ALL=C sort)"
  RT="$(printf '%s\n' "$archives" | head -1)"
  [ -n "$RT" ] || { echo "package-llvm-dev: no libc++.a under $STAGE/lib -- did the runtimes build run?" >&2; exit 1; }
  if [ "$split" = yes ]; then
    if [ "$RT" != "$archives" ] || [ "$("${LLVM_LIPO:-llvm-lipo}" -info "$RT" | sed -n 's/.*: //p' | xargs)" != x86_64 ]; then
      echo "package-llvm-dev: expected exactly one x86_64 libc++.a under $STAGE/lib" >&2
      exit 1
    fi
  fi
  [ -d "$STAGE/include/c++/v1" ] || { echo "package-llvm-dev: no libc++ headers at $STAGE/include/c++/v1" >&2; exit 1; }
  mkdir -p "$D/lib/x86_64-apple-darwin" "$D/include/c++"
  cp -P "$RT" "$D/lib/x86_64-apple-darwin/libc++.a"
  cp -RP "$STAGE/include/c++/v1" "$D/include/c++/"
fi

printf 'llvm=%s clang22=%s targets=%s arch=%s os=%s\n' "$LLVM_VERSION" "$PKG_VERSION" "$TARGETS" "$ARCH" "$OS" > "$D/BUILD-INFO"

mkdir -p "$OUT"
python3 -I - "$W" "$OUT/$NAME.tar.gz" "$EPOCH" <<'PY'
import gzip, os, sys, tarfile
work, dest, epoch = sys.argv[1], sys.argv[2], int(sys.argv[3])
names = []
for top, dirs, files in os.walk(os.path.join(work, 'llvm22-dev')):
    names.extend(os.path.join(top, n) for n in dirs + files)
names.append(os.path.join(work, 'llvm22-dev'))
root = os.path.realpath(os.path.join(work, 'llvm22-dev'))
for path in names:
    if os.path.islink(path) and (os.path.isabs(os.readlink(path)) or not os.path.exists(path)
                               or os.path.commonpath([root, os.path.realpath(path)]) != root):
        sys.exit(f"package-llvm-dev: external or dangling link: {path}")
tmp = dest + '.part'
with open(tmp, 'wb') as raw, gzip.GzipFile(filename='', fileobj=raw, mode='wb', mtime=epoch) as z, tarfile.open(fileobj=z, mode='w', format=tarfile.PAX_FORMAT) as tar:
    for path in sorted(names, key=lambda p: os.path.relpath(p, work).split(os.sep)):
        info = tar.gettarinfo(path, arcname=os.path.relpath(path, work))
        info.uid = info.gid = 0
        info.uname = info.gname = ''
        info.mtime = epoch
        info.pax_headers = {}
        if not info.issym():
            info.mode = 0o755 if info.isdir() or info.mode & 0o111 else 0o644
        if info.isreg():
            with open(path, 'rb') as f:
                tar.addfile(info, f)
        else:
            tar.addfile(info)
os.replace(tmp, dest)
PY
echo "$OUT/$NAME.tar.gz"
