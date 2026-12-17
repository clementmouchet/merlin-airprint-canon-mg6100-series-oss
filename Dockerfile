FROM debian:bookworm-slim@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e AS runtime

RUN <<'RUNTIME'
set -eu
export DEBIAN_FRONTEND=noninteractive
printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d
chmod 0755 /usr/sbin/policy-rc.d
apt-get update

# Installed packages have priority 100. Security updates keep APT's default priority.
cat > /tmp/merlin-security.pref <<'PREFERENCES'
Package: *
Pin: release n=bookworm
Pin-Priority: 1

Package: *
Pin: release n=bookworm-updates
Pin-Priority: 1
PREFERENCES
apt-get -o Dir::Etc::preferences=/tmp/merlin-security.pref upgrade -y --with-new-pkgs
rm /tmp/merlin-security.pref

apt-get install -y --no-install-recommends \
    cups-daemon cups-client cups-ipp-utils cups-filters ghostscript printer-driver-gutenprint \
    sane-utils libatomic1 libavahi-client3 libjpeg62-turbo libpng16-16 libstdc++6 libusb-1.0-0
apt-get clean
rm -rf /var/lib/apt/lists/*
RUNTIME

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

COPY patches/cups-nonlocal-printing.patch patches/cups-printer-webpage.patch patches/cups-supply-description.patch patches/cups-airprint-presets.patch /tmp/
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
patch -p1 --fuzz=0 < /tmp/cups-airprint-presets.patch
DEB_BUILD_OPTIONS=nocheck dpkg-buildpackage -B -uc -us --jobs=4
cd /build
dpkg-deb -x "cups-daemon_${version#*:}_$(dpkg --print-architecture).deb" /tmp/package
install -m 0755 /tmp/package/usr/sbin/cupsd /out/cupsd
printf '%s\n' "$version" > /out/cupsd.debian-version
BUILD

FROM runtime AS printer-build
WORKDIR /build
RUN set -eu; \
    version="$(dpkg-query -W -f='${source:Version}' printer-driver-gutenprint)"; \
    sed -i 's/^Types: deb$/Types: deb deb-src/' /etc/apt/sources.list.d/debian.sources; \
    export DEBIAN_FRONTEND=noninteractive; \
    apt-get update -qq; \
    apt-get install -y -qq --no-install-recommends build-essential dpkg-dev autoconf libcups2-dev libcupsimage2-dev; \
    apt-get source -qq "gutenprint=$version"

COPY printing/gutenprint/ /build/printing/gutenprint/
COPY printing/reference/tables/ /build/printing/reference/tables/
COPY printing/build-filter /build/printing/
RUN cd /build/gutenprint-*/ && bash /build/printing/build-filter
COPY printing/tests/ /build/printing/tests/
RUN sh /build/printing/tests/test-print-settings /out/usr/local/share/merlin-airprint/mg6150.ppd /out/usr/lib/cups/filter/rastertomg6100

FROM runtime AS scanner-build

WORKDIR /build
RUN apt-get update -qq \
    && apt-get install -y -qq --no-install-recommends \
        cmake g++ make libavahi-client-dev libjpeg-dev libpng-dev libsane-dev libusb-1.0-0-dev

ADD --checksum=sha256:98debd9ae88561b0604cf0b8932feea5e5d1a3f02f84aa1a1bcd09becda56d73 https://codeload.github.com/SimulPiscator/AirSane/tar.gz/refs/tags/v0.4.16 /build/airsane-source.tar.gz
RUN <<'BUILD'
set -eu
mkdir source
tar -xzf airsane-source.tar.gz --strip-components=1 -C source
cmake -S source -B build -DCMAKE_BUILD_TYPE=MinSizeRel
cmake --build build --parallel 4
install -Dm0755 build/airsaned /out/airsaned
install -Dm0644 source/LICENSE /out/doc/LICENSE
install -m0644 airsane-source.tar.gz /out/doc/airsane-source.tar.gz
printf '%s\n' v0.4.16 > /out/doc/source-version
BUILD

FROM runtime AS sane-build

WORKDIR /build
RUN apt-get update -qq \
    && apt-get install -y -qq --no-install-recommends \
        build-essential pkg-config python3 libjpeg-dev libpng-dev libusb-1.0-0-dev

ADD --checksum=sha256:f99205c903dfe2fb8990f0c531232c9a00ec9c2c66ac7cb0ce50b4af9f407a72 https://gitlab.com/-/project/429008/uploads/843c156420e211859e974f78f64c3ea3/sane-backends-1.4.0.tar.gz /build/sane-backends-source.tar.gz
COPY patches/sane-pixma-scan-job.patch /build/
RUN <<'BUILD'
set -eu
mkdir source
tar -xzf sane-backends-source.tar.gz --strip-components=1 -C source
cd source
patch -p0 --fuzz=0 < /build/sane-pixma-scan-job.patch
BACKENDS=pixma ./configure --disable-static --disable-nls --without-avahi --without-snmp \
    --without-systemd --without-libcurl --without-poppler-glib --without-usb-record-replay --with-usb
make -j4
install -Dm0755 backend/.libs/libsane-pixma.so.1 /out/lib/sane/libsane-pixma.so.1
strip --strip-unneeded /out/lib/sane/libsane-pixma.so.1
install -Dm0644 COPYING /out/share/doc/sane-pixma/COPYING
install -m0644 LICENSE /build/sane-pixma-scan-job.patch /build/sane-backends-source.tar.gz /out/share/doc/sane-pixma/
printf '%s\n' 1.4.0 > /out/share/doc/sane-pixma/source-version
BUILD

FROM runtime AS patched
COPY --from=printer-build /out/ /
COPY --from=scheduler-build /out/ /usr/local/libexec/merlin-airprint/
COPY --from=scanner-build /out/airsaned /usr/local/sbin/airsaned
COPY --from=scanner-build /out/doc/ /usr/local/share/doc/airsane/
COPY --from=sane-build /out/ /usr/local/

RUN <<'CHECK'
set -eu
pixma=$(find /usr/lib -type l -name libsane-pixma.so.1)
test -L "$pixma"
ln -sfn /usr/local/lib/sane/libsane-pixma.so.1 "$pixma"
/usr/bin/scanimage --version
status=0
/usr/local/sbin/airsaned --help > /tmp/airsane-help || status=$?
test "$status" -eq 255
grep -q -- '--mdns-announce' /tmp/airsane-help
rm /tmp/airsane-help
CHECK
