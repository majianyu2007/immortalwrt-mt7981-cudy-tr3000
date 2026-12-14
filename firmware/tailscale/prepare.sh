#!/usr/bin/env bash
set -euo pipefail

die() { printf 'tailscale: %s\n' "$*" >&2; exit 1; }
[[ $# == 1 ]] || die 'usage: bash prepare.sh <openwrt-tree>'
source_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
tree=$(cd -- "$1" && pwd -P)
sha=dcd4728c8b7b48b58a0e6b9e1f440cf9ca86e4b4db6a436e024312bf766b94bf
rev=534eb3f3acba24dac4e6fee9fa33049b004ef121
archive_sha=8d25365f9a138ce6b7d70ce0b998aa9c09911c655ea379cca7448e3d388478eb

ipk_sha=a6ed5a51cd5f937c2c35951a59a626772ba3a9c212d416937ed8411fcaa2a03f
[[ -f $tree/rules.mk && -f $tree/feeds/luci/luci.mk && -d $tree/package/feeds/packages ]] || die 'expected an OpenWrt tree with feeds installed'

# Only replace installed feed links, never the source feed or an unrelated checkout.
pkg=$tree/package/feeds/packages/tailscale
app=$tree/package/luci-app-tailscale
if [[ -L $tree/package/feeds/luci/luci-app-tailscale || -d $tree/package/feeds/luci/luci-app-tailscale ]]; then
    app=$tree/package/feeds/luci/luci-app-tailscale
fi
for dest in "$tree"/package/{,*/,feeds/*/}{tailscale,luci-app-tailscale}; do
    [[ -e $dest || -L $dest ]] || continue
    [[ $dest == "$pkg" || $dest == "$app" ]] || die "conflicting package: $dest"
    [[ -L $dest || -f $dest/.cudy-tailscale ]] || die "refusing to replace $dest"
done

stage=$(mktemp -d "$tree/.tailscale.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
mkdir -p "$stage/tailscale/files" "$stage/luci-app-tailscale"
install -m 0644 "$source_dir/tailscale.mk" "$stage/tailscale/Makefile"
# Only the verified multicall binary crosses the opkg -> APK boundary.
if [[ -z ${TAILSCALED_FILE:-} ]]; then
    curl --proto '=https' --proto-redir '=https' -fsSL --connect-timeout 15 --max-time 90 \
        https://github.com/GuNanOvO/openwrt-tailscale/releases/download/v1.106.5/tailscale_1.106.5_aarch64_cortex-a53.ipk \
        -o "$stage/tailscale.ipk"
    (cd "$stage" && printf '%s  tailscale.ipk\n' "$ipk_sha" | sha256sum -c -)
    TAILSCALED_FILE=$stage/tailscaled
    tar -xzOf "$stage/tailscale.ipk" ./data.tar.gz | tar -xzOf - ./usr/sbin/tailscaled > "$TAILSCALED_FILE"
fi
[[ -f $TAILSCALED_FILE && $(wc -c < "$TAILSCALED_FILE") -eq 6902984 ]] || die 'unexpected tailscaled length'
install -m 0755 "$TAILSCALED_FILE" "$stage/tailscale/files/tailscaled"
printf '%s  tailscaled\n' "$sha" > "$stage/tailscale/files/tailscaled.sha256"
(cd "$stage/tailscale/files" && sha256sum -c tailscaled.sha256)

curl --proto '=https' --proto-redir '=https' -fsSL --connect-timeout 15 --max-time 90 \
    "https://codeload.github.com/asvow/luci-app-tailscale/tar.gz/$rev" -o "$stage/app.tar.gz"
(cd "$stage" && printf '%s  app.tar.gz\n' "$archive_sha" | sha256sum -c -)
tar -xzf "$stage/app.tar.gz" --strip-components=1 -C "$stage/luci-app-tailscale"

for dest in "$pkg" "$app"; do
    name=${dest##*/}
    touch "$stage/$name/.cudy-tailscale"
    if [[ -L $dest || -e $dest ]]; then
        mv -- "$dest" "$stage/old-$name"
    fi
    mv -- "$stage/$name" "$dest"
done
