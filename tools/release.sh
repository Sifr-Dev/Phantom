#!/bin/sh
# Build a deterministic, Zig-fetchable source archive for a release tag.
#
#   tools/release.sh v0.3.0-rc.1
#
# Produces dist/phantom-<version>.tar.gz from the tree at that tag (git
# archive: tracked files only, root build.zig.zon included), prints its
# SHA-256, and prints the exact commands a consumer uses.
#
# A consumer adds the package with the checksum Zig computes on first fetch:
#
#   zig fetch --save https://github.com/Sifr-Dev/Phantom/releases/download/v0.3.0-rc.1/phantom-0.3.0-rc.1.tar.gz
#
# Run only after CI is green for that tag; see CHANGELOG.md and docs/RELEASE.md.
set -eu

if [ $# -ne 1 ]; then
    echo "usage: $0 <tag>            e.g. $0 v0.3.0-rc.1" >&2
    exit 2
fi
tag=$1
version=${tag#v}

here=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$here"

if ! git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
    echo "release: tag $tag does not exist; tag only after CI is green" >&2
    exit 1
fi
if [ -n "$(git status --porcelain)" ]; then
    echo "release: working tree is dirty; refusing to package" >&2
    exit 1
fi
if [ ! -f build.zig.zon ] || ! grep -q "\.version = \"$version\"" build.zig.zon; then
    echo "release: build.zig.zon version does not match $version" >&2
    exit 1
fi

mkdir -p dist
archive="dist/phantom-$version.tar.gz"
git archive --format=tar.gz --prefix="phantom-$version/" -o "$archive" "$tag"

sha=$(sha256sum "$archive" | cut -d' ' -f1)
print_sha=$(printf '%s' "$sha" | tr 'a-f' 'A-F')
printf 'archive: %s\nsha256:  %s\n\n' "$archive" "$print_sha"

cat <<EOF
consume (Zig recomputes the package hash from the archive):

  zig fetch --save https://github.com/Sifr-Dev/Phantom/releases/download/$tag/phantom-$version.tar.gz

archive contents are the tree at $tag, so build.zig.zon sits at the root and
the package name is .phantom with modules phantom, phantom-term and
phantom-audio.
EOF
