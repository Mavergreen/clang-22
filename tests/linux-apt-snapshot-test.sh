#!/bin/sh
# platform: host-agnostic
# spec: build/linux/Dockerfile -- the Linux build container installs packages.lock's exact versions as
#       .debs checked against the SHA256s that Ubuntu's snapshot archive at build/linux/apt-snapshot
#       signs, from any source, by shipyard's apt-sources.sh and fetch-debs.sh (check-apt-debs.sh).
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ -n "${SHIPYARD_SCRIPTS:-}" ] && [ -f "$SHIPYARD_SCRIPTS/check-apt-debs.sh" ] \
  || { echo "SKIP: no shipyard with check-apt-debs.sh (SHIPYARD_SCRIPTS)"; exit 77; }
sh "$SHIPYARD_SCRIPTS/check-apt-debs.sh" "$ROOT/build/linux"
echo "PASS: the Linux build container installs its locked versions by the snapshot index's hashes"
