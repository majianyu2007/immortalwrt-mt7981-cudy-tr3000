# First hop only. Included by the old 24.10 sysupgrade and its ramfs stage.
# No firmware checks, package files or bootloader variables are edited in place.
cudy_layout() {
    [ "$(cat /tmp/sysinfo/board_name)" = cudy,tr3000-v1-ubootmod ] &&
    [ ! -e /sys/firmware/devicetree/base/chosen/rootdisk ] &&
    [ ! -e /dev/fit0 ] && [ ! -e /dev/fitrw ] &&
    [ "$(cat /sys/class/mtd/mtd5/name)" = ubi ] &&
    [ "$(cat /sys/class/mtd/mtd5/size)" = 119799808 ] &&
    [ "$(cat /sys/class/ubi/ubi0/mtd_num)" = 5 ] &&
    [ "$(cat /sys/class/ubi/ubi0/volumes_count)" = 3 ] &&
    [ "$(cat /sys/class/ubi/ubi0_0/name)" = kernel ] &&
    [ "$(cat /sys/class/ubi/ubi0_1/name)" = rootfs ] &&
    [ "$(cat /sys/class/ubi/ubi0_2/name)" = rootfs_data ] &&
    [ -b /dev/ubiblock0_1 ] && [ ! -e /sys/class/mtd/mtd6 ]
}

cudy_fingerprint() {
    (cd / && sha256sum -c - >/dev/null <<'HASHES'
18e55cd864c4d558630a10c5a43ab4b6e058443fe161e9f15081b7de69864fe7  sbin/sysupgrade
9bc45b759da7ded1da5cafc6f88cb455e4d6ccf934b47f2f7f24fa2bda579a1e  lib/upgrade/platform.sh
2465b614994344eea6b42d3ab2a95ffd23c3dfb87d6b546cb38eeadb948d381e  lib/upgrade/fit.sh
660621771b2b780b187dd226067ec5b9b93b062ce456b94b3291b765fad091f4  lib/upgrade/nand.sh
c494d3cc230b30da3f5b44f6d5d97f2e05d5a4abb87259111375df69fb2c668c  lib/upgrade/stage2
b849b405446a5e6b1467d67bdd712e3ade9d215c78cf2bf80264914e21dfeed3  lib/upgrade/do_stage2
HASHES
    )
}

cudy_image() {
    local actual
    actual=$(sha256sum < "$1") && [ "${actual%% *}" = '@IMAGE_SHA256@' ]
}

# Do not import binaries from the old package manager, old LuCI core files,
# drivers, init defaults or the one-time bridge into the new root filesystem.
cudy_filter() {
    awk 'NR==FNR { if ($0 ~ /\/$/) dir[$0]=1; else keep[$0]=1; next }
        !/^\// || /\/\.\.\// || /[[:space:]]/ { exit 1 }
        /^\/etc\/(openclash\/(core|history|proxy_provider|rule_provider)\/|opkg\/|apk\/|modules\.d\/|rc\.d\/|uci-defaults\/|init\.d\/adguardhome$|config\/(mtwifi|turboacc|wrtbwmon)$)/ { next }
        /^\/etc\/(init\.d|hotplug\.d)\// { if (keep[$0]) print; next }
        /^\/(etc|root\/\.config|root\/\.ssh)\// || keep[$0] { print; next }
        { for (p in dir) if (index($0,p)==1) { print; next } }
    ' "$1" "$2"
}

