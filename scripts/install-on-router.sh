#!/bin/sh
set -eu

base=/opt/var/lib/merlin-airprint
root=$base/rootfs
helper=/opt/etc/init.d/S61merlin-airprint
unmount_hook=/jffs/scripts/unmount
service=$base/mg6150-airprint.service
queue=merlin-airprint
config=$root/etc/cups/cupsd.conf
airprint_dir=/usr/local/share/merlin-airprint

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

queue_uuid() {
    awk -v queue="$queue" -v replacement="${2-}" '
        /^<(Default)?Printer / {
            active = ($0 == "<Printer " queue ">" || $0 == "<DefaultPrinter " queue ">")
        }
        /^<\/(Default)?Printer>/ { active=0 }
        active && $1 == "UUID" {
            count++
            if (NF != 2) invalid=1
            uuid=$2
            if (replacement != "") {
                print "UUID " replacement
                next
            }
        }
        replacement != "" { print }
        END {
            if (count != 1 || invalid) exit 1
            if (replacement == "") print uuid
        }
    ' "$1"
}

saved_queue_identity() (
    export LC_ALL=C
    saved=
    for backup in "$base"/before-replacement-????????-??????; do
        stamp=${backup##*/before-replacement-}
        case "${stamp%-*}${stamp#*-}" in *[!0-9]*) continue ;; esac
        backup_conf=$backup/rootfs/etc/cups/printers.conf
        backup_queue=$backup/queue-name
        [ ! -L "$backup" ] && [ -f "$backup_conf" ] && [ -f "$backup_queue" ] || continue
        IFS= read -r queue < "$backup_queue" || continue
        case "$queue" in ''|[-.]*|*[!A-Za-z0-9_.-]*) continue ;; esac
        [ "${#queue}" -le 127 ] || continue
        candidate=$(queue_uuid "$backup_conf") || continue
        if printf '%s\n' "$candidate" |
            grep -Eq '^urn:uuid:[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$'; then
            saved="$queue $candidate"
        fi
    done
    printf '%s\n' "$saved"
)

router_settings() {
    [ "$(uname -m)" = aarch64 ] || fail 'This installer requires an AArch64 Merlin router.'
    test -d /opt/etc/init.d || fail 'Install Entware to an ext4 USB volume first.'
    opt_root=$(readlink -f /opt)
    awk -v opt="$opt_root" '$3 == "ext4" && index(opt, $2 "/") == 1 { found=1 } END { exit !found }' /proc/mounts ||
        fail '/opt must resolve to Entware on a mounted ext4 USB volume.'
    for path in "$root" "$helper" "$service" "$base/queue-name" \
        /tmp/avahi/services/mg6150-airprint.service /tmp/avahi/services/mg6150-airscan.service; do
        if [ -e "$path" ] || [ -L "$path" ]; then
            fail "An AirPrint installation already exists at $path. Preserve it before installing a replacement."
        fi
    done
    if pidof cupsd >/dev/null 2>&1 || netstat -lnt | awk '$1 ~ /^tcp/ && $4 ~ /:631$/ {busy=1} END {exit !busy}'; then
        fail 'Another print service is running or TCP 631 is already in use.'
    fi
    for init_script in S42avahi-daemon S60cupsd; do
        if [ -x "/opt/etc/init.d/$init_script" ]; then
            fail "Disable old Entware print-stack startup at /opt/etc/init.d/$init_script first."
        fi
    done

    lan_ip=$(nvram get lan_ipaddr)
    lan_mask=$(nvram get lan_netmask)
    lan_cidr=$(awk -v ip="$lan_ip" -v mask="$lan_mask" '
        function ipv4(value, parts, i, n) {
            if (split(value, parts, /[.]/) != 4) return -1
            for (i=1; i<=4; i++) {
                if (parts[i] !~ /^(0|[1-9][0-9]?[0-9]?)$/ || parts[i]+0 > 255) return -1
                n=n*256+parts[i]
            }
            return n
        }
        BEGIN {
            router=ipv4(ip); netmask=ipv4(mask)
            if (router <= 0 || netmask <= 0) exit 1
            size=4294967296-netmask; block=size; prefix=32
            while (block>1 && block%2==0) { block/=2; prefix-- }
            if (block != 1) exit 1
            first=int(router/size)*size
            printf "%d.%d.%d.%d/%d\n", int(first/16777216), int(first/65536)%256, int(first/256)%256, first%256, prefix
        }
    ') || fail 'Cannot derive an IPv4 subnet from the Merlin LAN settings.'
    router_name=$(uname -n)
    case "$router_name" in ''|*[!A-Za-z0-9.-]*) fail 'The router hostname is invalid.' ;; esac
    avahi_host=$(ps w | sed -n 's/.*avahi-daemon: running \[\([A-Za-z0-9.-]*\.local\)\].*/\1/p' | head -n 1)
    if [ -z "$avahi_host" ] || [ ! -d /tmp/avahi/services ] || ! /usr/sbin/avahi-daemon --check; then
        fail 'Start Merlin’s built-in Bonjour service before installing AirPrint.'
    fi
    printf 'Router %s, LAN %s, Bonjour host %s.\n' "$router_name" "$lan_cidr" "$avahi_host"
}

