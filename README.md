# debian13-dd

[繁體中文](README.zh-TW.md) · [简体中文](README.zh-CN.md) · [Releases](https://github.com/LangYa466/debian13-dd/releases) · [CI](https://github.com/LangYa466/debian13-dd/actions)

Stage Debian 13 (Trixie) from a running Linux server. A single Bash executable prepares a one-shot GRUB 2 entry. No GitHub access is needed on the server after upload. This is an independent implementation inspired by [debi](https://github.com/bohanwood/debi) and [reinstall](https://github.com/bin456789/reinstall).

> **Experimental. The next boot after `prepare` erases the entire selected disk, including all partitions.** Back up off-host, verify rescue-console access and test on a disposable VM first. No rollback after partitioning starts. This is not secure erasure.

## Before you start

- Linux amd64 BIOS/UEFI or arm64 UEFI, one writable disk ≥4 GiB with 512-byte logical sectors, one selected Ethernet NIC. Plain ext2/3/4 or XFS `/boot`. GRUB must load `custom.cfg` and support `next_entry` and writable `grubenv`. Existing `custom.cfg` is never replaced.
- No containers, Secure Boot, software RAID, LVM, encrypted storage, bridges, bonds or VLANs. Firmware, disk drivers, connectivity after reboot and provider routing cannot be guaranteed by `plan`.
- Root, Bash 4.4+, GNU tar, xz, gzip, cpio, curl or wget, CA certificates, gpgv, util-linux, GRUB tools, ssh-keygen for keys, openssl for passwords. Debian/Ubuntu: `apt install bash tar xz-utils gzip cpio curl wget ca-certificates gpgv util-linux grub-common grub2-common openssh-client openssl`. Do not change your bootloader just to run this tool.

| Mode | How it works | RAM | Free on `/boot` |
|---|---|---:|---:|
| `netboot` (default) | Debian Installer + preseed, automatic atomic partition recipe | 1 GiB | 128 MiB |
| `raw` | Official generic `disk.raw` staged in RAM, written before injecting NoCloud and SSH settings | 2 GiB | 1600 MiB |

Both need Internet during installation. RAW also needs APT on first boot. Set aside extra space for larger future images. Kernel and initrd are checked against SHA256SUMS authenticated by Debian's signed InRelease. The included [public keys](https://ftp-master.debian.org/keys.html) are Debian 12/13 automatic and 13 stable release signing keys. Cloud downloads use HTTPS and SHA512 from the same mirror, **not** a detached signature. For independent verification use `--image` with a trusted `--sha512`.

## Install

1. Download on a trusted machine. Transfer both files to the server if GitHub is blocked. Verify the release digest before running as root.

```sh
base=https://github.com/LangYa466/debian13-dd/releases/latest/download
curl -fSLO "$base/debian13-dd.sh" || wget "$base/debian13-dd.sh"
curl -fSLO "$base/SHA256SUMS" || wget "$base/SHA256SUMS"
sha256sum -c SHA256SUMS
chmod +x debian13-dd.sh
```

2. Inspect `lsblk` and `ip route`. Replace the sample disk and public key. Only use the default DHCP/SLAAC if your provider supports it. Repeat the same options for `prepare`.

```sh
sudo ./debian13-dd.sh plan --disk /dev/vda --key ./admin.pub
sudo ./debian13-dd.sh prepare --disk /dev/vda --key ./admin.pub
```

3. Type `ERASE /dev/vda` only after reviewing the plan. `prepare` never reboots. Cancel with `sudo ./debian13-dd.sh cancel` **before any reboot** or manually reboot to install. Watch the provider console. Verify the new SSH host fingerprint there before connecting as `root`.

### Examples (read-only plans)

```sh
sudo ./debian13-dd.sh plan --disk /dev/vda --mode raw --region cn --password --port 2222
sudo ./debian13-dd.sh plan --disk /dev/sda --region global --key ./admin.pub \
  --interface ens3 --address 192.0.2.10/32 --gateway 198.51.100.1 --dns 1.1.1.1
sudo ./debian13-dd.sh plan --disk /dev/nvme0n1 --key ./admin.pub \
  --address 2001:db8::10/128 --gateway fe80::1 --dns 2606:4700:4700::1111
```

- `--region auto` tries global then mainland China on download failure; `cn` or `global` restricts the pool. `--mirror HOST` overrides the installer/APT host, not cloud storage. CN presets use NJU, TUNA and USTC for Debian, NJU and SJTU for cloud images. Security updates use the chosen CN preset or deb.debian.org. Use only trusted mirrors with `/debian`. `--mode raw --image FILE --sha512 HEX` takes an official Debian 13 generic `.tar.xz` for the current architecture, not arbitrary images.
- `--key FILE` is repeatable (one public key per file). Key-only disables password login. `--password` prompts twice on `prepare` (12–127 bytes); combine both to allow both. No default password. Keep `/boot` private: it temporarily holds the password hash. Open `--port` (default 22) in the provider firewall first.
- `--interface NAME` selects by MAC. Static mode needs CIDR, one gateway per family and reachable DNS. Repeat `--address`, `--gateway`, `--dns` for dual stack; omitted families are not autoconfigured in static mode. `--hostname debian`, `--timezone UTC`, `--serial ttyS0|ttyAMA0|hvc0`. `--confirm-erase DISK` replaces the typing prompt in automation; use with care.

## Verification and recovery

`plan` is read-only; it does not download or test the next boot. Installation rechecks disk name, size and the first MiB fingerprint before partitioning. If GRUB fails, select the old OS or use rescue media. After overwrite, restore your backup if needed. If RAW first-boot APT fails, fix DNS/mirrors and restart `debian13-dd.service` (automatic retry every 60 seconds).

```sh
test -f /var/lib/debian13-dd.ready
command -v wget sudo curl
infocmp -x xterm-ghostty
journalctl -u debian13-dd.service
```

Ghostty support means system-wide terminfo via `ncurses-term`, not a GUI or forced `TERM`. Build: `make build` → `dist/debian13-dd.sh`. `make test` requires ShellCheck, cpio, GNU tar, xz and GRUB script-check. `bash tests/vm.sh /tmp/dd-lab netboot 2222` exercises an isolated QEMU amd64 guest using a new directory; use `bash tests/vm.sh /tmp/dd-raw raw 2223` for a routed `/32`. Logs and a temporary SSH key are private to that directory. Stop the VM after verification. Treat arm64, provider-specific networks and firmware combinations as unverified unless tested on your hardware.

## Thanks

Thanks to the maintainers and contributors of two projects that inspired debian13-dd:

- [bohanwood/debi](https://github.com/bohanwood/debi) — booting Debian Installer through GRUB and automating installation with preseed.
- [bin456789/reinstall](https://github.com/bin456789/reinstall) — deploying RAW images and handling VPS networking, especially `/32` and `/128` routes.
