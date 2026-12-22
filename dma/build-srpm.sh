#!/bin/bash
# Create the architecture-independent dma SRPM from the spec and its upstream archive.
set -euo pipefail
packaging=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
mkdir -p -- "${1:-$PWD/srpms}"
output=$(cd -- "${1:-$PWD/srpms}" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
mkdir -p "$scratch"/{SPECS,SOURCES,SRPMS}
cp "$packaging/dma.spec" "$scratch/SPECS/"
spectool -g -s 0 -C "$scratch/SOURCES" "$scratch/SPECS/dma.spec"
cp "$packaging/"{*.patch,*.service,*.timer,*.te,*.fc} "$scratch/SOURCES/"
rpmbuild --define 'dist %{nil}' --define "_topdir $scratch" -bs "$scratch/SPECS/dma.spec"
cp "$scratch"/SRPMS/*.src.rpm "$output/"
