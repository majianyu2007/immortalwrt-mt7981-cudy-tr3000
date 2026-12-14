#!/bin/sh
# No authentication, active network requests, reloads or config writes.
failed=0
check() {
    label=$1; shift
    if "$@" >/dev/null 2>&1; then echo "ok: $label"; else echo "FAIL: $label"; failed=1; fi
}
aps() {
    iw dev | awk '$1 == "type" && $2 == "AP" { n++ } END { exit n!=4 }'
}
links() {
    [ "$(ubus call "network.interface.$1" status | jsonfilter -e '@.up')" = true ]
}
f50() {
    ip -4 rule show | grep -Eq '^1000:.*from 192\.168\.8\.0/24 .*lookup 200' &&
    ip -4 route show table 200 | grep -Eq '^unreachable default .*metric 32767' &&
    ip -4 route show table 200 | grep -Fq 'default via 192.168.0.1 dev eth2'
}
bypass() {
    nft -a list chain inet UA3F PREROUTING | awk '
        /# handle [0-9]+$/ && $1!="chain" && $1!="table" {good=($0 ~ /iifname "br-f50" return/);exit}
        END {exit !good}'
}
dns() {
    [ "$(uci -q get 'dhcp.@dnsmasq[0].port')" = 5353 ] &&
    netstat -lnup | awk '$4 ~ /:53$/ && /AdGuardHome/ { a=1 } $4 ~ /:5353$/ && /dnsmasq/ { d=1 } END {exit !(a && d)}'
}
check mt7915e test -d /sys/module/mt7915e
check no-mt_wifi test ! -d /sys/module/mt_wifi
check hostapd pidof hostapd
check four-APs aps
for device in br-lan br-guest br-f50; do check "$device" test -d "/sys/class/net/$device/bridge"; done
for iface in lan guest f50lan wan vwan1 vwan2 proxywan; do check "$iface" links "$iface"; done
for name in AdGuardHome dnsmasq tailscaled mwan3track; do check "$name" pidof "$name"; done
check dns-chain dns
check tailscale test -d /sys/class/net/tailscale0
check F50-policy f50
check F50-first-rule bypass
exit "$failed"
