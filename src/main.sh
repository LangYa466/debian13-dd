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

die() {
  echo "Error: $*" >&2
  exit 1
}

usage() {
  cat <<'HELP'
debian13-dd.sh plan|prepare --disk DEVICE (--key FILE | --password | both)
debian13-dd.sh cancel
  --mode netboot|raw   --region auto|global|cn    --mirror HOST
  --image FILE --sha512 HEX   Official generic .tar.xz in RAW mode
  --hostname NAME      --timezone ZONE            --port SSH_PORT
  --interface NIC      --serial ttyS0|ttyAMA0|hvc0
  --address CIDR       --gateway IP               --dns IP
  Repeat --key for multiple keys or network options for dual stack.
  --confirm-erase DEVICE   Skip the interactive disk confirmation on prepare.
WARNING: After prepare, the next boot erases the entire disk. Back up first.
HELP
}

add_key() {
  local line type blob rest
  line=$(cat -- "$1")
  [[ $line != *$'\n'* ]] || die 'One public key per file'
  read -r type blob rest <<<"$line"
  [[ $type =~ ^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521))$ &&
     $blob =~ ^[A-Za-z0-9+/]+=*$ ]] || die 'Invalid public key'
  ssh-keygen -lf - <<<"$type $blob"
  keys+="$type $blob"$'\n'
}

parse() {
  action=${1:---help}
  case $action in
    plan|prepare|cancel) shift ;;
    -h|--help) usage; exit ;;
    *) die 'Expected plan, prepare or cancel' ;;
  esac
  while (( $# )); do
    case $1 in
      -h|--help) usage; exit ;;
      --password) password=yes; shift; continue ;;
    esac
    [[ -n ${2:-} ]] || die "Missing value for $1"
    case $1 in
      --key) add_key "$2" ;;
      --address) addresses+=("$2") ;;
      --gateway) gateways+=("$2") ;;
      --dns) servers+=("$2") ;;
      --confirm-erase) confirm=$2 ;;
      --disk|--mode|--region|--mirror|--image|--sha512|--hostname|--timezone|--interface|--port|--serial)
        printf -v "${1#--}" '%s' "$2" ;;
      *) die "Unknown option: $1" ;;
    esac
    shift 2
  done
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
  [[ $keys || $password == yes ]] || die 'Supply --key or --password'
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

read_password() {
  local first repeat
  [[ -t 0 ]] || die 'Password requires a terminal'
  IFS= read -rs -p 'New root password: ' first
  IFS= read -rs -p $'\nRepeat password: ' repeat
  echo
  [[ $first == "$repeat" && ${#first} -ge 12 && ${#first} -le 127 ]] ||
    die 'Passwords must match and contain 12–127 bytes'
  hash=$(openssl passwd -6 -stdin <<<"$first")
  [[ $hash == \$6\$* ]] || die 'Password hashing failed'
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
  select_nic
  preflight
  echo "Debian 13 $arch $mode $region $hostname $timezone root:$port password=$password"
  network
  echo "Next boot after prepare ERASES ALL partitions on $disk ($size bytes)."
  [[ $action == prepare ]] || return 0
  if [[ ! $confirm ]]; then
    [[ -t 0 ]] || die 'Interactive confirmation required'
    read -r -p "Type ERASE $disk: " confirm
    [[ $confirm == "ERASE $disk" ]] || die 'Cancelled'
  else
    [[ $confirm == "$disk" ]] || die 'Disk confirmation mismatch'
  fi
  if [[ $password == yes ]]; then read_password; fi
  prepare
}
