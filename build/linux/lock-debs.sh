#!/bin/sh
# platform: host-agnostic
#   usage: lock-debs.sh -- inside the base image, from build/linux: print packages.debs for packages.lock
# Each locked version the base image lacks, as "name=version pool-path sha256", read from the
# snapshot's signed index: apt verifies InRelease against Ubuntu's archive key, and the hashes ride
# on that. fetch-debs.sh then takes the .deb from any source by that hash. Rerun whenever
# packages.lock or apt-snapshot moves (tests/linux-apt-snapshot-test.sh refuses a stale file).
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
sh "$HERE/apt-sources.sh" "$(cat "$HERE/apt-snapshot")" "$HERE"
n=0; until apt-get update -qq --error-on=any >&2; do
  n=$((n + 1)); [ "$n" -lt 5 ] || exit 1; sleep $((n * 30))
done
while IFS= read -r entry; do
  name=${entry%%=*}; version=${entry#*=}
  [ "$(dpkg-query -W -f='${Version}' "$name" 2>/dev/null || :)" = "$version" ] && continue
  apt-cache show --no-all-versions "$entry" | awk -v e="$entry" '
    /^Filename: / { f = $2 } /^SHA256: / { s = $2 }
    END { if (f == "" || s == "") { print "lock-debs: no index record for " e > "/dev/stderr"; exit 1 }
          print e, f, s }'
done < "$HERE/packages.lock"
