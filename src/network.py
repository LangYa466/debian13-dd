import ipaddress
import re
from pathlib import Path


def network(mac, addresses, gateways, dns):
    if not re.fullmatch(r'(?:[0-9a-f]{2}:){5}[0-9a-f]{2}', mac):
        raise ValueError('Invalid interface MAC address')
    if any('/' not in addr or '%' in addr for addr in addresses):
        raise ValueError('Use CIDR notation for every address')
    ips = [ipaddress.ip_interface(addr) for addr in addresses]
    routes = [ipaddress.ip_address(addr) for addr in gateways]
    servers = [ipaddress.ip_address(addr) for addr in dns]
    if any('%' in addr for addr in gateways + dns):
        raise ValueError('Do not include interface zones')
    if any(addr.is_loopback or addr.is_unspecified or addr.is_multicast for addr in ips + routes + servers):
        raise ValueError('Invalid unicast address')
    families = {ip.version for ip in ips}
    if {gw.version for gw in routes} != families or len(routes) != len(families):
        raise ValueError('Specify one --gateway for each static address family')
    if ips and (not servers or any(server.version not in families for server in servers)):
        raise ValueError('Static networking needs reachable --dns addresses')
    settings = [f'[Match]\nMACAddress={mac}\n\n[Network]']
    hook = ['#!/bin/sh', 'set -eu', 'dev=', 'for f in /sys/class/net/*/address; do',
            f'    [ "$(cat "$f")" = {mac} ] || continue', '    dev=${f%/address}',
            '    dev=${dev##*/}', 'done', '[ -n "$dev" ]']
    if ips:
        settings += ['DHCP=no', 'IPv6AcceptRA=no']
        hook += ['ip link set "$dev" up', 'sleep 2']
        for ip in ips:
            settings.append(f'Address={ip}')
            hook.append(f'ip -{ip.version} addr add {ip} dev "$dev"')
        hook += ['sleep 2', 'hostname "$(cat /dd-hostname)"', 'cp /dd-hostname /etc/hostname']
    else:
        settings += ['DHCP=yes', 'IPv6AcceptRA=yes']
        hook += ['debconf-set netcfg/choose_interface "$dev"', 'netcfg']
    if servers:
        hook.append(': >/etc/resolv.conf')
    for server in servers:
        settings.append(f'DNS={server}')
        hook.append(f'echo "nameserver {server}" >>/etc/resolv.conf')
    for gw in routes:
        settings += ['', '[Route]', f'Gateway={gw}', 'GatewayOnLink=yes']
        bits = gw.max_prefixlen
        hook += [f'ip -{gw.version} route replace {gw}/{bits} dev "$dev"',
                 f'ip -{gw.version} route replace default via {gw} dev "$dev"']
    return {'dd-network': '\n'.join(settings) + '\n',
            'var/lib/dpkg/info/netcfg.postinst': '\n'.join(hook) + '\n'}


def interface(name):
    if not name:
        nics = [nic.name for nic in Path('/sys/class/net').iterdir() if (nic / 'device').exists()]
        if len(nics) != 1:
            raise ValueError('Select a single physical or virtual NIC with --interface')
        name = nics[0]
    if not re.fullmatch(r'[a-zA-Z0-9_-]{1,15}', name):
        raise ValueError('Invalid interface name')
    nic = Path('/sys/class/net') / name
    if not (nic / 'device').exists() or (nic / 'master').exists():
        raise ValueError('Expected a standalone network interface')
    return (nic / 'address').read_text().strip()
