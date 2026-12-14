#!/bin/bash
# Check installer outputs without mounting disks or changing GRUB.
set -euo pipefail
source <(sed '$d' dist/reinstall.sh)
mac=52:54:00:12:34:56
mtu=1500
method=([4]=dhcp [6]=ra)
network | grep -q 'DHCP=ipv4'
(servers=(1.1.1.1); [[ $(network | grep -c '^UseDNS=no$') == 2 ]])
method=([4]=static [6]=static)
addresses=(192.0.2.1/32 2001:db8::1/128)
gateways=(198.51.100.1 fe80::1)
servers=(1.1.1.1 2606:4700:4700::1111)
[[ $(network | grep -c GatewayOnLink=yes) == 2 ]]
network_hook | sh -n
network_hook | grep -F 'route replace fe80::1/128'
for bad in 1.2.3.256/32 1.2.3.4/33; do
  if (addresses=("$bad" 2001:db8::1/128); network) >/dev/null 2>&1; then
    die "Accepted $bad"
  fi
done
for bad in 2001::1: :1::2 2001::1::2 ::1 0:0:0:0:0:0:0:0; do
  if (family_of "$bad") 2>/dev/null; then die "Accepted $bad"; fi
done
for ip in 2001:db8:: 2001:db8::1 fe80::1 2001:db8:0:0:0:0:0:1; do
  family_of "$ip"
  [[ $family == 6 ]]
done
if (gateways=(); network) >/dev/null 2>&1; then die 'Missing gateway'; fi
if (disk=/dev/sda1; disk_info) 2>/dev/null; then die 'Partition accepted'; fi
if verify dist/reinstall.sh 1234 256; then die 'Bad digest'; fi
work=$(mktemp -d)
trap 'rm -r -- "$work"' EXIT
ssh-keygen -qt ed25519 -N '' -f "$work/key"
(parse debian 13; validate; [[ $action:$mode:$password == prepare:netboot:no ]])
(parse dd; validate; [[ $action:$mode == prepare:raw ]])
(parse debian --ci; validate; [[ $mode == raw ]])
(parse reset; [[ $action == cancel ]])
(parse debian --ssh-key "$work/key.pub" --ssh-port 2222
 validate
 [[ $port == 2222 && $keys && $password == no ]])
if (parse debian --password --key "$work/key.pub") >/dev/null 2>&1; then
  die 'Mixed authentication accepted'
fi
if (parse dd --key "$work/key.pub"; choose_login) </dev/null >/dev/null 2>&1; then
  die 'Unattended preparation without a disk guard'
fi
(parse dd --key "$work/key.pub" --confirm-erase /dev/vda
 disk=/dev/vda
 choose_login) </dev/null
for args in 'dd --mode netboot' 'debian 12' 'debian --ssh-port 65536' \
  'reset --disk /dev/vda' 'debian --disk /dev/sda --disk /dev/vda' \
  'prepare --mode netboot --mode raw'; do
  read -ra options <<<"$args"
  if (parse "${options[@]}"; validate) 2>/dev/null; then die "Accepted $args"; fi
done
(
  lsblk() { printf '%s\n' "$devices"; }
  devices=$'/dev/zram0 disk\n/dev/vda disk'
  [[ $(single_disk) == /dev/vda ]]
  for devices in '' $'/dev/vda disk\n/dev/vdb disk'; do
    if (single_disk) 2>/dev/null; then die 'Unsafe disk selection'; fi
  done
)
overlay=$work/overlay
mkdir "$overlay"
assets
(
  grub=grub
  if ! command -v grub-editenv >/dev/null; then grub=grub2; fi
  grubenv=$work/grubenv
  if (pending) 2>/dev/null; then die 'Missing GRUB environment accepted'; fi
  [[ ! -e $grubenv ]]
  "$grub-editenv" "$grubenv" create
  "$grub-editenv" "$grubenv" set next_entry=other
  [[ $(pending) == other ]]
  uuid=1234-abcd serial=ttyS0
  for boot_path in /debian13-dd /boot/debian13-dd; do
    write_menu >"$work/menu"
    "$grub-script-check" "$work/menu"
    grep -Fq "initrd $boot_path/initrd.gz" "$work/menu"
  done
)
(
  cd "$work"
  image=$work/cloud.tar.xz
  size=2097152 arch=amd64
  truncate -s "$size" disk.raw
  printf 'EFI PART' | dd of=disk.raw bs=1 seek=512 conv=notrunc status=none
  printf '\xff\x0f' | dd of=disk.raw bs=1 seek=544 conv=notrunc status=none
  printf '\x02' | dd of=disk.raw bs=1 seek=584 conv=notrunc status=none
  printf '\xe3\xbc\x68\x4f\xcd\xe8\xb1\x4d\x96\xe7\xfb\xca\xf9\x84\xb7\x09' |
    dd of=disk.raw bs=1 seek=1024 conv=notrunc status=none
  printf end | dd of=disk.raw bs=1 seek=$((size - 3)) conv=notrunc status=none
  tar -cSJf "$image" disk.raw
  sha512=$(sha512sum <"$image" | cut -d' ' -f1)
  raw_image
  gzip -dc "$overlay/dd-image.gz" | cmp - disk.raw
  [[ $(<"$overlay/dd-image-info") == "$size $(sha256sum <disk.raw | cut -d' ' -f1)" ]]
  if (arch=arm64; raw_image) 2>/dev/null; then die 'Accepted wrong architecture'; fi
  if (size=1048576; raw_image) 2>/dev/null; then die 'Accepted oversized RAW'; fi
  truncate -s 1572864 disk.raw
  tar -cSJf "$image" disk.raw
  sha512=$(sha512sum <"$image" | cut -d' ' -f1)
  if (raw_image) 2>/dev/null; then die 'Accepted truncated GPT'; fi
)
export LOGIN_WORK=$work
login_test() {
  script -qec "bash tests/login.sh $1" /dev/null | tr -d '\r'
}
for option in menu password; do
  transcript=$(printf 'x\n1\n' | login_test "$option")
  [[ $transcript != *ERASE* ]]
  if [[ $option == menu ]]; then [[ $transcript == *'Enter 1 or 2.'* ]]; fi
  value=$(sed -n 's/.*shown once): //p' <<<"$transcript")
  [[ ${#value} == 16 && $value == *[a-z]* && $value == *[A-Z]* &&
     $value == *[0-9]* && $value == *[[:punct:]]* ]]
  stored=$(<"$overlay/dd-password")
  salt=${stored#\$6\$}
  [[ $stored == "$(openssl passwd -6 -salt "${salt%%\$*}" -stdin <<<"$value")" ]]
  [[ ! -s $overlay/dd-key ]]
  grep -Fx 'PasswordAuthentication yes' "$overlay/dd-ssh"
done
transcript=$(printf '2\ninvalid\n%s\n' "$(<"$work/key.pub")" | login_test menu)
[[ $transcript == *'Invalid key.'* && $transcript != *'Root password'* ]]
[[ $(<"$overlay/dd-password") == '!' ]]
cut -d' ' -f1,2 "$work/key.pub" | cmp - "$overlay/dd-key"
grep -Fx 'PasswordAuthentication no' "$overlay/dd-ssh"
grep -Fx 'PermitRootLogin prohibit-password' "$overlay/dd-ssh"
grep -F 'mirrors.nju.edu.cn/debian-security' "$overlay/dd-sources"