if [ "${1-}" = probe ] && [ "$#" -eq 1 ]; then
    router_settings
    exit
fi
[ "${1-}" = install ] && [ "$#" -eq 2 ] || fail 'Run the host installer to stage an AirPrint bundle.'
stage=$2
cd "$stage"
{
    IFS= read -r printer_ip && IFS= read -r display_name && IFS= read -r resource &&
        IFS= read -r archive_name && IFS= read -r startup &&
        IFS= read -r printer_model && IFS= read -r printer_product &&
        IFS= read -r scan && ! IFS= read -r extra
} < site || fail 'The staged printer configuration is incomplete.'
case "$resource" in ''|*[!A-Za-z0-9_.-]*) fail 'Invalid printer LPD queue.' ;; esac
case "$archive_name" in ''|-*|*[!A-Za-z0-9_.+-]*) fail 'Invalid archive filename.' ;; esac
case "$display_name" in ''|*[[:cntrl:]]*) fail 'Invalid printer display name.' ;; esac
case "$startup" in yes|no) ;; *) fail 'Invalid startup option.' ;; esac
case "$scan" in yes|no) ;; *) fail 'Invalid scanning option.' ;; esac
for file in config/cupsd.conf.in config/cups-files.conf config/mg6150-airprint.service.in \
    config/mg6150-airscan.service.in \
    scripts/render-config.sh scripts/unpack-rootfs.sh scripts/merlin-airprint-service.sh \
    scripts/configure-queue.sh scripts/canon-ink-levels scripts/canon-lpd "$archive_name" "$archive_name.sha256"; do
    [ -r "$file" ] || fail "Missing bundle file $file."
done

umask 077
lock=$base/.installer.lock
mkdir "$lock" || fail 'An AirPrint installer is already running.'
created_root=no
created_helper=no
created_queue=no
created_service=no

