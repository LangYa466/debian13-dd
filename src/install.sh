# Assemble a newc overlay for the official installer.
fetch() {
  echo "Downloading $1" >&2
  if command -v curl >/dev/null; then
    curl -q --proto '=https' --proto-redir '=https' -fsSL --retry 2 \
      --connect-timeout 8 --speed-limit 1024 --speed-time 30 -o "$2" "$1"
  else
    wget --no-config --https-only --max-redirect=0 -q -T 30 -t 3 -O "$2" "$1"
  fi
}

verify() {
  local digest
  [[ $2 =~ ^[0-9a-fA-F]+$ ]] || return 1
  digest=$("sha${3}sum" <"$1") || return 1
  [[ ${digest%% *} == "${2,,}" ]]
}

try_installer() {
  local base="https://$host/debian/dists/trixie" file sum
  local dir="main/installer-$arch/current/images"
  local path="netboot/debian-installer/$arch"
  fetch "$base/InRelease" "$work/index" || return 1
  gpgv --keyring "$work/archive.gpg" --output - "$work/index" >"$work/release" || return 1
  grep -qx 'Codename: trixie' "$work/release" || return 1
  sum=$(awk -v name="$dir/SHA256SUMS" 'length($1)==64 && $3==name {print $1}' "$work/release")
  fetch "$base/$dir/SHA256SUMS" "$work/sums" || return 1
  verify "$work/sums" "$sum" 256 || return 1
  for file in linux initrd.gz; do
    sum=$(awk -v name="./$path/$file" '$2==name {print $1}' "$work/sums")
    fetch "$base/$dir/$path/$file" "$work/$file" || return 1
    verify "$work/$file" "$sum" 256 || return 1
  done
}

installer() {
  local -a hosts=()
  if [[ $mirror ]]; then
    hosts=("$mirror")
  else
    if [[ $region != cn ]]; then hosts+=(deb.debian.org ftp.debian.org); fi
    if [[ $region != global ]]; then
      hosts+=(mirrors.nju.edu.cn mirrors.tuna.tsinghua.edu.cn mirrors.ustc.edu.cn)
    fi
  fi
  for host in "${hosts[@]}"; do
    if try_installer; then return; fi
    echo "Rejected mirror: $host" >&2
  done
  die 'No verified installer'
}

cloud() {
  local base server sum name="debian-13-generic-$arch.tar.xz"
  local -a sites=()
  if [[ $region != cn ]]; then sites+=(cloud.debian.org/images/cloud); fi
  if [[ $region != global ]]; then
    sites+=(mirrors.nju.edu.cn/debian-cdimage/cloud mirrors.sjtug.sjtu.edu.cn/debian-cdimage/cloud)
  fi
  image=$work/cloud.tar.xz
  for server in "${sites[@]}"; do
    base=https://$server/trixie/latest
    fetch "$base/SHA512SUMS" "$work/sums" || continue
    sum=$(awk -v name="$name" '$2==name {print $1}' "$work/sums")
    fetch "$base/$name" "$image" || continue
    if verify "$image" "$sum" 512; then return; fi
  done
  die 'No verified cloud image'
}

raw_image() {
  local length guid digest backup file=$overlay/dd-image.gz
  if [[ $image ]]; then
    verify "$image" "$sha512" 512 || die 'Image checksum mismatch'
  else
    cloud
  fi
  length=$(tar --numeric-owner -tvJf "$image" disk.raw | awk '{print $3}')
  [[ $length =~ ^[0-9]+$ && $length -ge 1048576 && $length -le $size ]] ||
    die 'Invalid disk.raw size'
  # GNU tar restores sparse extents that BusyBox tar cannot read.
  tar -xOJf "$image" disk.raw | gzip -1 >"$file"
  # Keep the GPT header and hash the expanded bytes in the same pass.
  digest=$(gzip -dc "$file" | {
    head -c 1048576 >"$work/head" && cat "$work/head" -
  } | sha256sum)
  [[ $(od -An -j512 -N8 -tx1 "$work/head" | tr -d ' ') == 4546492050415254 &&
     $(od -An -j584 -N8 -tu8 "$work/head" | tr -d ' ') == 2 ]] || die 'Invalid GPT'
  backup=$(od -An -j544 -N8 -tu8 "$work/head" | tr -d ' ')
  [[ $backup == "$((length / 512 - 1))" && $((length % 512)) == 0 ]] ||
    die 'RAW length does not match GPT'
  guid=$(od -An -j1024 -N16 -tx1 "$work/head" | tr -d ' ')
  case $arch:$guid in
    amd64:e3bc684fcde8b14d96e7fbcaf984b709|arm64:45b021b9f01dc341af444c6f280d3fae) ;;
    *) die 'Wrong root partition type or architecture' ;;
  esac
  echo "$length ${digest%% *}" >"$overlay/dd-image-info"
}

configure() {
  local security=deb.debian.org login=prohibit-password
  local packages='openssh-server ca-certificates wget sudo curl ncurses-term ncurses-bin systemd-resolved'
  case $host in
    mirrors.nju.edu.cn|mirrors.tuna.tsinghua.edu.cn|mirrors.ustc.edu.cn) security=$host ;;
  esac
  if [[ $password == yes ]]; then login=yes; fi
  cd "$overlay"
  sed -i "s/{host}/$host/g;s/{hostname}/$hostname/g;s|{timezone}|$timezone|g;s/{packages}/$packages/g" preseed.cfg
  sed -i "s/@PACKAGES@/$packages/" dd-firstboot
  echo "$disk $size $fingerprint" >dd-disk
  echo "$hostname" >dd-hostname
  echo "$timezone" >dd-timezone
  printf '%s' "$keys" >dd-key
  printf '%s' "$hash" >dd-password
  network >dd-network
  mkdir -p var/lib/dpkg/info
  network_hook >var/lib/dpkg/info/netcfg.postinst
  chmod 755 var/lib/dpkg/info/netcfg.postinst
  cat >dd-ssh <<EOF
Port $port
PermitRootLogin $login
PasswordAuthentication $password
KbdInteractiveAuthentication no
PubkeyAuthentication yes
EOF
  cat >dd-sources <<EOF
Types: deb
URIs: https://$host/debian
Suites: trixie trixie-updates
Components: main non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb
URIs: https://$security/debian-security
Suites: trixie-security
Components: main non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOF
}

build() {
  local overlay=$work/overlay host bytes original=$PWD destination=${1:?}
  mkdir "$overlay"
  assets
  installer
  if [[ $mode == raw ]]; then raw_image; fi
  configure
  bytes=$(stat -c %s "$work/initrd.gz")
  head -c "$(( (4 - bytes % 4) % 4 ))" /dev/zero >>"$work/initrd.gz"
  find . -type f -print0 | cpio --quiet -0 -o -H newc --owner=0:0 >>"$work/initrd.gz"
  mv "$work/linux" "$work/initrd.gz" "$destination/"
  cd "$original"
}
