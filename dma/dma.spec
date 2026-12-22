%bcond_without selinux

Name:           dma
Version:        0.14
Release:        3%{?dist}
Summary:        DragonFly Mail Agent
License:        BSD-3-Clause AND BSD-2-Clause AND ISC
URL:            https://github.com/corecode/dma
Source0:        https://github.com/corecode/dma/archive/refs/tags/v%{version}.tar.gz#/dma-%{version}.tar.gz
Source1:        dma-queue.service
Source2:        dma-queue.timer
Source3:        dma.fc
Source4:        dma.te
Patch0:         0001-Makefile-Avoid-data-race-in-parallel-builds.patch
Patch1:         0002-Add-support-for-AUTH-PLAIN.patch

BuildRequires:  gcc
BuildRequires:  make
BuildRequires:  patch
BuildRequires:  bison
BuildRequires:  flex
BuildRequires:  openssl-devel
BuildRequires:  redhat-rpm-config
%if 0%{?rhel} == 8
BuildRequires:  systemd
%else
BuildRequires:  systemd-rpm-macros
%endif
BuildRequires:  binutils
Requires:       setup
Requires:       ca-certificates
Requires(posttrans): alternatives
Requires(postun): alternatives
%{?systemd_requires}
Provides:       MTA
Conflicts:      dma-git

%description
Small mail transport agent that accepts local mail submissions without listening
for incoming SMTP connections. Submitted mail can be relayed through a smarthost
or delivered directly to a local mailbox or remote SMTP server.

%if %{with selinux}
%package selinux
Summary:        SELinux labels for dma
BuildArch:      noarch
BuildRequires:  selinux-policy-devel
Requires:       %{name} = %{version}-%{release}
Requires:       selinux-policy-targeted
Supplements:    (%{name} = %{version}-%{release} and selinux-policy-targeted)
Conflicts:      dma-git-selinux
Requires(post): policycoreutils
Requires(post): /usr/bin/grep
Requires(postun): policycoreutils
Requires(postun): /usr/bin/grep

%description selinux
SELinux module that maps dma's assets to the appropriate contexts in the targeted
policy.
%endif

%prep
%autosetup -N -n dma-%{version}
%autopatch -p1

%build
%{?set_build_flags}
export CFLAGS="${CFLAGS:-%{optflags}}"
export LDFLAGS="${LDFLAGS:-%{?build_ldflags}%{!?build_ldflags:%{?__global_ldflags}}}"
# Test for strlcpy() availability
if printf '%s\n' '#include <string.h>' \
    'int main(void) { char buf[8]; return (int)strlcpy(buf, "dma", sizeof buf); }' |
    gcc $CFLAGS -Werror=implicit-function-declaration -x c - -o conftest $LDFLAGS; then
    export CFLAGS="$CFLAGS -DHAVE_STRLCPY"
fi
rm -f conftest
%make_build PREFIX=%{_prefix} SBIN=%{_sbindir} \
    LIBEXEC=%{_libexecdir}/dma CONFDIR=%{_sysconfdir}/dma \
    YACC='bison -y'
%if %{with selinux}
mkdir selinux
cp %{SOURCE3} selinux/dma.fc
cp %{SOURCE4} selinux/dma.te
make -C selinux -f %{_datadir}/selinux/devel/Makefile dma.pp
%endif

%install
# Install manually: upstream install uses chown, which fails in unprivileged
# RPM builds. RPM applies the ownership and special modes from %%files.
install -Dpm0755 dma %{buildroot}%{_sbindir}/dma
ln -s dma %{buildroot}%{_sbindir}/sendmail.dma
ln -s dma %{buildroot}%{_sbindir}/mailq.dma
install -Dpm0755 dma-mbox-create %{buildroot}%{_libexecdir}/dma/dma-mbox-create
install -Dpm0644 dma.8 %{buildroot}%{_mandir}/man8/dma.8
ln -s dma.8 %{buildroot}%{_mandir}/man8/sendmail.dma.8
ln -s dma.8 %{buildroot}%{_mandir}/man8/mailq.dma.8
install -Dpm0644 dma.conf %{buildroot}%{_sysconfdir}/dma/dma.conf
install -Dpm0640 auth.conf %{buildroot}%{_sysconfdir}/dma/auth.conf
install -dm2775 %{buildroot}%{_localstatedir}/spool/dma
install -Dpm0644 %{SOURCE1} %{buildroot}%{_unitdir}/dma-queue.service
install -Dpm0644 %{SOURCE2} %{buildroot}%{_unitdir}/dma-queue.timer
sed -i 's|@SBINDIR@|%{_sbindir}|g' %{buildroot}%{_unitdir}/dma-queue.service
%if %{with selinux}
install -Dpm0644 selinux/dma.pp %{buildroot}%{_datadir}/selinux/packages/targeted/dma.pp
%endif

