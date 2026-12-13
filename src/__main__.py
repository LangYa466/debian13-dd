import argparse
import getpass
import os
import platform
import re
import subprocess
import sys
import tarfile
from pathlib import Path

import boot
from network import interface, network


def parse(args):
    parser = argparse.ArgumentParser(description='Stage a one-shot Debian 13 installation. Entire disk will be erased on reboot.')
    commands = parser.add_subparsers(dest='action', required=True)
    commands.add_parser('cancel', help='disarm and remove a staged boot')
    for action in ('plan', 'prepare'):
        cmd = commands.add_parser(action, help='read-only preflight' if action == 'plan' else 'download and arm GRUB')
        cmd.add_argument('--disk', required=True, help='only disk, e.g. /dev/vda')
        cmd.add_argument('--mode', choices=['netboot', 'raw'], default='netboot')
        cmd.add_argument('--region', choices=['auto', 'cn', 'global'], default='auto')
        cmd.add_argument('--mirror', help='Debian mirror hostname with /debian tree')
        cmd.add_argument('--image', type=Path, help='local Debian 13 generic .tar.xz for RAW')
        cmd.add_argument('--sha512', help='expected SHA512 for --image')
        cmd.add_argument('--hostname', default='debian')
        cmd.add_argument('--timezone', default='UTC')
        cmd.add_argument('--interface', help='NIC name (required when multiple)')
        for option in ('address', 'gateway', 'dns'):
            cmd.add_argument('--' + option, action='append', default=[], help='repeat for dual stack')
        cmd.add_argument('--key', type=Path, action='append', default=[], help='one OpenSSH public key per file')
        cmd.add_argument('--password', action='store_true', help='prompt for a new root password')
        cmd.add_argument('--port', type=int, default=22, help='SSH port')
        cmd.add_argument('--serial', choices=['ttyS0', 'ttyAMA0', 'hvc0'])
        if action == 'prepare':
            cmd.add_argument('--confirm-erase', metavar='DISK', help='explicit noninteractive disk confirmation')
    cfg = parser.parse_args(args)
    if cfg.action == 'cancel':
        return cfg
    if not 1 <= cfg.port <= 65535:
        parser.error('Invalid SSH port')
    label = r'[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?'
    if not re.fullmatch(label, cfg.hostname):
        parser.error('Use a single DNS hostname label')
    if cfg.mirror is not None and not re.fullmatch(label + r'(?:\.' + label + r')+', cfg.mirror):
        parser.error('Use a mirror hostname, not a URL')
    if not re.fullmatch(r'[a-zA-Z0-9_+-]+(?:/[a-zA-Z0-9_+-]+)*', cfg.timezone) or not (Path('/usr/share/zoneinfo') / cfg.timezone).is_file():
        parser.error('Invalid timezone')
    if cfg.image is not None or cfg.sha512 is not None:
        if cfg.mode != 'raw' or not cfg.image or not cfg.image.is_file() or not re.fullmatch('[0-9a-fA-F]{128}', cfg.sha512 or ''):
            parser.error('Use --mode raw with both --image FILE and --sha512 HEX')
    if not cfg.key and not cfg.password:
        parser.error('Supply --key FILE and/or --password')
    cfg.arch = {'x86_64': 'amd64', 'aarch64': 'arm64'}.get(platform.machine())
    if not cfg.arch:
        parser.error('Only amd64 and arm64 are supported')
    return cfg


def public_keys(paths):
    keys = []
    for path in paths:
        line = path.read_text().strip()
        if '\n' in line or not re.fullmatch(r'(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(?:256|384|521)) [A-Za-z0-9+/]+=*(?: .*|)', line):
            raise ValueError(f'Expected one SSH public key: {path}')
        subprocess.run(['ssh-keygen', '-lf', path], check=True)
        keys.append(' '.join(line.split()[:2]) + '\n')
    return ''.join(keys)


def secret():
    if not sys.stdin.isatty():
        raise ValueError('Password entry requires an interactive terminal')
    value = getpass.getpass('New root password: ')
    if not 12 <= len(value.encode()) <= 127 or value != getpass.getpass('Repeat password: '):
        raise ValueError('Passwords must match and contain 12–127 bytes')
    hashed = subprocess.check_output(['openssl', 'passwd', '-6', '-stdin'], input=value + '\n', text=True).strip()
    if not hashed.startswith('$6$'):
        raise ValueError('Could not hash password')
    return hashed


def main():
    os.umask(0o077)
    cfg = parse(sys.argv[1:])
    if os.geteuid():
        raise ValueError('Run as root')
    if cfg.action != 'plan':
        boot.lock()
    if cfg.action == 'cancel':
        boot.cancel()
        return
    key = public_keys(cfg.key)
    mac = interface(cfg.interface)
    net = network(mac, cfg.address, cfg.gateway, cfg.dns)
    entry = boot.preflight(cfg)
    print(f'Debian 13 {cfg.arch} / {cfg.mode} / {cfg.mirror or cfg.region} / {cfg.hostname} / {cfg.timezone}')
    print(f'root SSH port {cfg.port}: {len(cfg.key)} public keys, password={cfg.password}')
    print(net['dd-network'])
    print(f'ERASE ALL partitions on {cfg.disk} ({cfg.size} bytes) on next boot. Backup and rescue console required.')
    if cfg.action == 'plan':
        print('Read-only plan; no boot changes.')
        return
    if cfg.confirm_erase is None:
        if not sys.stdin.isatty() or input(f'Type ERASE {cfg.disk}: ') != f'ERASE {cfg.disk}':
            raise ValueError('Cancelled')
    elif cfg.confirm_erase != cfg.disk:
        raise ValueError('Confirmation does not match --disk')
    boot.prepare(cfg, net, key, secret() if cfg.password else '', entry)


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError, tarfile.TarError, EOFError) as exc:
        sys.exit(f'Error: {exc}')
