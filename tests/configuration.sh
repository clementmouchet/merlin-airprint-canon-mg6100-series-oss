#!/bin/sh
set -eu
export LC_ALL=C

repo=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd -P)
work=$(mktemp -d "${TMPDIR:-/tmp}/merlin-airprint-config.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

contains() {
    if ! grep -Fq -e "$1" "$2"; then
        printf 'Expected %s in %s.\n' "$1" "${2##*/}" >&2
        return 1
    fi
}

printf 'Configuration rendering\n'
render=$repo/scripts/render-config.sh
sh "$render" loopback > "$work/loopback.conf"
contains 'Listen localhost:631' "$work/loopback.conf"
if grep -Eq '@(LAN_LISTEN|LAN_ALLOW|AVAHI_HOST)@' "$work/loopback.conf"; then
    printf 'Loopback configuration still has LAN placeholders.\n' >&2
    exit 1
fi
sh "$render" lan 192.0.2.1 192.0.2.0/24 router.local > "$work/lan.conf"
contains 'Listen 192.0.2.1:631' "$work/lan.conf"
contains 'Allow from 192.0.2.0/24' "$work/lan.conf"
if sh "$render" lan 192.0.2.1 198.51.100.0/24 router.local > /dev/null 2>&1; then
    printf 'Accepting a router outside the configured LAN is invalid.\n' >&2
    exit 1
fi

render_bonjour() {
    sh "$render" bonjour 00000000-0000-4000-8000-000000000000 router 192.0.2.30 \
        canon 'Canon & Router <Test>' 'SRGB24,RS300,DM1' 12 "$@"
}

render_bonjour 'Canon MG6120 & Series' '(Canon MG6120 & Series)' > "$work/bonjour.service"
contains '<name>Canon &amp; Router &lt;Test&gt;</name>' "$work/bonjour.service"
contains '<txt-record>product=(Canon MG6120 &amp; Series)</txt-record>' "$work/bonjour.service"
contains '<txt-record>ty=Canon MG6120 &amp; Series</txt-record>' "$work/bonjour.service"
contains '<txt-record>adminurl=http://192.0.2.30/</txt-record>' "$work/bonjour.service"
render_bonjour '' '' > "$work/bonjour-default.service"
contains '<txt-record>product=(Canon MG6100 series)</txt-record>' "$work/bonjour-default.service"
contains '<txt-record>ty=Canon MG6100 series</txt-record>' "$work/bonjour-default.service"

printf 'Scanner configuration rendering\n'
scanner_uuid=12345678-9abc-4def-8123-456789abcdef
sh "$render" scanner-bonjour "$scanner_uuid" 'Canon & Router <Test>' 'Canon MG6120 & Series' \
    > "$work/scanner.service"
contains '<name>Canon &amp; Router &lt;Test&gt; (AirScan)</name>' "$work/scanner.service"
contains '<type>_uscan._tcp</type>' "$work/scanner.service"
contains '<port>8090</port>' "$work/scanner.service"
contains '<txt-record>rs=eSCL</txt-record>' "$work/scanner.service"
contains "<txt-record>uuid=$scanner_uuid</txt-record>" "$work/scanner.service"
contains '<txt-record>ty=Canon MG6120 &amp; Series</txt-record>' "$work/scanner.service"
if grep -Fq 'adminurl=' "$work/scanner.service"; then
    printf 'The scanning advertisement contains a web interface URL.\n' >&2
    exit 1
fi
if grep -Fq '_uscan._tcp' "$work/bonjour.service"; then
    printf 'The printing advertisement contains a scanner service.\n' >&2
    exit 1
fi
sh "$render" scanner-bonjour auto 'Canon Office (AirPrint)' 'Canon MG6100 series' > "$work/scanner-template.service"
contains '<name>Canon Office (AirScan)</name>' "$work/scanner-template.service"
contains '<txt-record>uuid=@SCANNER_UUID@</txt-record>' "$work/scanner-template.service"
name_prefix=$(printf '%050d' 0)
sh "$render" scanner-bonjour auto "${name_prefix}éé Office" '' > "$work/scanner-long.service"
contains "<name>${name_prefix}é (AirScan)</name>" "$work/scanner-long.service"

for invalid_address in 192.0.2 192.0.2.256 0.0.0.0 '192.0.2.30:8612'; do
    if sh "$render" scanner-pixma "$invalid_address" > /dev/null 2>&1; then
        printf 'Scanner configuration accepted an invalid address: %s\n' "$invalid_address" >&2
        exit 1
    fi
done

printf 'Print stack versions\n'
stack=$(
    printf '%s\t%s\n' \
        cups-daemon '2.4.2-3+deb12u10' \
        cups-filters '1.28.17-3+deb12u2' \
        printer-driver-gutenprint '5.3.4.20220624T01008808d602-1' \
        ghostscript '1:10.0.0~dfsg-11+deb12u9' |
        sh "$render" print-stack
)
test "$stack" = 'CUPS 2.4.2 + cups-filters 1.28.17 + Gutenprint 5.3.4 + Ghostscript 10.0.0'

printf 'Installer discovery and manual override fixtures\n'
mkdir "$work/bin"
cat > "$work/bin/ippfind" <<'SH'
#!/bin/sh
set -eu
test "$1 $2 $3 $4 $5" = '-T 5 _printer._tcp --port 515'
printf '192.0.2.30\tCanon Office\t\t\t(Canon MG6100 series)\tMG6100 series\n'
printf '192.0.2.30\tCanon Office\t\t\t(Canon MG6100 series)\tMG6100 series\n'
printf '192.0.2.50\tOther printer\tauto\tOther printer\t(Other printer)\tother\n'
if [ "${AIRPRINT_TEST_DISCOVERY-}" = ambiguous ]; then
    printf '192.0.2.31\tCanon Second\tauto\tCanon MG6100 series\t(Canon MG6100 series)\tMG6100 series\n'
fi
SH
cat > "$work/bin/ssh" <<'SH'
#!/bin/sh
set -eu
for command do :; done
case "$command" in
    'sh -s probe') cat > /dev/null ;;
    *'install-on-router.sh" install "$stage"'*) tar -xOf - site > "$AIRPRINT_TEST_SITE" ;;
    *) printf 'Unexpected SSH command in the installer fixture.\n' >&2; exit 1 ;;
