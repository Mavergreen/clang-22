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
grep -Fq '"$LIPO" -thin arm64 "$NM" -output "$signature_check/llvm-nm"' build/test-installed-apple-silicon.sh
grep -Fq 'codesign --verify --verbose=2 "$signature_check/llvm-nm"' build/test-installed-apple-silicon.sh
grep -Fq "if: needs.version-check.outputs.publish == 'yes' || needs.version-check.outputs.apple == 'yes'" .github/workflows/release.yml
grep -Fq "if: needs.version-check.outputs.apple == 'yes' && needs.on-apple-silicon.result != 'success'" .github/workflows/release.yml
echo 'PASS split release wiring'
