ARG BASE_IMAGE
FROM ${BASE_IMAGE}
# The .pem roots, apt-sources.sh and fetch-debs.sh are shipyard's, staged by stage-apt-debs.sh.
COPY packages.lock packages.debs apt-snapshot isrg-root-x1.pem digicert-global-root-g2.pem \
     apt-sources.sh fetch-debs.sh /tmp/
# platform: the locked versions are installed from .debs checked against the SHA256s in packages.debs,
#           which shipyard's lock-debs.sh read from the snapshot archive's signed index at build/linux/apt-snapshot.
#           Any source may serve them (snapshot, live archive, Launchpad), so one being down or having
#           dropped a version no longer fails the build; apt never reads an index here. Moving the
#           snapshot is a deliberate bump, with packages.lock and packages.debs regenerated.
RUN sh /tmp/apt-sources.sh "$(cat /tmp/apt-snapshot)" /tmp && \
    sh /tmp/fetch-debs.sh "$(cat /tmp/apt-snapshot)" /tmp/packages.debs /tmp/debs && \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends /tmp/debs/*.deb && \
    dpkg-query -W -f='${binary:Package}=${Version}\n' | LC_ALL=C sort > /tmp/actual.lock && \
    diff -u /tmp/packages.lock /tmp/actual.lock && \
    rm -rf /tmp/debs /var/lib/apt/lists/*
