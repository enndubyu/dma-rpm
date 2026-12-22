#!/bin/bash
# Create a distro-neutral SRPM for the commit recorded in dma-git.spec.
set -euo pipefail
packaging=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
mkdir -p -- "${1:-$PWD/srpms}"
output=$(cd -- "${1:-$PWD/srpms}" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
mkdir -p "$scratch"/{SPECS,SOURCES,SRPMS}
cp "$packaging/dma-git.spec" "$scratch/SPECS/"
spectool -g -s 0 -C "$scratch/SOURCES" "$scratch/SPECS/dma-git.spec"
cp "$packaging"/dma-queue.{service,timer} "$packaging"/dma-git.{te,fc} "$packaging"/*.patch "$scratch/SOURCES/"
rpmbuild --define "_topdir $scratch" --define 'dist %{nil}' -bs "$scratch/SPECS/dma-git.spec"
cp "$scratch"/SRPMS/*.src.rpm "$output/"
