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

runuser -u builder -- rpmbuild "${rpm_args[@]}" -ba "$spec"
cp -r "$top/RPMS" "$top/SRPMS" "$output/"
rpm -qa | sort > "$output/installed-packages.txt"
cat /etc/os-release > "$output/build-os.txt"
echo "Build complete: $output/RPMS and $output/SRPMS"
