#!/bin/bash
# Create a distro-neutral SRPM for the commit recorded in dma-git.spec.
set -euo pipefail
packaging=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
mkdir -p -- "${1:-$PWD/srpms}"
output=$(cd -- "${1:-$PWD/srpms}" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
commit=$(awk '$1 == "%global" && $2 == "commit" {print $3}' "$packaging/dma-git.spec")
if [[ ! $commit =~ ^[0-9a-f]{40}$ ]]; then
    echo 'Expected one full commit hash in dma-git.spec' >&2
    exit 1
fi
git init --quiet "$scratch/upstream"
git -C "$scratch/upstream" fetch --quiet --depth 1 \
    "${DMA_GIT_REPO:-https://github.com/corecode/dma.git}" "$commit"
top=$scratch/rpmbuild
mkdir -p "$top"/{SOURCES,SPECS,SRPMS}
cp "$packaging/dma-git.spec" "$top/SPECS/"

git -C "$scratch/upstream" archive --format=tar.gz --prefix="dma-$commit/" \
    "$commit" > "$top/SOURCES/dma-$commit.tar.gz"
cp "$packaging"/dma-queue.{service,timer} "$packaging"/dma-git.{te,fc} "$packaging"/*.patch "$top/SOURCES/"
rpmbuild --define "_topdir $top" --define 'dist %{nil}' -bs "$top/SPECS/dma-git.spec"
cp "$top"/SRPMS/*.src.rpm "$output/"
printf 'Built dma-git SRPM for commit %s\n' "$commit"
