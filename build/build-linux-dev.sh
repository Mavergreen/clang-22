#!/bin/sh
# platform: host-agnostic
# usage: build-linux-dev.sh -- reuse the checked split host archives
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/versions.sh"
root="${CLANG22_SPLIT_ROOT:?}"
llvm="$root/llvm22/x86_64-unknown-linux-gnu"
mkdir -p "$WORK/linux-dev-dist"
sh "$HERE/package-llvm-dev.sh" "$root/clang22" linux-x86_64 "$WORK/linux-dev-dist" "$llvm"
check="$(mktemp -d "$WORK/check-dev.XXXXXX")"
tar -xzf "$WORK"/linux-dev-dist/llvm22-dev-*-linux-x86_64.tar.gz -C "$check"
sh "$REPO_ROOT/tests/llvm-dev-linux-abi-test.sh" "$check/llvm22-dev" /bootstrap
