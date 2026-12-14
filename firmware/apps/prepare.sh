#!/usr/bin/env bash
# Run once after feeds install, before defconfig, in a fresh 25.12 build tree.
set -Eeuo pipefail

die() { printf 'apps: %s\n' "$*" >&2; exit 1; }
[[ $# == 1 && -n $1 ]] || die "usage: bash $0 <openwrt-tree>"
readonly tree=${1%/}
readonly here=${BASH_SOURCE[0]%/*}
readonly agh=$tree/feeds/packages/net/adguardhome
readonly clash=$tree/feeds/luci/applications/luci-app-openclash
readonly dest=$tree/package/cudy-apps

[[ -f $tree/rules.mk && $tree/package/feeds/packages/adguardhome -ef $agh &&
   $tree/package/feeds/luci/luci-app-openclash -ef $clash ]] || die 'install the locked package and LuCI feeds first'
[[ ! -e $dest && ! -L $dest ]] || die "$dest already exists; use a fresh build tree"

verify() {
    local digest
    digest=$(shasum -a 256 < "$1")
    [[ ${digest%% *} == "$2" ]] || die "SHA-256 mismatch: $1"
}

fetch() {
    curl --fail --silent --show-error --location --proto '=https' --retry 3 \
        --connect-timeout 15 --max-time 120 --output "$3" "$1"
    verify "$3" "$2"
}

# Never unpack unverified sources or place a whole multi-package feed under package/.
stage=$(mktemp -d "$tree/.cudy-apps.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
apps=$stage/apps
mkdir -p "$apps/rkp-ipid/src"

source_package() {
    local repo=$1 commit=$2 hash=$3 name=$4 subdir=${5:-.}
    local unpack=$stage/${repo##*/}
    fetch "https://codeload.github.com/$repo/tar.gz/$commit" "$hash" "$stage/source.tar.gz"
    mkdir "$unpack"
    tar -xzf "$stage/source.tar.gz" -C "$unpack" --strip-components=1
    if [[ $subdir == . ]]; then
        mv "$unpack" "$apps/$name"
    else
        mv "$unpack/$subdir" "$apps/$name"
    fi
}

# Both packages already come from the locked feeds. Patch those exact recipes,
# not copies under package/ which would be shadowed by include/scan.awk.
verify "$agh/Makefile" 887dc3f472303c36912c6d8b948a76175f23b4626c055d669b9ed3628651e105
verify "$agh/files/adguardhome.defaults" 377cef453ad26592623dda10c7028f2203fd4d3b073631368650117df9f71b70
verify "$clash/Makefile" 2bd4910323753e85246c707c2e9b657340460ea78cb4a146391956fbe221c6f6
for file in conf init json sysctl; do
    [[ -f $agh/files/adguardhome.$file ]] || die "missing AdGuard Home service file: $file"
done
grep -Fxq 'PROG=/usr/bin/AdGuardHome' "$agh/files/adguardhome.init" || die 'unexpected AdGuard Home binary path'
for root in "$clash/root" "$tree/files"; do
    [[ ! -e $root/etc/openclash/core && ! -L $root/etc/openclash/core ]] || die "unexpected OpenClash core in $root"
done
cp "$agh/files/adguardhome.defaults" "$stage/adguardhome.defaults"
(cd "$stage" && GIT_CEILING_DIRECTORIES="$tree" git apply --no-index -p0 < "$here/adguardhome.patch")
# OpenClash 0.48.002 uses po2lmo during prepare, not just during install.
sed '/^PKG_VERSION:=0\.48\.002$/a\
PKG_RELEASE:=1\
PKG_BUILD_DEPENDS:=luci-base/host
' "$clash/Makefile" > "$stage/openclash.mk"

# Preserve UA3F's sibling Go sources. The feed's Go helper otherwise filters
# out the .o resources needed by go:embed in internal/bpf/{sockmap,tc}.
source_package SunBK201/UA3F e464514ab313e3afe308881d7e5732a5baf41ce2 \
    26e177e8015a500f287bcfbf36a6ef1013548217a8a5d32be29dcb70fe0b6949 UA3F
ua=$apps/UA3F
for bpf in sockmap tc; do
    [[ -s $ua/internal/bpf/$bpf/${bpf}_bpfel.o ]] || die "missing embedded UA3F resource: $bpf"
done
sed -e 's|^PKG_BUILD_DEPENDS:=golang/host$|PKG_BUILD_DEPENDS:=golang/host luci-base/host|' \
    -e '/^GO_PKG:=/a\
GO_PKG_INSTALL_ALL:=1
' "$ua/openwrt/Makefile" > "$stage/ua3f.mk"
mv "$stage/ua3f.mk" "$ua/openwrt/Makefile"

source_package timsaya/openwrt-bandix cb9b3aefdf20ddf2690f2e06cf90495b7f6cdba0 \
    55c897335f21fc3f1fbc7695b69a9d55ad02b5c464ca58be9bbbef88d0ebc2ad bandix openwrt-bandix
source_package timsaya/luci-app-bandix 108369b8da05f01296a3ed0210a2ab60809712e5 \
    17e3d2bc268fec9ff3e77be2ab191b8828ac66e3535ba4d8cdf8ba0c39786cfd luci-app-bandix luci-app-bandix
# Do not allow the upstream SDK development override to bypass PKG_HASH.
sed 's/^BANDIX_LOCAL_BINARY?=$/override BANDIX_LOCAL_BINARY:=/' "$apps/bandix/Makefile" > "$stage/bandix.mk"
mv "$stage/bandix.mk" "$apps/bandix/Makefile"

source_package eamonxg/luci-theme-aurora 1e0488f3e521e965a18e6ee7735085f01dd07019 \
    cf044ef9933f2e403973d67e2f58e2e960e4cef9647a990a28e20af52bb7097c luci-theme-aurora
source_package eamonxg/luci-app-aurora-config a5299ce0144859f47683ec3bc40805bf616f534f \
    cd0645c1dd47f4e3ffdbb7d980ae2a47c34dee6d4d159a88901bd2aa0c8f0139 luci-app-aurora-config
# No nested Git history in the tarballs: luci.mk's findrev would return 0.
for pkg in luci-app-bandix luci-app-aurora-config; do
    sed -e '/^PKG_PO_VERSION=/d' -e '/^PKG_RELEASE:=/a\
PKG_PO_VERSION:=$(PKG_VERSION)-r$(PKG_RELEASE)
' "$apps/$pkg/Makefile" > "$stage/translation.mk"
    mv "$stage/translation.mk" "$apps/$pkg/Makefile"
done

# jell is a large feed; only these three files form the external kernel module.
rkp=https://raw.githubusercontent.com/kenzok8/jell/8bb1a2936031911565dbff000622b7d1a826eba0/rkp-ipid
fetch "$rkp/Makefile" 77598d706ef1a4b8319bb8822757f13f7907f4e75fad9907ca6bb19e451f7953 "$apps/rkp-ipid/Makefile"
fetch "$rkp/src/Makefile" 3f9fa385c5f76ba22cbcd27ed18819bfaf5058a2adf049e5f4d3e970d038c41f "$apps/rkp-ipid/src/Makefile"
fetch "$rkp/src/rkp-ipid.c" 5eb0d17cca7be14130214a5395994b8ac85bfc14bd6c11cbbbcf5190b7e60d60 "$stage/rkp-ipid.c"
# The hook is file-local; 6.12 enables -Wmissing-prototypes by default.
sed 's/^unsigned int hook_funcion(/static unsigned int hook_funcion(/' "$stage/rkp-ipid.c" > "$apps/rkp-ipid/src/rkp-ipid.c"

expect() { grep -Fxq "$2" "$1" || die "$1: expected $2"; }
expect "$stage/openclash.mk" 'PKG_BUILD_DEPENDS:=luci-base/host'
expect "$ua/openwrt/Makefile" 'PKG_BUILD_DEPENDS:=golang/host luci-base/host'
expect "$ua/openwrt/Makefile" 'GO_PKG_INSTALL_ALL:=1'
expect "$apps/bandix/Makefile" 'override BANDIX_LOCAL_BINARY:='
for pkg in luci-app-bandix luci-app-aurora-config; do
    expect "$apps/$pkg/Makefile" 'PKG_PO_VERSION:=$(PKG_VERSION)-r$(PKG_RELEASE)'
done

install -m 0644 "$here/adguardhome.mk" "$agh/Makefile"
install -m 0755 "$stage/adguardhome.defaults" "$agh/files/adguardhome.defaults"
install -m 0644 "$stage/openclash.mk" "$clash/Makefile"
mv "$apps" "$dest"
