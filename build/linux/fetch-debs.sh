#!/bin/sh
# platform: host-agnostic
#   usage: fetch-debs.sh SNAPSHOT DEBS OUT -- inside the base image after apt-sources.sh: fetch every
#          .deb in DEBS (packages.debs) into OUT, each checked against its locked SHA256.
# The live archive's pool, then Launchpad, which keeps every published .deb, then the snapshot, whose
# old timestamps can spend minutes per file failing (2026-12-10 CI: 30 minutes on one): the hash, not
# the host, makes a file the locked one, so a source that is down or has dropped a version is only
# skipped, and all three are tried again in up to three rounds. A .deb no source serves with the
# locked hash fails the build.
set -eu
[ $# -eq 3 ] || { echo 'usage: fetch-debs.sh SNAPSHOT DEBS OUT' >&2; exit 2; }
mkdir -p "$3"; chown _apt "$3" 2>/dev/null || :
while read -r entry path sum; do
  file=${path##*/}; got=; round=1
  while [ -z "$got" ] && [ "$round" -le 3 ]; do
    [ "$round" -eq 1 ] || sleep $((round * ${FETCH_DEBS_WAIT:-30}))
    for url in "http://archive.ubuntu.com/ubuntu/$path" \
               "https://launchpad.net/ubuntu/+archive/primary/+files/$file" \
               "https://snapshot.ubuntu.com/ubuntu/$1/$path"; do
      if /usr/lib/apt/apt-helper -q download-file "$url" "$3/$file" "SHA256:$sum" >/dev/null 2>&1 &&
         [ "$(sha256sum "$3/$file" | cut -d' ' -f1)" = "$sum" ]; then got=$url; break; fi
      rm -f "$3/$file"
      echo "fetch-debs: $entry: round $round: no matching file from $url" >&2
    done
    round=$((round + 1))
  done
  [ -n "$got" ] || { echo "fetch-debs: $entry: no source serves sha256 $sum" >&2; exit 1; }
done < "$2"
echo "fetch-debs: $(wc -l < "$2" | tr -d ' ') locked .debs fetched and checked" >&2
