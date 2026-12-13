# Render networkd configuration and the Debian Installer hook.
select_nic() {
  local nic
  if [[ ! $interface ]]; then
    for nic in /sys/class/net/*/device; do
      [[ -e $nic ]] || continue
      [[ ! $interface ]] || die 'Specify --interface'
      interface=$(basename "${nic%/device}")
    done
  fi
  nic=/sys/class/net/$interface
  [[ $interface =~ ^[a-zA-Z0-9_-]{1,15}$ && -e $nic/device &&
     ! -e $nic/master ]] || die 'Select a standalone Ethernet NIC'
  mac=$(<"$nic/address")
  [[ $mac =~ ^([a-f0-9]{2}:){5}[a-f0-9]{2}$ ]] || die 'Invalid MAC'
}

# Validate literal IPs without DNS lookups or host routing assumptions.
family_of() {
  local addr=$1 part left right
  local -a octets
  if [[ $addr == *:* ]]; then
    [[ $addr =~ ^[a-fA-F0-9:]+$ && $addr != *:::* &&
       ( $addr != :* || $addr == ::* ) && ( $addr != *: || $addr == *:: ) &&
       ! ${addr,,} =~ ^ff[0-9a-f]{2}: ]] || die "Invalid IPv6: $addr"
    left=${addr%%::*}
    right=${addr#*::}
    if [[ $addr == *::* ]]; then
      [[ $right != *::* && $left != *: && $right != :* ]] || die 'Bad ::'
      addr=${left}${left:+:}${right}
    fi
    IFS=: read -ra octets <<<"$addr"
    if [[ $1 == *::* ]]; then
      (( ${#octets[@]} < 8 )) || die 'Bad IPv6 compression'
    else
      (( ${#octets[@]} == 8 )) || die 'Bad IPv6 length'
    fi
    for part in "${octets[@]}"; do
      (( ${#part} <= 4 )) || die 'Bad IPv6 group'
    done
    [[ ! $1 =~ ^[0:]*1?$ ]] || die 'Not a unicast address'
    family=6 bits=128
  else
    [[ $addr =~ ^[0-9]+(\.[0-9]+){3}$ ]] || die "Invalid IPv4: $addr"
    IFS=. read -ra octets <<<"$addr"
    for part in "${octets[@]}"; do
      [[ $part =~ ^(0|[1-9][0-9]{0,2})$ && $part -lt 256 ]] || die 'Bad IPv4'
    done
    (( octets[0] > 0 && octets[0] != 127 && octets[0] < 224 )) || die 'Not unicast'
    family=4 bits=32
  fi
}

network() {
  local ip prefix family bits
  local -A active=() routed=()
  printf '[Match]\nMACAddress=%s\n\n[Network]\n' "$mac"
  if (( ${#addresses[@]} )); then
    (( ${#servers[@]} )) || die 'Static networking requires --dns'
    printf 'DHCP=no\nIPv6AcceptRA=no\n'
  else
    printf 'DHCP=yes\nIPv6AcceptRA=yes\n'
  fi
  for ip in "${addresses[@]}"; do
    family_of "${ip%/*}"
    prefix=${ip##*/}
    [[ $prefix =~ ^[1-9][0-9]{0,2}$ && $prefix -le $bits ]] || die 'Invalid CIDR'
    active[$family]=1
    echo "Address=$ip"
  done
  for ip in "${servers[@]}"; do
    family_of "$ip"
    [[ ${#addresses[@]} == 0 || ${active[$family]:-} ]] || die 'DNS family mismatch'
    echo "DNS=$ip"
  done
  if (( ${#servers[@]} && ! ${#addresses[@]} )); then
    printf '\n[DHCPv4]\nUseDNS=no\n\n[DHCPv6]\nUseDNS=no\n\n[IPv6AcceptRA]\nUseDNS=no\n'
  fi
  for ip in "${gateways[@]}"; do
    family_of "$ip"
    [[ ${active[$family]:-} && ! ${routed[$family]:-} ]] || die 'Unexpected gateway'
    routed[$family]=1
    printf '\n[Route]\nGateway=%s\nGatewayOnLink=yes\n' "$ip"
  done
  (( ${#active[@]} == ${#routed[@]} )) || die 'Missing gateway'
}

network_hook() {
  local ip family bits
  cat <<EOF
#!/bin/sh
set -eu
dev=
for f in /sys/class/net/*/address; do
  [ "\$(cat "\$f")" = "$mac" ] || continue
  dev=\${f%/address}
  dev=\${dev##*/}
done
[ -n "\$dev" ]
EOF
  if (( ${#addresses[@]} )); then
    echo "ip link set \"\$dev\" up; sleep 2"
    for ip in "${addresses[@]}"; do
      family_of "${ip%/*}"
      echo "ip -$family addr add $ip dev \"\$dev\""
    done
    echo "sleep 2; hostname \"\$(cat /dd-hostname)\"; cp /dd-hostname /etc/hostname"
  else
    echo "debconf-set netcfg/choose_interface \"\$dev\"; netcfg"
  fi
  if (( ${#servers[@]} )); then echo ': >/etc/resolv.conf'; fi
  for ip in "${servers[@]}"; do echo "echo nameserver $ip >>/etc/resolv.conf"; done
  for ip in "${gateways[@]}"; do
    family_of "$ip"
    echo "ip -$family route replace $ip/$bits dev \"\$dev\""
    echo "ip -$family route replace default via $ip dev \"\$dev\""
  done
}
