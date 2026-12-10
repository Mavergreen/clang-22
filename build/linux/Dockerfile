ARG BASE_IMAGE
FROM ${BASE_IMAGE}
COPY packages.lock apt-snapshot isrg-root-x1.pem /tmp/
# platform: Ubuntu's live archive drops a package's old version from its index on every update, so
#           an exact-version lock against it broke on each security update (ca-certificates,
#           2026-11-03 and 2026-11-07). The snapshot archive at the pinned timestamp keeps every locked
#           version installable; moving it is a deliberate bump, with packages.lock regenerated.
# platform: the snapshot archive serves only https (plain http answers 301), and the base image has no
#           CA bundle. apt verifies it against ISRG Root X1, the root its Let's Encrypt chain ends at,
#           committed beside this file, so the build neither depends on the runner's store nor skips
#           verification.
#           apt-get update only warns on a failed fetch unless told otherwise.
# platform: the snapshot archive answers intermittent 5xx and timeouts (2026-12-09: a mix of 200, 500,
#           502, 503 and no answer; 2026-12-09 CI: ten retries of one .deb all got 503). apt retries each
#           fetch with backoff; the update is tried three times, and the download five, each attempt
#           keeping the .debs already fetched. A persistent failure still fails the build.
RUN snap="$(cat /tmp/apt-snapshot)" && \
    echo 'Acquire::https::snapshot.ubuntu.com::CaInfo "/tmp/isrg-root-x1.pem";' \
      > /etc/apt/apt.conf.d/99snapshot-ca && \
    echo 'Acquire::Retries "10";' > /etc/apt/apt.conf.d/99retries && \
    sed -i -E "s#https?://(archive|security)\.ubuntu\.com/ubuntu/?#https://snapshot.ubuntu.com/ubuntu/$snap/#" \
      /etc/apt/sources.list && \
    ! grep -E '^deb .*(archive|security)\.ubuntu\.com' /etc/apt/sources.list && \
    { apt-get update --error-on=any || { sleep 30; apt-get update --error-on=any; } || \
      { sleep 90; apt-get update --error-on=any; }; } && \
    { for try in 1 2 3 4 5; do \
        xargs -r apt-get install -y --no-install-recommends --download-only < /tmp/packages.lock && break; \
        [ "$try" -lt 5 ] || exit 1; sleep $((try * 60)); \
      done; } && \
    DEBIAN_FRONTEND=noninteractive xargs -r apt-get install -y --no-install-recommends < /tmp/packages.lock && \
    dpkg-query -W -f='${binary:Package}=${Version}\n' | LC_ALL=C sort > /tmp/actual.lock && \
    diff -u /tmp/packages.lock /tmp/actual.lock && \
    rm -rf /var/lib/apt/lists/*
