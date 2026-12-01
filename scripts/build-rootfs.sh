#!/bin/sh
set -eu

if [ "$#" -eq 2 ] && [ "$2" = patched ]; then
    set -- "$1"
fi
if [ "$#" -ne 1 ] || [ -z "$1" ]; then
    printf 'Usage: %s NEW_OUTPUT_DIRECTORY\n' "$0" >&2
    exit 2
fi

repo_dir=$(CDPATH= cd "$(dirname "$0")/.." && pwd -P)
case "$1" in
    /*) output_dir=$1 ;;
    *) output_dir=./$1 ;;
esac

umask 077
mkdir "$output_dir"

archive_name=debian-bookworm-arm64.tar.gz
archive=$output_dir/$archive_name
manifest=$output_dir/debian-packages.tsv
work_dir=$output_dir/.build
container_id=
finished=no

cleanup() {
    if [ -n "$container_id" ]; then
        docker rm "$container_id" >/dev/null || :
    fi
    rm -f "$work_dir/image-id" "$work_dir/rootfs.tar" "$work_dir/$archive_name" "$work_dir/debian-packages.tsv"
    rmdir "$work_dir" 2>/dev/null || :
    if [ "$finished" = no ]; then
        rm -f "$archive" "$archive.sha256" "$manifest"
        rmdir "$output_dir" 2>/dev/null || :
    fi
}

trap cleanup 0
trap 'exit 1' HUP INT TERM
mkdir "$work_dir"

docker build --pull --no-cache --platform linux/arm64 --load \
    --iidfile "$work_dir/image-id" "$repo_dir"
image_id=$(cat "$work_dir/image-id")
test "$(docker image inspect --format '{{.Os}}/{{.Architecture}}' "$image_id")" = linux/arm64

{
    printf 'binary_package\tbinary_version\tsource_package\tsource_version\n'
    docker run --rm --network none "$image_id" /usr/bin/dpkg-query -W \
        -f='${binary:Package}\t${Version}\t${source:Package}\t${source:Version}\n'
} > "$work_dir/debian-packages.tsv"
container_id=$(docker create --platform linux/arm64 --network none "$image_id" /bin/true)
docker export --output "$work_dir/rootfs.tar" "$container_id"
docker rm "$container_id" >/dev/null
container_id=

gzip -1n -c "$work_dir/rootfs.tar" > "$work_dir/$archive_name"
gzip -t "$work_dir/$archive_name"
tar -tzf "$work_dir/$archive_name" >/dev/null

if command -v sha256sum >/dev/null 2>&1; then
    checksum=$(sha256sum < "$work_dir/$archive_name")
else
    checksum=$(shasum -a 256 < "$work_dir/$archive_name")
fi
checksum=${checksum%% *}
mv "$work_dir/$archive_name" "$archive"
printf '%s  %s\n' "$checksum" "$archive_name" > "$archive.sha256"
mv "$work_dir/debian-packages.tsv" "$manifest"
size=$(wc -c < "$archive" | tr -d '[:space:]')
finished=yes

printf '\nRoot filesystem archive %s (%s bytes)\nSHA-256 %s\n' "$archive" "$size" "$checksum"
