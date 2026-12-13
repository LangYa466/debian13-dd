#!/bin/bash
# Check installer outputs without mounting disks or changing GRUB.
set -euo pipefail
source <(sed '$d' dist/debian13-dd.sh)
mac=52:54:00:12:34:56
network | grep -q 'DHCP=yes'
addresses=(192.0.2.1/32 2001:db8::1/128)
gateways=(198.51.100.1 fe80::1)
servers=(1.1.1.1 2606:4700:4700::1111)
[[ $(network | grep -c GatewayOnLink=yes) == 2 ]]
network_hook | sh -n
network_hook | grep -F 'route replace fe80::1/128'
for bad in 1.2.3.256/32 1.2.3.4/33 ::1/128 2001::1::2/64; do
  if (family_of "${bad%/*}"; [[ ${bad#*/} -le $bits ]]) 2>/dev/null; then
    die "Accepted $bad"
  fi
done
if (gateways=(); network) >/dev/null 2>&1; then die 'Missing gateway'; fi
if (disk=/dev/sda1; disk_info) 2>/dev/null; then die 'Partition accepted'; fi
if verify dist/debian13-dd.sh 1234 256; then die 'Bad digest'; fi
work=$(mktemp -d)
trap 'rm -r -- "$work"' EXIT
overlay=$work/overlay
mkdir "$overlay"
assets
host=mirrors.nju.edu.cn disk=/dev/vda size=4294967296 fingerprint=abc
for password in yes no; do
  (configure)
  grep -Fx "PasswordAuthentication $password" "$overlay/dd-ssh"
  grep -F 'mirrors.nju.edu.cn/debian-security' "$overlay/dd-sources"
done
