# debian13-dd

[繁體中文](README.zh-TW.md) · [简体中文](README.zh-CN.md) · [Releases](https://github.com/LangYa466/debian13-dd/releases) · [CI](https://github.com/LangYa466/debian13-dd/actions)

Reinstall Debian 13 on a Linux VPS with one Bash script. No Python required. Includes `wget`, `sudo`, `curl` and `xterm-ghostty` (terminfo).

> **Experimental. The next boot after `debian` / `dd` wipes the entire disk.** Back up off-host and check rescue access first.

## Quick start

Run as `root` on a single-disk GRUB 2 server. The script detects the active network. Check the proposed settings first with `bash reinstall.sh plan`.

<details>
<summary>Requirements and missing packages</summary>

- Linux amd64 BIOS/UEFI or arm64 UEFI, one writable disk ≥4 GiB with 512-byte logical sectors, one selected Ethernet NIC. Plain ext2/3/4 or XFS `/boot`. GRUB must load `custom.cfg` and support `next_entry` and an existing, writable `grubenv`. Existing `custom.cfg` is never replaced.
- No containers, Secure Boot, software RAID, LVM, encrypted storage, bridges, bonds or VLANs. Firmware, disk drivers, connectivity after reboot and provider routing cannot be guaranteed by `plan`.
- Root, Bash 4.4+, iproute2, GNU tar, xz, gzip, cpio, curl or wget, CA certificates, gpgv, util-linux, GRUB tools, ssh-keygen for keys, openssl for passwords. Debian/Ubuntu:

```bash
apt install bash iproute2 tar xz-utils gzip cpio curl wget ca-certificates gpgv util-linux grub-common grub2-common openssh-client openssl
```

Do not change your bootloader just to run this tool.

| Mode | How it works | RAM | Free on `/boot` |
|---|---|---:|---:|
| `netboot` (default) | Debian Installer + preseed, automatic atomic partition recipe | 1 GiB | 128 MiB |
| `raw` | Official generic `disk.raw` staged in RAM, written before injecting NoCloud and SSH settings | 2 GiB | 1600 MiB |

Both need Internet during installation. RAW also needs APT on first boot. Set aside extra space for larger future images. Kernel and initrd are checked against SHA256SUMS authenticated by Debian's signed InRelease. The included [public keys](https://ftp-master.debian.org/keys.html) are Debian 12/13 automatic and 13 stable release signing keys. Cloud downloads use HTTPS and SHA512 from the same mirror, **not** a detached signature. For independent verification use `--image` with a trusted `--sha512`.

</details>

### 1. Download

```bash
url=https://github.com/LangYa466/debian13-dd/releases/download/v0.5.0/reinstall.sh
curl -fsSLO "$url" || wget -O reinstall.sh "$url"
```

The script detects the only disk and stops if there are multiple disks. Preview with `bash reinstall.sh plan`.

### 2. Prepare Debian 13

```bash
bash reinstall.sh debian 13
```

Check the disk shown. **There is no erase confirmation.** Choose one root login method:

1. **Password** — save the generated 16-character password now. It appears once and includes uppercase and lowercase letters, digits and symbols.
2. **SSH key** — paste one line from your `.pub` file. Password login is disabled. Never paste a private key.

The script does not reboot. Press `Ctrl+C` at the menu to stop.

### 3. Reboot to install

```bash
reboot
```

Watch the provider console. Verify the new host fingerprint there before SSH login as `root` on port 22.

## Cancel before reboot

```bash
bash reinstall.sh reset
```

## Other installation options

Use **one** of these instead of step 2.

**Mainland China** · If GitHub is blocked, download the script elsewhere and upload it first.

```bash
bash reinstall.sh debian 13 --region cn
```

**RAW DD** (Debian 13 generic only, also `bash reinstall.sh debian --ci`) · 2 GiB RAM / 1600 MiB `/boot`

```bash
bash reinstall.sh dd
```

**SSH public key** · No password login.

```bash
bash reinstall.sh debian 13 --ssh-key ./admin.pub
```

<details>
<summary>Static IPv4 / IPv6, SSH port and all options</summary>

Replace the example addresses. `plan` is read-only. Change `plan` to `prepare` after checking the output.

```bash
bash reinstall.sh plan --disk /dev/vda --mode raw --region cn --password --ssh-port 2222
bash reinstall.sh plan --disk /dev/sda --region global --key ./admin.pub \
  --interface ens3 --address 192.0.2.10/32 --gateway 198.51.100.1 --dns 1.1.1.1
bash reinstall.sh plan --disk /dev/nvme0n1 --key ./admin.pub \
  --address 2001:db8::10/128 --gateway fe80::1 --dns 2606:4700:4700::1111
```

**Static dual stack** — use the addresses, gateways and DNS servers supplied by the provider. For IPv6 only, omit the entire IPv4 line and use an IPv6-reachable mirror.

```bash
bash reinstall.sh plan --ssh-key ./admin.pub \
  --address 192.0.2.10/32 --gateway 198.51.100.1 --dns 1.1.1.1 \
  --address 2001:db8::10/128 --gateway fe80::1 --dns 2606:4700:4700::1111
```

- `--region auto` tries global then mainland China on download failure; `cn` or `global` restricts the pool. `--mirror HOST` overrides the installer/APT host, not cloud storage. CN presets use NJU, TUNA and USTC for Debian, NJU and SJTU for cloud images. Security updates use the chosen CN preset or deb.debian.org. Use only trusted mirrors with `/debian`. `--mode raw --image FILE --sha512 HEX` takes an official Debian 13 generic `.tar.xz` for the current architecture, not arbitrary images.
- Skip the menu with `--password` to generate a password or `--ssh-key FILE` for key-only login. Repeat `--ssh-key` for multiple keys. Do not combine the two methods. Open `--ssh-port` (default 22) in your firewall.
- Unattended installs require a public key and `--confirm-erase DISK`. Keep `/boot` private: it temporarily holds the password hash.
- Also available: `--hostname debian`, `--timezone UTC`, `--serial ttyS0|ttyAMA0|hvc0`.

Run `plan` before staging. The script selects the lowest-metric default route per family and matches one Ethernet NIC by MAC. It reads the live IPs, prefixes, gateways, upstream DNS and MTU. DHCP and router advertisements (RA) are requested again, not converted into static leases. A dynamic IP may change.

Different default interfaces, tied routes, policy routing, conflicting address sources or unusable DNS can stop detection. Use `--interface NAME` to select one link and specify the intended settings below. Other NICs, extra routing tables and VPNs are not migrated. Check the preview against your provider before rebooting.

`--address` selects static mode for its family. Supply one `--gateway` per static family. A family omitted from static options stays off unless explicitly requested. `--ipv4 auto|dhcp|off`, `--ipv6 auto|ra|dhcp|off` (DHCPv6 needs an RA router). `--dns IP` replaces detected DNS; repeat for more servers. `--mtu BYTES` overrides the link MTU.

Mixed network: DHCPv4 with static IPv6, or static IPv4 with SLAAC.

```bash
bash reinstall.sh plan --ipv4 dhcp --address 2001:db8::10/128 --gateway fe80::1 --dns 1.1.1.1
bash reinstall.sh plan --ipv6 ra --address 192.0.2.10/32 --gateway 198.51.100.1 --dns 1.1.1.1
```

</details>

<details>
<summary>Verify the installation and recover from failures</summary>

`plan` is read-only; it does not download or test the next boot. Installation rechecks disk name, size and the first MiB fingerprint before partitioning. If GRUB fails, select the old OS or use rescue media. After overwrite, restore your backup if needed. If RAW first-boot APT fails, fix DNS/mirrors and restart `debian13-dd.service` (automatic retry every 60 seconds).

```sh
test -f /var/lib/debian13-dd.ready
command -v wget sudo curl
infocmp -x xterm-ghostty
journalctl -u debian13-dd.service
```

</details>

<details>
<summary>Build and test</summary>

Ghostty support means system-wide terminfo via `ncurses-term`, not a GUI or forced `TERM`. Build: `make build` → `dist/reinstall.sh`. `make test` requires ShellCheck, cpio, GNU tar, xz and GRUB script-check / editenv.

On an amd64 Linux host, install `qemu-system-arm` and `qemu-efi-aarch64` (Debian packages). Set `AAVMF_DIR` if the firmware is outside `/usr/share/AAVMF`.

```bash
make build
bash tests/vm.sh /tmp/dd-net netboot 2222 arm64
bash tests/vm.sh /tmp/dd-raw raw 2223 arm64
```

Run one command per terminal. Replace `arm64` with `amd64` for x86. Netboot uses DHCP and writes an SSH key to `/tmp/dd-net/key`. RAW uses a routed `/32` and writes its test password to `/tmp/dd-raw/password`. Connect as root on localhost, port 2222 or 2223. Use new directories and remove them after shutdown. QEMU tests do not cover physical firmware or provider-specific networking.

For static network tests, use QEMU 7.2+, recent `passt` with `--map-host-loopback`, and working host DNS and Internet for each family. RAW verification requires `sshpass`. Run each `verify-vm.sh` in another terminal after the guest finishes first boot. It checks SSH, addresses, routes, installed tools and HTTPS over each requested family.

```bash
bash tests/vm.sh /tmp/dd-v6 netboot 2224 amd64 ipv6
bash tests/verify-vm.sh /tmp/dd-v6 2224 ipv6

bash tests/vm.sh /tmp/dd-dual raw 2225 arm64 dual
bash tests/verify-vm.sh /tmp/dd-dual 2225 dual
```

</details>

## Thanks

Thanks to the maintainers and contributors of two projects that inspired debian13-dd:

- [bohanwood/debi](https://github.com/bohanwood/debi) — booting Debian Installer through GRUB and automating installation with preseed.
- [bin456789/reinstall](https://github.com/bin456789/reinstall) — deploying RAW images and handling VPS networking, especially `/32` and `/128` routes.
