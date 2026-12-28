#!/bin/sh
# platform: host-agnostic
# usage: prepare-darwin-package.sh STAGE_PARENT RUNTIME
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
root=$1
input="$root/usr/local/mavergreen/llvm22"
output="${CLANG22_SPLIT_ROOT:?}"
mkdir "$output"
mkdir "$output/llvm22"
for name in bin include lib LICENSE.TXT NOTICE licenses mavergreen.plist; do
  cp -Rp "$input/$name" "$output/llvm22/"
done
cp -Rp "$2" "$output/libcxx22"
v="$(cat "$here/../VERSION")"
echo "$v $(cat "$here/../components/llvm22/version") $v" >"$output/siblings"
python3 "$here/shared_package.py" "$v"
