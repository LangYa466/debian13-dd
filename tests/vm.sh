#!/bin/bash
# Exercise the packaged installer against a new virtual disk only.
set -euo pipefail
umask 077
source <(sed '$d' dist/reinstall.sh)
[[ $# -eq 3 || $# -eq 4 ]] || die 'Usage: vm.sh DIR MODE PORT [amd64|arm64]'
[[ $3 =~ ^[1-9][0-9]{0,4}$ && $3 -le 65535 ]] || die 'Invalid host port'
mode=$2
validate
arch=${4:-$arch}
case $arch in
  amd64)
    vm=(qemu-system-x86_64 -machine accel=kvm:tcg)
    console=ttyS0
    ;;
  arm64)
    firmware=${AAVMF_DIR:-/usr/share/AAVMF}
    code=$(realpath "$firmware/AAVMF_CODE.fd")
    vars=$(realpath "$firmware/AAVMF_VARS.fd")
    [[ -r $code && -r $vars ]] || die 'Missing AAVMF firmware'
    vm=(qemu-system-aarch64 -machine virt -accel tcg -cpu max
      -drive "if=pflash,format=raw,readonly=on,file=$code"
      -drive if=pflash,format=raw,file=vars.fd)
    console=ttyAMA0
    ;;
  *) die 'Expected amd64 or arm64' ;;
esac
command -v "${vm[0]}" >/dev/null || die "Missing ${vm[0]}"
lab=$(realpath -m "$1")
mkdir -m700 "$lab"
if [[ $arch == arm64 ]]; then cp "$vars" "$lab/vars.fd"; fi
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
build "$lab"
cd "$lab"
vm+=(-m 2048 -smp 2 -nodefaults
  -display none -serial stdio -no-reboot -drive if=virtio,format=raw,file=disk
  -device "virtio-net-pci,netdev=lan,mac=$mac,romfile="
  -netdev "user,id=lan,hostfwd=tcp:127.0.0.1:$3-:22")
timeout 2700 "${vm[@]}" -kernel linux -initrd initrd.gz \
  -append "auto=true priority=critical console=$console,115200n8 ---" >install.log 2>&1
exec timeout 900 "${vm[@]}" >boot.log 2>&1
