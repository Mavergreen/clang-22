#!/bin/sh
# platform: host-agnostic
# spec: build/shared-host.md -- expose the package fixtures to run-repo-tests.sh
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
. "$root/build/msc.sh"
exec python3 "$root/tests/shared-package-test.py"