esac
SH
chmod 0755 "$work/bin/ippfind" "$work/bin/ssh"

# The host installer validates the archive and streams it to the SSH stub.
archive=$work/rootfs.tar.gz
printf 'Archive transfer fixture\n' > "$archive"
(
    cd "$work"
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum rootfs.tar.gz
    else
        shasum -a 256 rootfs.tar.gz
    fi
) > "$archive.sha256"

install_fixture() {
    PATH="$work/bin:$PATH" AIRPRINT_TEST_SITE="$work/staged-site" \
        sh "$repo/scripts/install-airprint.sh" --router test@router.invalid --archive "$archive" "$@"
}

check_scanner_target() {
    sh "$render" scanner-pixma "$(sed -n '1p' "$work/staged-site")" > "$work/pixma.conf"
    printf 'auto_detection=no\nbjnp://%s:8612\n' "$1" > "$work/expected-pixma.conf"
    diff -u "$work/expected-pixma.conf" "$work/pixma.conf"
}

install_fixture
printf '%s\n' 192.0.2.30 'Canon Office (AirPrint)' auto rootfs.tar.gz no '' '(Canon MG6100 series)' yes \
    > "$work/expected-site"
diff -u "$work/expected-site" "$work/staged-site"
check_scanner_target 192.0.2.30

(
    AIRPRINT_TEST_DISCOVERY=ambiguous install_fixture --printer 192.0.2.31 --name 'Desk Canon' --resource print
)
printf '%s\n' 192.0.2.31 'Desk Canon' print rootfs.tar.gz no '' '' yes > "$work/expected-site"
diff -u "$work/expected-site" "$work/staged-site"
check_scanner_target 192.0.2.31

install_fixture --no-scan
printf '%s\n' 192.0.2.30 'Canon Office (AirPrint)' auto rootfs.tar.gz no '' '(Canon MG6100 series)' no \
    > "$work/expected-site"
diff -u "$work/expected-site" "$work/staged-site"

rm "$work/staged-site"
if AIRPRINT_TEST_DISCOVERY=ambiguous install_fixture > "$work/ambiguous.log" 2>&1; then
    printf 'The installer accepted two matching Canon printers.\n' >&2
    exit 1
fi
contains 'More than one matching printer is available.' "$work/ambiguous.log"
test ! -e "$work/staged-site"
printf 'Configuration and discovery passed.\n'
