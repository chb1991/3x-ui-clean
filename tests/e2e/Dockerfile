# Ephemeral Debian + real systemd image for 3X-UI Clean install/upgrade/rollback E2E tests.
# Never used on production hosts. Build: docker build --build-arg DEBIAN=12 -f tests/e2e/Dockerfile .
ARG DEBIAN=12
FROM debian:${DEBIAN}
ENV DEBIAN_FRONTEND=noninteractive container=docker
RUN apt-get update -qq \
 && apt-get install -y -qq --no-install-recommends \
      systemd systemd-sysv dbus ca-certificates curl tar gzip coreutils procps iproute2 \
      util-linux python3 sqlite3 jq file openssl binutils \
 && rm -rf /var/lib/apt/lists/* \
 && find /etc/systemd/system /lib/systemd/system -path '*.wants/*' \
      \( -name '*getty*' -o -name '*udev*' -o -name 'systemd-timesyncd*' \) -delete || true
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
