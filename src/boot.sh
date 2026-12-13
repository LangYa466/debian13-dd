# Only arm the next boot after all downloads and device checks pass.
grub_tools() {
  local prefix
  for prefix in grub grub2; do
    if [[ -f /boot/$prefix/grub.cfg ]]; then
      [[ ! $custom ]] || die 'Multiple GRUB configurations'
      custom=/boot/$prefix/custom.cfg
      grub=$prefix
    fi
  done
  [[ $custom ]] || die 'GRUB 2 required'
  grubenv=${custom%/*}/grubenv
  command -v "$grub-editenv" >/dev/null || die "Missing $grub-editenv"
}

pending() {
  # Even `grub-editenv list` creates a missing environment block.
  [[ -f $grubenv && -s $grubenv ]] || die "Missing or empty $grubenv"
  "$grub-editenv" "$grubenv" list | sed -n 's/^next_entry=//p'
}

cancel() {
  local next
  [[ -f $stage/menu && ! -L $stage ]] || die 'No staged installation'
  next=$(pending)
  if [[ $next == "$entry" ]]; then
    "$grub-editenv" "$grubenv" unset next_entry
    next=$(pending)
    [[ $next != "$entry" ]] || die 'Failed to clear next_entry'
  fi
  if [[ -e $custom ]]; then
    [[ ! -L $custom && $custom -ef $stage/menu ]] || die 'custom.cfg changed'
    rm -- "$custom"
  fi
  rm -r -- "$stage"
  echo 'Installation cancelled'
}

single_disk() {
  local disks
  disks=$(lsblk -dnpo NAME,TYPE | awk '$2=="disk" && $1!~/^\/dev\/zram/{print $1}') ||
    die 'Cannot enumerate disks'
  [[ $disks && $disks != *$'\n'* ]] || die 'Expected exactly one disk'
  echo "$disks"
}

disk_info() {
  local types digest path devices id
  [[ $disk =~ ^/dev/((sd|vd|xvd)[a-z]+|nvme[0-9]+n[0-9]+)$ && -b $disk ]] ||
    die 'Specify a whole disk'
  [[ $(single_disk) == "$disk" ]] || die 'Selected disk does not match'
  types=$(lsblk -nro TYPE "$disk")
  [[ ! $(sed '/^disk$/d;/^part$/d' <<<"$types") ]] || die 'Unsupported storage'
  devices=$(lsblk -nro MAJ:MIN "$disk")
  for path in / /boot /boot/efi; do
    [[ -e $path ]] || continue
    id=$(findmnt -nro MAJ:MIN -T "$path")
    grep -Fxq "$id" <<<"$devices" || die "Wrong device for $path"
  done
  [[ $(blockdev --getss "$disk") == 512 && $(blockdev --getro "$disk") == 0 ]] ||
    die 'Expected writable disk with 512-byte logical sectors'
  size=$(blockdev --getsize64 "$disk")
  (( size >= 4294967296 )) || die 'Need at least 4 GiB'
  digest=$(head -c 1048576 "$disk" | sha256sum)
  fingerprint=${digest%% *}
}

preflight() {
  local var tool target fs free word next ram=900 space=128
  if [[ -e /.dockerenv || -e /run/.containerenv ]] ||
    systemd-detect-virt -cq 2>/dev/null; then die 'Containers unsupported'; fi
  [[ $arch != arm64 || -d /sys/firmware/efi ]] || die 'ARM requires UEFI'
  for var in /sys/firmware/efi/efivars/SecureBoot-*; do
    [[ -e $var ]] || continue
    [[ $(od -An -tu1 -j4 "$var" | tr -d ' ') == 0 ]] || die 'Secure Boot unsupported'
  done
  for tool in gpgv cpio gzip base64 sha256sum sha512sum tar xz; do
    command -v "$tool" >/dev/null || die "Missing $tool"
  done
  command -v curl >/dev/null || command -v wget >/dev/null || die 'Need curl or wget'
  disk_info
  grub_tools
  for tool in "$grub-reboot" "$grub-script-check"; do
    command -v "$tool" >/dev/null || die "Missing $tool"
  done
  for word in custom.cfg next_entry load_env save_env; do
    grep -Fq "$word" "${custom%/*}/grub.cfg" || die "GRUB lacks $word"
  done
  next=$(pending)
  [[ ! $next && ! -e $stage && ! -L $stage && ! -e $custom && ! -L $custom ]] ||
    die 'Boot already configured'
  read -r target fs uuid < <(findmnt -nro TARGET,FSTYPE,UUID -T /boot)
  [[ $fs =~ ^(ext[234]|xfs)$ && $uuid =~ ^[a-fA-F0-9-]+$ ]] || die 'Unsupported boot filesystem'
  case $target in
    /) boot_path=$stage ;;
    /boot) boot_path=/$entry ;;
    *) die 'Unsupported boot mount' ;;
  esac
  if [[ $mode == raw ]]; then ram=1800 space=1600; fi
  free=$(df -Pm /boot | awk 'NR==2 {print $4}')
  (( free >= space )) || die "Need $space MiB free on /boot"
  (( $(awk '/^MemTotal:/ {print $2}' /proc/meminfo) >= ram * 1024 )) || die 'Insufficient RAM'
}

rollback() {
  if [[ -f $stage/menu && $stage/menu -ef $custom ]]; then
    cancel
  else
    rm -r -- "$stage"
  fi
}

write_menu() {
  local console=''
  if [[ $serial ]]; then console="console=tty0 console=$serial,115200n8"; fi
  cat <<EOF
menuentry 'Install Debian 13 (erase disk)' --id $entry {
  search --no-floppy --fs-uuid --set=root $uuid
  linux $boot_path/linux auto=true priority=critical $console ---
  initrd $boot_path/initrd.gz
}
EOF
}

prepare() {
  local before="$size $fingerprint" next
  mkdir -m700 "$stage"
  trap rollback EXIT
  work=$stage/work
  mkdir "$work"
  write_menu >"$stage/menu"
  "$grub-script-check" "$stage/menu"
  build "$stage"
  rm -r -- "$work"
  disk_info
  next=$(pending)
  [[ "$size $fingerprint" == "$before" && ! $next ]] || die 'Boot or disk changed'
  ln -T "$stage/menu" "$custom"
  sync
  "$grub-reboot" "$entry"
  next=$(pending)
  [[ $next == "$entry" ]] || die 'Could not arm GRUB'
  sync -f "$grubenv"
  trap - EXIT
  printf 'Armed. Run reboot to install, or bash %q reset to cancel.\n' "$0"
}
