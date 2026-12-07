#!/bin/bash
# Installs a release of jj into a folder, so that the tests can run against
# the oldest jj Roga reads (decision 141) and the newest. Homebrew's formula on
# a runner can be older than both, since runners don't update Homebrew.
#
# Usage: Scripts/install-jj.sh <version, or newest> <install folder> [sha256 of the archive]
#
# jj's releases on GitHub list each archive's sha256. Without a checksum here,
# the archive is checked against that digest. Finding the newest release, or
# that digest, needs gh signed in or GH_TOKEN set.
set -euo pipefail

usage="usage: install-jj.sh <version, or newest> <install folder> [sha256]"
version="${1:?$usage}"
prefix="${2:?$usage}"
checksum="${3:-}"

case "$(uname -m)" in
    arm64) target=aarch64-apple-darwin ;;
    x86_64) target=x86_64-apple-darwin ;;
    *) echo "jj has no release for $(uname -m)" >&2; exit 1 ;;
esac

if [ "$version" = newest ]; then
    tag="$(gh release view --repo jj-vcs/jj --json tagName --jq .tagName)"
else
    tag="v$version"
fi
archive="jj-$tag-$target.tar.gz"
if [ -z "$checksum" ]; then
    checksum="$(gh release view "$tag" --repo jj-vcs/jj --json assets \
        --jq ".assets[] | select(.name == \"$archive\") | .digest" | sed 's/^sha256://')"
    [ -n "$checksum" ] || { echo "GitHub lists no digest for $archive" >&2; exit 1; }
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

curl -fsSL -o "$work/$archive" "https://github.com/jj-vcs/jj/releases/download/$tag/$archive"
echo "$checksum  $work/$archive" | shasum -a 256 -c -
mkdir -p "$work/unpacked" "$prefix"
tar -xzf "$work/$archive" -C "$work/unpacked"
program="$(find "$work/unpacked" -type f -name jj | head -1)"
[ -n "$program" ] || { echo "$archive has no jj in it" >&2; exit 1; }
install -m 755 "$program" "$prefix/jj"
"$prefix/jj" --version
