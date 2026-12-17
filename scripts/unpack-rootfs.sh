#!/bin/sh
set -eu

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

[ "$#" -eq 1 ] || fail 'Usage: unpack-rootfs.sh PATH/debian-bookworm-arm64.tar.gz'
[ "$(uname -m)" = aarch64 ] || fail 'The router must run AArch64 Merlin firmware.'

archive=$(readlink -f "$1") || fail 'Cannot resolve the archive path.'
[ -f "$archive" ] && [ -f "$archive.sha256" ] || fail 'The archive and its .sha256 sidecar are required.'
IFS=' ' read -r expected filename < "$archive.sha256" || fail 'Cannot read the SHA-256 sidecar.'
[ "$filename" = "${archive##*/}" ] || fail 'The sidecar names a different archive.'
case "$expected" in *[!0-9a-f]*) fail 'Invalid SHA-256 in sidecar.' ;; esac
[ "${#expected}" -eq 64 ] || fail 'Invalid SHA-256 length.'

opt_root=$(readlink -f /opt)
if ! awk -v opt="$opt_root" '$3 == "ext4" && index(opt, $2 "/") == 1 { found=1 }
        END { exit !found }' /proc/mounts; then
    fail '/opt must resolve to Entware on a mounted ext4 volume.'
fi

base=/opt/var/lib/merlin-airprint
root=$base/rootfs
if [ -e "$root" ] || [ -L "$root" ]; then
    fail "An installation already exists at $root. Stop it and preserve it before restoring."
fi

printf '%s\n' 'Checking the Debian archive on the router.'
checksum=$(/usr/sbin/openssl dgst -sha256 "$archive")
[ "${checksum##* }" = "$expected" ] || fail 'Archive SHA-256 does not match the sidecar.'

umask 077
mkdir -p "$base"
lock=$base/.unpack.lock
mkdir "$lock" || fail 'Another root filesystem restore is in progress.'
staging=
trap 'if [ -n "$staging" ]; then rm -rf "$staging"; fi; rmdir "$lock"' EXIT
trap 'exit 1' HUP INT TERM
stage_dir=$base/.rootfs.$$
mkdir "$stage_dir"
staging=$stage_dir
printf '%s\n' 'Extracting Debian to the Entware drive. This can take several minutes.'
tar -xzf "$archive" -C "$staging"
# The exported archive has no root directory entry. The CUPS lp user needs traversal.
chmod 0755 "$staging"
chroot "$staging" /bin/true
chroot "$staging" /usr/bin/dpkg-query -W cups-daemon cups-filters ghostscript printer-driver-gutenprint

[ ! -e "$root" ] && [ ! -L "$root" ] || fail "Another installation appeared at $root."
mv "$staging" "$root"
staging=
printf 'Debian print stack extracted to %s\n' "$root"
