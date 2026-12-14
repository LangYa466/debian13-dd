#!/bin/bash
# Stage a Debian 13 installation for one GRUB boot.
set -euo pipefail
umask 077
export LC_ALL=C
readonly stage=/boot/debian13-dd
readonly entry=debian13-dd
mode=netboot region=auto hostname=debian timezone=UTC port=22
mirror='' image='' sha512='' serial='' interface='' disk='' confirm=''
password=no keys='' hash='!' work='' custom=''
addresses=() gateways=() servers=()
method=() mtu=''

die() {
  echo "Error: $*" >&2
  exit 1
}

usage() {
  cat <<'HELP'
bash reinstall.sh debian [13] [--ci]   Install Debian 13 (--ci uses RAW)
bash reinstall.sh dd                   Write the Debian 13 generic image
bash reinstall.sh reset                Cancel before reboot
bash reinstall.sh plan|prepare [--disk DEVICE] [--key FILE | --password]
  Choose a generated 16-character root password or paste an SSH public key.
  --password generates a password. It cannot be combined with a key.
  --ssh-key FILE (alias --key)  --ssh-port PORT (alias --port)
  --mode netboot|raw   --region auto|global|cn    --mirror HOST
  --image FILE --sha512 HEX   Official generic .tar.xz in RAW mode
  --hostname NAME      --timezone ZONE            --port SSH_PORT
  --interface NIC      --serial ttyS0|ttyAMA0|hvc0
  Inherit active default routes, addresses or dynamic methods, DNS and MTU.
  --ipv4 auto|dhcp|off --ipv6 auto|ra|dhcp|off   --mtu BYTES
  --address CIDR       --gateway IP               --dns IP
  A static address disables the other family unless explicitly requested.
  Repeat --key for multiple keys or network options for dual stack.
  --confirm-erase DEVICE   Required with --key for unattended preparation.
WARNING: No erase prompt. After preparation the next boot wipes the only disk.
HELP
}

add_key() {
  local line=$1 type blob rest
  [[ $line != *$'\n'* ]] || return 1
  read -r type blob rest <<<"$line"
  [[ $type =~ ^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521))$ &&
     $blob =~ ^[A-Za-z0-9+/]+=*$ ]] || return 1
  ssh-keygen -lf - <<<"$type $blob" || return 1
  keys+="$type $blob"$'\n'
}

parse() {
  local requested_mode='' explicit_mode='' line
  action=${1:---help}
  case $action in
    debian)
      shift
      if [[ ${1:-} == 13 ]]; then shift; fi
      action=prepare
      ;;
    dd) shift; action=prepare; requested_mode=raw ;;
    cancel|reset)
      [[ $# == 1 ]] || die 'reset takes no arguments'
      action=cancel
      return 0
      ;;
    plan|prepare) shift ;;
    -h|--help) usage; exit ;;
    *) die 'Expected debian, dd, reset, plan, prepare or cancel' ;;
  esac
  while (( $# )); do
    case $1 in
      -h|--help) usage; exit ;;
      --ci) requested_mode=raw; shift; continue ;;
      --password) password=yes; shift; continue ;;
    esac
    [[ -n ${2:-} ]] || die "Missing value for $1"
    case $1 in
      --key|--ssh-key)
        line=$(cat -- "$2")
        add_key "$line" || die 'Expected one valid SSH public key per file'
        ;;
      --ssh-port) port=$2 ;;
      --mode)
        [[ ! $explicit_mode || $explicit_mode == "$2" ]] || die 'Conflicting modes'
        mode=$2; explicit_mode=$2
        ;;
      --disk)
        [[ ! $disk || $disk == "$2" ]] || die 'Conflicting disks'
        disk=$2
        ;;
      --address) addresses+=("$2") ;;
      --ipv4|--ipv6)
        [[ $2 =~ ^(auto|dhcp|off)$ || $1:$2 == --ipv6:ra ]] || die "Invalid $1 mode"
        [[ ! ${method[${1: -1}]:-} ]] || die "Duplicate $1"
        method[${1: -1}]=$2
        ;;
      --mtu) mtu=$2 ;;
      --gateway) gateways+=("$2") ;;
      --dns) servers+=("$2") ;;
      --confirm-erase) confirm=$2 ;;
      --region|--mirror|--image|--sha512|--hostname|--timezone|--interface|--port|--serial)
        printf -v "${1#--}" '%s' "$2" ;;
      *) die "Unknown option: $1" ;;
    esac
    shift 2
  done
  if [[ $requested_mode ]]; then
    [[ ${explicit_mode:-raw} == raw ]] || die 'Conflicting installation modes'
    mode=raw
  fi
  if [[ $keys && $password == yes ]]; then
    die 'Choose either --password or --ssh-key, not both'
  fi
}

