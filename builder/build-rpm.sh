#!/bin/bash
set -euo pipefail
shopt -s nullglob

if [[ $# != 1 || ! -f $1 || $1 != *.src.rpm ]]; then
    echo 'Usage: build-rpm /input/package.src.rpm' >&2
    exit 2
fi
output=${OUTPUT_DIR:-/output}
mkdir -p "$output"
exec > >(tee "$output/build.log") 2>&1
top=$(mktemp -d /home/builder/rpmbuild.XXXXXX)
install -d -o builder -g builder "$top" "$top"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS}
install -o builder -g builder -m 0644 "$1" /home/builder/input.src.rpm
rpm_args=(--define "_topdir $top")
runuser -u builder -- rpm "${rpm_args[@]}" -i /home/builder/input.src.rpm
specs=("$top"/SPECS/*.spec)
[[ ${#specs[@]} == 1 ]] || { echo 'Expected exactly one spec file'; exit 2; }
spec=${specs[0]}
dnf -y builddep "$spec"

# EL8's RPM does not support -br. Neither dma spec has dynamic requirements.
# Only enter that resolution loop when a spec actually declares them.
resolved=1
if grep -Eq '^[[:space:]]*%generate_buildrequires([[:space:]]|$)' "$spec"; then
if ! rpmbuild --help | grep -q -- '-br'; then
    echo 'This target RPM does not support dynamic build requirements.' >&2
    exit 1
fi
resolved=0
for attempt in {1..20}; do
    rm -f "$top"/SRPMS/*.buildreqs.nosrc.rpm
    status=0
    runuser -u builder -- rpmbuild "${rpm_args[@]}" -br "$spec" || status=$?
    if [[ $status == 0 ]]; then resolved=1; break; fi
    [[ $status == 11 ]] || exit "$status"
    requirements=("$top"/SRPMS/*.buildreqs.nosrc.rpm)
    [[ ${#requirements[@]} -gt 0 ]] || { echo 'Missing build requirements RPM'; exit 1; }
    dnf -y builddep "${requirements[@]}"
done
fi
[[ $resolved == 1 ]] || { echo 'Dynamic dependencies did not converge'; exit 1; }
runuser -u builder -- rpmbuild "${rpm_args[@]}" -ba "$spec"
cp -r "$top/RPMS" "$top/SRPMS" "$output/"
rpm -qa | sort > "$output/installed-packages.txt"
cat /etc/os-release > "$output/build-os.txt"
echo "Build complete: $output/RPMS and $output/SRPMS"
