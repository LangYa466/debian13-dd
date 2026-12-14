#!/bin/bash
# Check a running disposable tests/vm.sh guest over every configured family.
set -euo pipefail
if [[ $# != 3 || ! $2 =~ ^[1-9][0-9]{0,4}$ || $2 -gt 65535 ||
      ! $3 =~ ^(ipv6|dual)$ ]]; then
  echo 'Usage: verify-vm.sh DIR PORT ipv6|dual' >&2
  exit 2
fi
cd "$1"
ssh_options=(-F /dev/null -o UserKnownHostsFile=known_hosts
  -o StrictHostKeyChecking=accept-new -o ConnectTimeout=20 -p "$2")
if [[ -f key ]]; then
  login=(ssh -i key -o BatchMode=yes -o IdentitiesOnly=yes)
else
  login=(sshpass -f password ssh -o PreferredAuthentications=password)
fi

check_family() {
  local family=$1 host=$2 profile=$3
  "${login[@]}" "${ssh_options[@]}" "-$family" "root@$host" \
    "bash -se -- $family $profile" <<'GUEST'
set -uo pipefail
family=$1
profile=$2
read -r _ _ local_ip _ <<<"$SSH_CONNECTION"
case $family in
  6) [[ $local_ip == fd00:dd::15 ]] ;;
  4) [[ $local_ip == 10.0.2.15 ]] ;;
esac
printf '%s: SSH IPv%s to %s\n' "$(dpkg --print-architecture)" "$family" "$local_ip"
ip -6 -o addr show scope global | grep -F 'fd00:dd::15/128'
ip -6 route show default | grep -F 'via fe80::2'
if [[ $profile == ipv6 ]]; then
  v4=$(ip -4 -o addr show scope global)
  route=$(ip -4 route show default)
  [[ ! $v4 && ! $route ]]
else
  ip -4 -o addr show scope global | grep -F '10.0.2.15/32'
  ip -4 route show default | grep -F 'via 10.0.2.2'
fi
test -f /var/lib/debian13-dd.ready
command -v curl sudo wget
infocmp -x xterm-ghostty >/dev/null
[[ $(TERM=xterm-ghostty tput colors) == 256 ]]
curl "-$family" --interface "$local_ip" -fsSL --max-time 60 -o /dev/null \
  -w 'Debian InRelease: HTTP %{http_code} from %{local_ip} to %{remote_ip}\n' \
  https://deb.debian.org/debian/dists/trixie/InRelease
GUEST
}

check_family 6 ::1 "$3"
if [[ $3 == dual ]]; then check_family 4 127.0.0.1 "$3"; fi
