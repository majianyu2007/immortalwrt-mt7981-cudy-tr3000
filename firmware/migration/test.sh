#!/bin/sh
# Offline only. Requires OpenWrt's uci CLI (including -C and -t), not a router.
set -eu
umask 077
command -v uci >/dev/null || { echo 'OpenWrt uci CLI required' >&2; exit 1; }
dir=$(dirname "$0")
runner=$dir/files/usr/libexec/cudy-migrate
scratch=$(mktemp -d "$dir/.test.XXXXXX")
case $scratch in /*) ;; *) scratch=$PWD/$scratch ;; esac
trap 'rm -rf "$scratch"' EXIT
root=$scratch/tree
etc=$root/etc
cfg=$etc/config
mkdir -p "$cfg" "$etc/hotplug.d/net" "$etc/openclash/core" "$etc/init.d" "$etc/rc.d" \
	"$etc/uci-defaults" "$etc/nftables.d" "$root/rom/etc/init.d" "$root/tmp" "$root/usr/sbin" \
	"$root/usr/share/rpcd/ucode" "$root/www/luci-static/resources/view/status/include" \
	"$scratch/delta" "$scratch/empty"
uc() { uci -q -c "$cfg" -C "$scratch/empty" -t "$scratch/delta" "$@"; }
assert() { [ "$(uc get "$1")" = "$2" ] || { echo "unexpected $1" >&2; exit 1; }; }
migrate() { sh "$runner" "$root"; }

# An unconfigured image must not acquire APs, devices or service state.
migrate
[ ! -e "$cfg/wireless" ] && [ ! -e "$cfg/network" ] || exit 1
cat >"$cfg/network" <<'EOF'
config device
	option name 'br-lan'
	option type 'bridge'
	list ports 'eth1'
config interface lan
	option device 'br-lan'
	option proto 'static'
	option ipaddr '192.0.2.1'
config interface guest
	option proto 'static'
	option ipaddr '192.0.2.33'
config device br_f50
	option name 'br-f50'
	option type 'bridge'
config interface f50lan
	option proto 'static'
	option device 'br-f50'
config route special
	option table '200'
	option type 'unreachable'
EOF
printf '%s\n' 'config dhcp guest' " option leasetime '4h'" >"$cfg/dhcp"
cat >"$cfg/wireless" <<'EOF'
config wifi-device MT7981_1_1
	option type 'mtwifi'
	option phy 'ra0'
	option band '2g'
	option channel '11'
	option txpower '100'
config wifi-device MT7981_1_2
	option type 'mtwifi'
	option phy 'rax0'
	option band '5g'
	option channel 'auto'
	option disabled '1'
config wifi-iface default_MT7981_1_1
	option device 'MT7981_1_1'
	option mode 'ap'
	option network 'lan'
	option encryption 'sae-mixed'
	option ssid 'A "quote" 主'
	option key 'synthetic '\''$notexpanded'
config wifi-iface guest_2g
	option device 'MT7981_1_1'
	option mode 'ap'
	option network 'guest'
	option isolate '1'
	option encryption 'sae-mixed'
	option ssid 'guest #1'
	option key 'synthetic $(touch "$root/injected")'
config wifi-iface default_MT7981_1_2
	option device 'MT7981_1_2'
	option mode 'ap'
	option network 'lan'
	option encryption 'psk2'
	option ssid 'lab 5'
	option key 'synthetic key3'
config wifi-iface f50_5g
	option device 'MT7981_1_2'
	option mode 'ap'
	option network 'f50lan'
	option isolate '1'
	option disabled '1'
	option encryption 'sae-mixed'
	option ssid 'lab isolated'
EOF
cp "$cfg/dhcp" "$scratch/dhcp"
cp "$cfg/network" "$scratch/network"
cp "$cfg/wireless" "$scratch/wireless"
printf 'exit 1\n' >"$etc/hotplug.d/net/25-rax1-rps"
core=$etc/openclash/core/clash_meta
ln -s /some/other/core "$core"
# Failure in the last AP must not partially convert the earlier ones, print
# credentials, leave staged files, or remove an unrelated OpenClash link.
if migrate >"$scratch/out" 2>&1; then echo 'accepted missing key' >&2; exit 1; fi
grep -q 'invalid key: f50_5g' "$scratch/out"
if grep -q synthetic "$scratch/out"; then exit 1; fi
cmp "$cfg/network" "$scratch/network"
cmp "$cfg/wireless" "$scratch/wireless"
[ -z "$(ls -A "$root/tmp")" ]
[ "$(readlink "$core")" = /some/other/core ]
[ ! -e "$etc/hotplug.d/net/25-rax1-rps" ]
rm "$core"
ln -s /rom/etc/openclash/core/clash_meta "$core"
cat >>"$cfg/wireless" <<'EOF'
	option key 'synthetic key4'
config wifi-device radio0
	option type 'mac80211'
	option path 'platform/soc/18000000.wifi'
config wifi-iface default_radio0
	option device 'radio0'
	option ssid 'ImmortalWrt'
	option encryption 'none'
	option disabled '1'
EOF
for ap in default_MT7981_1_1 guest_2g default_MT7981_1_2 f50_5g; do
	for option in ssid encryption key; do uc get "wireless.$ap.$option" >"$scratch/$ap.$option"; done
done
printf 'START=01 # before wifi\nexit 77\n' >"$etc/init.d/f50-usb2"
printf 'START=95\nSTOP=15\n' >"$etc/init.d/cudy-split"
printf 'START=99\n' >"$etc/init.d/nwafu-student-watchdog"
printf '/etc/init.d/wpad disable\n/etc/init.d/nwafu-student-watchdog disable\nexit 0\n' >"$etc/uci-defaults/10_disable_services"
printf 'old service\n' >"$etc/init.d/adguardhome"
mkdir -p "$etc/cudy-split"
printf "config adguardhome 'config'\n option enabled '1'\n option gc '0'\n option memlimit '0'\n" >"$cfg/adguardhome"
printf 'dns:\n  upstream_dns_file: /etc/cudy-split/agh-upstreams.txt\n' >"$etc/adguardhome.yaml"
printf 'https://example.org/dns-query\n' >"$etc/cudy-split/agh-upstreams.txt"
printf '%s\n' 'cp "$WORK/upstreams" /etc/cudy-split/agh-upstreams.txt.new' >"$root/usr/sbin/adguard-upstream-mode"
printf 'new service\n' >"$root/rom/etc/init.d/adguardhome"
chmod 755 "$etc/init.d/"* "$root/rom/etc/init.d/adguardhome"
ln -s ../init.d/f50-usb2 "$etc/rc.d/S40f50-usb2"
cat >"$etc/sysupgrade.conf" <<'EOF'
/etc/hotplug.d/net/25-rax1-rps
/etc/openclash/core/clash_meta
/usr/libexec/cudy-migrate
/lib/preinit/81_cudy_migrate
/etc/init.d/adguardhome
/etc/init.d/cudy-split
/root/.config/
EOF
cat >"$root/usr/sbin/ua3f-bypass-f50" <<'EOF'
/"ra1"/ && /"br-lan"/
add rule iifname { \"ra1\", \"br-lan\" }
EOF
chmod 755 "$root/usr/sbin/ua3f-bypass-f50"
printf 'iifname { "ra1", "rax1", "ra10" }\n' >"$etc/nftables.d/60-cudy-split-guard.nft"
js=$root/www/luci-static/resources/view/status/include/08_bandix_traffic.js
printf "'ra0', 'rax0', 'ra1', 'rax1'\n" >"$js"
backend=$root/usr/share/rpcd/ucode/cudy_overview.uc
cat >"$backend" <<'EOF'
import { access, popen, readfile } from 'fs';
if (match(line, /\bra1$/)) guest_users++;
const map = [ [ 'ra0', 'wifi24_c' ], [ 'rax0', 'wifi5_c' ] ];
const fd = popen(`/usr/sbin/iwpriv ${ifname} stat 2>/dev/null`);
if (!fd) continue;
const out = fd.read('all') || '';
fd.close();
const m = match(out, /CurrentTemperature\s*=\s*(-?\d+)/);
if (m) res[key] = +m[1];
return res;
EOF
migrate >"$scratch/out" 2>&1 || { cat "$scratch/out" >&2; exit 1; }
[ ! -f "$root/injected" ]
[ ! -s "$scratch/out" ]
for ap in default_MT7981_1_1 guest_2g default_MT7981_1_2 f50_5g; do
	for option in ssid encryption key; do uc get "wireless.$ap.$option" | cmp - "$scratch/$ap.$option"; done
done
assert wireless.radio0.type mac80211
assert wireless.radio0.channel 11
assert wireless.radio1.path platform/soc/18000000.wifi+1
assert wireless.radio1.disabled 1
assert wireless.guest_2g.isolate 1
assert wireless.guest_2g.device radio0
assert wireless.f50_5g.network f50lan
assert wireless.f50_5g.disabled 1
assert wireless.f50_5g.ifname phy1-ap1
if uc get wireless.default_radio0 || uc get wireless.radio0.txpower; then exit 1; fi
assert network.guest.device br-guest
assert network.br_guest.type bridge
assert network.br_guest.name br-guest
assert network.f50lan.device br-f50
assert network.lan.ipaddr 192.0.2.1
assert network.special.table 200
assert 'network.@device[0].ports' eth1
cmp "$cfg/dhcp" "$scratch/dhcp"
[ ! -L "$core" ]
[ ! -L "$etc/rc.d/S40f50-usb2" ]
[ ! -L "$etc/rc.d/S99nwafu-student-watchdog" ]
[ -x "$etc/rc.d/S01f50-usb2" ]
[ -x "$etc/rc.d/K15cudy-split" ]
cmp "$etc/init.d/adguardhome" "$root/rom/etc/init.d/adguardhome"
printf '/etc/init.d/nwafu-student-watchdog disable\nexit 0\n' | cmp - "$etc/uci-defaults/10_disable_services"
assert adguardhome.config.gc 50
assert adguardhome.config.memlimit 134217728
assert adguardhome.config.enabled 1
cmp "$etc/adguardhome/agh-upstreams.txt" "$etc/cudy-split/agh-upstreams.txt"
grep -Fq 'upstream_dns_file: /etc/adguardhome/agh-upstreams.txt' "$etc/adguardhome.yaml"
grep -Fq 'chgrp adguardhome /etc/adguardhome/agh-upstreams.txt.new' "$root/usr/sbin/adguard-upstream-mode"
printf '/etc/init.d/cudy-split\n/root/.config/\n' | cmp - "$etc/sysupgrade.conf"
[ -x "$root/usr/sbin/ua3f-bypass-f50" ]
[ "$(grep -c br-guest "$root/usr/sbin/ua3f-bypass-f50")" = 2 ]
grep -Fq '"br-guest", "br-f50", "ra10"' "$etc/nftables.d/60-cudy-split-guard.nft"
grep -Fq "'phy0-ap0', 'phy1-ap0', 'phy0-ap1', 'phy1-ap1'" "$js"
grep -Fq '/\bbr-guest$/' "$backend"
grep -Fq 'hwmon*/temp1_input' "$backend"
grep -Fq 'return res;' "$backend"
# A later upgrade may carry intentionally modified mac80211 settings.
uc set wireless.radio0.channel=6
uc commit wireless
cp "$cfg/wireless" "$scratch/migrated"
cp "$cfg/network" "$scratch/bridges"
migrate
cmp "$scratch/migrated" "$cfg/wireless"
cmp "$scratch/bridges" "$cfg/network"
printf 'migration fixtures passed\n'
