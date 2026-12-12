#!/bin/sh
# platform: host-agnostic
# spec: build/linux/Dockerfile -- the Linux build container installs packages.lock's exact versions as
#       .debs checked against the SHA256s that Ubuntu's snapshot archive at build/linux/apt-snapshot
#       signs, never by the live archive's index, which drops a locked version on its next update
#       (2026-11-03 and 2026-11-07); any source may serve the file (snapshot outages, 2026-11/12).
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
D="$ROOT/build/linux"
fail=0
bad() { echo "FAIL: $*"; fail=1; }
[ -f "$D/apt-snapshot" ] || { echo "FAIL: no build/linux/apt-snapshot"; exit 1; }
grep -Eqx '[0-9]{8}T[0-9]{6}Z' "$D/apt-snapshot" \
  || bad "build/linux/apt-snapshot is not one snapshot timestamp (YYYYMMDDTHHMMSSZ): $(cat "$D/apt-snapshot")"
grep -Eq '^COPY .*apt-snapshot' "$D/Dockerfile" || bad "the Dockerfile does not copy apt-snapshot into the image"
# The rewrite is checked: a base image whose sources name the archive another way would otherwise
# reach the live archive's index unnoticed.
grep -q "! grep -E '^deb .*(archive|security)" "$D/apt-sources.sh" \
  || bad "apt-sources.sh does not refuse a sources.list that still names the live archive"
grep -q 'https://snapshot.ubuntu.com/ubuntu/$1/' "$D/apt-sources.sh" \
  || bad "apt-sources.sh does not name the snapshot archive by https"
# Each host is verified against the one committed root its chain ends at, never the runner's store.
root() { # FILE NAME SHA256
  if [ -f "$D/$1" ]; then
    fp="$(openssl x509 -in "$D/$1" -noout -fingerprint -sha256 | sed 's/.*=//')"
    [ "$fp" = "$3" ] || bad "build/linux/$1 is not $2 (sha256 $fp)"
  else bad "no build/linux/$1"; fi
  grep -Eq "^COPY .*$1" "$D/Dockerfile" || bad "the Dockerfile does not copy $1 into the image"
}
root isrg-root-x1.pem 'ISRG Root X1' 96:BC:EC:06:26:49:76:F3:74:60:77:9A:CF:28:C5:A7:CF:E8:A3:C0:AA:E1:1A:8F:FC:EE:05:C0:BD:DF:08:C6
root digicert-global-root-g2.pem 'DigiCert Global Root G2' CB:3C:CB:B7:60:31:E5:E0:13:8F:8D:D3:9A:23:F9:DE:47:FF:C3:5E:43:C1:14:4C:EA:27:D4:6A:5A:B1:CB:5F
for host in snapshot.ubuntu.com launchpad.net launchpadlibrarian.net; do
  grep -q "Acquire::https::$host::CaInfo" "$D/apt-sources.sh" || bad "apt-sources.sh does not pin TLS for $host to a committed root"
done
grep -q 'Acquire::Retries' "$D/apt-sources.sh" || bad "apt-sources.sh does not make apt retry transient failures"
# Every locked version the base image lacks comes from packages.debs by SHA256, from any source, and
# apt installs only those checked files, never reading an index.
if [ -f "$D/packages.debs" ]; then
  awk 'NF != 3 || $1 !~ /=/ || $2 !~ /^pool\/.*\.deb$/ || $3 !~ /^[0-9a-f]{64}$/ { print; bad = 1 } END { exit bad }' \
    "$D/packages.debs" || bad "packages.debs has lines that are not 'name=version pool/....deb sha256'"
  cut -d' ' -f1 "$D/packages.debs" | while read -r e; do grep -qxF "$e" "$D/packages.lock" || echo "$e"; done \
    | grep . && bad "packages.debs names versions packages.lock does not (rerun lock-debs.sh)"
else bad "no build/linux/packages.debs (run build/linux/lock-debs.sh)"; fi
grep -q 'fetch-debs.sh' "$D/Dockerfile" || bad "the Dockerfile does not fetch the locked .debs by hash"
grep -q 'apt-get install .*/tmp/debs/\*\.deb' "$D/Dockerfile" || bad "the Dockerfile does not install the checked .debs"
grep -q 'apt-get update' "$D/Dockerfile" && bad "the Dockerfile reads an index; it must install only the checked .debs"
# fetch-debs.sh refuses a file whose hash is not the locked one.
T="$(mktemp -d "${TMPDIR:-/tmp}/fetch-debs.XXXXXX")"; trap 'rm -rf "$T"' EXIT
printf '#!/bin/sh\nprintf wrong > "$3"\n' > "$T/helper"; chmod +x "$T/helper"
printf 'x=1 pool/main/x/x_1_all.deb %064d\n' 0 > "$T/debs"
sed "s#/usr/lib/apt/apt-helper#$T/helper#" "$D/fetch-debs.sh" > "$T/fetch.sh"
if FETCH_DEBS_WAIT=0 sh "$T/fetch.sh" 20261104T120000Z "$T/debs" "$T/out" 2>"$T/err"; then
  bad "fetch-debs.sh accepted a .deb whose sha256 is not the locked one"
else grep -q 'no source serves' "$T/err" || bad "fetch-debs.sh failed without naming the unmatched .deb"; fi
grep -iq 'Verify-Peer' "$D/Dockerfile" "$D/apt-sources.sh" && bad "the Linux image build turns off TLS peer verification"
# A failed index fetch is only a warning to apt-get update by default; the install then fails far from
# the cause, with every package "unable to locate" (2026-11-07).
grep -q 'apt-get update .*--error-on=any' "$D/lock-debs.sh" || bad "lock-debs.sh's apt-get update does not fail on a failed fetch"
[ "$fail" = 0 ] && echo "PASS: the Linux build container installs its locked versions by the snapshot index's hashes"
exit "$fail"
