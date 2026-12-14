#!/bin/bash
# Run the packaged login prompt in a PTY without accessing a boot device.
set -euo pipefail
source <(sed '$d' dist/reinstall.sh)
overlay=${LOGIN_WORK:?}/overlay
host=mirrors.nju.edu.cn disk=/dev/vda size=4294967296 fingerprint=abc
mac=52:54:00:12:34:56
mtu=1500
method=([4]=dhcp [6]=off)
if [[ $1 == password ]]; then
  parse dd --password
else
  parse debian 13
fi
validate
choose_login
configure
