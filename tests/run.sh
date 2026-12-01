#!/bin/sh
set -eu

usage() {
    printf 'Usage: %s [INSTALLER.tar.gz]\n' "$0"
}

case "$#" in
    0) ;;
    1)
        if [ "$1" = --help ]; then
            usage
            exit 0
        fi
        ;;
    *) usage >&2; exit 2 ;;
esac

suite=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
sh "$suite/configuration.sh"
[ "$#" -ne 0 ] || exit 0

archive=$1
installer=merlin-airprint-canon-mg6100-series-oss-patched
if [ ! -f "$archive" ] || [ ! -f "$archive.sha256" ]; then
    printf 'The installer archive and its adjacent .sha256 file are required.\n' >&2
    exit 2
fi
command -v docker >/dev/null 2>&1 || {
    printf 'Docker with linux/arm64 support is required for the installer tests.\n' >&2
    exit 2
}

check_checksum() {
    IFS=' ' read -r expected filename < "$1.sha256"
    if command -v sha256sum >/dev/null 2>&1; then
        actual=$(sha256sum < "$1")
    else
        actual=$(shasum -a 256 < "$1")
    fi
    if [ "$filename" != "${1##*/}" ] || [ "$expected" != "${actual%% *}" ]; then
        printf 'Checksum mismatch for %s.\n' "$1" >&2
        return 1
    fi
}

printf '\nInstaller archive and shell scripts\n'
work=$(mktemp -d "${TMPDIR:-/tmp}/merlin-airprint-tests.XXXXXXXX")
work=$(CDPATH= cd -- "$work" && pwd -P)
image=
cleanup() {
    if [ -n "$image" ]; then
        docker image rm "$image" >/dev/null || :
    fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

check_checksum "$archive"
tar -xzf "$archive" -C "$work"
bundle=$work/$installer
test -x "$bundle/install-airprint.sh"
test -x "$bundle/uninstall-airprint.sh"
test -s "$bundle/scripts/uninstall-on-router.sh"
test -s "$bundle/LICENSE"
test -s "$bundle/THIRD-PARTY-NOTICES.md"
rootfs=$bundle/debian-bookworm-arm64.tar.gz
check_checksum "$rootfs"
for script in "$bundle"/*.sh "$bundle"/scripts/*.sh; do sh -n "$script"; done
"$bundle/uninstall-airprint.sh" --help >/dev/null

printf '\nARM64 CUPS integration\n'
image=$(docker import --platform linux/arm64 "$rootfs")
docker run --rm -i --platform linux/arm64 --network none \
    --env AIRPRINT_TEST_CONTAINER=1 \
    --mount "type=bind,source=$bundle,target=/bundle,readonly" \
    "$image" /bin/sh -s < "$suite/cups.sh"

printf '\nARM64 scanner integration\n'
docker run --rm -i --platform linux/arm64 --network none \
    --env AIRPRINT_TEST_CONTAINER=1 \
    --mount "type=bind,source=$bundle,target=/bundle,readonly" \
    "$image" /bin/sh -s < "$suite/scanner.sh"
printf '\nInstaller, CUPS, and scanner integration passed.\n'
