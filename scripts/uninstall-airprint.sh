#!/bin/sh
set -eu

usage() {
    cat <<'USAGE'
Usage: sh uninstall-airprint.sh --router USER@HOST [--purge-backups]

Remove the AirPrint bridge, its startup helper, and its data from the router.
Use --purge-backups to also remove its timestamped before-replacement backups.
Connect over LAN SSH with a verified host key and key-based login.
USAGE
}

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

router=
backups=keep-backups
while [ "$#" -gt 0 ]; do
    case "$1" in
        --router)
            [ "$#" -ge 2 ] && [ -n "$2" ] || fail 'Missing value for --router.'
            router=$2
            shift 2
            ;;
        --purge-backups) backups=purge-backups; shift ;;
        --help|-h) usage; exit 0 ;;
        *) usage >&2; fail "Unknown option: $1." ;;
    esac
done
case "$router" in
    ''|-*|*[!A-Za-z0-9_@.:%-]*) fail 'Specify a router SSH hostname, address, or alias with --router.' ;;
esac

script_dir=$(CDPATH= cd "$(dirname "$0")" && pwd -P)
payload=$script_dir/uninstall-on-router.sh
if [ ! -r "$payload" ]; then
    payload=$script_dir/scripts/uninstall-on-router.sh
fi
[ -r "$payload" ] || fail 'Run this uninstaller from an extracted bundle or project checkout.'

exec ssh -T -o BatchMode=yes -o StrictHostKeyChecking=yes -o UpdateHostKeys=no \
    -o ClearAllForwardings=yes -o ConnectTimeout=8 "$router" "sh -s $backups" < "$payload"
