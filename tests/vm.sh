#!/bin/bash
# Exercise the packaged installer against a new virtual disk only.
set -euo pipefail
umask 077
source <(sed '$d' dist/reinstall.sh)
(( $# >= 3 && $# <= 5 )) ||
  die 'Usage: vm.sh DIR MODE PORT [amd64|arm64] [default|ipv6|dual]'
[[ $3 =~ ^[1-9][0-9]{0,4}$ && $3 -le 65535 ]] || die 'Invalid host port'
profile=${5:-default}
case $profile in
  default) ;;
  ipv6|dual) command -v passt >/dev/null || die 'Missing passt' ;;
  *) die 'Expected default, ipv6 or dual' ;;
esac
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
mtu=1500
method=([4]=dhcp [6]=off)
servers=(10.0.2.3)
if [[ $profile == dual || ($profile == default && $mode == raw) ]]; then
  method=([4]=static [6]=off)
  addresses=(10.0.2.15/32)
  gateways=(10.0.2.2)
fi
if [[ $profile != default ]]; then
  if [[ $profile == ipv6 ]]; then method[4]=off; servers=(); fi
  method[6]=static
  addresses+=(fd00:dd::15/128)
  gateways+=(fe80::2)
  servers+=(fd00:dd::3)
fi
if [[ $mode == raw ]]; then
  password=yes
  generate_password >"$lab/password"
  hash=$(openssl passwd -6 -stdin <"$lab/password")
else
  ssh-keygen -q -t ed25519 -N '' -f "$lab/key"
  add_key "$(<"$lab/key.pub")"
fi
build "$lab"
cd "$lab"
backend="user,id=lan,hostfwd=tcp:127.0.0.1:$3-:22"
if [[ $profile != default ]]; then
  # SLIRP cannot forward SSH to an IPv6 guest. Keep passt across the reboot.
  # A link-local loopback mapping would test fe80:: SSH instead of the /128.
  args=(-s net.sock -P net.pid -a fd00:dd::15/64 -g fe80::2 --map-host-loopback fd00:dd::2
    --no-ra --no-dhcpv6 --dns-forward fd00:dd::3 -t "::1/$3:22")
  if [[ $profile == ipv6 ]]; then
    args+=(-6)
  else
    args+=(-a 10.0.2.15/24 -g 10.0.2.2 --no-dhcp --dns-forward 10.0.2.3
      -t "127.0.0.1/$3:22")
  fi
  passt "${args[@]}" >network.log 2>&1
  net_pid=$(<net.pid)
  trap 'kill "$net_pid" 2>/dev/null || true' EXIT
  backend='stream,id=lan,server=off,addr.type=unix,addr.path=net.sock'
fi
vm+=(-m 2048 -smp 2 -nodefaults
  -display none -serial stdio -no-reboot -drive if=virtio,format=raw,file=disk
  -device "virtio-net-pci,netdev=lan,mac=$mac,romfile="
  -netdev "$backend")
timeout 2700 "${vm[@]}" -kernel linux -initrd initrd.gz \
  -append "auto=true priority=critical console=$console,115200n8 ---" >install.log 2>&1
timeout 1800 "${vm[@]}" >boot.log 2>&1
