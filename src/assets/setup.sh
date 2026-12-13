#!/bin/sh
set -eu
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
printf 'root:%s\n' "$(cat)" | chpasswd -e
ln -sf "/usr/share/zoneinfo/$1" /etc/localtime
printf '127.0.0.1 localhost\n127.0.1.1 %s\n::1 localhost ip6-localhost ip6-loopback\n' "$(cat /etc/hostname)" >/etc/hosts
mkdir -p /etc/network
printf 'auto lo\niface lo inet loopback\n' >/etc/network/interfaces
ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
systemctl enable systemd-networkd.service systemd-resolved.service ssh.service debian13-dd.service
if [ ! -d /var/lib/cloud/seed/nocloud ]; then
    /usr/local/sbin/debian13-dd-firstboot --installed
fi
