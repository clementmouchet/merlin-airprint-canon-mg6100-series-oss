#!/bin/sh

umask 022
unset LD_LIBRARY_PATH LD_PRELOAD

base=/opt/var/lib/merlin-airprint
service_name=mg6150-airprint.service
service_source=$base/$service_name
service_live=/tmp/avahi/services/$service_name
scanner_live=/tmp/avahi/services/mg6150-airscan.service
avahi=/usr/sbin/avahi-daemon
queue=merlin-airprint

report_error() {
    printf '%s\n' "$1" >&2
}

find_root() {
    opt_root=$(readlink -f /opt) || return 1
    root=$(readlink -f "$base/rootfs") || return 1
    case "$root" in
        "$opt_root"/*) ;;
        *) return 1 ;;
    esac
    awk -v opt="$opt_root" '$3 == "ext4" && index(opt, $2 "/") == 1 { found = 1 }
        END { exit !found }' /proc/mounts || return 1
    [ -x "$root/usr/sbin/cupsd" ] || return 1
    if [ -f "$base/queue-name" ]; then
        IFS= read -r queue < "$base/queue-name" || return 1
        case "$queue" in ''|[-.]*|*[!A-Za-z0-9_.-]*) return 1 ;; esac
        [ "${#queue}" -le 127 ] || return 1
    fi
    pid_file=$root/run/cups/cupsd.pid
    scanner_config=$root/etc/airsane
    scanner_pid_file=$root/run/airsaned.pid
}

owns_pid() {
    case "$1" in ''|*[!0-9]*) return 1 ;; esac
    [ "$(readlink "/proc/$1/root" 2>/dev/null)" = "$root" ] &&
        [ "$(cat "/proc/$1/comm" 2>/dev/null)" = "${2:-cupsd}" ]
}

is_running() {
    [ -f "$pid_file" ] || return 1
    IFS= read -r daemon_pid < "$pid_file" && owns_pid "$daemon_pid"
}

device_mounted() {
    awk -v name="/$1" -v target="$root/dev/$1" '$4 == name && $5 == target { found = 1 }
        END { exit !found }' /proc/self/mountinfo
}

bind_devices() {
    for device in null zero random urandom; do
        target=$root/dev/$device
        device_mounted "$device" && continue
        if [ -L "$target" ] || { [ -e "$target" ] && [ ! -f "$target" ]; }; then
            report_error "Unexpected file at $target"
            return 1
        fi
        [ -f "$target" ] || touch "$target" || return 1
        mount -o bind "/dev/$device" "$target" || return 1
    done
}

release_devices() {
    result=0
    for device in urandom random zero null; do
        if device_mounted "$device"; then
            umount "$root/dev/$device" || result=1
        fi
    done
    return "$result"
}

withdraw() {
    [ -e "$service_live" ] || return 0
    rm -f "$service_live" || return 1
    "$avahi" --reload >/dev/null 2>&1 || :
}

scanner_running() {
    [ -f "$scanner_pid_file" ] || return 1
    IFS= read -r scanner_pid < "$scanner_pid_file" && owns_pid "$scanner_pid" airsaned
}

withdraw_scanner() {
    [ -e "$scanner_live" ] || [ -L "$scanner_live" ] || return 0
    rm -f "$scanner_live" || return 1
    "$avahi" --reload >/dev/null 2>&1 || :
}

stop_scanner() {
    withdraw_scanner || return 1
    wait_seconds=${1:-5}
    for pid in $(pidof airsaned 2>/dev/null); do
        owns_pid "$pid" airsaned || continue
        kill -TERM "$pid" || return 1
        waited=0
        while [ "$waited" -lt "$wait_seconds" ] && owns_pid "$pid" airsaned; do
            sleep 1
            waited=$((waited + 1))
        done
        if owns_pid "$pid" airsaned; then
            report_error 'AirSane is still running. Device mounts have been retained.'
            return 1
        fi
    done
    rm -f "$scanner_pid_file"
}

scanner_uuid() {
    chroot "$root" /usr/bin/perl -MHTTP::Tiny -e '
        delete @ENV{qw(http_proxy HTTP_PROXY https_proxy HTTPS_PROXY all_proxy ALL_PROXY)};
        my $reply = HTTP::Tiny->new(timeout => 2)->get($ARGV[0]);
        if ($reply->{success} && $reply->{content} =~ /<scan:Platen>/ &&
            $reply->{content} =~ m{<scan:UUID>([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})</scan:UUID>}i) {
            print $1;
            exit 0;
        }
        exit 1;
    ' "http://$1:8090/eSCL/ScannerCapabilities"
}

start_scanner() {
    if [ ! -s "$scanner_config/bonjour.service.in" ]; then
        report_error 'AirScan is disabled for this installation.'
        return 1
    fi
    lan_ip=$(nvram get lan_ipaddr)
    IFS= read -r lan_interface < "$scanner_config/lan-interface" || return 1
    [ -n "$lan_ip" ] && [ "$lan_interface" = "$(nvram get lan_ifname)" ] || return 1
    # An unpublished instance may have started while the Canon was offline.
    if scanner_running && [ ! -s "$scanner_live" ] && ! scanner_uuid "$lan_ip" >/dev/null; then
        stop_scanner 15 || return 1
    fi
    if ! scanner_running; then
        withdraw_scanner || return 1
        [ -s "$scanner_config/access.conf" ] &&
            chroot "$root" /usr/bin/setpriv --reuid=saned --regid=saned --init-groups \
                /usr/bin/test -r /etc/airsane/access.conf || return 1
        if netstat -lnt | awk '$1 ~ /^tcp/ && $4 ~ /:8090$/ { busy=1 } END { exit !busy }'; then
            report_error 'TCP 8090 is already in use.'
            return 1
        fi
        mkdir -p "$root/run" "$root/var/log" || return 1
        scanner_log=$root/var/log/airsane.log
        (
            trap '' HUP
            exec chroot "$root" /usr/bin/setpriv --reuid=saned --regid=saned --init-groups \
                /usr/local/sbin/airsaned --interface="$lan_interface" --listen-port=8090 \
                --mdns-announce=false --web-interface=false --compatible-path=true \
                --local-scanners-only=false --hotplug=false --network-hotplug=false \
                --access-file=/etc/airsane/access.conf
        ) </dev/null > "$scanner_log" 2>&1 &
        scanner_pid=$!
        if ! printf '%s\n' "$scanner_pid" > "$scanner_pid_file"; then
            kill -TERM "$scanner_pid" 2>/dev/null || :
            return 1
        fi
    fi
    for attempt in 1 2 3 4 5 6 7 8 9 10; do
        if scanner_running && uuid=$(scanner_uuid "$lan_ip"); then
            temp_service=$scanner_live.tmp.$$
            if sed "/<txt-record>uuid=/s|@SCANNER_UUID@|$uuid|" "$scanner_config/bonjour.service.in" > "$temp_service" &&
                chmod 0644 "$temp_service" && mv -f "$temp_service" "$scanner_live" && "$avahi" --reload; then
                return 0
            fi
            rm -f "$temp_service"
            break
        fi
        sleep 1
    done
    report_error "The Canon scan service did not answer on the LAN. See $root/var/log/airsane.log."
    stop_scanner 15
    return 1
}

publish() {
    if ! is_running || [ ! -s "$service_source" ] || [ ! -d "${service_live%/*}" ]; then
        withdraw
        report_error 'The scheduler, service definition, and Avahi service directory are required.'
        return 1
    fi
    lan_ip=$(nvram get lan_ipaddr)
    if [ -z "$lan_ip" ] || ! netstat -lntup | awk -v address="$lan_ip:631" -v owner="$daemon_pid/cupsd" '
        $1 ~ /^tcp/ && $4 == address && $7 == owner { found = 1 }
        END { exit !found }'; then
        withdraw
        report_error 'CUPS is not listening on the router LAN address.'
        return 1
    fi
    if ! chroot "$root" /usr/bin/ipptool -q -T 3 "ipp://$lan_ip:631/printers/$queue" \
        /usr/share/cups/ipptool/get-printer-attributes.test; then
        withdraw
        report_error 'The AirPrint queue did not answer IPP on the LAN address.'
        return 1
    fi
    temp_service=$service_live.tmp.$$
    if ! cp "$service_source" "$temp_service" || ! mv -f "$temp_service" "$service_live"; then
        rm -f "$temp_service"
        withdraw
        return 1
    fi
    if ! "$avahi" --reload; then
        withdraw
        return 1
    fi
}

stop_service() {
    result=0
    withdraw || result=1
    stop_scanner 15 || result=1
    if is_running; then
        kill -TERM "$daemon_pid" || return 1
        for attempt in 1 2 3 4 5 6 7 8 9 10; do
            owns_pid "$daemon_pid" || break
            sleep 1
        done
    fi
    for pid in $(pidof cupsd 2>/dev/null); do
        if owns_pid "$pid"; then
            report_error 'Debian CUPS is still running. Device mounts have been retained.'
            return 1
        fi
    done
    rm -f "$pid_file" || return 1
    [ "$result" = 0 ] || return "$result"
    release_devices
}

pre_unmount() {
    [ -n "$1" ] && find_root || return 0
    mount_path=$(readlink -f "$1") || return 0
    case "$opt_root" in "$mount_path"/*) ;; *) return 0 ;; esac
    awk -v path="$mount_path" '$2 == path && $3 == "ext4" { found=1 } END { exit !found }' /proc/mounts || return 0

    for delay in 0 2; do
        [ "$delay" = 0 ] || sleep "$delay"
        if sh /opt/etc/init.d/S61merlin-airprint stop; then
            logger -t merlin-airprint "AirPrint and AirScan stopped before unmounting $mount_path."
            return 0
        fi
    done
    logger -t merlin-airprint "Could not stop the bridge before unmounting $mount_path."
    return 1
}

select_scheduler() {
    scheduler=/usr/sbin/cupsd
    patched=/usr/local/libexec/merlin-airprint/cupsd
    if [ ! -x "$root$patched" ] || [ ! -r "$root$patched.debian-version" ]; then
        return
    fi
    IFS= read -r built_version < "$root$patched.debian-version" || return 0
    installed=$(chroot "$root" /usr/bin/dpkg-query -W -f='${Version}\n' cups-daemon libcups2 2>/dev/null) || return 0
    if [ -n "$built_version" ] && [ "$installed" = "$built_version
$built_version" ]; then
        scheduler=$patched
    else
        report_error 'The bundled scheduler needs a rebuild for the installed Debian CUPS version.'
    fi
}

start_service() {
    if ! is_running; then
        withdraw || return 1
        if pidof cupsd >/dev/null 2>&1; then
            report_error 'A different CUPS scheduler is running.'
            return 1
        fi
        select_scheduler
        if ! bind_devices || ! mkdir -p "$root/run/cups" "$root/var/log/cups" ||
            ! chroot "$root" "$scheduler" -t; then
            release_devices
            return 1
        fi
        startup_log=$root/var/log/cups/merlin-startup.log
        (
            trap '' HUP
            exec chroot "$root" "$scheduler" -f
        ) </dev/null > "$startup_log" 2>&1 &
        daemon_pid=$!
        if ! printf '%s\n' "$daemon_pid" > "$pid_file"; then
            kill -TERM "$daemon_pid" 2>/dev/null || :
            wait "$daemon_pid" 2>/dev/null || :
            release_devices
            return 1
        fi
        for attempt in 1 2 3 4 5; do
            if is_running && [ -S "$root/run/cups/cups.sock" ] &&
                LC_ALL=C chroot "$root" /usr/bin/lpstat -h /run/cups/cups.sock -r 2>/dev/null |
                    grep -Fxq 'scheduler is running'; then
                break
            fi
            if [ "$attempt" = 5 ]; then
                report_error "Debian CUPS did not start. See $startup_log"
                stop_service
                return 1
            fi
            sleep 1
        done
    fi
    if [ -s "$service_source" ]; then
        publish || return 1
        if [ -s "$scanner_config/bonjour.service.in" ]; then
            start_scanner || report_error "To retry AirScan, run sh $0 start-scanner."
        fi
    fi
}

refresh_supplies() {
    if ! is_running || [ ! -x "$root/usr/lib/cups/filter/canon-ink-levels" ]; then
        report_error 'Start Debian CUPS and install the Canon ink-level filter first.'
        return 1
    fi
    chroot "$root" /usr/bin/lp -h /run/cups/cups.sock -d "$queue" \
        -o document-format=application/vnd.cups-command -o job-sheets=none,none \
        -t 'Update Canon ink levels' <<'CUPS_COMMAND'
#CUPS-COMMAND
ReportLevels
CUPS_COMMAND
}

if [ "${0##*/}" = unmount ]; then
    set -- pre-unmount "${1-}"
