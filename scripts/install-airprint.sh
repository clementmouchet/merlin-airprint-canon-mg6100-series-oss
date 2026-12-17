#!/bin/sh
set -eu

usage() {
    cat <<'USAGE'
Usage: sh install-airprint.sh --router USER@HOST [options]

  --printer HOST_OR_IP   Configure this printer instead of using Bonjour
  --name DISPLAY_NAME    Set the name shown in the AirPrint picker
  --resource LPD_QUEUE   Override the advertised LPD queue, usually auto
  --archive PATH         Use this Debian ARM64 archive and its .sha256 sidecar
  --no-scan              Install AirPrint without the AirScan service
  --enable-startup       Start the services automatically through existing amtm hooks
  --help                 Show this help

Connect to the router over LAN SSH with a verified host key and key-based login.
The installer uses an existing Entware installation on an ext4 USB volume.
USAGE
}

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

router=
printer=
display_name=
resource=
printer_model=
printer_product=
archive=
startup=no
scan=yes
while [ "$#" -gt 0 ]; do
    case "$1" in
        --router|--printer|--name|--resource|--archive)
            [ "$#" -ge 2 ] && [ -n "$2" ] || fail "Missing value for $1."
            case "$1" in
                --router) router=$2 ;;
                --printer) printer=$2 ;;
                --name) display_name=$2 ;;
                --resource) resource=$2 ;;
                --archive) archive=$2 ;;
            esac
            shift 2
            ;;
        --enable-startup) startup=yes; shift ;;
        --no-scan) scan=no; shift ;;
        --help|-h) usage; exit 0 ;;
        *) usage >&2; fail "Unknown option: $1" ;;
    esac
done
case "$router" in
    ''|-*|*[!A-Za-z0-9_@.:%-]*) fail 'Specify a router SSH hostname, address, or alias with --router.' ;;
esac

for tool in ssh tar awk; do
    command -v "$tool" >/dev/null 2>&1 || fail "Install $tool on this computer first."
done

script_dir=$(CDPATH= cd "$(dirname "$0")" && pwd -P)
if [ -f "$script_dir/scripts/install-on-router.sh" ]; then
    bundle=$script_dir
else
    bundle=$(CDPATH= cd "$script_dir/.." && pwd -P)
fi
[ -r "$bundle/scripts/install-on-router.sh" ] && [ -r "$bundle/config/cupsd.conf.in" ] ||
    fail 'Run this installer from an extracted bundle or project checkout.'
archive=${archive:-$bundle/debian-bookworm-arm64.tar.gz}
archive_dir=$(CDPATH= cd "$(dirname "$archive")" && pwd -P) || fail 'The archive directory is unavailable.'
archive_name=${archive##*/}
case "$archive_name" in ''|-*|*[!A-Za-z0-9_.+-]*) fail 'Use a simple filename for the archive.' ;; esac
archive=$archive_dir/$archive_name
[ -f "$archive" ] && [ -f "$archive.sha256" ] || fail 'Both the root filesystem archive and its .sha256 sidecar are required.'
IFS=' ' read -r digest checksum_name < "$archive.sha256" || fail 'Cannot read the archive checksum.'
[ "$checksum_name" = "$archive_name" ] && [ "${#digest}" -eq 64 ] || fail 'Invalid archive checksum sidecar.'
case "$digest" in *[!0-9a-f]*) fail 'Invalid archive checksum sidecar.' ;; esac
if command -v sha256sum >/dev/null 2>&1; then
    computed=$(sha256sum < "$archive")
elif command -v shasum >/dev/null 2>&1; then
    computed=$(shasum -a 256 < "$archive")
else
    fail 'Install sha256sum or shasum to verify the archive.'
fi
[ "${computed%% *}" = "$digest" ] || fail 'The archive does not match its SHA-256 checksum.'

if [ -z "$printer" ]; then
    command -v ippfind >/dev/null 2>&1 || fail 'Install ippfind or specify the printer with --printer.'
    advertisements=$(ippfind -T 5 _printer._tcp --port 515 --exec /bin/sh -c '
        for value do
            case "$value" in *[[:cntrl:]]*) exit 1 ;; esac
        done
        printf "%s\t%s\t%s\t%s\t%s\t%s\n" "$@"
    ' merlin-discovery '{service_hostname}' '{service_name}' '{txt_rp}' '{txt_ty}' '{txt_product}' '{txt_usb_mdl}' ';') || :
    candidates=$(printf '%s\n' "$advertisements" | awk -F '\t' 'NF==6 && $1!="" && $2!="" {
        model=tolower($4 " " $5 " " $6)
        if (model ~ /mg[- ]*61[0-9][0-9]([^[:alnum:]]|$)/ && (model ~ /canon/ || tolower($6) ~ /^mg61/)) {
            key=tolower($1) SUBSEP $3
            if (!seen[key]++) print $1 FS $2 FS $3 FS $4 FS $5
        }
    }')
    count=$(printf '%s\n' "$candidates" | awk 'NF { n++ } END { print n+0 }')
    case "$count" in
        0) fail 'No Canon MG6100-series LPD advertisement found. Enable Bonjour/LPR on the printer or use --printer.' ;;
        1) ;;
        *)
            printf 'Matching printers:\n%s\n' "$candidates" >&2
            fail 'More than one matching printer is available. Choose one with --printer.'
            ;;
    esac
    # A non-whitespace separator preserves missing TXT fields in read.
    separator=$(printf '\037')
    IFS=$separator read -r printer discovered_name discovered_resource printer_model printer_product <<EOF