%check
# Upstream has no automated test target. Verify both built ELF architectures
# and embedded paths without invoking mail delivery.
readelf -h dma
readelf -h dma-mbox-create
strings dma | grep -F '%{_libexecdir}/dma'
strings dma | grep -F '%{_sysconfdir}/dma'

%post
%systemd_post dma-queue.timer dma-queue.service

%preun
%systemd_preun dma-queue.timer dma-queue.service

%postun
# The replacement package may still own the shared alternative.
if [ "$1" -eq 0 ] && [ ! -e %{_sbindir}/sendmail.dma ]; then
    %{_sbindir}/alternatives --remove mta %{_sbindir}/sendmail.dma
fi
%systemd_postun_with_restart dma-queue.timer

%posttrans
# Register after all installation and removal scriptlets have run.
%{_sbindir}/alternatives --install %{_sbindir}/sendmail mta %{_sbindir}/sendmail.dma 20 \
    --slave /usr/lib/sendmail mta-sendmail %{_sbindir}/sendmail.dma \
    --slave %{_bindir}/mailq mta-mailq %{_sbindir}/mailq.dma || exit $?

%if %{with selinux}
%post selinux
# Remove conflicting context mappings if present
if %{_sbindir}/semodule -l | /usr/bin/grep -Eq '^dma_git([[:space:]]|$)'; then
    %{_sbindir}/semodule -n -r dma_git || exit $?
fi
%{_sbindir}/semodule -n -i %{_datadir}/selinux/packages/targeted/dma.pp || exit $?
%{_sbindir}/selinuxenabled && %{_sbindir}/load_policy || :
%{_sbindir}/restorecon -RF %{_sbindir}/dma %{_libexecdir}/dma %{_sysconfdir}/dma %{_localstatedir}/spool/dma || :

%postun selinux
if [ "$1" -eq 0 ]; then
    if %{_sbindir}/semodule -l | /usr/bin/grep -Eq '^dma([[:space:]]|$)'; then
        %{_sbindir}/semodule -n -r dma || :
    fi
    %{_sbindir}/selinuxenabled && %{_sbindir}/load_policy || :
    %{_sbindir}/restorecon -RF %{_sbindir}/dma %{_libexecdir}/dma %{_sysconfdir}/dma %{_localstatedir}/spool/dma 2>/dev/null || :
fi
%endif

%files
%license LICENSE
%doc README.markdown
%attr(2755,root,mail) %{_sbindir}/dma
%{_sbindir}/sendmail.dma
%{_sbindir}/mailq.dma
%dir %{_libexecdir}/dma
%attr(4754,root,mail) %{_libexecdir}/dma/dma-mbox-create
%dir %attr(0755,root,root) %{_sysconfdir}/dma
%config(noreplace) %attr(0644,root,mail) %{_sysconfdir}/dma/dma.conf
%config(noreplace) %attr(0640,root,mail) %{_sysconfdir}/dma/auth.conf
%dir %attr(2775,root,mail) %{_localstatedir}/spool/dma
%{_unitdir}/dma-queue.service
%{_unitdir}/dma-queue.timer
%{_mandir}/man8/dma.8*
%{_mandir}/man8/sendmail.dma.8*
%{_mandir}/man8/mailq.dma.8*

%if %{with selinux}
%files selinux
%{_datadir}/selinux/packages/targeted/dma.pp
%endif

%changelog
* Tue Dec 22 2026 Nick Winterer <nw@berkeley.edu> - 0.14-3
- Addressed issues flagged by fedora-review and rpmlint.
  + Add man pages for sendmail.dma and mailq.dma
  + Install SELinux module to targeted directory
- Preserve mta alternatives selection when switching between dma and dma-git packages.

* Mon Dec 07 2026 Nick Winterer <nw@berkeley.edu> - 0.14-2
- Added fedora support to spec

* Fri Oct 30 2026 Nick Winterer <nw@berkeley.edu> - 0.14-2
- Don't install dma-selinux module if selinux-policy-targeted is not installed.

* Fri Oct 30 2026 Nick Winterer <nw@berkeley.edu> - 0.14-1
- Initial release for EPEL 8 and above.
- Backport AUTH PLAIN patch from upstream commit 33ef5a3a2073ad34f1e6fd415c31883b2e23d0db
