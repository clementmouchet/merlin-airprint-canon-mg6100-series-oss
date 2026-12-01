#!/bin/sh
set -eu
export LC_ALL=C

if [ "${AIRPRINT_TEST_CONTAINER-}" != 1 ] || [ ! -f /.dockerenv ] || [ ! -d /bundle/config ]; then
    printf 'Run the scanner checks in the isolated container via tests/run.sh.\n' >&2
    exit 2
fi

unset http_proxy HTTP_PROXY https_proxy HTTPS_PROXY all_proxy ALL_PROXY

work=$(mktemp -d)
chmod 0755 "$work"
daemon=
cleanup() {
    result=$?
    if [ "$result" -ne 0 ] && [ -r "$work/airsane.log" ]; then
        cat "$work/airsane.log" >&2
    fi
    if [ -n "$daemon" ]; then
        kill "$daemon" 2>/dev/null || :
    fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

# Debian ships a SANE backend that simulates a scanner entirely in software.
export SANE_CONFIG_DIR="$work"
printf 'test\n' > "$work/dll.conf"
printf 'number_of_devices 1\n' > "$work/test.conf"
printf 'allow 127.0.0.0/8\n' > "$work/access.conf"
scanimage -L | grep -F 'test:0'

setpriv --reuid=saned --regid=saned --init-groups /usr/local/sbin/airsaned \
    --interface=lo --listen-port=8090 --mdns-announce=false --web-interface=false \
    --compatible-path=true --local-scanners-only=false --hotplug=false --network-hotplug=false \
    --access-file="$work/access.conf" \
    > "$work/airsane.log" 2>&1 &
daemon=$!

scanner_http() {
    perl -MHTTP::Tiny -e '
        my $reply = HTTP::Tiny->new(timeout => 2)->get("http://127.0.0.1:8090$ARGV[0]");
        exit 1 if $reply->{status} == 599;
        print "$reply->{status}\n$reply->{content}";
    ' "$1"
}

for attempt in 1 2 3 4 5; do
    if scanner_http /eSCL/ScannerCapabilities > "$work/capabilities" 2>/dev/null &&
        [ "$(head -n 1 "$work/capabilities")" = 200 ]; then
        break
    fi
    sleep 1
done
test "$(head -n 1 "$work/capabilities")" = 200
grep -Fq '<scan:Platen>' "$work/capabilities"
uuid=$(sed -n 's|.*<scan:UUID>\([[:xdigit:]-]*\)</scan:UUID>.*|\1|p' "$work/capabilities")
sh /bundle/scripts/render-config.sh scanner-bonjour "$uuid" 'Canon CI fixture' 'Scanner fixture' > "$work/scanner.service"
grep -Fq '<name>Canon CI fixture (AirScan)</name>' "$work/scanner.service"
grep -Fiq "<txt-record>uuid=$uuid</txt-record>" "$work/scanner.service"
scanner_http / > "$work/web"
test "$(head -n 1 "$work/web")" = 404
printf 'AirSane served eSCL scanner capabilities for Bonjour with its web interface disabled.\n'

perl -MHTTP::Tiny <<'PERL'
use strict;
use warnings;

my $settings = <<'XML';
<?xml version="1.0" encoding="UTF-8"?>
<escl:ScanSettings xmlns:escl="http://schemas.hp.com/imaging/escl/2011/05/03"
                   xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm">
  <pwg:Version>2.0</pwg:Version>
  <escl:Intent>Photo</escl:Intent>
  <pwg:ScanRegions>
    <pwg:ScanRegion>
      <pwg:ContentRegionUnits>escl:ThreeHundredthsOfInches</pwg:ContentRegionUnits>
      <pwg:XOffset>0</pwg:XOffset>
      <pwg:YOffset>0</pwg:YOffset>
      <pwg:Width>192</pwg:Width>
      <pwg:Height>128</pwg:Height>
    </pwg:ScanRegion>
  </pwg:ScanRegions>
  <pwg:InputSource>Platen</pwg:InputSource>
  <pwg:DocumentFormat>image/png</pwg:DocumentFormat>
  <escl:ColorMode>RGB24</escl:ColorMode>
  <escl:XResolution>150</escl:XResolution>
  <escl:YResolution>150</escl:YResolution>
</escl:ScanSettings>
XML

my $origin = "http://127.0.0.1:8090";
my $http = HTTP::Tiny->new(timeout => 10, max_redirect => 0);
my $reply = $http->post("$origin/eSCL/ScanJobs", {
    headers => { "content-type" => "text/xml" },
    content => $settings,
});
die "Creating a flatbed scan returned HTTP $reply->{status} $reply->{reason}.\n"
    unless $reply->{status} == 201;
my $job = $reply->{headers}{"location"} // "";
die "Unexpected eSCL scan job location: $job\n"
    unless $job =~ m{\A/eSCL/ScanJobs/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z}i;

$reply = $http->get("$origin$job/NextDocument");
die "Downloading the flatbed scan returned HTTP $reply->{status} $reply->{reason}.\n"
    unless $reply->{status} == 200;
die "The flatbed scan did not return an image/png response.\n"
    unless ($reply->{headers}{"content-type"} // "") eq "image/png";
my $png = $reply->{content};
die "The flatbed scan did not return a complete PNG.\n"
    unless length($png) > 45 && substr($png, 0, 16) eq "\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR"
        && index($png, "IDAT", 33) > 0 && substr($png, -12) eq "\x00\x00\x00\x00IEND\xae\x42\x60\x82";
my ($width, $height, $depth, $color) = unpack("NNCC", substr($png, 16, 10));
# Expect 96 by 64 pixels at 150 dpi. AirSane rounds the scan region to whole millimeters.
die "Unexpected PNG dimensions or color mode ($width x $height, depth $depth, type $color).\n"
    unless abs($width - 96) <= 3 && abs($height - 64) <= 3 && $depth == 8 && $color == 2;
print "Downloaded a $width x $height RGB PNG from an eSCL flatbed scan.\n";
PERL

kill "$daemon"
wait "$daemon" || :
daemon=
if scanner_http /eSCL/ScannerCapabilities >/dev/null 2>&1; then
    printf 'The AirSane listener is still responding after shutdown.\n' >&2
    exit 1
fi
printf 'AirSane stopped serving eSCL after shutdown.\n'
