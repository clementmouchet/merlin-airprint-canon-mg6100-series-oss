#!/bin/sh
set -eu

if [ "$#" -eq 2 ] && [ "$1" = patched ]; then
    shift
fi
if [ "$#" -ne 1 ] || [ -z "$1" ]; then
    printf 'Usage: %s NEW_OUTPUT_DIRECTORY\n' "$0" >&2
    exit 2
fi

repo_dir=$(CDPATH= cd "$(dirname "$0")/.." && pwd -P)
case "$1" in
    /*) output=$1 ;;
    *) output=./$1 ;;
esac

name=merlin-airprint-canon-mg6100-series-oss-patched
archive=$output/$name.tar.gz
work=$output/.build
bundle=$work/$name
finished=no

umask 077
mkdir "$output"
cleanup() {
    rm -rf "$work"
    if [ "$finished" = no ]; then
        rm -f "$archive" "$archive.sha256"
        rmdir "$output" 2>/dev/null || :
    fi
}
trap cleanup 0
trap 'exit 1' HUP INT TERM
mkdir "$work"

for file in README.md LICENSE THIRD-PARTY-NOTICES.md Dockerfile .dockerignore \
    scripts/install-airprint.sh scripts/uninstall-airprint.sh scripts/uninstall-on-router.sh; do
    if [ ! -r "$repo_dir/$file" ]; then
        printf 'Required bundle file is missing: %s\n' "$file" >&2
        exit 1
    fi
done

sh "$repo_dir/scripts/build-rootfs.sh" "$bundle"
cp "$repo_dir/README.md" "$repo_dir/LICENSE" "$repo_dir/THIRD-PARTY-NOTICES.md" \
    "$repo_dir/Dockerfile" "$repo_dir/.dockerignore" "$bundle/"
cp -R "$repo_dir/config" "$repo_dir/scripts" "$repo_dir/patches" "$repo_dir/printing" "$repo_dir/docs" "$bundle/"
install -m 0755 "$repo_dir/scripts/install-airprint.sh" "$repo_dir/scripts/uninstall-airprint.sh" "$bundle/"
COPYFILE_DISABLE=1 tar -cf "$work/bundle.tar" -C "$work" "$name"
gzip -1n -c "$work/bundle.tar" > "$archive"
gzip -t "$archive"
if command -v sha256sum >/dev/null 2>&1; then
    checksum=$(sha256sum < "$archive")
else
    checksum=$(shasum -a 256 < "$archive")
fi
printf '%s  %s.tar.gz\n' "${checksum%% *}" "$name" > "$archive.sha256"
finished=yes
printf '\nBundle %s\nChecksum %s.sha256\n' "$archive" "$archive"
