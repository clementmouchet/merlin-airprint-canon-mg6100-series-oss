#!/bin/sh
set -eu

if [ "$#" -ne 2 ] || [ -z "$1" ] || [ -z "$2" ]; then
    printf 'Usage: %s INSTALLER_DIRECTORY NEW_OUTPUT_DIRECTORY\n' "$0" >&2
    exit 2
fi

repo_dir=$(CDPATH= cd "$(dirname "$0")/.." && pwd -P)
inputs=$(CDPATH= cd "$1" && pwd -P)
case "$2" in
    /*) output=$2 ;;
    *) output=./$2 ;;
esac

checksum() {
    if command -v sha256sum >/dev/null 2>&1; then
        digest=$(sha256sum < "$1")
    else
        digest=$(shasum -a 256 < "$1")
    fi
    printf '%s\n' "${digest%% *}"
}

project=merlin-airprint-canon-mg6100-series-oss
name=$project-debian-source
archive=$output/$name.tar.gz
work=$output/.build
bundle=$work/$name
container_id=
finished=no

umask 077
mkdir "$output"
cleanup() {
    if [ -n "$container_id" ]; then docker rm "$container_id" >/dev/null || :; fi
    rm -rf "$work"
    if [ "$finished" = no ]; then
        rm -f "$archive" "$archive.sha256"
        rmdir "$output" 2>/dev/null || :
    fi
}
trap cleanup 0
trap 'exit 1' HUP INT TERM
mkdir -p "$bundle/sources"

installer=$project-patched
filename=$installer.tar.gz
IFS=' ' read -r expected listed < "$inputs/$filename.sha256"
if [ "$listed" != "$filename" ] || [ "$(checksum "$inputs/$filename")" != "$expected" ]; then
    printf 'Installer checksum mismatch for %s.\n' "$filename" >&2
    exit 1
fi
tar -xOzf "$inputs/$filename" "$installer/debian-packages.tsv" > "$bundle/patched-packages.tsv"
tar -xOzf "$inputs/$filename" "$installer/debian-bookworm-arm64.tar.gz" |
    tar -xzf - -C "$work" usr/local/share/doc/airsane/airsane-source.tar.gz \
        usr/local/share/doc/sane-pixma/sane-backends-source.tar.gz \
        usr/local/share/doc/sane-pixma/sane-pixma-scan-job.patch
for upstream_archive in airsane/airsane-source.tar.gz sane-pixma/sane-backends-source.tar.gz; do
    tar -tzf "$work/usr/local/share/doc/$upstream_archive" >/dev/null
    mv "$work/usr/local/share/doc/$upstream_archive" "$bundle/sources/"
done

LC_ALL=C awk -F '\t' '
    FNR == 1 {
        if ($0 != "binary_package\tbinary_version\tsource_package\tsource_version") exit 1
        next
    }
    NF != 4 || $3 !~ /^[a-z0-9][a-z0-9+.-]+$/ || $4 !~ /^[0-9][A-Za-z0-9.+:~-]*$/ { exit 1 }
    { print $3 "=" $4 }
' "$bundle/patched-packages.tsv" > "$work/source-pairs"
LC_ALL=C sort -u "$work/source-pairs" > "$bundle/debian-source-versions.txt"
test -s "$bundle/debian-source-versions.txt"

docker pull debian:bookworm-slim
container_id=$(docker create -i debian:bookworm-slim /bin/sh -s)
docker cp "$bundle/debian-source-versions.txt" "$container_id:/source-pairs"
docker start -a -i "$container_id" <<'DEBIAN_SOURCES'
set -eu
sed -i 's/^Types: deb$/Types: deb deb-src/' /etc/apt/sources.list.d/debian.sources
apt-get update -qq
mkdir /sources
chown _apt /sources
cd /sources
xargs apt-get source -qq --download-only --only-source < /source-pairs
DEBIAN_SOURCES
test "$(docker inspect --format '{{.State.ExitCode}}' "$container_id")" = 0
docker cp "$container_id:/sources/." "$bundle/sources"
docker rm "$container_id" >/dev/null
container_id=

requested=$(wc -l < "$bundle/debian-source-versions.txt" | tr -d '[:space:]')
found=$(find "$bundle/sources" -type f -name '*.dsc' | wc -l | tr -d '[:space:]')
if [ "$found" != "$requested" ]; then
    printf 'Expected %s Debian source descriptors, found %s.\n' "$requested" "$found" >&2
    exit 1
fi

cp "$repo_dir/LICENSE" "$repo_dir/THIRD-PARTY-NOTICES.md" "$repo_dir/Dockerfile" "$repo_dir/.dockerignore" "$bundle/"
cp -R "$repo_dir/patches" "$bundle/"
tar -xzf "$inputs/$filename" -C "$work" "$installer/printing"
mv "$work/$installer/printing" "$bundle/"
cp "$work/usr/local/share/doc/sane-pixma/sane-pixma-scan-job.patch" "$bundle/patches/"
COPYFILE_DISABLE=1 tar -cf "$work/source.tar" -C "$work" "$name"
gzip -1n -c "$work/source.tar" > "$archive"
gzip -t "$archive"
printf '%s  %s.tar.gz\n' "$(checksum "$archive")" "$name" > "$archive.sha256"
finished=yes
printf 'Source archive for AirSane, SANE PIXMA, and %s Debian package versions: %s\n' "$found" "$archive"
