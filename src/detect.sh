# Choose the lowest-metric default, never an arbitrary first device.
default_route() {
  local version=$1 routes rules
  if [[ ! $interface ]]; then
    rules=$(ip -o -"$version" rule show) || die 'Cannot read routing policy'
    if grep -Evq '^[0-9]+:[[:space:]]+from all lookup (local|main|default)[[:space:]]*$' <<<"$rules"; then
      die "IPv$version policy routing: specify --interface and network options"
    fi
  fi
  routes=$(ip -o -"$version" route show table main default) || die 'Cannot read routes'
  awk -v nic="$interface" -v v="$version" '
    NF && $0 !~ / (dead|linkdown)( |$)/ {
      if ($1 != "default" || / nexthop | from /) { bad=1; next }
      dev=via=proto=src="-"; metric=0
      for (i=2; i<NF; i++) {
        if ($i=="dev") dev=$(i+1)
        if ($i=="via") via=$(i+1)
        if ($i=="proto") proto=$(i+1)
        if ($i=="src") src=$(i+1)
        if ($i=="metric") metric=$(i+1)+0
      }
      if (nic && dev!=nic) next
      if (!count || metric<best) {
        best=metric; count=1; route=dev " " via " " proto " " src
      } else if (metric==best) count++
    }
    END {
      if (bad || count>1) {
        print "Error: Ambiguous IPv" v " default; specify --interface and network options" > "/dev/stderr"
        exit 1
      }
      if (count) print route
    }' <<<"$routes"
}

select_nic() {
  local v dev selected=$interface
  command -v ip >/dev/null || die 'Missing ip (iproute2)'
  for v in 4 6; do
    [[ ${method[v]} != off ]] || continue
    if [[ ! $interface || ${method[v]} == auto ]]; then
      routes[v]=$(default_route "$v") || die "Cannot select IPv$v route"
      [[ ${routes[v]} ]] || continue
      dev=${routes[v]%% *}
      [[ ! $selected || $selected == "$dev" ]] || die 'Split default interfaces; specify --interface'
      selected=$dev
    fi
  done
  interface=$selected
  [[ $interface ]] || die 'No default interface; specify --interface and network options'
  read_link
}

read_link() {
  local nic=/sys/class/net/$interface
  [[ $interface =~ ^[a-zA-Z0-9_-]{1,15}$ && -e $nic/device &&
     ! -e $nic/master && ! -d $nic/wireless && $(<"$nic/type") == 1 ]] ||
    die 'Select a standalone Ethernet NIC with --interface'
  mac=$(<"$nic/address")
  [[ $mac =~ ^([a-f0-9]{2}:){5}[a-f0-9]{2}$ ]] || die 'Invalid MAC'
  if [[ ! $mtu ]]; then mtu=$(<"$nic/mtu"); fi
}

# An infinite DHCPv6 lease and a static /128 can have identical kernel flags.
ipv6_source() {
  local status
  status=$(networkctl --json=pretty status "$interface" 2>/dev/null) || return 0
  awk -F'"' '
    $2=="Addresses" { addresses=1; next }
    addresses && /^[[:space:]]*\{/ { family=source=scope=""; record=1 }
    addresses && !record && /^[[:space:]]*\]/ { exit }
    record && $2=="Family" { family=($0 ~ /:[[:space:]]*10,?$/) }
    record && $2=="ScopeString" { scope=$4 }
    record && $2=="ConfigSource" { source=$4 }
    record && /^[[:space:]]*\}/ {
      record=0
      if (family && scope=="global") {
        if (result && result!=source) result="mixed"
        else result=source
      }
    }
    END { print result }' <<<"$status"
}

