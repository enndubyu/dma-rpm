#!/bin/bash
# Create only the stable, architecture-independent SRPM from checked-in sources.
set -euo pipefail
packaging=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
mkdir -p -- "${1:-$PWD/srpms}"
output=$(cd -- "${1:-$PWD/srpms}" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
mkdir -p "$scratch"/{SPECS,SOURCES,SRPMS}
cp "$packaging/dma.spec" "$scratch/SPECS/"
version=$(awk '$1 == "Version:" {print $2}' "$packaging/dma.spec")
archive=dma-$version.tar.gz
if [[ -f "$packaging/$archive" ]]; then
    cp "$packaging/$archive" "$scratch/SOURCES/"
else
    git clone --quiet --depth 1 --branch "v$version" \
        https://github.com/corecode/dma.git "$scratch/upstream"
    git -C "$scratch/upstream" archive --format=tar.gz --prefix="dma-$version/" \
        HEAD > "$scratch/SOURCES/$archive"
fi
cp "$packaging/"{*.patch,*.service,*.timer,*.te,*.fc} "$scratch/SOURCES/"
rpmbuild --define 'dist %{nil}' --define "_topdir $scratch" -bs "$scratch/SPECS/dma.spec"
cp "$scratch"/SRPMS/*.src.rpm "$output/"
