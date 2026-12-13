#!/bin/bash
# Exercise the packaged installer against a new virtual disk only.
set -euo pipefail
umask 077
source <(sed '$d' dist/reinstall.sh)
lab=$(realpath -m "$1")
mkdir -m700 "$lab"
mode=$2
port=22
work=$lab/work
mkdir "$work"
disk=/dev/vda
size=6442450944
truncate -s "$size" "$lab/disk"
fingerprint=$(head -c 1048576 "$lab/disk" | sha256sum | cut -d' ' -f1)
mac=52:54:00:12:34:56
if [[ $mode == raw ]]; then
  addresses=(10.0.2.15/32)
  gateways=(10.0.2.2)
  servers=(10.0.2.3)
  password=yes
  generate_password >"$lab/password"
  hash=$(openssl passwd -6 -stdin <"$lab/password")
else
  ssh-keygen -q -t ed25519 -N '' -f "$lab/key"
  add_key "$(<"$lab/key.pub")"
fi
validate
[[ $arch == amd64 ]] || die 'VM test requires amd64'
build "$lab"
cd "$lab"
vm=(qemu-system-x86_64 -machine accel=kvm:tcg -m 2048 -smp 2 -nodefaults
  -display none -serial stdio -no-reboot -drive if=virtio,format=raw,file=disk
  -device "virtio-net-pci,netdev=lan,mac=$mac"
  -netdev "user,id=lan,hostfwd=tcp:127.0.0.1:$3-:22")
timeout 900 "${vm[@]}" -kernel linux -initrd initrd.gz \
  -append 'auto=true priority=critical console=ttyS0,115200n8 ---' >install.log 2>&1
exec timeout 900 "${vm[@]}" >boot.log 2>&1
