#!/bin/sh
# platform: host-agnostic -- the bootstrap artifact runs on Linux x86_64.
set -eu
[ "$(uname -s)/$(uname -m)" = Linux/x86_64 ] || { echo 'Darwin bootstrap requires Linux x86_64' >&2; exit 1; }
: "${RUNNER_TEMP:?}" "${GITHUB_ENV:?}" "${SHIPYARD_SCRIPTS:?}"
. "$SHIPYARD_SCRIPTS/mavericks_fetch.sh"

version="$(cat components/clang22/version)"
asset="clang22-$version-linux-x86_64.tar.gz"
archive="$RUNNER_TEMP/$asset"
trap 'rm -f "$archive"' EXIT
shipyard_curl "https://github.com/Mavergreen/clang-22/releases/download/$version/$asset" "$archive"
printf '%s  %s\n' cee5c7fbe93d65579417e6b297881f6fc6d9f519acda2804f1fe4a01a4c0f60a "$archive" | sha256sum -c -

root="$RUNNER_TEMP/clang-bootstrap"
mkdir "$root"
tar -xf "$archive" -C "$root"
prefix="$root/opt/mavergreen/clang22"
for tool in clang llvm-nm llvm-otool llvm-lipo; do
  [ -x "$prefix/bin/$tool" ] || { echo "Missing bootstrap tool: $tool" >&2; exit 1; }
done
{
  printf 'CLANG22_LINUX_BOOTSTRAP=%s\n' "$prefix"
  printf 'LLVM_LIPO=%s/bin/llvm-lipo\n' "$prefix"
  printf 'NM=%s/bin/llvm-nm\nOTOOL=%s/bin/llvm-otool\nLIPO=%s/bin/llvm-lipo\n' "$prefix" "$prefix" "$prefix"
  printf 'MAVERICKS_SDK_CACHE=%s/mavericks-sdk\n' "$RUNNER_TEMP"
  printf '%s\n' CMAKE_C_COMPILER_LAUNCHER=ccache CMAKE_CXX_COMPILER_LAUNCHER=ccache
} >> "$GITHUB_ENV"
