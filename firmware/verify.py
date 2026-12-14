#!/usr/bin/env python3
"""Validate a local 25.12 build. Never execute target binaries or contact a device."""
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile

HERE = Path(__file__).resolve().parent
DEVICE = 'cudy_tr3000-v1-ubootmod'
BOARD = DEVICE.replace('_', ',')
LEB = 124 * 1024
MAX_PAYLOAD = 80 * 1024 * 1024
TAILSCALE = 'dcd4728c8b7b48b58a0e6b9e1f440cf9ca86e4b4db6a436e024312bf766b94bf'
FORBIDDEN = set('''kmod-mt_wifi kmod-mt-wifi mtwifi-cfg wifi-dats luci-app-mtwifi-cfg
    kmod-warp kmod-conninfra kmod-mediatek_hnat luci-app-turboacc-mtk kmod-mtd-rw
    wrtbwmon luci-app-wrtbwmon opkg automount bridger dnsmasq miniupnpd-iptables
    u-boot-mt7981_cudy_tr3000-v1'''.split())
VERSIONS = {'tailscale': '1.106.5-r1', 'adguardhome': '1.0.2-r1', 'mwan3': '2.12.0-r3',
            'ua3f': '3.7.0-r1', 'luci-app-openclash': '0.48.002-r1',
            'bandix': '0.12.12-r3', 'luci-app-bandix': '0.12.12-r5'}


def require(ok, why):
    if not ok:
        raise ValueError(why)


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def enabled(path):
    return {line[:-2] for line in path.read_text().splitlines() if line.endswith('=y')}


def check_config(path):
    actual = enabled(path)
    missing = enabled(HERE / 'tr3000.config') - actual
    require(not missing, f'defconfig dropped: {sorted(missing)}')
    targets = {x for x in actual if x.startswith('CONFIG_TARGET_mediatek_filogic_DEVICE_')}
    require(targets == {'CONFIG_TARGET_mediatek_filogic_DEVICE_' + DEVICE}, 'not a single TR3000 profile')
    banned = {'CONFIG_PACKAGE_' + p for p in FORBIDDEN} & actual
    require(not banned, f'unwanted packages: {sorted(banned)}')
    require('CONFIG_RUBY_ENABLE_YJIT' not in actual, 'unexpected Ruby YJIT cross-build')


def check_manifest(path):
    pkgs = dict(line.split(' - ', 1) for line in path.read_text().splitlines() if line.strip())
    required = set('''kmod-mt76-core kmod-mt7915e kmod-mt7981-firmware wpad-openssl hostapd-common
        apk-openssl firewall4 dnsmasq-full kmod-macvlan kmod-tun kmod-usb-net-rndis
        kmod-usb-net-cdc-ether kmod-usb-net-cdc-ncm miniupnpd-nftables luci-app-upnp
        luci-app-mwan3 luci-app-tailscale luci-app-ddns luci-app-wol luci-app-ttyd
        luci-theme-aurora luci-app-aurora-config lua luci-lib-nixio luci-lib-jsonc
        uci fitblk fit-check-sign kmod-nft-tproxy kmod-rkp-ipid'''.split())
    missing = required - pkgs.keys()
    require(not missing, f'missing in manifest: {sorted(missing)}')
    bad = FORBIDDEN & pkgs.keys()
    require(not bad, f'unwanted packages in image: {sorted(bad)}')
    require(pkgs.get('kernel', '').startswith('6.12.'), 'wrong kernel series')
    for name, version in VERSIONS.items():
        require(pkgs.get(name) == version, f'{name}: expected {version}, got {pkgs.get(name)}')


