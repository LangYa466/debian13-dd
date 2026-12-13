#!/bin/sh
set -eu
export DEBIAN_FRONTEND=noninteractive
if [ "${1:-}" != --installed ]; then
    apt-get -o Acquire::Retries=3 update --error-on=any
    apt-get -o Acquire::Retries=3 install -y --no-install-recommends @PACKAGES@
fi
for tool in wget sudo curl sshd; do command -v "$tool" >/dev/null; done
if ! infocmp -x xterm-ghostty >/dev/null 2>&1; then
    infocmp -x ghostty >/dev/null
    mkdir -p /etc/terminfo/x
    ln -sf /usr/share/terminfo/g/ghostty /etc/terminfo/x/xterm-ghostty
fi
infocmp -x xterm-ghostty >/dev/null
touch /var/lib/debian13-dd.ready
