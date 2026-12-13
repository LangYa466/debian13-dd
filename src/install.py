import base64
import gzip
import hashlib
import os
import pkgutil
import re
import shutil
import stat
import subprocess
import tarfile
import tempfile
from pathlib import Path
from uuid import UUID

MIRRORS = {
    'global': ['deb.debian.org', 'ftp.debian.org'],
    'cn': ['mirrors.nju.edu.cn', 'mirrors.tuna.tsinghua.edu.cn', 'mirrors.ustc.edu.cn'],
}
CLOUD = {
    'global': ['cloud.debian.org/images/cloud'],
    'cn': ['mirrors.nju.edu.cn/debian-cdimage/cloud', 'mirrors.sjtug.sjtu.edu.cn/debian-cdimage/cloud'],
}
BLOCK = 1024 * 1024
ROOT_TYPE = {
    'amd64': UUID('4f68bce3-e8cd-4db1-96e7-fbcaf984b709'),
    'arm64': UUID('b921b045-1df0-41c3-af44-4c6f280d3fae'),
}
PACKAGES = 'openssh-server ca-certificates wget sudo curl ncurses-term ncurses-bin systemd-resolved'


def resource(name):
    return pkgutil.get_data('assets', name).decode()


def fetch(url, output, checksum=None):
    print(f'Downloading {url}', flush=True)
    subprocess.run(['curl', '-q', '--proto', '=https', '--proto-redir', '=https', '-fsSL',
                    '--retry', '2', '--connect-timeout', '8', '--speed-limit', '1024',
                    '--speed-time', '30', '-o', str(output), url], check=True)
    if checksum:
        verify(output, checksum)


def verify(path, expected):
    algorithm = {64: 'sha256', 128: 'sha512'}[len(expected)]
    digest = hashlib.new(algorithm)
    with path.open('rb') as src:
        for block in iter(lambda: src.read(BLOCK), b''):
            digest.update(block)
    if digest.hexdigest() != expected.lower():
        raise ValueError(f'{path.name}: {algorithm} mismatch')


def manifest(url, work, length, names, expected=None):
    path = work / 'sums'
    fetch(url, path, expected)
    hashes = {}
    for line in path.read_text().splitlines():
        fields = line.split()
        if len(fields) == 2 and fields[1] in names and re.fullmatch(f'[0-9a-f]{{{length}}}', fields[0]):
            hashes[fields[1]] = fields[0]
    if set(hashes) != set(names):
        raise ValueError(f'Incomplete checksum list: {url}')
    return hashes


def regions(region):
    return ['global', 'cn'] if region == 'auto' else [region]


def installer(work, arch, region, mirror):
    prefix = f'./netboot/debian-installer/{arch}/'
    keyring = work / 'archive.gpg'
    keyring.write_bytes(base64.b64decode(resource('debian-archive.gpg.b64')))
    directory = f'main/installer-{arch}/current/images'
    for area in regions(region):
        for host in [mirror] if mirror else MIRRORS[area]:
            suite = f'https://{host}/debian/dists/trixie'
            base = f'{suite}/{directory}'
            try:
                fetch(suite + '/InRelease', work / 'InRelease')
                release = subprocess.check_output(['gpgv', '--keyring', keyring.absolute(), '--output', '-',
                                                   work / 'InRelease'], text=True)
                checksum = re.search(r'^ ([0-9a-f]{64}) +\d+ ' + directory + '/SHA256SUMS$', release, re.M)
                if not checksum or '\nCodename: trixie\n' not in release:
                    raise ValueError('Not a signed Debian 13 installer index')
                sums = manifest(base + '/SHA256SUMS', work, 64,
                                [prefix + n for n in ('linux', 'initrd.gz')], checksum[1])
                for name, digest in sums.items():
                    fetch(base + name[1:], work / Path(name).name, digest)
                return host, area
            except (ValueError, subprocess.CalledProcessError) as error:
                print(f'Skipping {host}: {error}', flush=True)
        if mirror:
            break
    raise ValueError('No usable Debian installer mirror')


def cloud(work, arch, region):
    name = f'debian-13-generic-{arch}.tar.xz'
    for area in regions(region):
        for server in CLOUD[area]:
            base = f'https://{server}/trixie/latest/'
            try:
                sums = manifest(base + 'SHA512SUMS', work, 128, [name])
                fetch(base + name, work / name, sums[name])
                return work / name
            except (ValueError, subprocess.CalledProcessError) as error:
                print(f'Skipping {server}: {error}', flush=True)
    raise ValueError('No usable Debian cloud image mirror')


