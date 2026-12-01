FROM debian:bookworm-slim AS runtime

RUN printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d \
    && chmod 0755 /usr/sbin/policy-rc.d \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        cups-daemon cups-client cups-ipp-utils cups-filters ghostscript printer-driver-gutenprint \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

FROM runtime AS scheduler-build

WORKDIR /build
RUN set -eu; \
    version="$(dpkg-query -W -f='${Version}' cups-daemon)"; \
    sed -i 's/^Types: deb$/Types: deb deb-src/' /etc/apt/sources.list.d/debian.sources; \
    export DEBIAN_FRONTEND=noninteractive; \
    apt-get update -qq; \
    apt-get install -y -qq --no-install-recommends build-essential dpkg-dev; \
    apt-get build-dep -y -qq --arch-only --no-install-recommends "cups=$version"; \
    apt-get source -qq "cups=$version"

COPY patches/cups-nonlocal-printing.patch patches/cups-printer-webpage.patch patches/cups-supply-description.patch /tmp/
RUN <<'BUILD'
set -eu
version=$(dpkg-query -W -f='${Version}' cups-daemon)
mkdir -p /out

cd /build/cups-*/
patch -p1 --fuzz=0 < /tmp/cups-supply-description.patch
if [ "$version" = 2.4.2-3+deb12u10 ]; then
    patch -p1 --fuzz=0 < /tmp/cups-nonlocal-printing.patch
fi
patch -p1 --fuzz=0 < /tmp/cups-printer-webpage.patch
DEB_BUILD_OPTIONS=nocheck dpkg-buildpackage -B -uc -us --jobs=4
cd /build
dpkg-deb -x "cups-daemon_${version#*:}_$(dpkg --print-architecture).deb" /tmp/package
install -m 0755 /tmp/package/usr/sbin/cupsd /out/cupsd
printf '%s\n' "$version" > /out/cupsd.debian-version
BUILD

FROM runtime AS patched
COPY --from=scheduler-build /out/ /usr/local/libexec/merlin-airprint/
