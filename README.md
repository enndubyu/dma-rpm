# DragonFly Mail Agent RPMs for EPEL and Fedora

This is a packaging repo that builds Fedora and EPEL-compatible RPM packages for the [dma MTA](https://github.com/corecode/dma). If you are trying to install dma on your Enterprise Linux or Fedora system, the resulting RPMs are conveniently available in yum repos on COPR: <https://copr.fedorainfracloud.org/coprs/nwinterer/dma/>

RPMs are provided for both amd64 and aarch64 and all EL/Fedora releases since EL8/FC44 (inclusive). Additional architectures and older EL/Fedora releases can easily be added upon request, so feel free to create an issue if your system isn't supported.

## Installation Instructions

1. enable the [EPEL repository](https://docs.fedoraproject.org/en-US/epel/getting-started/), if you are using an Enterprise Linux distro
1. add repo: `sudo dnf copr enable nwinterer/dma`
1. install *dma*[^1] package: `sudo dnf install dma`
    - **dma:** stable release (with AUTH PLAIN support backported from upstream)
    - **dma-git:** automatic snapshots of upstream master branch (potentially unstable)
1. edit configuration files, if needed (see *dma(8)* man page for details)
    - *primary configuration*: `/etc/dma/dma.conf`
    - *relay credentials*: `/etc/dma/auth.conf`
1. select dma as your mta provider in /etc/alternatives: `sudo alternatives --config mta`
1. enable queue timer to support deferred delivery: `sudo systemctl enable --now dma-queue.timer`
1. if selinux is enabled, check selinux booleans to see which services are allowed to send mail: `getsebool -a | grep mail`
1. send some email using the *sendmail* interface or an MUA (such as *mutt* or *s-nail*)

[^1]: SELinux support is included in `dma-selinux` and `dma-git-selinux` packages (installed automatically when `selinux-policy-targeted` is installed).

--------

## Build Status

|Build|Status|
|-------|------|
|dma|[![Copr build status](https://copr.fedorainfracloud.org/coprs/nwinterer/dma/package/dma/status_image/last_build.png)](https://copr.fedorainfracloud.org/coprs/nwinterer/dma/package/dma/)|
|dma-git|[![Copr build status](https://copr.fedorainfracloud.org/coprs/nwinterer/dma/package/dma-git/status_image/last_build.png)](https://copr.fedorainfracloud.org/coprs/nwinterer/dma/package/dma-git/)|
