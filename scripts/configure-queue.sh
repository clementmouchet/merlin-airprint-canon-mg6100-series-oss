#!/bin/sh

set -eu
export LC_ALL=C CUPS_SERVER=/run/cups/cups.sock
umask 077

queue=${AIRPRINT_QUEUE:-merlin-airprint}
display_name=${AIRPRINT_NAME:-Canon PIXMA MG6150 (AirPrint)}
resource=${AIRPRINT_RESOURCE:-auto}
print_stack=${AIRPRINT_STACK-}
driver=/usr/local/share/merlin-airprint/mg6150.ppd

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
    fail "Usage: $0 PRINTER_IPV4 [shared|unshared]"
fi

case "$queue" in ''|[-.]*|*[!A-Za-z0-9_.-]*) fail 'Invalid CUPS queue name.' ;; esac
case "$display_name" in ''|*[[:cntrl:]]*) fail 'Invalid AirPrint display name.' ;; esac
case "$resource" in ''|.|..|*[!A-Za-z0-9_.-]*) fail 'Invalid Canon LPD queue name.' ;; esac
case "$print_stack" in *[!A-Za-z0-9.+\ -]*) fail 'Invalid print stack description.' ;; esac
[ "${#queue}" -le 127 ] && [ "${#display_name}" -le 63 ] || fail 'The queue or display name is too long.'
ppd=/etc/cups/ppd/$queue.ppd

printer_ip=$1
case "$printer_ip" in
    ''|*[!0-9.]*) fail "Invalid printer IPv4 address: $printer_ip" ;;
esac
if ! awk -v ip="$printer_ip" 'BEGIN {
    if (split(ip, octets, /[.]/) != 4) exit 1
    for (i=1; i<=4; i++) {
        if (octets[i] !~ /^(0|[1-9][0-9]*)$/ || octets[i] > 255) exit 1
    }
}'; then
    fail "Invalid printer IPv4 address: $printer_ip"
fi
lpd_uri=lpd://$printer_ip/$resource
device_uri=canon-$lpd_uri
webpage_option="merlin-printer-webpage-default=http://$printer_ip/"
location="via $(uname -n)"
case "${2-}" in
    shared) share=true ;;
    unshared) share=false ;;
    '') share= ;;
    *) fail 'Sharing must be shared or unshared.' ;;
esac

[ -S "$CUPS_SERVER" ] || fail 'Start Debian CUPS before configuring the Canon queue.'
[ -x /usr/lib/cups/backend/canon-lpd ] || fail 'Install the Canon LPD backend before configuring the queue.'
exec 9>/run/cups/merlin-airprint-queue.lock
flock -n 9 || fail 'Another Canon queue configuration is in progress.'

work=$(mktemp -d /var/tmp/merlin-airprint-queue.XXXXXX)
trap 'rm -f "$work/normalized.ppd" "$work/lpstat.err"; rmdir "$work"' 0
trap 'exit 1' HUP INT TERM

existing=no
if destination=$(lpstat -v "$queue" 2> "$work/lpstat.err"); then
    existing=yes
    case "$destination" in
        "device for $queue: $device_uri"|"device for $queue: $lpd_uri") ;;
        *) fail "Existing queue $queue targets a different device." ;;
    esac
    [ -r "$ppd" ] || fail "Existing queue $queue has no readable PPD."
    grep -Eq '^\*NickName:[[:space:]]*"Canon PIXMA MG6150 - CUPS\+Gutenprint v[^"]+"[[:space:]]*$' "$ppd" ||
        fail 'The PPD is not the Canon PIXMA MG6150 Gutenprint driver.'
else
    grep -Fxq "lpstat: Invalid destination name in list \"$queue\"." "$work/lpstat.err" || {
        cat "$work/lpstat.err" >&2
        fail "Could not inspect queue $queue."
    }
    [ ! -e "$ppd" ] || fail "Existing PPD without a registered queue: $ppd"
fi

# Refresh existing MG6150 queues from the matching template, including
# installations that still point at Debian's original Gutenprint filter.
[ -x /usr/lib/cups/filter/rastertomg6100 ] && [ -r "$driver" ] ||
    fail 'The patched MG6100 filter and PPD are required.'
# Gutenprint expects its version at a fixed position in the PPD nickname.
have_ink_filter=0
if [ -x /usr/lib/cups/filter/canon-ink-levels ]; then have_ink_filter=1; fi
awk -v supplies="$have_ink_filter" -v stack="$print_stack" '
    BEGIN { sub(/ \+ Gutenprint [0-9.]+/, "", stack) }
    supplies && /^\*cupsCommands:/ { next }
    supplies && /^\*cupsFilter:[[:space:]]*"application\/vnd\.cups-command[[:space:]]/ { next }
    stack != "" && /^\*NickName:/ {
        sub(/ \(CUPS [^"]+\)"[[:space:]]*$/, "\"")
        sub(/"[[:space:]]*$/, " (" stack ")\"")
        if (length($0) - index($0, "\"") - 1 > 127) exit 1
    }
    { print }
    END {
        if (supplies) {
            print "*cupsCommands: \"ReportLevels\""
            print "*cupsFilter: \"application/vnd.cups-command 0 canon-ink-levels\""
        }
    }
' "$driver" > "$work/normalized.ppd" || fail 'Cannot label the MG6150 PPD.'

if [ "$existing" = no ]; then
    lpadmin -p "$queue" -E -D "$display_name" -L "$location" -v "$device_uri" \
        -P "$work/normalized.ppd" -o "$webpage_option" -o "printer-is-shared=${share:-false}"
else
    if ! cmp -s "$ppd" "$work/normalized.ppd"; then
        jobs=$(lpstat -W not-completed -o "$queue")
        [ -z "$jobs" ] || fail "Wait for active $queue jobs before applying PPD defaults."
        lpadmin -p "$queue" -P "$work/normalized.ppd"
    fi
    set -- -p "$queue" -L "$location" -o "$webpage_option"
    if [ "$destination" = "device for $queue: $lpd_uri" ]; then
        jobs=$(lpstat -W not-completed -o "$queue")
        [ -z "$jobs" ] || fail "Wait for active $queue jobs before enabling automatic ink refresh."
        set -- "$@" -v "$device_uri"
    fi
    if [ -n "${AIRPRINT_NAME-}" ]; then set -- "$@" -D "$display_name"; fi
    if [ -n "$share" ]; then set -- "$@" -o "printer-is-shared=$share"; fi
    lpadmin "$@"
fi

lpstat -v "$queue"
