#!/bin/sh

if ! type nvram >/dev/null 2>&1; then
    printf '%s\n' 'Run this script on the Asuswrt-Merlin router over SSH.' >&2
    exit 1
fi

printf '\n%s\n' 'Firmware and LAN'
printf 'Architecture: %s\n' "$(uname -m)"
printf 'Kernel: %s\n' "$(uname -r)"
for key in productid firmver buildno extendno lan_ipaddr lan_netmask jffs2_scripts; do
    printf '%s=%s\n' "$key" "$(nvram get "$key")"
done

printf '\n%s\n' 'Memory'
free

printf '\n%s\n' 'Storage'
mount
df -h
if [ -d /opt ]; then
    printf '/opt resolves to %s\n' "$(readlink -f /opt)"
    if [ -x /opt/bin/opkg ]; then
        printf '%s\n' 'Entware opkg is present.'
    fi
else
    printf '%s\n' '/opt is unavailable.'
fi

printf '\n%s\n' 'Print and discovery listeners'
if listeners=$(netstat -lntup 2>/dev/null || netstat -lntu 2>/dev/null); then
    printf '%s\n' "$listeners" | awk '
        ($1 ~ /^tcp/ && $4 ~ /:631$/) || ($1 ~ /^udp/ && $4 ~ /:5353$/) {
            print
            found = 1
        }
        END { if (!found) print "No TCP 631 or UDP 5353 listeners found." }
    '
else
    printf '%s\n' 'Could not read listeners with netstat.'
fi
ps | awk '/[a]vahi-daemon|[m]DNSResponder/ { print }'

printf '\n%s\n' 'Avahi services and JFFS hooks'
for directory in /tmp/avahi/services /jffs/scripts; do
    printf '%s\n' "$directory"
    if [ -d "$directory" ]; then
        ls -l "$directory"
    else
        printf '%s\n' 'Directory is unavailable.'
    fi
done