detect_family() {
  local v=$1 dev via proto src entries line cidr kind found='' count=0 origin=''
  local -a fixed=()
  entries=$(ip -o -"$v" addr show dev "$interface" scope global) || die 'Cannot read addresses'
  if [[ ! ${routes[v]:-} ]]; then
    [[ ! $entries ]] || die "IPv$v addresses without a default gateway; specify --ipv$v"
    method[v]=off
    return
  fi
  read -r dev via proto src <<<"${routes[v]}"
  [[ $dev == "$interface" && $via != - ]] || die "IPv$v needs a default gateway"
  if [[ $v == 6 && $proto == ra ]]; then origin=$(ipv6_source); fi
  while IFS= read -r line; do
    [[ $line ]] || continue
    [[ ! $line =~ [[:space:]](tentative|dadfailed|deprecated|temporary)[[:space:]] ]] || continue
    read -r _ _ _ cidr _ <<<"$line"
    kind=static
    if [[ $v == 4 ]]; then
      if [[ $proto == dhcp && ($src == - || $src == "${cidr%/*}") || $line == *' dynamic '* ]]; then
        kind=dhcp
      fi
    elif [[ $origin == DHCPv6 ]]; then
      kind=dhcp
    elif [[ $origin == NDisc || $line == *' proto kernel_ra '* || $line == *' mngtmpaddr '* ||
            $line == *' dynamic '* && $cidr == */64 && $proto == ra ]]; then
      kind=ra
    elif [[ $line == *' dynamic '* || $line == *' proto dhcp '* ]]; then
      [[ $cidr == */128 ]] || die 'Ambiguous dynamic IPv6; specify --ipv6'
      kind=dhcp
    elif [[ $proto == ra && $origin != static ]]; then
      die 'Ambiguous IPv6 source; specify --ipv6 ra, --ipv6 dhcp or a static address'
    fi
    if [[ $kind == static && $proto == dhcp ]]; then
      die "Cannot identify the IPv$v lease; specify --ipv$v"
    fi
    if [[ $kind != static && $v == 6 && $proto != ra ]]; then
      die 'Dynamic IPv6 needs an RA default; specify network options'
    fi
    if [[ $found && $found != "$kind" ]]; then
      die "Mixed IPv$v address sources; specify network options"
    fi
    found=$kind
    (( ++count ))
    if [[ $kind == static ]]; then fixed+=("$cidr"); fi
  done <<<"$entries"
  [[ $found ]] || die "No stable IPv$v address on $interface"
  if [[ $found == static ]]; then
    addresses+=("${fixed[@]}")
    gateways+=("$via")
  elif (( count > 1 )) && [[ $found == dhcp ]]; then
    die "Ambiguous IPv$v leases; specify network options"
  fi
  method[v]=$found
}

resolver_addresses() {
  local data file
  if command -v resolvectl >/dev/null && data=$(resolvectl dns "$interface" 2>/dev/null); then
    printf '%s\n' "${data#*:}"
  fi
  for file in /etc/resolv.conf /run/systemd/resolve/resolv.conf; do
    [[ -r $file ]] || continue
    awk '$1=="nameserver" {printf "%s ", $2} END {print ""}' "$file"
  done
}

inherit_dns() {
  local data addr family bits
  local -a values
  data=$(resolver_addresses)
  while read -ra values; do
    for addr in "${values[@]}"; do
      addr=${addr%%#*}
      [[ $addr != *%* && $addr != 127.* && $addr != ::1 && $addr != 0.0.0.0 &&
         ${addr,,} != fe[89ab]*:* ]] || continue
      [[ $addr =~ ^[0-9a-fA-F:.]+$ ]] || continue
      family_of "$addr"
      [[ ${method[family]} != off && " ${servers[*]} " != *" $addr "* ]] || continue
      servers+=("$addr")
    done
    if (( ${#servers[@]} )); then break; fi
  done <<<"$data"
  (( ${#servers[@]} )) || die 'No usable upstream DNS; provide --dns IP'
}

plan_network() {
  local v addr family bits
  local -a routes=()
  for addr in "${addresses[@]}"; do
    family_of "${addr%/*}"
    [[ ! ${method[family]:-} || ${method[family]} == static ]] ||
      die "Conflicting IPv$family options"
    method[family]=static
  done
  for v in 4 6; do
    if [[ ! ${method[v]:-} ]]; then
      if (( ${#addresses[@]} )); then method[v]=off; else method[v]=auto; fi
    fi
  done
  select_nic
  for v in 4 6; do
    if [[ ${method[v]} == auto ]]; then detect_family "$v"; fi
  done
  [[ ${method[4]} != off || ${method[6]} != off ]] || die 'No usable default route'
  [[ $mtu =~ ^[1-9][0-9]{2,4}$ && $mtu -ge 576 && $mtu -le 65535 &&
     ($mtu -ge 1280 || ${method[6]} == off) ]] || die 'Invalid MTU for selected families'
  if (( ! ${#servers[@]} )); then inherit_dns; fi
}
