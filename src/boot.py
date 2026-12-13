import fcntl
import hashlib
import os
import re
import shutil
import subprocess
from pathlib import Path

from install import BLOCK, build

ENTRY = 'debian13-dd'
STAGE = Path('/boot') / ENTRY


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def disk_info(disk):
    if not re.fullmatch(r'/dev/(?:(?:sd|vd|xvd)[a-z]+|nvme[0-9]+n[0-9]+)', disk):
        raise ValueError('Select a whole SATA/SCSI, virtio, Xen or NVMe disk')
    disks = [line.split()[0] for line in output('lsblk', '-dnpo', 'NAME,TYPE').splitlines()
             if line.split()[-1] == 'disk' and not line.startswith('/dev/zram')]
    if disks != [disk]:
        raise ValueError(f'Expected exactly one disk, found {disks}')
    if set(output('lsblk', '-nro', 'TYPE', disk).split()) - {'disk', 'part'}:
        raise ValueError('RAID, LVM and encrypted storage are unsupported')
    if output('blockdev', '--getss', disk) != '512' or output('blockdev', '--getro', disk) != '0':
        raise ValueError('Expected a writable disk with 512-byte logical sectors')
    size = int(output('blockdev', '--getsize64', disk))
    if size < 4 * 1024**3:
        raise ValueError('At least 4 GiB of disk space required')
    with open(disk, 'rb') as src:
        digest = hashlib.sha256(src.read(BLOCK)).hexdigest()
    return size, digest


def tools():
    for prefix in ('grub', 'grub2'):
        commands = [prefix + '-' + suffix for suffix in ('reboot', 'editenv', 'script-check')]
        if all(shutil.which(cmd) for cmd in commands):
            return commands
    raise ValueError('GRUB 2 reboot, editenv and script-check tools required')


def grub():
    configs = [Path('/boot', folder, 'grub.cfg') for folder in ('grub', 'grub2')]
    configs = [p for p in configs if p.is_file()]
    if len(configs) != 1:
        raise ValueError('Expected one /boot/grub{,2}/grub.cfg')
    config = configs[0]
    text = config.read_text()
    if any(word not in text for word in ('custom.cfg', 'next_entry', 'load_env', 'save_env')):
        raise ValueError('GRUB needs custom.cfg and one-shot entry support')
    return config.with_name('custom.cfg')


def pending(edit):
    return next((line[11:] for line in output(edit, '-', 'list').splitlines()
                 if line.startswith('next_entry=')), '')


def menu(uuid, prefix, console):
    if not re.fullmatch(r'[A-Fa-f0-9-]+', uuid):
        raise ValueError('Expected a boot filesystem UUID')
    return f'''menuentry 'Install Debian 13 (erase disk)' --id {ENTRY} {{
    search --no-floppy --fs-uuid --set=root {uuid}
    linux {prefix}/linux auto=true priority=critical {console} ---
    initrd {prefix}/initrd.gz
}}
'''


def cancel():
    _, edit, _ = tools()
    custom = grub()
    if not (STAGE / 'menu').is_file() or STAGE.is_symlink():
        raise ValueError('No staged installation')
    if pending(edit) == ENTRY:
        subprocess.run([edit, '-', 'unset', 'next_entry'], check=True)
        if pending(edit) == ENTRY:
            raise ValueError('Failed to clear GRUB next_entry')
    if custom.exists():
        if custom.is_symlink() or not custom.samefile(STAGE / 'menu'):
            raise ValueError('custom.cfg changed; next boot disarmed, inspect manually')
        custom.unlink()
    shutil.rmtree(STAGE)
    print('Installation cancelled')


def preflight(config):
    for tool in ['curl', 'gpgv'] + (['openssl'] if config.password else []):
        if not shutil.which(tool):
            raise ValueError(f'Missing tool: {tool}')
    if Path('/.dockerenv').exists() or Path('/run/.containerenv').exists() or (
            shutil.which('systemd-detect-virt') and
            subprocess.run(['systemd-detect-virt', '-cq']).returncode == 0):
        raise ValueError('Containers cannot boot the installer')
    if config.arch == 'arm64' and not Path('/sys/firmware/efi').exists():
        raise ValueError('arm64 requires UEFI')
    for var in Path('/sys/firmware/efi/efivars').glob('SecureBoot-*'):
        if var.read_bytes()[4:] != b'\x00':
            raise ValueError('Secure Boot is not supported')
    config.size, config.fingerprint = disk_info(config.disk)
    partitions = output('lsblk', '-nro', 'MAJ:MIN', config.disk).splitlines()
    for path in ('/', '/boot', '/boot/efi'):
        if Path(path).exists() and output('findmnt', '-nro', 'MAJ:MIN', '-T', path) not in partitions:
            raise ValueError(f'{path} must be on the selected disk')
    _, edit, _ = tools()
    custom = grub()
    if custom.exists() or custom.is_symlink() or STAGE.exists() or pending(edit):
        raise ValueError('Existing custom.cfg, staging directory or pending one-shot boot')
    target, fs, uuid = output('findmnt', '-nro', 'TARGET,FSTYPE,UUID', '-T', '/boot').split()
    if target not in ('/', '/boot') or fs not in ('ext2', 'ext3', 'ext4', 'xfs'):
        raise ValueError('Expected /boot on a plain ext or XFS filesystem')
    raw = config.mode == 'raw'
    ram = int(re.search(r'MemTotal:\s+(\d+)', Path('/proc/meminfo').read_text())[1])
    if ram < (1800 if raw else 900) * 1024:
        raise ValueError('Provision 2 GiB RAM for RAW or 1 GiB for netboot')
    if shutil.disk_usage('/boot').free < (1600 if raw else 128) * BLOCK:
        raise ValueError('Need 1600 MiB free on /boot for RAW or 128 MiB for netboot')
    prefix = STAGE if target == '/' else Path('/') / ENTRY
    console = '' if not config.serial else f'console=tty0 console={config.serial},115200n8'
    return menu(uuid, prefix, console)


def prepare(config, network, key, password, entry):
    reboot, edit, check = tools()
    custom = grub()
    STAGE.mkdir(mode=0o700)
    linked = False
    try:
        (STAGE / 'menu').write_text(entry)
        subprocess.run([check, STAGE / 'menu'], check=True)
        build(STAGE, config, network, key, password)
        if disk_info(config.disk) != (config.size, config.fingerprint) or pending(edit):
            raise ValueError('Disk or next boot changed during staging')
        os.link(STAGE / 'menu', custom)
        linked = True
        os.sync()
        subprocess.run([reboot, ENTRY], check=True)
        if pending(edit) != ENTRY:
            raise ValueError('GRUB did not retain next_entry')
    except BaseException:
        if linked:
            cancel()
        else:
            shutil.rmtree(STAGE)
        raise
    print('Armed for the next boot. Cancel before reboot with: debian13-dd cancel')


def lock():
    fd = os.open('/run/debian13-dd.lock', os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    return fd