def split_image(image, tmp):
    directory = 'sysupgrade-' + DEVICE
    with tarfile.open(image, 'r:') as tar:
        members = tar.getmembers()
        require([m.name for m in members] == [directory] + [directory + '/' + n for n in ('CONTROL','kernel','root')],
                'unexpected tar order, duplicate member or wrong board')
        require(members[0].isdir() and all(m.isfile() and m.size for m in members[1:]), 'invalid split tar members')
        require(members[1].size < 128 and tar.extractfile(members[1]).read() == f'BOARD={DEVICE}\n'.encode(), 'wrong CONTROL')
        payload = sum((m.size + LEB - 1) // LEB * LEB for m in members[2:])
        require(payload <= MAX_PAYLOAD, 'kernel + rootfs exceed 80 MiB usable LEB budget')
        for member, magic in zip(members[2:], (b'\xd0\x0d\xfe\xed', b'hsqs')):
            with tar.extractfile(member) as source, (tmp / Path(member.name).name).open('xb') as dest:
                require(source.read(4) == magic, 'expected FIT kernel and SquashFS root')
                dest.write(magic)
                shutil.copyfileobj(source, dest)
    return payload


def check_fit(tmp):
    fit, dtb = tmp / 'kernel', tmp / 'board.dtb'
    def prop(file, node, key, kind='s'):
        return output('fdtget', '-t', kind, file, node, key)
    config = '/configurations/' + prop(fit, '/configurations', 'default')
    kernel = '/images/' + prop(fit, config, 'kernel')
    fdt = prop(fit, config, 'fdt')
    require(prop(fit, kernel, 'compression') == 'lzma' and prop(fit, kernel, 'arch') == 'arm64', 'wrong kernel FIT')
    for key in ('load', 'entry'):
        require(prop(fit, kernel, key, 'x') == '48000000', f'invalid FIT {key}')
    index = output('fdtget', '-l', fit, '/images').splitlines().index(fdt)
    output('dumpimage', '-T', 'flat_dt', '-p', str(index), '-o', dtb, fit)
    require(prop(dtb, '/', 'compatible').split()[0] == BOARD and prop(dtb, '/', 'model') == 'Cudy TR3000 v1 ubi 122M', 'wrong DTS')
    chosen = output('fdtget', '-p', dtb, '/chosen').splitlines()
    require('rootdisk' not in chosen and ('bootargs' not in chosen or '/dev/fit' not in prop(dtb, '/chosen', 'bootargs')), 'FIT block root')
    soc = '/soc'
    spi = [n for n in output('fdtget', '-l', dtb, soc).splitlines() if n.startswith('spi@')]
    flashes = [soc + '/' + n + '/flash@0' for n in spi if 'flash@0' in output('fdtget', '-l', dtb, soc + '/' + n).splitlines()]
    flash, = flashes
    properties = output('fdtget', '-p', dtb, flash).splitlines()
    require({'mediatek,nmbm', 'spi-cal-enable'} <= set(properties), 'missing NAND protection')
    require(prop(dtb, flash, 'mediatek,bmt-max-ratio', 'u') == '1' and prop(dtb, flash, 'mediatek,bmt-max-reserved-blocks', 'u') == '64', 'wrong NMBM limits')
    ubi = flash + '/partitions/partition@5c0000'
    require(prop(dtb, ubi, 'compatible') == 'linux,ubi' and prop(dtb, ubi, 'reg', 'x') == '5c0000 7a40000', 'wrong UBI layout')


def check_root(tmp):
    fs = tmp / 'fs'
    output('unsquashfs', '-quiet', '-no-progress', '-no-xattrs', '-d', fs, tmp / 'root',
           'etc', 'lib', 'usr/sbin', 'usr/libexec', 'root')
    for name in ('usr/sbin/tailscaled', 'usr/sbin/wpad', 'usr/sbin/cudy-upgrade-health', 'etc/init.d/tailscale', 'etc/init.d/wpad'):
        require((fs/name).is_file() and os.access(fs/name, os.X_OK), f'missing executable {name}')
    require(digest(fs/'usr/sbin/tailscaled') == TAILSCALE, 'tailscaled changed during packaging')
    for link, target in [('hostapd','wpad'), ('tailscale','tailscaled')]:
        require(os.readlink(fs/'usr/sbin'/link) == target, f'wrong {link} provider')
    modules = [f.name.split('.ko')[0] for f in (fs/'lib/modules').glob('*/**/*.ko*')]
    require('mt7915e' in modules and 'mt_wifi' not in modules, 'wrong Wi-Fi driver')
    require(not list((fs/'etc/openclash/core').rglob('*')), 'bundled OpenClash core')
    for name in ('root/.config', 'etc/config/wireless', 'etc/tailscale/tailscaled.state', 'lib/upgrade/zz-cudy-split.sh'):
        require(not os.path.lexists(fs/name), f'unexpected file {name}')
    require("set ${si}.disabled='1'" in (fs/'lib/wifi/mac80211.uc').read_text(), 'open AP default')
    for p in (HERE/'migration/files').rglob('*'):
        if p.is_file():
            name = p.relative_to(HERE/'migration/files')
            require(digest(fs/name) == digest(p), f'migration component mismatch: {name}')


def archive(files):
    stream = io.BytesIO()
    with tarfile.open(fileobj=stream, mode='w', format=tarfile.USTAR_FORMAT) as tar:
        for name, (mode, body) in files.items():
            info = tarfile.TarInfo('./' + name)
            info.size, info.mode = len(body), mode
            tar.addfile(info, io.BytesIO(body))
    return gzip.compress(stream.getvalue(), mtime=0)


def bridge_package(out, sha):
    name = 'cudy-first-hop'
    version = '1.0-' + str(int(sha[:7], 16))
    control = (f'Package: {name}\nVersion: {version}\nArchitecture: all\nDepends: base-files\n'
               f'Maintainer: Cudy local builder\nDescription: 24.10 split UBI migration for {sha}\n')
    hook = (HERE/'bridge/zz-cudy-split.sh').read_text().replace('@IMAGE_SHA256@', sha)
    preinst = '#!/bin/sh\n[ -z "$IPKG_INSTROOT" ] || exit 1\n' + hook + '\ncudy_layout && cudy_fingerprint || exit 1\n'
    ipk = archive({'debian-binary': (0o644, b'2.0\n'),
                   'control.tar.gz': (0o644, archive({'control': (0o644, control.encode()), 'preinst': (0o755, preinst.encode())})),
                   'data.tar.gz': (0o644, archive({'lib/upgrade/zz-cudy-split.sh': (0o644, hook.encode()),
                                                'lib/upgrade/keep.d/cudy-services': (0o644, (HERE/'keep.list').read_bytes())}))})
    (out / f'{name}_{version}_all.ipk').write_bytes(ipk)


def verify(tree, out):
    check_config(tree / '.config')
    target = tree / 'bin/targets/mediatek/filogic'
    image, = target.glob(f'*-{DEVICE}-squashfs-sysupgrade.bin')
    manifest, = target.glob('*.manifest')
    check_manifest(manifest)
    meta = json.loads(output(tree/'staging_dir/host/bin/fwtool', '-i', '-', image))
    require(meta['supported_devices'] == [BOARD] and meta['compat_version'] == '1.0' and
            meta['version']['target'] == 'mediatek/filogic' and meta['version']['board'] == DEVICE, 'incompatible fwtool metadata')
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        payload = split_image(image, tmp)
        check_fit(tmp)
        check_root(tmp)
    out.mkdir()
    for src in (image, manifest, HERE/'versions.lock'):
        shutil.copyfile(src, out/src.name)
    shutil.copyfile(tree/'.config', out/'build.config')
    bridge_package(out, digest(image))
    (out/'metadata.json').write_text(json.dumps(meta, indent=2) + '\n')
    checksums = ''.join(f'{digest(p)}  {p.name}\n' for p in sorted(out.iterdir()))
    (out/'SHA256SUMS').write_text(checksums)
    print(f'Candidate only; no boot test. Kernel + SquashFS: {payload // LEB} LEBs.')


if __name__ == '__main__':
    if sys.argv[1:2] == ['config'] and len(sys.argv) == 3:
        check_config(Path(sys.argv[2]))
    elif sys.argv[1:2] == ['image'] and len(sys.argv) == 4:
        verify(Path(sys.argv[2]), Path(sys.argv[3]))
    else:
        sys.exit('verify.py config .config | image SOURCE_TREE NEW_OUTPUT_DIR')
