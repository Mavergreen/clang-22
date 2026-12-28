#!/bin/sh
# platform: host-agnostic
# spec: build/shared-host.md
set -eu
cd "$(dirname "$0")/.."
for host in arm64 x86_64; do
  case "$host" in arm64) file=cross ;; *) file=native ;; esac
  grep -F "build-darwin-host.sh\" $host" build/build-$file.sh >/dev/null
done
grep -q build-shared-host.sh build/build-darwin-host.sh
grep -q build-shared-host.sh build/build-linux.sh
grep -q 'dist/siblings' .github/workflows/release.yml
grep -q 'components/llvm22/version' INGREDIENTS.md
grep -q 'llvm22-.*pkg' build/test-installed-apple-silicon.sh
echo 'PASS split release wiring'