fi

case "${1-}" in
    pre-unmount) pre_unmount "${2-}"; exit $? ;;
    start|stop|publish|withdraw|status|refresh-supplies|start-scanner|stop-scanner) ;;
    *) report_error "Usage: $0 {start|stop|status|publish|withdraw|refresh-supplies|start-scanner|stop-scanner}"; exit 2 ;;
esac

if [ "$1" = status ]; then
    if find_root && is_running; then
        printf 'Debian CUPS is running (PID %s).\n' "$daemon_pid"
        if scanner_running; then
            printf 'AirSane is running (PID %s).\n' "$scanner_pid"
        elif [ -s "$scanner_config/bonjour.service.in" ]; then
            report_error 'AirSane is stopped.'
        fi
        exit 0
    fi
    report_error 'Debian CUPS is stopped.'
    exit 1
fi

lock=/var/run/merlin-airprint.lock
if ! mkdir "$lock" 2>/dev/null; then
    report_error 'Another AirPrint service operation is in progress.'
    exit 1
fi
trap 'rmdir "$lock"' 0
trap 'exit 1' HUP INT TERM
if [ "$1" = withdraw ]; then
    withdraw_scanner && withdraw
    exit $?
fi
if ! find_root; then
    withdraw_scanner
    withdraw
    report_error 'The Debian print stack is not available on the ext4 Entware volume.'
    exit 1
fi
case "$1" in
    start) start_service ;;
    stop) stop_service ;;
    publish) publish ;;
    refresh-supplies) refresh_supplies ;;
    start-scanner) start_scanner ;;
    stop-scanner) stop_scanner ;;
esac