cudy_required() {
    local key
    for key in etc/config/network etc/config/wireless etc/config/dhcp etc/config/firewall \
        etc/config/mwan3 etc/config/tailscale etc/config/ua3f etc/config/adguardhome \
        etc/tailscale/tailscaled.state root/.config/adguardhome/admin-password \
        usr/bin/nwafu-srun root/.config/nwafu-srun/config.json etc/nwafu-srun-student.json \
        usr/sbin/nwafu-srun-watchdog usr/sbin/nwafu-student-watchdog usr/sbin/tailscale_helper \
        usr/sbin/cudy-wan-health usr/libexec/cudy-campus-probe.lua usr/sbin/cudy-split \
        usr/sbin/cudy-split-watch usr/libexec/cudy-split-nft.lua usr/sbin/ua3f-bypass-f50 \
        etc/init.d/cudy-split etc/init.d/cudy-wan-health etc/init.d/tailscale \
        usr/sbin/adguard-upstream-mode etc/adguardhome.yaml; do
        printf '%s\n' "$1" | grep -Fxq "$key" || return 1
    done
}

# Reject before shutting down services. Include file data, tar headers and
# padding in the budget. The second stage rechecks the finished archive.
cudy_check_list() {
    local names path size total=0
    names=$(sed 's|^/||' "$1") && cudy_required "$names" || return 1
    while IFS= read -r path; do
        if [ -L "$path" ]; then size=0
        else
            [ -f "$path" ] || return 1
            size=$(wc -c < "$path") || return 1
        fi
        total=$((total + (size + 511) / 512 * 512 + 512))
        [ "$total" -lt 20971520 ] || return 1
    done < "$1"
}

cudy_backup_list() {
    local tmp
    tmp=$(mktemp) || exit 1
    if ! cudy_filter /lib/upgrade/keep.d/cudy-services "$1" > "$tmp" ||
       ! cudy_check_list "$tmp" || ! cat "$tmp" > "$1"; then
        rm -f "$tmp"
        echo 'Cudy: invalid, incomplete or oversized config backup; upgrade cancelled.' >&2
        exit 1
    fi
    rm -f "$tmp"
}

# Do not affect ordinary -b/-l backups. Keep the stock list builder first.
if [ -n "${IMAGE:-}" ] && [ -n "${sysupgrade_init_conffiles:-}" ]; then
    [ "$SAVE_CONFIG:$SAVE_OVERLAY:$FORCE" = 1:0:0 ] && [ -z "$CONF_IMAGE" ] || {
        echo 'Cudy: standard keep-settings upgrade required; no force or external archive.' >&2
        exit 1
    }
    sysupgrade_init_conffiles="$sysupgrade_init_conffiles cudy_backup_list"
fi

# Retain fwtool metadata/signature verification and the stock NAND check.
# Only the matched, build-verified split image can take the legacy NAND path.
platform_check_image() {
    cudy_layout && cudy_fingerprint && cudy_image "$1" &&
        [ "$(uci -q get wireless.MT7981_1_1.type)" = mtwifi ] &&
        [ "$(uci -q get wireless.MT7981_1_2.type)" = mtwifi ] &&
        [ "$(uci -q get network.lan.device)" = br-lan ] &&
        [ "$(uci -q get network.f50lan.device)" = br-f50 ] &&
        [ "$(uci -q get openclash.config.enable)" = 0 ] &&
        [ "${SAVE_CONFIG:-1}" = 1 ] && [ "${FORCE:-0}" = 0 ] &&
        nand_do_platform_check cudy,tr3000-v1-ubootmod "$1" || {
        echo 'Cudy: first-hop layout, firmware hash, backup or image check failed.' >&2
        return 74
    }
}

# Validate the actual saved archive before delegating to the stock writer.
# Alias only the board-specific entry point; the writer remains unchanged.
RAMFS_COPY_BIN="${RAMFS_COPY_BIN:-} sha256sum"
export_fitblk_bootdev() {
    local names
    CI_METHOD=
    cudy_layout && cudy_image "$IMAGE" && [ -s /tmp/sysupgrade.tgz ] || return 1
    names=$(tar tzf /tmp/sysupgrade.tgz) && cudy_required "$names" || {
        echo 'Cudy: incomplete migration backup; declining upgrade.' >&2
        return 1
    }
    CI_UBIPART=ubi
    CI_KERNPART=kernel
    CI_ROOTPART=rootfs
    CI_METHOD=ubi
}