cleanup() {
    result=$?
    trap - EXIT
    if [ "$result" -ne 0 ] && [ "$created_root" = yes ]; then
        for log in "$root/var/log/cups/merlin-startup.log" "$root/var/log/cups/error_log"; do
            if [ -s "$log" ]; then
                printf '\n%s\n' "$log" >&2
                tail -n 30 "$log" >&2 || :
            fi
        done
        if [ "$created_helper" = yes ] && ! sh "$helper" stop; then
            printf 'Could not stop the incomplete installation. Kept its files at %s for recovery.\n' "$base" >&2
        else
            if [ "$created_helper" = yes ]; then rm -f "$helper" || :; fi
            if [ "$created_queue" = yes ]; then rm -f "$base/queue-name" || :; fi
            if [ "$created_service" = yes ]; then rm -f "$service" || :; fi
            rm -rf "$root" || :
        fi
    fi
    rmdir "$lock" || :
    exit "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

router_settings
preserved_uuid=
saved_identity=$(saved_queue_identity)
if [ -n "$saved_identity" ]; then
    queue=${saved_identity%% *}
    preserved_uuid=${saved_identity#* }
fi
awk -v printer="$printer_ip" -v router="$lan_ip" -v cidr="$lan_cidr" '
    function ipv4(value, parts, i, n) {
        if (split(value, parts, /[.]/) != 4) return -1
        for (i=1; i<=4; i++) {
            if (parts[i] !~ /^(0|[1-9][0-9]?[0-9]?)$/ || parts[i]+0 > 255) return -1
            n=n*256+parts[i]
        }
        return n
    }
    BEGIN {
        split(cidr, network, "/"); first=ipv4(network[1]); size=2^(32-network[2]); dest=ipv4(printer)
        exit (dest <= 0 || dest == ipv4(router) || dest < first || dest >= first+size ||
              (size > 2 && (dest == first || dest == first+size-1)))
    }
' || fail 'The printer must have an IPv4 address on the router’s main LAN, distinct from the router itself.'
if [ "$startup" = yes ]; then
    [ "$(nvram get jffs2_scripts)" = 1 ] && [ -x /jffs/scripts/post-mount ] &&
        [ -x /jffs/scripts/services-stop ] && [ -x /opt/etc/init.d/rc.unslung ] ||
        fail 'Enable JFFS scripts and amtm startup hooks first, or run without --enable-startup.'
fi
if [ "$scan" = yes ]; then
    lan_interface=$(nvram get lan_ifname)
    case "$lan_interface" in ''|*[!A-Za-z0-9_.-]*) fail 'Cannot determine the Merlin LAN interface.' ;; esac
fi

sh scripts/unpack-rootfs.sh "$stage/$archive_name"
created_root=yes
if [ "$scan" = yes ] && [ ! -x "$root/usr/local/sbin/airsaned" ]; then
    fail 'Use a current bundle for scanning, or pass --no-scan for a print-only archive.'
fi
cp config/cups-files.conf "$root/etc/cups/cups-files.conf"
sh scripts/render-config.sh loopback > "$config"
sh scripts/render-config.sh lan "$lan_ip" "$lan_cidr" "$avahi_host" > "$config.lan"
printf '127.0.0.1 localhost\n::1 localhost ip6-localhost\n%s %s %s\n' \
    "$lan_ip" "$avahi_host" "$router_name" > "$root/etc/hosts"
chmod 0644 "$root/etc/hosts"
mkdir -p "$root$airprint_dir"
cp scripts/configure-queue.sh "$root$airprint_dir/configure-queue.sh"
cp scripts/canon-ink-levels "$root/usr/lib/cups/filter/canon-ink-levels"
chmod 0755 "$root/usr/lib/cups/filter/canon-ink-levels"
cp scripts/canon-lpd "$root/usr/lib/cups/backend/canon-lpd"
chmod 0744 "$root/usr/lib/cups/backend/canon-lpd"
chroot "$root" /usr/sbin/cupsd -t -c /etc/cups/cupsd.conf.lan -s /etc/cups/cups-files.conf
versions=$(chroot "$root" /usr/bin/dpkg-query -W -f='${Package}\t${Version}\n' \
    cups-daemon cups-filters printer-driver-gutenprint ghostscript) || fail 'Cannot read the installed print stack versions.'
print_stack=$(printf '%s\n' "$versions" | sh scripts/render-config.sh print-stack) || fail 'Cannot label the print stack versions.'

created_queue=yes
printf '%s\n' "$queue" > "$base/queue-name"
created_helper=yes
cp scripts/merlin-airprint-service.sh "$helper"
chmod 0644 "$helper"
printf '%s\n' 'Configuring CUPS and testing the AirPrint queue.'
sh "$helper" start
AIRPRINT_QUEUE=$queue AIRPRINT_NAME=$display_name AIRPRINT_RESOURCE=$resource AIRPRINT_STACK=$print_stack \
    chroot "$root" /bin/sh "$airprint_dir/configure-queue.sh" "$printer_ip" unshared
chroot "$root" /usr/sbin/lpadmin -h /run/cups/cups.sock -p "$queue" -o printer-is-shared=true
sh "$helper" stop
if [ -n "$preserved_uuid" ]; then
    printers_conf=$root/etc/cups/printers.conf
    queue_uuid "$printers_conf" "$preserved_uuid" > "$printers_conf.uuid.$$" ||
        fail 'Cannot restore the AirPrint queue UUID.'
    mv "$printers_conf.uuid.$$" "$printers_conf"
fi
mv "$config.lan" "$config"
sh "$helper" start

uri=ipp://$lan_ip:631/printers/$queue
tests=/usr/share/cups/ipptool
chroot "$root" /usr/bin/ipptool -T 8 -tv "$uri" "$tests/get-printer-attributes.test" > attributes.log
for mime_type in application/pdf image/urf image/jpeg; do
    chroot "$root" /usr/bin/ipptool -T 8 -q -d "filetype=$mime_type" "$uri" "$tests/validate-job.test"
done
urf=$(awk '/^[[:space:]]*urf-supported \([^)]*\) = / { print $NF; exit }' attributes.log)
for capability in SRGB24 RS600 DM1 PQ3-4-5; do
    case ",$urf," in
        *",$capability,"*) ;;
        *) fail "The queue does not offer the Apple Raster capability $capability." ;;
    esac
