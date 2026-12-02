#!/bin/bash
set -euo pipefail
exec > >(tee /results/target-tests.log) 2>&1
arch=$(rpm --eval '%{_arch}')
sbindir=$(rpm --eval '%{_sbindir}')
stable=(/results/dma/RPMS/"$arch"/dma-0*.rpm /results/dma/RPMS/noarch/dma-selinux-*.rpm)
development=(/results/dma-git/RPMS/"$arch"/dma-git-0*.rpm /results/dma-git/RPMS/noarch/dma-git-selinux-*.rpm)
dnf -y install openssl python3 python3-rpm socat stunnel hostname "${stable[@]}"
rpm -V dma dma-selinux
printf '\n# preserve local mail configuration\n' >> /etc/dma/dma.conf
printf '\n# preserve local credential configuration\n' >> /etc/dma/auth.conf
sha256sum /etc/dma/dma.conf /etc/dma/auth.conf > /tmp/config-before.sha256
mkdir -p /tmp/dma-fixture-config
check_series() {
    series=$1
    module=$2
    sha256sum -c /tmp/config-before.sha256
    alternatives --display mta | grep "$sbindir/sendmail.$series - priority"
    semodule -l | grep -E "^$module([[:space:]]|$)"
    matchpathcon "$sbindir/dma" | grep ':sendmail_exec_t:'
    matchpathcon /usr/libexec/dma/dma-mbox-create | grep ':sendmail_exec_t:'
    matchpathcon /etc/dma/auth.conf | grep ':etc_mail_t:'
    matchpathcon /var/spool/dma | grep ':mqueue_spool_t:'
    stat -c '%a %U:%G %n' "$sbindir/dma" /usr/libexec/dma/dma-mbox-create
    runuser -u nobody -- "$sbindir/dma" -bp
    systemd-analyze verify /usr/lib/systemd/system/dma-queue.service /usr/lib/systemd/system/dma-queue.timer
}
test_auth() {
    cp -p /etc/dma/dma.conf /etc/dma/auth.conf /tmp/dma-fixture-config/
    local status=0
    bash /checks/test-auth.sh | tee "/results/$1/auth-plain.log" || status=$?
    cp -p /tmp/dma-fixture-config/dma.conf /tmp/dma-fixture-config/auth.conf /etc/dma/
    return "$status"
}
check_series dma dma
test_auth dma
if dnf -y install "${development[@]}" > /tmp/coinstall.log 2>&1; then
    echo 'FAIL: stable and git must conflict'; exit 1
fi
cat /tmp/coinstall.log
dnf -y install --allowerasing "${development[@]}"
rpm -q dma-git dma-git-selinux
if rpm -q dma dma-selinux; then exit 1; fi
check_series dma-git dma_git
if semodule -l | grep -Eq '^dma([[:space:]]|$)'; then exit 1; fi
test_auth dma-git
dnf -y install --allowerasing "${stable[@]}"
rpm -q dma dma-selinux
if rpm -q dma-git dma-git-selinux; then exit 1; fi
check_series dma dma
if semodule -l | grep '^dma_git'; then exit 1; fi
python3 - <<'PY'
import rpm
assert rpm.labelCompare(('0','0.14^git500.g000000000000','2'), ('0','0.14^git499.gffffffffffff','2')) > 0
print('SNAPSHOT_VERSION_ORDER_OK')
PY
if grep -E 'scriptlet failed|Error in POSTIN|Problems processing filecon' /results/target-tests.log; then
    echo 'FAIL: package scriptlet error in transaction log'; exit 1
fi
echo TARGET_TESTS_OK
