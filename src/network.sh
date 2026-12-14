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
  local ip prefix family bits dhcp=no ra=no
  local -A active=() routed=()
  if [[ ${method[4]} == dhcp ]]; then dhcp=ipv4; fi
  if [[ ${method[6]} == dhcp ]]; then
    if [[ $dhcp == ipv4 ]]; then dhcp=yes; else dhcp=ipv6; fi
  fi
  if [[ ${method[6]} =~ ^(ra|dhcp)$ ]]; then ra=yes; fi
  printf '[Match]\nMACAddress=%s\n\n[Link]\nMTUBytes=%s\n' "$mac" "$mtu"
  printf '\n[Network]\nDHCP=%s\nIPv6AcceptRA=%s\n' "$dhcp" "$ra"
  if [[ ${method[6]} == off ]]; then echo 'LinkLocalAddressing=no'; fi
  for ip in "${addresses[@]}"; do
    family_of "${ip%/*}"
    prefix=${ip##*/}
    [[ $ip == */* && $prefix =~ ^[1-9][0-9]{0,2}$ && $prefix -le $bits ]] || die 'Invalid CIDR'
    [[ ${method[family]} == static ]] || die 'Address family mismatch'
    active[$family]=1
    echo "Address=$ip"
  done
  for ip in "${servers[@]}"; do
    family_of "$ip"
    [[ ${method[family]} != off ]] || die 'DNS family mismatch'
    [[ ${ip,,} != fe[89ab]*:* ]] || die 'Use DNS without a link-local scope'
    echo "DNS=$ip"
  done
  if [[ ${method[4]} == dhcp ]]; then
    printf '\n[DHCPv4]\nUseMTU=no\n'
    echo UseDNS=no
  fi
  if [[ ${method[6]} == dhcp ]]; then
    printf '\n[DHCPv6]\nWithoutRA=solicit\nUseDNS=no\n'
  fi
  if [[ $ra == yes ]]; then
    printf '\n[IPv6AcceptRA]\nUseMTU=no\n'
    echo UseDNS=no
    if [[ ${method[6]} == dhcp ]]; then echo UseAutonomousPrefix=no; fi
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
ip link set "\$dev" mtu $mtu
EOF
  if [[ ${method[6]} =~ ^(ra|dhcp)$ ]]; then
    echo "echo 2 >\"/proc/sys/net/ipv6/conf/\$dev/accept_ra\""
    echo "echo 0 >\"/proc/sys/net/ipv6/conf/\$dev/accept_ra_mtu\""
  else
    echo "if [ -d /proc/sys/net/ipv6 ]; then echo 0 >\"/proc/sys/net/ipv6/conf/\$dev/accept_ra\"; fi"
  fi
  if [[ ${method[6]} == dhcp ]]; then echo "echo 0 >\"/proc/sys/net/ipv6/conf/\$dev/autoconf\""; fi
  echo "ip link set \"\$dev\" up; sleep 2"
  if [[ ${method[4]} == dhcp ]]; then
    echo "udhcpc -n -q -t 8 -i \"\$dev\" -s /etc/udhcpc/default.script"
    echo "ip link set \"\$dev\" mtu $mtu"
  fi
  if [[ ${method[6]} == dhcp ]]; then
    cat <<'EOF'
cat >/tmp/dd-dhcp6 <<'SCRIPT'
#!/bin/sh
case $1 in bound|renew) ip -6 addr add "$ipv6/128" dev "$interface" ;; esac
SCRIPT
chmod 700 /tmp/dd-dhcp6
udhcpc6 -n -q -t 8 -i "$dev" -s /tmp/dd-dhcp6
EOF
  fi
  for ip in "${addresses[@]}"; do
    family_of "${ip%/*}"
    echo "ip -$family addr add $ip dev \"\$dev\""
  done
  echo "hostname \"\$(cat /dd-hostname)\"; cp /dd-hostname /etc/hostname"
  if (( ${#servers[@]} )); then echo ': >/etc/resolv.conf'; fi
  for ip in "${servers[@]}"; do echo "echo nameserver $ip >>/etc/resolv.conf"; done
  for ip in "${gateways[@]}"; do
    family_of "$ip"
    echo "ip -$family route replace $ip/$bits dev \"\$dev\""
    echo "ip -$family route replace default via $ip dev \"\$dev\""
  done
  if [[ ${method[6]} != off ]]; then
    cat <<'EOF'
remaining=45
until ip -6 addr show dev "$dev" | grep 'scope global' | grep -Evq 'tentative|dadfailed' &&
      ip -6 route show | grep -q '^default '; do
  [ "$remaining" -gt 0 ] || exit 1
  remaining=$((remaining - 1))
  sleep 1
done
EOF
  fi
}
