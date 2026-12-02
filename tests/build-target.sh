#!/bin/bash
set -euo pipefail
if [[ ${RESET_SERIES:-0} == 1 ]]; then
    dnf -y remove dma dma-selinux dma-git dma-git-selinux
fi
OUTPUT_DIR=/results/dma bash /packaging/builder/build-rpm.sh /sources/dma-0.14-2*.src.rpm
OUTPUT_DIR=/results/dma-git bash /packaging/builder/build-rpm.sh /sources/dma-git-0*.src.rpm
echo BOTH_SERIES_BUILD_OK
if [[ ${BUILD_ONLY:-0} != 1 ]]; then
    bash /checks/test-target.sh
fi