validate() {
  local label='[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?'
  [[ $hostname =~ ^$label$ ]] || die 'Invalid hostname'
  [[ ! $mirror || $mirror =~ ^$label(\.$label)+$ ]] || die 'Invalid mirror'
  [[ $port =~ ^[1-9][0-9]{0,4}$ && $port -le 65535 ]] || die 'Invalid port'
  [[ $timezone =~ ^[a-zA-Z0-9_+-]+(/[a-zA-Z0-9_+-]+)*$ &&
     -f /usr/share/zoneinfo/$timezone ]] || die 'Invalid timezone'
  [[ $region =~ ^(auto|cn|global)$ ]] || die 'Invalid region'
  [[ $mode =~ ^(netboot|raw)$ ]] || die 'Invalid mode'
  [[ ! $serial || $serial =~ ^(ttyS0|ttyAMA0|hvc0)$ ]] || die 'Invalid serial'
  if [[ $image || $sha512 ]]; then
    [[ $mode == raw && -f $image && $sha512 =~ ^[a-fA-F0-9]{128}$ ]] ||
      die 'Use --mode raw --image FILE --sha512 HEX'
    image=$(realpath -- "$image")
  fi
  case $(uname -m) in
    x86_64) arch=amd64 ;;
    aarch64) arch=arm64 ;;
    *) die 'Unsupported architecture' ;;
  esac
}

generate_password() {
  local value
  # Twelve random bytes encode to 16 characters without Base64 padding.
  while true; do
    value=$(openssl rand -base64 12) || die 'Random generation failed'
    [[ $value =~ ^[a-zA-Z0-9+/]{16}$ ]] || die 'Invalid random output'
    if [[ $value == *[a-z]* && $value == *[A-Z]* &&
          $value == *[0-9]* && $value == *[+/]* ]]; then
      printf '%s' "$value"
      return
    fi
  done
}

choose_login() {
  set +x
  local choice line value
  if [[ $keys ]]; then
    [[ -t 0 || $confirm ]] || die 'Unattended use requires --confirm-erase DEVICE'
    return 0
  fi
  [[ -t 0 && -t 2 ]] || die 'Login setup requires a terminal'
  if [[ $password != yes ]]; then
    printf 'Root login:\n  1) Generate password (16 characters)\n  2) SSH public key\n' >&2
    while true; do
      read -r -p 'Choose [1/2]: ' choice || die 'Cancelled'
      case $choice in
        1) password=yes; break ;;
        2)
          command -v ssh-keygen >/dev/null || die 'Missing ssh-keygen'
          while true; do
            IFS= read -r -p 'Paste SSH public key: ' line || die 'Cancelled'
            if add_key "$line"; then return 0; fi
            echo 'Invalid key. Paste a single OpenSSH public key.' >&2
          done
          ;;
        *) echo 'Enter 1 or 2.' >&2 ;;
      esac
    done
  fi
  value=$(generate_password)
  hash=$(openssl passwd -6 -stdin <<<"$value")
  [[ $hash == \$6\$* ]] || die 'Password hashing failed'
  printf 'Root password (save now, shown once): %s\n' "$value" >/dev/tty
}

main() {
  parse "$@"
  (( EUID == 0 )) || die 'Run as root'
  if [[ $action != plan ]]; then
    exec 9>/run/debian13-dd.lock
    flock -n 9 || die 'Already running'
  fi
  if [[ $action == cancel ]]; then
    grub_tools
    cancel
    return
  fi
  validate
  plan_network
  if [[ ! $disk ]]; then disk=$(single_disk); fi
  [[ ! $confirm || $confirm == "$disk" ]] || die 'Disk confirmation mismatch'
  preflight
  echo "Debian 13 $arch $mode $region $hostname $timezone root:$port"
  echo "Network: $interface IPv4=${method[4]} IPv6=${method[6]} MTU=$mtu"
  network
  lsblk -o NAME,SIZE,TYPE,MOUNTPOINT "$disk"
  echo "Next boot after prepare ERASES ALL partitions on $disk ($size bytes)."
  [[ $action == prepare ]] || return 0
  choose_login
  prepare
}
