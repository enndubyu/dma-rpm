#!/bin/bash
# Advance the checked-in spec to the current upstream master snapshot.
set -euo pipefail
packaging=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
spec=$packaging/dma-git.spec
recorded=$(awk '$1 == "%global" && $2 == "commit" {print $3}' "$spec")
if [[ ! $recorded =~ ^[0-9a-f]{40}$ ]]; then
    echo "Expected one full commit hash in $spec" >&2
    exit 1
fi

scratch=$(mktemp -d)
updated=
trap 'rm -rf -- "$scratch"; if [[ -n $updated ]]; then rm -f -- "$updated"; fi' EXIT
git clone --quiet --branch master --single-branch \
    "${DMA_GIT_REPO:-https://github.com/corecode/dma.git}" "$scratch/upstream"
commit=$(git -C "$scratch/upstream" rev-parse HEAD)
if [[ $commit == "$recorded" ]]; then
    printf 'Spec already tracks upstream master at %s\n' "$commit"
    exit 0
fi
if ! git -C "$scratch/upstream" merge-base --is-ancestor "$recorded" "$commit"; then
    echo "Upstream master did not advance from $recorded. Review the history before updating." >&2
    exit 1
fi

count=$(git -C "$scratch/upstream" rev-list --count HEAD)
base=$(tr -d '\r\n' < "$scratch/upstream/VERSION")
base=${base#v}
if [[ ! $base =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
    echo "Unsupported upstream VERSION: $base" >&2
    exit 1
fi

changelog_header=
if [[ ${GITHUB_ACTIONS:-} == true ]]; then
    changelog_date=$(LC_ALL=C date -u '+%a %b %d %Y')
    changelog_author="${GITHUB_ACTOR} <${GITHUB_ACTOR_ID}+${GITHUB_ACTOR}@users.noreply.github.com>"
    changelog_header="* $changelog_date $changelog_author - $base^git$count.g${commit:0:12}-0"
fi

updated=$(mktemp "$spec.XXXXXX")
if ! awk -v commit="$commit" -v count="$count" -v base="$base" \
    -v changelog_header="$changelog_header" '
    $1 == "%global" && $2 == "commit" { $0 = "%global commit " commit; commits++ }
    $1 == "%global" && $2 == "commit_count" { $0 = "%global commit_count " count; counts++ }
    $1 == "%global" && $2 == "base_version" { $0 = "%global base_version " base; versions++ }
    $1 == "Release:" { $0 = "Release:        0%{?dist}"; releases++ }
    { print }
    /^%changelog[[:space:]]*$/ && changelog_header != "" {
        print changelog_header
        print "- Update to upstream commit " commit "."
        print ""
        changelogs++
    }
    END {
        if (commits != 1 || counts != 1 || versions != 1 || releases != 1 ||
            (changelog_header != "" && changelogs != 1)) exit 1
    }
' "$spec" > "$updated"; then
    echo "Expected exactly one commit, commit_count, base_version and Release, and a changelog section in CI, in $spec" >&2
    exit 1
fi
chmod --reference="$spec" "$updated"
mv -f -- "$updated" "$spec"
printf 'Updated dma-git.spec to %s^git%s.g%s-0\n' "$base" "$count" "${commit:0:12}"
