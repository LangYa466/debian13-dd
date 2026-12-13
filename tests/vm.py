"""Install to a new QEMU disk, never a host device. Run with PYTHONPATH=src."""
import argparse
import hashlib
import os
import secrets
import subprocess
from pathlib import Path
from types import SimpleNamespace

from install import build
from network import network

parser = argparse.ArgumentParser()
parser.add_argument('directory', type=Path, help='new directory for VM state')
parser.add_argument('--mode', choices=['netboot', 'raw'], required=True)
parser.add_argument('--region', choices=['cn', 'global'], default='global')
parser.add_argument('--image', type=Path)
parser.add_argument('--sha512')
parser.add_argument('--port', type=int, required=True)
parser.add_argument('--static', action='store_true')
parser.add_argument('--password', action='store_true', help='also enable a random test password')
args = parser.parse_args()
os.umask(0o077)
dest = args.directory.absolute()
dest.mkdir(mode=0o700)
mac = '52:54:00:12:34:56'
size = 6 * 1024**3
with (dest / 'disk').open('xb') as disk:
    disk.truncate(size)
subprocess.run(['ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-f', dest / 'key'], check=True)
config = SimpleNamespace(arch='amd64', disk='/dev/vda', size=size, hostname='dd-test',
                         port=22, timezone='UTC', mode=args.mode, mirror=None, region=args.region,
                         image=args.image, sha512=args.sha512,
                         fingerprint=hashlib.sha256(bytes(2**20)).hexdigest())
net = network(mac, ['10.0.2.15/32'], ['10.0.2.2'], ['10.0.2.3']) if args.static else network(mac, [], [], [])
net['lib/debian-installer-startup.d/S31testlog'] = 'tail -f /var/log/syslog >/dev/ttyS1 2>&1 &\n'
password_hash = ''
if args.password:
    password = secrets.token_hex(16)
    (dest / 'password').write_text(password + '\n')
    password_hash = subprocess.check_output(['openssl', 'passwd', '-6', '-stdin'],
                                            input=password + '\n', text=True).strip()
build(dest, config, net, (dest / 'key.pub').read_text(), password_hash)
vm = ['qemu-system-x86_64', '-machine', 'accel=kvm:tcg', '-smp', '2', '-m', '2048',
      '-nodefaults', '-no-reboot', '-display', 'none', '-serial', 'stdio',
      '-drive', 'if=virtio,format=raw,file=disk', '-device', 'virtio-net-pci,netdev=lan,mac=' + mac,
      '-netdev', f'user,id=lan,hostfwd=tcp:127.0.0.1:{args.port}-:22']
for stage, extra in [('install', ['-serial', 'file:syslog', '-kernel', 'linux', '-initrd', 'initrd.gz', '-append',
                                  'auto=true priority=critical console=ttyS0,115200n8 ---']), ('boot', [])]:
    print(f'{stage}: {dest}/{stage}.log', flush=True)
    with (dest / (stage + '.log')).open('wb') as log:
        subprocess.run(vm + extra, cwd=dest, stdout=log, stderr=subprocess.STDOUT, check=True, timeout=900)
