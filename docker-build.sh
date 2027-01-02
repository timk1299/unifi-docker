#!/usr/bin/env bash

# fail on error
set -e

# Retry 5 times with a wait of 10 seconds between each retry
tryfail() {
    for i in $(seq 1 5);
        do [ $i -gt 1 ] && sleep 10; $* && s=0 && break || s=$?; done;
    (exit $s)
}

if [ "x${1}" == "x" ]; then
    echo please pass PKGURL as an environment variable
    exit 0
fi

apt-get update
apt-get install -qy --no-install-recommends \
    curl \
    openjdk-25-jre-headless \
    procps \
    libcap2-bin \
    tzdata \
    binutils \
    logrotate \
    zip \
    unzip
if [ -d "/usr/local/docker/pre_build/$(dpkg --print-architecture)" ]; then
    find "/usr/local/docker/pre_build/$(dpkg --print-architecture)" -type f -exec '{}' \;
fi

tryfail curl -fsSL -o ./unifi.deb "${1}"
if [ -n "${2:-}" ]; then
    echo "${2}  ./unifi.deb" | sha256sum -c -
else
    echo "WARNING: PKGSHA256 is empty, installing the UniFi package without verification" >&2
fi
# unifi-core and unifi-matter-controller are UniFi OS components required by the
# 11.x UniFi OS package; they are not needed (or available) for standalone use.
# Since 11.1 the package hard-requires temurin-25-jre (>= 25.0.5) instead of accepting
# openjdk-25; the distro openjdk-25-jre-headless installed above (25.0.5+) is used instead.
dpkg -i --ignore-depends=mongodb-org-server,unifi-core,unifi-matter-controller,temurin-25-jre ./unifi.deb
rm -f ./unifi.deb

# EXPERIMENTAL: convert a UniFi OS build back into a standalone launchable layout
# (zip/unzip were installed above; removed with dpkg since apt refuses while unifi has ignored deps)
bash /usr/local/bin/uos-repack.sh "${BASEDIR}/lib"
dpkg --purge zip unzip
rm -f /usr/local/bin/uos-repack.sh
# hide the "Upgrade to UniFi OS Server" modal and install the standalone login page
bash /usr/local/bin/uos-webui-patch.sh "${BASEDIR}/webapps/ROOT"
rm -f /usr/local/bin/uos-webui-patch.sh /usr/local/bin/uos-standalone-login.js

chown -R unifi:unifi /usr/lib/unifi
rm -rf /var/lib/apt/lists/*

rm -rf ${ODATADIR} ${OLOGDIR} ${ORUNDIR} ${BASEDIR}/data ${BASEDIR}/run ${BASEDIR}/logs
mkdir -p ${DATADIR} ${LOGDIR} ${RUNDIR}
ln -s ${DATADIR} ${BASEDIR}/data
ln -s ${RUNDIR} ${BASEDIR}/run
ln -s ${LOGDIR} ${BASEDIR}/logs
ln -s ${DATADIR} ${ODATADIR}
ln -s ${LOGDIR} ${OLOGDIR}
ln -s ${RUNDIR} ${ORUNDIR}
mkdir -p /var/cert ${CERTDIR}
ln -s ${CERTDIR} /var/cert/unifi

rm -rf "${0}"
