"""Offline edge cases: never run a flash writer or use device configuration."""
import io
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile
import unittest

import verify


class UpgradeTest(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.image = self.root / 'image.bin'
        self.hook = verify.HERE / 'bridge/zz-cudy-split.sh'

    def split(self, device=verify.DEVICE, root=b'hsqs', extra=False):
        with tarfile.open(self.image, 'w') as tar:
            base = 'sysupgrade-' + device
            folder = tarfile.TarInfo(base)
            folder.type = tarfile.DIRTYPE
            tar.addfile(folder)
            files = [('CONTROL', ('BOARD=' + device + '\n').encode()), ('kernel', b'\xd0\r\xfe\xed'), ('root', root)]
            if extra:
                files.append(('root', root))
            for name, body in files:
                m = tarfile.TarInfo(base + '/' + name)
                m.size = len(body)
                tar.addfile(m, io.BytesIO(body))
        return verify.split_image(self.image, self.root)

    def test_split_leb_rounding(self):
        self.assertEqual(self.split(root=b'hsqs' + bytes(verify.LEB - 3)), verify.LEB * 3)

    def test_wrong_board(self):
        with self.assertRaisesRegex(ValueError, 'wrong board'):
            self.split('cudy_tr3000-v1')

    def test_wrong_rootfs(self):
        with self.assertRaisesRegex(ValueError, 'SquashFS'):
            self.split(root=b'UBI#')

    def test_ambiguous_root(self):
        with self.assertRaisesRegex(ValueError, 'duplicate'):
            self.split(extra=True)

    def test_single_fit(self):
        self.image.write_bytes(b'\xd0\r\xfe\xed' + bytes(2048))
        with self.assertRaises(tarfile.ReadError):
            verify.split_image(self.image, self.root)

    def test_driver_reintroduced(self):
        seed = (verify.HERE/'tr3000.config').read_text()
        self.image.write_text(seed + 'CONFIG_PACKAGE_kmod-mt_wifi=y\n')
        with self.assertRaisesRegex(ValueError, 'mt_wifi'):
            verify.check_config(self.image)
        self.image.write_text(seed.replace('CONFIG_PACKAGE_wpad-openssl=y', ''))
        with self.assertRaisesRegex(ValueError, 'wpad-openssl'):
            verify.check_config(self.image)

    def test_backup_drops_legacy_files_not_identity(self):
        self.image.write_text('/etc/init.d/adguardhome\n/usr/sbin/tailscaled\n/usr/sbin/cudy-split\n'
                              '/etc/openclash/core/clash_meta\n/etc/tailscale/tailscaled.state\n'
                              '/etc/config/wireless\n/lib/upgrade/zz-cudy-split.sh\n/usr/share/rpcd/ucode/luci\n')
        out = verify.output('sh', '-c', '. "$1"; cudy_filter "$2" "$3"', 'check', self.hook,
                            verify.HERE/'keep.list', self.image)
        self.assertEqual(out.splitlines(), ['/usr/sbin/cudy-split', '/etc/tailscale/tailscaled.state', '/etc/config/wireless'])

    def test_legacy_backup_rejections(self):
        for settings in ({'FORCE':'1'}, {'SAVE_CONFIG':'0'}, {'SAVE_OVERLAY':'1'}, {'CONF_IMAGE':'external'}):
            env = dict(os.environ, IMAGE='candidate.bin', sysupgrade_init_conffiles='stock',
                       SAVE_CONFIG='1', SAVE_OVERLAY='0', FORCE='0', CONF_IMAGE='')
            result = subprocess.run(['sh', '-c', '. "$1"', 'check', self.hook], env=env | settings, capture_output=True)
            self.assertIn(b'standard keep-settings', result.stderr)
            self.assertEqual(result.returncode, 1)

    def test_ipk_bound_to_exact_image(self):
        self.image.write_bytes(b'first image')
        verify.bridge_package(self.root, verify.digest(self.image))
        with tarfile.open(next(self.root.glob('*.ipk')), 'r:gz') as ipk:
            with tarfile.open(fileobj=ipk.extractfile('./data.tar.gz'), mode='r:gz') as data:
                self.hook = self.root/'bridge.sh'
                self.hook.write_bytes(data.extractfile('./lib/upgrade/zz-cudy-split.sh').read())
        check = ['sh', '-c', '. "$1"; cudy_image "$2"', 'check', self.hook, self.image]
        subprocess.run(check, check=True)
        self.image.write_bytes(b'second image')
        self.assertNotEqual(subprocess.run(check).returncode, 0)


if __name__ == '__main__':
    unittest.main()
