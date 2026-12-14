#!/bin/bash
# Replay iproute2 output from the source guests without modifying CI networking.
set -euo pipefail
source <(sed '$d' dist/reinstall.sh)
r4='default via 198.51.100.1 dev ens2 proto static onlink'
r6='default via fe80::2 dev ens2 proto static metric 1024 onlink pref medium'
a4='2: ens2 inet 192.0.2.15/32 scope global ens2\ valid_lft forever preferred_lft forever'
a6='2: ens2 inet6 2001:db8::15/128 scope global \ valid_lft forever preferred_lft forever'
lease='default via 10.0.2.2 dev ens2 proto dhcp src 10.0.2.15 metric 1024'
leased='2: ens2 inet 10.0.2.15/24 metric 1024 scope global ens2\ valid_lft forever preferred_lft forever'
router='default nhid 135 via fe80::2 dev ens2 proto ra metric 1024 expires 955sec pref medium'
slaac='2: ens2 inet6 2001:db8::abc/64 scope global mngtmpaddr noprefixroute \ valid_lft forever preferred_lft forever'
policy='32766: from all lookup main'
dns='127.0.0.53 ::1 fe80::2%ens2 192.0.2.53 2001:db8::53 192.0.2.53'
ip() {
  case $2:$3 in
    *:rule) echo "$policy" ;;
    -4:route) echo "$r4" ;;
    -6:route) echo "$r6" ;;
    -4:addr) echo "$a4" ;;
    -6:addr) echo "$a6" ;;
    *) exit 2 ;;
  esac
}
read_link() {
  [[ $interface == ens2 ]] || die 'Wrong device'
  mac=52:54:00:12:34:56
  mtu=${mtu:-1400}
}
resolver_addresses() { echo "$dns"; }
networkctl() { printf '%s\n' "${status:-}"; }
render() (
  parse plan "$@"
  plan_network
  network
  network_hook | sh -n
  network_hook
)
reject_plan() {
  if render "$@" >/dev/null 2>&1; then die "Accepted unsafe plan: $*"; fi
}
result=$(render)
[[ $result == *MTUBytes=1400* && $result == *'mtu 1400'* ]]
[[ $result == *'Address=192.0.2.15/32'* && $result == *'Address=2001:db8::15/128'* ]]
[[ $result == *'route replace 198.51.100.1/32'* && $result == *'route replace fe80::2/128'* ]]
[[ $(grep '^DNS=' <<<"$result") == $'DNS=192.0.2.53\nDNS=2001:db8::53' ]]
result=$(r4='' a4='' render)
[[ $result == *'Address=2001:db8::15/128'* && $result != *'192.0.2.'* && $result != *udhcpc* ]]
result=$(r6='' a6='' render)
[[ $result == *'LinkLocalAddressing=no'* && $result != *'2001:db8'* ]]
result=$(r4=$lease a4=$leased render)
[[ $result == *'DHCP=ipv4'* && $result == *'udhcpc -n'* && $result != *'10.0.2.15'* ]]
[[ $result == *'Address=2001:db8::15/128'* && $result == *IPv6AcceptRA=no* ]]
result=$(r6=$router a6=$slaac render)
[[ $result == *'Address=192.0.2.15/32'* && $result == *IPv6AcceptRA=yes* && $result != *::abc* ]]
result=$(r6=$router a6=$slaac r4=$lease a4=$leased render)
[[ $result == *'DHCP=ipv4'* && $result == *IPv6AcceptRA=yes* && $result != *$'\nAddress='* ]]
result=$(r6=$router a6="${a6/global/global dynamic}" render)
[[ $result == *'DHCP=ipv6'* && $result == *'udhcpc6 -n'* && $result != *'::15/128'* ]]
lease_status='"Addresses" : [
  {
    "Family" : 10,
    "Address" : [
      32,
      1
    ],
    "ConfigSource" : "DHCPv6",
    "ScopeString" : "global"
  }
],'
result=$(r6=$router status=$lease_status render)
[[ $result == *'DHCP=ipv6'* && $result != *'::15/128'* ]]
result=$(r6=$router status=${lease_status/DHCPv6/static} render)
[[ $result == *'Address=2001:db8::15/128'* ]]
r6=$router reject_plan
result=$(r4="default via 192.0.2.22 dev ens3 metric 30"$'\n'"$r4" render)
[[ $result == *'Gateway=198.51.100.1'* ]]
result=$(render --ipv4 dhcp --mtu 1350 --address 2001:db8::b/64 --gateway fe80::8 --dns 2001:db8::9)
[[ $result == *MTUBytes=1350* && $result == *DHCP=ipv4* && $result == *'DNS=2001:db8::9'* ]]
[[ $result != *'192.0.2.'* && $result == *'Gateway=fe80::8'* ]]
result=$(render --address 192.0.2.2/24 --gateway 192.0.2.1 --ipv6 auto)
[[ $result == *'Address=192.0.2.2/24'* && $result == *'Address=2001:db8::15/128'* ]]
result=$(r4='' r6='' render --interface ens2 --address 192.0.2.2/24 --gateway 192.0.2.1 --dns 1.1.1.1)
[[ $result == *'Address=192.0.2.2/24'* && $result != *'2001:db8'* ]]
r4="$r4"$'\n'"default via 192.0.2.2 dev ens3" reject_plan
r6=${r6/ens2/ens3} reject_plan
r4='' r6='' reject_plan
r6='' reject_plan
r4='default dev ens2' reject_plan
r6='default nexthop via fe80::1 dev ens2 weight 1' reject_plan
policy='100: from all lookup 123' reject_plan
a4='' reject_plan
a6=${a6/global/global tentative} reject_plan
a6="${a6/global/global temporary}" reject_plan
a6="$a6"$'\n'"$slaac" r6=$router reject_plan
dns='127.0.0.53 ::1' reject_plan
reject_plan --ipv4 off --ipv6 off
reject_plan --ipv4 ra
reject_plan --ipv6 ra --address 2001:db8::1/64
reject_plan --ipv4 off --dns 1.1.1.1
reject_plan --ipv4 dhcp --gateway 192.0.2.1
reject_plan --dns $'1.1.1.1\n2.2.2.2'
reject_plan --dns 1.1.1.1.
reject_plan --mtu 1279
reject_plan --mtu 65536
reject_plan --mtu '1500;false'
echo 'Network inheritance and overrides: OK'
