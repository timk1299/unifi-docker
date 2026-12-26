# permset is installed setuid root, so build it from a pinned commit with a stable Go release.
# It is cross-compiled on the build host, no emulation needed.
FROM --platform=$BUILDPLATFORM golang:1.27-trixie AS permset
ARG TARGETOS TARGETARCH
ARG PERMSET_COMMIT=2a176570f64c7524456bf446100053e33b7fe9bf
WORKDIR /src
RUN git clone https://github.com/jacobalberty/permset.git /src && \
    git checkout --detach "${PERMSET_COMMIT}" && \
    mkdir -p /out && \
    CGO_ENABLED=0 GOOS=${TARGETOS} GOARCH=${TARGETARCH} \
        go build -trimpath -ldflags "-s -w -X main.chownDir=/unifi" -o /out/permset

FROM ubuntu:26.04

LABEL maintainer="Jacob Alberty <jacob.alberty@foundigital.com>"

ARG DEBIAN_FRONTEND=noninteractive

ARG PKGURL=https://dl.ui.com/unifi/10.6.111/unifi_sysvinit_all.deb
# sha256 of the package behind PKGURL; the build fails on a mismatch.
# When overriding PKGURL, pass the matching PKGSHA256 (or an empty one to skip the check).
ARG PKGSHA256=7948541a8e12461d4cd06e804f63b61dcc05f1c2467b4a62a17b8bdb66ae0362

ENV BASEDIR=/usr/lib/unifi \
    DATADIR=/unifi/data \
    LOGDIR=/unifi/log \
    CERTDIR=/unifi/cert \
    RUNDIR=/unifi/run \
    ORUNDIR=/var/run/unifi \
    ODATADIR=/var/lib/unifi \
    OLOGDIR=/var/log/unifi \
    CERTNAME=cert.pem \
    CERT_PRIVATE_NAME=privkey.pem \
    CERT_IS_CHAIN=false \
    BIND_PRIV=true \
    RUNAS_UID0=true \
    UNIFI_GID=999 \
    UNIFI_UID=999

# Apply pending Ubuntu security updates (the base image lags behind) and install gosu
RUN set -eux; \
	apt-get update; \
	apt-get upgrade -y; \
	apt-get install -y --no-install-recommends gosu; \
	rm -rf /var/lib/apt/lists/*

RUN mkdir -p /usr/unifi \
     /usr/local/unifi/init.d \
     /usr/unifi/init.d \
     /usr/local/docker
COPY docker-entrypoint.sh /usr/local/bin/
COPY docker-healthcheck.sh /usr/local/bin/
COPY docker-build.sh /usr/local/bin/
COPY functions /usr/unifi/functions
COPY import_cert /usr/unifi/init.d/
COPY pre_build /usr/local/docker/pre_build
RUN chmod +rx /usr/local/bin/docker-entrypoint.sh \
 && chmod +rx /usr/unifi/init.d/import_cert \
 && chmod +r  /usr/unifi/functions \
 && chmod +rx /usr/local/bin/docker-healthcheck.sh \
 && chmod +rx /usr/local/bin/docker-build.sh \
 && chmod -R +rx /usr/local/docker/pre_build

RUN set -ex \
 && mkdir -p /usr/share/man/man1/ \
 && groupadd -r unifi -g $UNIFI_GID \
 && useradd --no-log-init -r -u $UNIFI_UID -g $UNIFI_GID unifi \
 && bash /usr/local/bin/docker-build.sh "${PKGURL}" "${PKGSHA256}"

COPY --from=permset /out/permset /usr/local/bin/permset
RUN chown 0:0 /usr/local/bin/permset && \
    chmod +s /usr/local/bin/permset

RUN mkdir -p /unifi && chown unifi:unifi -R /unifi

# Apply any hotfixes that were included
COPY hotfixes /usr/local/unifi/hotfixes

RUN chmod +x /usr/local/unifi/hotfixes/* && run-parts /usr/local/unifi/hotfixes

VOLUME ["/unifi", "${RUNDIR}"]

EXPOSE 6789/tcp 8080/tcp 8443/tcp 8880/tcp 8843/tcp 3478/udp 10001/udp

WORKDIR /unifi

HEALTHCHECK --start-period=5m CMD /usr/local/bin/docker-healthcheck.sh || exit 1

# execute controller using JSVC like original debian package does
ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]

CMD ["unifi"]

# execute the conroller directly without using the service
#ENTRYPOINT ["/usr/bin/java", "-Xmx${JVM_MAX_HEAP_SIZE}", "-jar", "/usr/lib/unifi/lib/ace.jar"]
  # See issue #12 on github: probably want to consider how JSVC handled creating multiple processes, issuing the -stop instraction, etc. Not sure if the above ace.jar class gracefully handles TERM signals.
#CMD ["start"]
