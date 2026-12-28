#!/bin/sh
# platform: host-agnostic
# usage: split-inputs.sh ROOT -- materialize the release-verified host build inputs.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
root=$1
mkdir -p "$root"
for p in llvm22 libcxx22; do
  case "$p" in llvm22) pin=llvm22 ;; libcxx22) pin=clang22 ;; esac
  v="$(cat "$here/../components/$pin/version")"
  sh "${SHIPYARD_SCRIPTS:?}/fetch_product_tar.sh" "$p" "$v" "$root/$p" >&2
done
python3 "$here/stage-shared-llvm.py" linux "$root" --check-only
