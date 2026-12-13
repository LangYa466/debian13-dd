#!/bin/bash
# Check installer outputs without mounting disks or changing GRUB.
set -euo pipefail
source <(sed '$d' dist/reinstall.sh)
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
for args in 'dd --mode netboot' 'debian 12' 'debian --ssh-port 65536'; do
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
host=mirrors.nju.edu.cn disk=/dev/vda size=4294967296 fingerprint=abc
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