done
for sides in one-sided two-sided-long-edge two-sided-short-edge; do
    grep -Eq "^[[:space:]]*sides-supported .*[, ]$sides(,|$)" attributes.log ||
        fail "The queue does not support $sides printing."
done
grep -Eq '^[[:space:]]*sides-default .* = two-sided-long-edge$' attributes.log ||
    fail 'The queue does not default to long-edge two-sided printing.'
uuid=$(awk '/printer-uuid \(uri\) = / { print $NF; exit }' attributes.log)
[ -z "$preserved_uuid" ] || [ "$uuid" = "$preserved_uuid" ] ||
    fail 'CUPS did not retain the AirPrint queue UUID from the backup.'
printer_type=$(awk '/^[[:space:]]*printer-type \(enum\) = / { print $NF; exit }' attributes.log)
sh scripts/render-config.sh bonjour "$uuid" "$router_name" "$printer_ip" "$queue" "$display_name" \
    "$urf" "$printer_type" "$printer_model" "$printer_product" > service.new ||
    fail 'Cannot render the AirPrint Bonjour definition.'
created_service=yes
mv service.new "$service"
chmod 0644 "$service"
sh "$helper" publish

if [ "$startup" = yes ]; then chmod 0755 "$helper"; fi
sh "$helper" refresh-supplies || printf '%s\n' 'Ink status can be refreshed later with the service helper.' >&2
printf 'Installed %s at %s\n' "$display_name" "$uri"
if [ "$scan" = yes ]; then
    printf '%s\n' 'Checking the Canon scanner before publishing AirScan.'
    scanner_config=$root/etc/airsane
    mkdir -p "$scanner_config"
    chmod 0755 "$scanner_config"
    printf '%s\n' pixma > "$root/etc/sane.d/dll.conf"
    sh scripts/render-config.sh scanner-pixma "$printer_ip" > "$root/etc/sane.d/pixma.conf"
    {
        printf 'allow %s\n' "$lan_cidr"
        ip -6 addr show dev "$lan_interface" 2>/dev/null | awk '
            $1 == "inet6" && $2 ~ /^[0-9a-fA-F:]+\/[0-9]+$/ {
                split($2, address, "/")
                if (address[2] > 0 && address[2] <= 128) printf "allow %s\n", $2
            }'
    } > "$scanner_config/access.conf"
    chmod 0644 "$scanner_config/access.conf" "$root/etc/sane.d/dll.conf" "$root/etc/sane.d/pixma.conf"
    printf '%s\n' "$lan_interface" > "$scanner_config/lan-interface"
    sh scripts/render-config.sh scanner-bonjour auto "$display_name" "$printer_model" > "$scanner_config/bonjour.service.in"
    if sh "$helper" start-scanner; then
        printf '%s\n' 'In macOS Image Capture, look for the Canon name ending in (AirScan) under Shared.'
    else
        printf 'Turn on the Canon and retry with sh %s start-scanner. AirPrint is ready.\n' "$helper" >&2
    fi
fi
if [ "$startup" = yes ]; then
    if [ ! -e "$unmount_hook" ] && [ ! -L "$unmount_hook" ]; then
        ln -s "$helper" "$unmount_hook" ||
            printf 'Could not install %s. See the manual recovery guide for early shutdown.\n' "$unmount_hook" >&2
    elif [ "$(readlink "$unmount_hook" 2>/dev/null || :)" != "$helper" ]; then
        printf 'Kept the existing %s. See the manual recovery guide to add the AirPrint stop.\n' "$unmount_hook" >&2
    fi
fi
printf 'Router controls: sh %s status, stop, start, or refresh-supplies\n' "$helper"
