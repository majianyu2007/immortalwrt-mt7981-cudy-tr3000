#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")" && pwd -P)
cd "${1:?OpenWrt source tree with feeds required}"
[[ -f feeds/luci/luci.mk && -d package/feeds/packages && ! -e .config && ! -e files ]] || {
    echo 'Refusing non-pristine or incomplete source tree' >&2; exit 1;
}
bash "$root/tailscale/prepare.sh" "$PWD"
bash "$root/apps/prepare.sh" "$PWD"
mkdir package/luci-compat-keep
install -m 0644 "$root/../package/luci-compat-keep/Makefile" package/luci-compat-keep/Makefile
# Also covers a factory reset, a failed migration, and hotplug of a new radio.
python3 - <<'PY'
from pathlib import Path
p = Path('package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc')
s = p.read_text()
line = "set ${si}.disabled='0'"
if s.count(line) != 1:
    raise SystemExit('Unexpected mac80211 defaults; audit before enabling Wi-Fi')
p.write_text(s.replace(line, "set ${si}.disabled='1'"))
PY
mkdir files
cp -R "$root/migration/files/." files/
mkdir -p files/usr/sbin files/etc/init.d files/lib/upgrade/keep.d
install -m755 "$root/health.sh" files/usr/sbin/cudy-upgrade-health
install -m755 "$root/health.init" files/etc/init.d/cudy-upgrade-health
install -m644 "$root/keep.list" files/lib/upgrade/keep.d/cudy-services
install -m644 "$root/tr3000.config" .config
