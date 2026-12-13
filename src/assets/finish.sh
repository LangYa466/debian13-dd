#!/bin/sh
set -eu
cd /target
grep -qx 'VERSION_CODENAME=trixie' etc/os-release
mkdir -p etc/ssh/sshd_config.d etc/systemd/network root/.ssh usr/local/sbin
chmod 700 root/.ssh
cp /dd-key root/.ssh/authorized_keys
chmod 600 root/.ssh/authorized_keys
cp /dd-ssh etc/ssh/sshd_config.d/00-debian13-dd.conf
cp /dd-hostname etc/hostname
cp /dd-network etc/systemd/network/05-debian13-dd.network
cp /dd-unit etc/systemd/system/debian13-dd.service
cp /dd-firstboot usr/local/sbin/debian13-dd-firstboot
chmod 755 usr/local/sbin/debian13-dd-firstboot
mkdir -p etc/apt/sources.list.d
: >etc/apt/sources.list
cp /dd-sources etc/apt/sources.list.d/debian.sources
chmod 644 etc/systemd/network/05-debian13-dd.network etc/systemd/system/debian13-dd.service \
    etc/apt/sources.list.d/debian.sources etc/hostname
if [ -f /dd-image-info ]; then
    mkdir -p var/lib/cloud/seed/nocloud etc/cloud/cloud.cfg.d
    printf 'instance-id: iid-debian13-dd\nlocal-hostname: %s\n' "$(cat /dd-hostname)" >var/lib/cloud/seed/nocloud/meta-data
    printf '#cloud-config\nusers: []\ndisable_root: false\n' >var/lib/cloud/seed/nocloud/user-data
    printf 'datasource_list: [ NoCloud ]\nnetwork: {config: disabled}\n' >etc/cloud/cloud.cfg.d/99-debian13-dd.cfg
fi
cp /dd-setup tmp/debian13-dd-setup
chroot /target /bin/sh /tmp/debian13-dd-setup "$(cat /dd-timezone)" </dd-password
rm tmp/debian13-dd-setup
