#!/bin/bash
set -euo pipefail
exec > >(tee /results/target-tests.log) 2>&1
arch=$(rpm --eval '%{_arch}')
sbindir=$(rpm --eval '%{_sbindir}')
dma=(/results/dma/RPMS/"$arch"/dma-0*.rpm /results/dma/RPMS/noarch/dma-selinux-*.rpm)
dma_git=(/results/dma-git/RPMS/"$arch"/dma-git-0*.rpm /results/dma-git/RPMS/noarch/dma-git-selinux-*.rpm)
dnf -y install openssl python3 python3-rpm socat stunnel hostname "${dma[@]}"
rpm -V dma dma-selinux
printf '\n# preserve local mail configuration\n' >> /etc/dma/dma.conf
printf '\n# preserve local credential configuration\n' >> /etc/dma/auth.conf
sha256sum /etc/dma/dma.conf /etc/dma/auth.conf > /tmp/config-before.sha256
mkdir -p /tmp/dma-fixture-config
check_series() {
    module=$1
    sha256sum -c /tmp/config-before.sha256
    alternatives --display mta | grep "$sbindir/sendmail.dma - priority"
    [[ $(readlink -f "$sbindir/sendmail") == "$sbindir/dma" ]]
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
check_series dma
test_auth dma
alternatives --set mta "$sbindir/sendmail.dma"
if dnf -y install "${dma_git[@]}" > /tmp/coinstall.log 2>&1; then
    echo 'FAIL: dma and dma-git must conflict'; exit 1
fi
cat /tmp/coinstall.log
dnf -y install --allowerasing "${dma_git[@]}"
rpm -q dma-git dma-git-selinux
if rpm -q dma dma-selinux; then exit 1; fi
check_series dma_git
if grep -Eq '^dma([[:space:]]|$)' < <(semodule -l); then exit 1; fi
test_auth dma-git
dnf -y install --allowerasing "${dma[@]}"
rpm -q dma dma-selinux
if rpm -q dma-git dma-git-selinux; then exit 1; fi
check_series dma
if semodule -l | grep '^dma_git'; then exit 1; fi
alternatives --display mta | grep -F 'mta - status is manual.'
dnf -y remove dma dma-selinux
if alternatives --display mta 2>/dev/null | grep -F "$sbindir/sendmail.dma - priority"; then
    echo 'FAIL: dma alternative remains after uninstall'; exit 1
fi
if grep -E 'scriptlet failed|Error in POSTIN|Problems processing filecon' /results/target-tests.log; then
    echo 'FAIL: package scriptlet error in transaction log'; exit 1
fi
echo TARGET_TESTS_OK
