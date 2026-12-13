import gzip
import hashlib
import io
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

import boot
import install
from network import network

MAC = '52:54:00:12:34:56'


class InstallerTest(unittest.TestCase):
    def test_static(self):
        for ip, gateway, dns in [('192.0.2.1/32', '198.51.100.1', '1.1.1.1'),
                                 ('2001:db8::1/128', 'fe80::1', '2606:4700:4700::1111')]:
            with self.subTest(ip=ip):
                files = network(MAC, [ip], [gateway], [dns])
                self.assertIn(f'Gateway={gateway}\nGatewayOnLink=yes', files['dd-network'])
                self.assertIn(f'Address={ip}', files['dd-network'])
                self.assertNotIn('DHCP=yes', files['dd-network'])
                self.assertIn(f'nameserver {dns}', files['var/lib/dpkg/info/netcfg.postinst'])

    def test_dual_stack(self):
        files = network(MAC, ['192.0.2.1/24', '2001:db8::1/64'], ['192.0.2.254', 'fe80::1'], ['1.1.1.1'])
        self.assertEqual(files['dd-network'].count('[Route]'), 2)
        subprocess.run(['sh', '-n'], input=files['var/lib/dpkg/info/netcfg.postinst'], text=True, check=True)

    def test_unreachable_network(self):
        for gateways, servers in [([], []), (['fe80::1'], ['1.1.1.1']), (['192.0.2.2'], ['::1']),
                                  (['192.0.2.2'], ['8.8.8.8;bad'])]:
            with self.assertRaises(ValueError):
                network(MAC, ['192.0.2.1/32'], gateways, servers)

    def test_access(self):
        config = SimpleNamespace(disk='/dev/vda', size=2**33, fingerprint='0'*64,
                                 hostname='debian', timezone='UTC', port=2222)
        for password in ['', '$6$example$digest']:
            files = install.payload(config, 'mirrors.nju.edu.cn', network(MAC, [], [], []), '', password)
            self.assertIn('DHCP=yes', files['dd-network'])
            self.assertIn('PasswordAuthentication ' + ('yes' if password else 'no'), files['dd-ssh'])
            self.assertIn('Port 2222', files['dd-ssh'])
            self.assertNotIn('$6$', files['preseed.cfg'])
            self.assertIn('https://mirrors.nju.edu.cn/debian-security', files['dd-sources'])

    def test_staging_path(self):
        checker = shutil.which('grub-script-check') or 'grub2-script-check'
        for prefix in ('/boot/debian13-dd', '/debian13-dd'):
            entry = boot.menu('abcd-1234', prefix, 'console=ttyS0,115200n8')
            self.assertIn(f'initrd {prefix}/initrd.gz', entry)
            subprocess.run([checker], input=entry, text=True, check=True)
        with self.assertRaises(ValueError):
            boot.menu('abcd;reboot', '/boot', '')

    def test_bad_disk_paths(self):
        for path in ('/dev/sda1', '/dev/nvme0n1p1', '/tmp/disk', '/dev/mapper/root'):
            with self.assertRaises(ValueError):
                boot.disk_info(path)

    def test_initramfs(self):
        with tempfile.TemporaryDirectory() as tmp:
            stream = io.BytesIO()
            install.newc(stream, 'config', b'abc')
            install.newc(stream, 'netcfg.postinst', b'#!/bin/sh\n', 0o755)
            install.newc(stream, 'TRAILER!!!', b'')
            subprocess.run(['cpio', '-id', '--quiet'], input=stream.getvalue(), cwd=tmp, check=True)
            self.assertEqual((Path(tmp) / 'config').read_bytes(), b'abc')
            self.assertEqual((Path(tmp) / 'netcfg.postinst').stat().st_mode & 0o777, 0o755)

    def test_sparse_disk(self):
        with tempfile.TemporaryDirectory() as tmp:
            raw = Path(tmp) / 'disk.raw'
            archive = Path(tmp) / 'debian.tar.xz'
            compressed = Path(tmp) / 'disk.gz'
            with raw.open('wb') as file:
                file.seek(512)
                file.write(b'EFI PART')
                file.seek(584)
                file.write((2).to_bytes(8, 'little'))
                file.seek(1024)
                file.write(install.ROOT_TYPE['amd64'].bytes_le)
                file.seek(2**20)
                file.write(b'end')
            subprocess.run(['tar', '-cSJf', archive, 'disk.raw'], cwd=tmp, check=True)
            with self.assertRaises(ValueError):
                install.compress_raw(archive, compressed, 2**20, 'amd64')
            with self.assertRaises(ValueError):
                install.compress_raw(archive, compressed, 2**21, 'arm64')
            with self.assertRaises(ValueError):
                install.verify(archive, '0'*128)
            info = install.compress_raw(archive, compressed, 2**21, 'amd64')
            self.assertEqual(gzip.decompress(compressed.read_bytes()), raw.read_bytes())
            self.assertIn(hashlib.sha256(raw.read_bytes()).hexdigest(), info)