def compress_raw(archive, dest, capacity, arch):
    # Debian publishes a GNU sparse tar. BusyBox tar cannot restore its holes.
    digest = hashlib.sha256()
    with tarfile.open(archive, 'r:xz') as tar:
        member = tar.next()
        if not member or member.name != 'disk.raw' or not member.isfile() or not BLOCK <= member.size <= capacity:
            raise ValueError('Expected a Debian disk.raw fitting the selected disk')
        with tar.extractfile(member) as src, gzip.open(dest, 'wb', compresslevel=1) as out:
            block = src.read(BLOCK)
            # Generic images use 512-byte sectors, GPT at LBA 1 and root as entry 1.
            if (block[512:520] != b'EFI PART' or int.from_bytes(block[584:592], 'little') != 2
                    or block[1024:1040] != ROOT_TYPE[arch].bytes_le):
                raise ValueError(f'Expected the Debian generic {arch} GPT layout')
            while block:
                digest.update(block)
                out.write(block)
                block = src.read(BLOCK)
    return f'{member.size} {digest.hexdigest()}\n'


def newc(out, name, content, mode=0o600):
    path = name.encode() + b'\0'
    size = content.stat().st_size if isinstance(content, Path) else len(content)
    if size >= 2**32:
        raise ValueError('initramfs member exceeds newc size limit')
    fields = (0, stat.S_IFREG | mode, 0, 0, 1, 0, size, 0, 0, 0, 0, len(path), 0)
    out.write(b'070701' + ''.join(f'{v:08x}' for v in fields).encode() + path)
    out.write(bytes(-(110 + len(path)) % 4))
    if isinstance(content, Path):
        with content.open('rb') as src:
            shutil.copyfileobj(src, out, BLOCK)
    else:
        out.write(content)
    out.write(bytes(-size % 4))


def payload(config, host, network, key, password):
    security = host if host in MIRRORS['cn'] else 'deb.debian.org'
    preseed = resource('preseed.cfg').format(host=host, hostname=config.hostname,
                                              packages=PACKAGES, timezone=config.timezone)
    files = {
        'preseed.cfg': preseed,
        'dd-partition': resource('partition.sh'),
        'dd-finish': resource('finish.sh'),
        'dd-setup': resource('setup.sh'),
        'dd-firstboot': resource('firstboot.sh').replace('@PACKAGES@', PACKAGES),
        'dd-unit': resource('firstboot.service'),
        'dd-disk': f'{config.disk} {config.size} {config.fingerprint}\n',
        'dd-hostname': config.hostname + '\n',
        'dd-timezone': config.timezone + '\n',
        'dd-key': key,
        'dd-password': password or '!',
        'dd-ssh': f'Port {config.port}\nPermitRootLogin ' + ('yes\nPasswordAuthentication yes\n' if password else 'prohibit-password\nPasswordAuthentication no\n') + 'KbdInteractiveAuthentication no\nPubkeyAuthentication yes\n',
        'dd-sources': f'''Types: deb
URIs: https://{host}/debian
Suites: trixie trixie-updates
Components: main non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb
URIs: https://{security}/debian-security
Suites: trixie-security
Components: main non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
''',
    }
    files.update(network)
    return files


def build(dest, config, network, key, password):
    with tempfile.TemporaryDirectory(dir=dest) as tmp:
        work = Path(tmp)
        host, area = installer(work, config.arch, config.region, config.mirror)
        files = payload(config, host, network, key, password)
        if config.mode == 'raw':
            if config.image:
                archive = config.image
                verify(archive, config.sha512)
            else:
                archive = cloud(work, config.arch, area if config.region != 'auto' else 'auto')
            files['dd-image.gz'] = work / 'raw.gz'
            files['dd-image-info'] = compress_raw(archive, files['dd-image.gz'], config.size, config.arch)
        with (work / 'initrd.gz').open('ab') as out:
            out.write(bytes(-out.tell() % 4))
            for name, value in files.items():
                mode = 0o755 if name.endswith('.postinst') else 0o600
                newc(out, name, value.encode() if isinstance(value, str) else value, mode)
            newc(out, 'TRAILER!!!', b'')
            out.flush()
            os.fsync(out.fileno())
        for name in ('linux', 'initrd.gz'):
            (work / name).rename(dest / name)
