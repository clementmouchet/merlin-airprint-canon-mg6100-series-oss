#!/bin/sh
set -eu

base=/opt/var/lib/merlin-airprint
root=$base/rootfs
helper_dir=/opt/etc/init.d
helper=$helper_dir/S61merlin-airprint
unmount_hook=/jffs/scripts/unmount
service_name=mg6150-airprint.service
saved=$base/$service_name
live=/tmp/avahi/services/$service_name
scanner_live=/tmp/avahi/services/mg6150-airscan.service
avahi=/usr/sbin/avahi-daemon

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

case "$#:${1-}" in
    1:keep-backups|1:purge-backups) backups=$1 ;;
    *) fail 'Run uninstall-airprint.sh from the setup computer.' ;;
esac

effective_uid=$(awk '$1 == "Uid:" { print $3 }' "/proc/$$/status")
[ "$(uname -m)" = aarch64 ] && [ "$effective_uid" = 0 ] ||
    fail 'Uninstall requires an administrator shell on an AArch64 Merlin router.'
opt_root=$(readlink -f /opt)
awk -v opt="$opt_root" '$3 == "ext4" && index(opt, $2 "/") == 1 { found=1 } END { exit !found }' /proc/mounts ||
    fail 'Mount the ext4 Entware USB volume before uninstalling.'
[ "$(readlink -f "$helper_dir")" = "$opt_root/etc/init.d" ] && [ -d "$helper_dir" ] ||
    fail 'Cannot locate the Entware startup directory on the USB volume.'
ancestor=$base
while [ ! -e "$ancestor" ] && [ ! -L "$ancestor" ]; do ancestor=${ancestor%/*}; done
[ "$(readlink -f "$ancestor")" = "$opt_root${ancestor#/opt}" ] ||
    fail 'The AirPrint installation directory is outside its expected location.'

umask 077
mkdir -p "$base"
upload_lock=$base/.upload.lock
installer_lock=$base/.installer.lock
unpack_lock=$base/.unpack.lock
service_lock=/var/run/merlin-airprint.lock

trap 'exit 1' HUP INT TERM
mkdir "$upload_lock" || fail 'An AirPrint installation or removal is in progress.'
trap 'rmdir "$upload_lock"' EXIT
mkdir "$installer_lock" || fail 'An AirPrint installer is in progress.'
trap 'rmdir "$installer_lock" "$upload_lock"' EXIT
mkdir "$unpack_lock" || fail 'An AirPrint filesystem restore is in progress.'
trap 'rmdir "$unpack_lock" "$installer_lock" "$upload_lock"' EXIT

[ ! -L "$root" ] || fail 'The AirPrint chroot is a symbolic link. Check its location before uninstalling.'
reload=no
if [ -e "$live" ] || [ -L "$live" ] || [ -f "$saved" ] ||
    [ -e "$scanner_live" ] || [ -L "$scanner_live" ]; then reload=yes; fi
if [ -f "$helper" ] && [ ! -L "$helper" ] && [ -d "$root" ]; then
    # A partial installation may lack the CUPS binary or queue file the helper needs.
    sh "$helper" stop || :
fi
mkdir "$service_lock" || fail 'An AirPrint service operation is in progress. Retry when it finishes.'
trap 'rmdir "$service_lock" "$unpack_lock" "$installer_lock" "$upload_lock"' EXIT

# The service could have restarted between stopping it and taking its lock.
installed_root=$opt_root/var/lib/merlin-airprint/rootfs
for entry in /proc/[0-9]*/root; do
    process_root=$(readlink "$entry" 2>/dev/null) || continue
    case "$process_root" in
        "$installed_root"|"$installed_root"/*)
            fail 'A process is still using the AirPrint chroot. Stop it before retrying.' ;;
    esac
done

set -- "$root" "$base/queue-name" "$saved" "$helper" "$live" "$scanner_live"
for path in "$base"/.install-upload.* "$base"/.rootfs.* "$live".tmp.* "$scanner_live".tmp.*; do
    case "${path##*.}" in ''|*[!0-9]*) continue ;; esac
    set -- "$@" "$path"
done
if [ "$backups" = purge-backups ]; then
    for path in "$base"/before-replacement-????????-??????; do
        stamp=${path##*/before-replacement-}
        case "${stamp%-*}${stamp#*-}" in *[!0-9]*) continue ;; esac
        set -- "$@" "$path"
    done
fi

for path do
    [ -e "$path" ] || [ -L "$path" ] || continue
    parent=$(readlink -f "${path%/*}") || fail "Cannot resolve the parent of $path."
    # Check bind mounts as well as mounts on a different filesystem before removing anything.
    AIRPRINT_REMOVE_PATH="$parent/${path##*/}" AIRPRINT_BASE_PATH="$opt_root/var/lib/merlin-airprint" awk '
        BEGIN {
            path=ENVIRON["AIRPRINT_REMOVE_PATH"]
            base=ENVIRON["AIRPRINT_BASE_PATH"]
        }
        {
            target=$5
            gsub(/\\040/, " ", target)
            gsub(/\\011/, "\t", target)
            gsub(/\\012/, "\n", target)
            gsub(/\\134/, sprintf("%c", 92), target)
            if (target == base || target == path || index(target, path "/") == 1) {
                print "Mounted path: " target
                busy=1
            }
        }
        END { exit (busy ? 1 : 0) }
    ' /proc/self/mountinfo || fail "Cannot safely remove $path. Check the mounted paths before retrying."
done

rm -f "$live" "$scanner_live"
if [ "$reload" = yes ] && "$avahi" --check; then
    "$avahi" --reload || fail 'Merlin Avahi could not reload its services. Retry after Avahi is running correctly.'
fi

if [ -L "$unmount_hook" ] && [ "$(readlink "$unmount_hook")" = "$helper" ]; then
    rm -f "$unmount_hook"
fi
for path do
    case "$path" in
        "$base/queue-name"|"$saved"|"$helper"|"$live"|"$live".tmp.*|"$scanner_live"|"$scanner_live".tmp.*) rm -f "$path" ;;
        *) rm -rf "$path" ;;
    esac
done

rmdir "$unpack_lock" "$installer_lock" "$upload_lock"
trap 'rmdir "$service_lock"' EXIT
rmdir "$base" 2>/dev/null || :
printf '%s\n' 'AirPrint uninstalled from the router.'
if [ -d "$base" ]; then
    printf 'Preserved remaining files in %s.\n' "$base"
fi
