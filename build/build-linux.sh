#!/bin/sh
# platform: host-agnostic
# usage: build-linux.sh -- use the verified host inputs staged outside the locked container.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/versions.sh"
[ "$(uname -s)/$(uname -m)" = Linux/x86_64 ] || exit 1
SRC="$(sh "$HERE/fetch-llvm-source.sh" "$WORK")"
root="$WORK/host"
jobs="${MAVERICKS_JOBS:-$(sh "$HERE/linux-jobs.sh" "$(getconf _NPROCESSORS_ONLN)" "$(awk '/MemAvailable:/ {print $2}' /proc/meminfo)")}"
bash "$HERE/build-shared-host.sh" build linux "$SRC" "$WORK/linux-build" /bootstrap "$root" "$jobs"
sh "$HERE/verify-linux-host.sh" --siblings "$root"
sh "$HERE/probe-linux-tools.sh" "$root/clang22"
sh "$HERE/target-manifest.sh" record "$root/clang22"
