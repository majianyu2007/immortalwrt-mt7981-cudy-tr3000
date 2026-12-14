#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# ImmortalWrt 718b8893212cf03a14e027f77668804df3d1949c, fresh source tree only.
# Restore the split UBI layout from padavanonly ec9ef10efc65da1e6d1de4e2c043c0e13d08eed8
# with the 128M-Ubootmod DTS expansion, not upstream's single FIT volume.
set -Eeuo pipefail
unset CDPATH

if [[ $# != 1 || ! -d $1 ]]; then
    printf 'Usage: %s <openwrt-tree>\n' "$0" >&2
    exit 2
fi
board_dir=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
cd -P -- "$1"

# Check the inherited partition map, kernel defaults and upgrade helpers as
# well as the patch inputs. Never apply to a different or partial layout.
if command -v sha256sum >/dev/null; then
    sha256sum -c "$board_dir/upstream.sha256"
else
    shasum -a 256 -c "$board_dir/upstream.sha256"
fi

# Also support an unpacked source archive inside another git checkout.
# git apply checks every hunk before changing any file.
GIT_CEILING_DIRECTORIES=$(dirname -- "$PWD") git apply "$board_dir/split-ubi.patch"
printf '%s\n' 'Prepared cudy_tr3000-v1-ubootmod: 122M split UBI, sysupgrade.bin only.'
