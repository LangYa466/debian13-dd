#!/bin/sh
set -eu

fail() {
    echo "debian13-dd: $*" >/dev/console
    exit 1
}

read -r disk bytes fingerprint </dd-disk
udevadm settle
[ "$(list-devices disk)" = "$disk" ] || fail 'Disk list changed'
[ "$(blockdev --getsize64 "$disk")" = "$bytes" ] || fail 'Disk size changed'
dd if="$disk" of=/tmp/dd-head bs=1M count=1
actual=$(sha256sum /tmp/dd-head)
rm /tmp/dd-head
[ "${actual%% *}" = "$fingerprint" ] || fail 'Disk fingerprint changed'

if [ ! -f /dd-image-info ]; then
    debconf-set partman-auto/disk "$disk"
    debconf-set grub-installer/bootdev "$disk"
    exit 0
fi

read -r size hash </dd-image-info
[ "$size" -le "$bytes" ] || fail 'Image too large'
modprobe ext4
rm -f /tmp/dd-complete
actual=$( (gunzip -c /dd-image.gz && touch /tmp/dd-complete) | sha256sum)
[ -f /tmp/dd-complete ] || fail 'Bad compressed image'
[ "${actual%% *}" = "$hash" ] || fail 'Bad RAW payload'
echo "debian13-dd: writing verified image to $disk" >/dev/console
# Clear the old backup GPT beyond the end of the new disk image.
dd if=/dev/zero of="$disk" bs=512 seek=$((bytes / 512 - 34)) count=34 conv=notrunc
rm -f /tmp/dd-complete
(gunzip -c /dd-image.gz && touch /tmp/dd-complete) | dd of="$disk" bs=1M conv=fsync
[ -f /tmp/dd-complete ] || fail 'Decompression failed during write'
blockdev --rereadpt "$disk"
udevadm settle
case "$disk" in
    *[0-9]) root=${disk}p1 ;;
    *) root=${disk}1 ;;
esac
mkdir -p /target
mount -t ext4 "$root" /target
mount -o bind /dev /target/dev
mount -t proc proc /target/proc
sh /dd-finish
umount /target/proc
umount /target/dev
umount /target
sync
echo 'debian13-dd: RAW installed, rebooting' >/dev/console
reboot -f
while :; do sleep 60; done
