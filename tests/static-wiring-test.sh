#!/bin/sh
# platform: host-agnostic
#   usage: static-wiring-test.sh     offline checks for the split build inputs
set -eu
cd "$(dirname "$0")/.."
y=.github/workflows/release.yml
if grep -En 'llvm22-dev|package-llvm-dev|linux-dev|BUILD_DEV' "$y" build/rehearse-linux.sh; then
  echo 'unexpected separate development archive' >&2; exit 1
fi
[ "$(grep -c 'sh tests/static-inputs-test.sh' "$y")" = 2 ]
grep -q 'static-inputs-test.sh' build/rehearse-linux.sh
grep -q 'static-linux-abi-test.sh' build/rehearse-linux.sh
echo "PASS static-wiring-test"
