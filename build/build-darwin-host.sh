#!/bin/sh
# platform: host-agnostic
# usage: build-darwin-host.sh ARCH SOURCE BUILD SDK BOOTSTRAP TABLEGEN_BUILD PREFIX DESTDIR JOBS
set -eu
[ "$#" = 9 ] || exit 2
here="$(cd "$(dirname "$0")" && pwd)"
arch=$1 source=$2 build=$3 bootstrap=$5 prefix=$7 dest=$8 jobs=$9
root="$dest${prefix%/*}"
sh "$here/split-inputs.sh" "$root"
bash "$here/build-shared-host.sh" generator linux "$source" "$build" "$bootstrap" "$root" "$jobs"
bash "$here/build-shared-host.sh" build "$arch" "$source" "$build" "$bootstrap" "$root" "$jobs"
find "$dest$prefix/lib" -maxdepth 1 -type f -name '*.dylib' -exec chmod a+x {} +
