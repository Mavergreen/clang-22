#!/bin/sh
# platform: host-agnostic
#   usage: build-linux-dev.sh -- run inside the locked baseline container
#          Builds LLVM, clang and lld as static libraries against libc++ (configure-linux-dev.sh),
#          installs only their library, header, cmake-export and llvm-config components, checks the
#          archives' ABI (tests/llvm-dev-linux-abi-test.sh) and packs
#          $WORK/linux-dev-dist/llvm22-dev-<FULL_VERSION>-linux-x86_64.tar.gz.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/versions.sh"
[ "$(uname -s)/$(uname -m)" = Linux/x86_64 ] || { echo 'build-linux-dev: requires Linux x86_64' >&2; exit 1; }
: "${SHIPYARD_SCRIPTS:?need shipyard}"
PIN="$REPO_ROOT/components/clang22"
# platform: a per-user cache, never /usr/local: the clang22 this repo builds must not meet its N-1
MAVERGREEN_CLANG22_CACHE="${MAVERGREEN_CLANG22_CACHE:-$WORK/clang22-cache}"; export MAVERGREEN_CLANG22_CACHE
MAVERGREEN_HOST_LIBCXX_CACHE="${MAVERGREEN_HOST_LIBCXX_CACHE:-$WORK/host-libcxx}"; export MAVERGREEN_HOST_LIBCXX_CACHE
CL="$(sh "$SHIPYARD_SCRIPTS/fetch_clang22.sh" "$PIN")"
LX="$(sh "$SHIPYARD_SCRIPTS/fetch_host_libcxx.sh" "$PIN" "$CL")"
sh "$REPO_ROOT/tests/llvm-dev-linux-abi-test.sh" --self "$CL" "$LX"
SRC="$(sh "$HERE/fetch-llvm-source.sh" "$WORK")"
BLD="$WORK/linux-dev-build"; STAGE="$WORK/linux-dev-stage"
rm -rf "$STAGE"
sh "$HERE/configure-linux-dev.sh" "$SRC" "$BLD" "$STAGE" "$CL" "$LX"
if [ -n "${MAVERICKS_JOBS:-}" ]; then jobs=$MAVERICKS_JOBS
else
  cores="$(getconf _NPROCESSORS_ONLN)"
  memory="$(awk '/MemAvailable:/ { print $2 }' /proc/meminfo)"
  jobs="$(sh "$HERE/linux-jobs.sh" "$cores" "$memory")"
fi
case "$jobs" in ''|*[!0-9]*|0) echo "build-linux-dev: invalid job count '$jobs'" >&2; exit 2 ;; esac
cmake --build "$BLD" --parallel "$jobs" --target \
  install-llvm-libraries install-llvm-headers install-cmake-exports install-llvm-config \
  install-clang-libraries install-clang-headers install-clang-cmake-exports \
  install-lld-libraries install-lld-headers install-lld-cmake-exports
sh "$REPO_ROOT/tests/llvm-dev-linux-abi-test.sh" "$STAGE" "$CL"
mkdir -p "$WORK/linux-dev-dist"
sh "$HERE/package-llvm-dev.sh" "$STAGE" linux-x86_64 "$WORK/linux-dev-dist"