$(printf '%s\n' "$candidates" | tr '\t' "$separator")
EOF
    display_name=${display_name:-$discovered_name (AirPrint)}
    resource=${resource:-${discovered_resource:-auto}}
fi

printer=${printer%.}
case "$printer" in ''|-*|*[!A-Za-z0-9.-]*) fail 'The printer must be an IPv4 address or hostname.' ;; esac
resource=${resource:-auto}
case "$resource" in ''|*[!A-Za-z0-9_.-]*) fail 'The LPD queue must use letters, digits, periods, underscores, or hyphens.' ;; esac
display_name=${display_name:-$printer (AirPrint)}
case "$display_name" in ''|*[[:cntrl:]]*) fail 'The printer display name must fit on one line.' ;; esac
name_bytes=$(printf %s "$display_name" | wc -c)
[ "$name_bytes" -le 63 ] || fail 'The Bonjour printer display name must fit in 63 bytes. Use --name to shorten it.'

case "$printer" in
    *[!0-9.]*)
        if command -v dscacheutil >/dev/null 2>&1; then
            addresses=$(dscacheutil -q host -a name "$printer" | awk '$1=="ip_address:" {print $2}')
        elif command -v getent >/dev/null 2>&1; then
            addresses=$(getent ahostsv4 "$printer" | awk '{print $1}')
        else
            fail 'Cannot resolve hostnames on this computer. Use an IPv4 address with --printer.'
        fi
        ;;
    *) addresses=$printer ;;
esac
printer_ip=$(printf '%s\n' "$addresses" | awk '
    function ipv4(value, octets, i) {
        if (split(value, octets, /[.]/) != 4 || value == "0.0.0.0") return 0
        for (i=1; i<=4; i++)
            if (octets[i] !~ /^(0|[1-9][0-9]?[0-9]?)$/ || octets[i]+0 > 255) return 0
        return 1
    }
    ipv4($0) && !seen[$0]++ { address=$0; count++ }
    END { if (count != 1) exit 1; print address }
') || fail 'The printer must resolve to exactly one IPv4 address. Use --printer with the intended address.'

router_ssh() {
    ssh -T -o BatchMode=yes -o StrictHostKeyChecking=yes -o UpdateHostKeys=no \
        -o ClearAllForwardings=yes -o ConnectTimeout=8 "$router" "$@"
}

printf 'Printer %s at %s, LPD queue %s.\n' "$display_name" "$printer_ip" "$resource"
router_ssh 'sh -s probe' < "$bundle/scripts/install-on-router.sh"

umask 077
work=$(mktemp -d "${TMPDIR:-/tmp}/merlin-airprint-install.XXXXXX")
trap 'rm -f "$work/site" "$work/upload.tar"; rmdir "$work"' EXIT
trap 'exit 1' HUP INT TERM
printf '%s\n' "$printer_ip" "$display_name" "$resource" "$archive_name" "$startup" \
    "$printer_model" "$printer_product" "$scan" > "$work/site"
COPYFILE_DISABLE=1 tar -cf "$work/upload.tar" -C "$bundle" config scripts \
    -C "$work" site -C "$archive_dir" "$archive_name" "$archive_name.sha256"

printf 'Uploading the installer bundle to %s.\n' "$router"
router_ssh '
    set -eu
    umask 077
    opt_root=$(readlink -f /opt)
    awk -v opt="$opt_root" '\''$3 == "ext4" && index(opt, $2 "/") == 1 { found=1 } END { exit !found }'\'' /proc/mounts
    base=/opt/var/lib/merlin-airprint
    mkdir -p "$base"
    upload_lock=$base/.upload.lock
    mkdir "$upload_lock" || { printf "%s\n" "An AirPrint installation or removal is in progress." >&2; exit 1; }
    trap '\''rmdir "$upload_lock"'\'' EXIT
    trap '\''exit 1'\'' HUP INT TERM
    stage=$base/.install-upload.$$
    mkdir "$stage"
    trap '\''rm -rf "$stage" || :; rmdir "$upload_lock"'\'' EXIT
    tar -xf - -C "$stage"
    sh "$stage/scripts/install-on-router.sh" install "$stage"
' < "$work/upload.tar"
