# debian13-dd

[English](README.md) · [繁體中文](README.zh-TW.md) · [下载](https://github.com/LangYa466/debian13-dd/releases) · [CI](https://github.com/LangYa466/debian13-dd/actions)

一个 Bash 脚本重装 Debian 13，无需 Python。 预装 `wget`, `sudo`, `curl` 和 `xterm-ghostty` (terminfo).

> **实验版。`debian` / `dd` 后下次启动会清空整块磁盘。** 请先异地备份，确认救援控制台可用。

## 快速开始

以下用 `root` 操作，适用于单盘 GRUB 2 主机。脚本默认自动检测网络，先用 `bash reinstall.sh plan` 核对结果。

<details>
<summary>系统要求与缺少软件包时的安装命令</summary>

- Linux amd64 BIOS／UEFI 或 arm64 UEFI，单一可写磁盘 ≥4 GiB、512 字节逻辑磁区。选一张以太网卡。`/boot` 为一般 ext2/3/4 或 XFS。GRUB 必须加载 `custom.cfg`，支持 `next_entry` 且 `grubenv` 已存在且可写。若已有自订菜单档就停止。
- 不支持容器、Secure Boot、软件 RAID、LVM、加密磁盘、桥接、绑定或 VLAN。`plan` 无法保证固件、驱动与业者路由在重开机后可用。
- 需要 root、Bash 4.4+、GNU tar、xz、gzip、cpio、curl / wget、CA 凭证、gpgv、util-linux、GRUB 工具、公钥用 ssh-keygen、密码用 openssl。Debian／Ubuntu：

```bash
apt install bash iproute2 tar xz-utils gzip cpio curl wget ca-certificates gpgv util-linux grub-common grub2-common openssh-client openssl
```

不要为此更换开机引导程序。

| 模式 | 流程 | 内存 | `/boot` 可用空间 |
|---|---|---:|---:|
| `netboot`（预设） | Debian Installer＋preseed，自动分割 | 1 GiB | 128 MiB |
| `raw` | 将官方 generic `disk.raw` 暂存至内存，写入后注入 NoCloud 与 SSH 设置 | 2 GiB | 1600 MiB |

两种模式安装时都要连网，RAW 首次开机也需要 APT。未来映像变大时需预留更多空间。程序用 Debian 签署的 InRelease 验证 SHA256SUMS 及内核、initrd，内含 Debian 12、13 自动签署与 13 稳定版[公钥](https://ftp-master.debian.org/keys.html)。云端映像以 HTTPS 及同站 SHA512 核对，没有独立签章。需要独立核对时请搭配本机 `--image` 和可信来源的 `--sha512`。

</details>

### 1. 下载脚本

```bash
url=https://github.com/LangYa466/debian13-dd/releases/download/v0.5.0/reinstall.sh
curl -fsSLO "$url" || wget -O reinstall.sh "$url"
```

脚本会自动选择唯一的磁盘，多盘时停止。仅预览可用 `bash reinstall.sh plan`。

### 2. 准备重装 Debian 13

```bash
bash reinstall.sh debian 13
```

先核对屏幕上的磁盘。**不再要求输入清除确认。** 选择一种 root 登录方式：

1. **密码**：自动生成 16 位密码，含大写、小写、数字和特殊字符。只显示一次，请立即保存。
2. **SSH 公钥**：粘贴 `.pub` 文件中的完整一行，禁用密码登录。不要粘贴私钥。

脚本不会自动重启。在菜单按 `Ctrl+C` 可中止。

### 3. 重启开始安装

```bash
reboot
```

在服务商控制台查看进度、核对新主机指纹，再用 `root` 登录 SSH（端口 22）。

## 取消重装（仅限重启前）

```bash
bash reinstall.sh reset
```

## 其他安装方式

以下命令任选一条替换第 2 步。

**中国大陆镜像** · 如果无法访问 GitHub，先在其他电脑下载脚本再上传。

```bash
bash reinstall.sh debian 13 --region cn
```

**RAW DD**（仅 Debian 13 generic，也可用 `bash reinstall.sh debian --ci`） · 2 GiB RAM / 1600 MiB `/boot`

```bash
bash reinstall.sh dd
```

**SSH 公钥** · 禁用密码登录。

```bash
bash reinstall.sh debian 13 --ssh-key ./admin.pub
```

<details>
<summary>静态 IPv4／IPv6、SSH 端口与所有参数</summary>

请替换示例地址。`plan` 只检查不写入，确认后把 `plan` 改成 `prepare`。

```bash
bash reinstall.sh plan --disk /dev/vda --mode raw --region cn --password --ssh-port 2222
bash reinstall.sh plan --disk /dev/sda --region global --key ./admin.pub \
  --interface ens3 --address 192.0.2.10/32 --gateway 198.51.100.1 --dns 1.1.1.1
bash reinstall.sh plan --disk /dev/nvme0n1 --key ./admin.pub \
  --address 2001:db8::10/128 --gateway fe80::1 --dns 2606:4700:4700::1111
```

**静态双栈**：请替换为服务商提供的地址、网关和 DNS。纯 IPv6 请省略整行 IPv4 配置，并使用 IPv6 可访问的镜像。

```bash
bash reinstall.sh plan --ssh-key ./admin.pub \
  --address 192.0.2.10/32 --gateway 198.51.100.1 --dns 1.1.1.1 \
  --address 2001:db8::10/128 --gateway fe80::1 --dns 2606:4700:4700::1111
```

- `--region auto` 海外下载失败时改试中国大陆，`cn`、`global` 限定区域。`--mirror HOST` 指定可信的 `/debian` 镜像，不改云端映像站。中国大陆预设南京大学、清华、中科大；云端映像用南京大学、上海交大。安全更新用所选境内预设站或 deb.debian.org。`--mode raw --image FILE --sha512 HEX` 只接受相同架构的官方 Debian 13 generic `.tar.xz`。
- 跳过菜单：`--password` 自动生成密码，或 `--ssh-key FILE` 仅用公钥。可重复指定公钥，不能与密码同时使用。请先在防火墙放行 `--ssh-port`（默认 22）。
- 非交互安装须提供公钥和 `--confirm-erase DISK`。`/boot` 暂存密码哈希，请限制访问。
- 另有 `--hostname debian`、`--timezone UTC`、`--serial ttyS0|ttyAMA0|hvc0`。

脚本分别选择 IPv4、IPv6 中 metric 最低的默认路由，按 MAC 匹配同一张以太网卡。读取现有地址、前缀长度、网关、上游 DNS 和 MTU。DHCP 与路由器通告（RA）会重新获取，不把租约写成固定 IP。动态地址可能变化。

遇到不同出口网卡、同优先级路由、策略路由、地址来源冲突或缺少可用 DNS 时，检测可能停止。请用 `--interface NAME` 指定单一网卡，并按下方示例手动配置。其他网卡、额外路由表及 VPN 不会迁移。重启前请核对服务商提供的配置。

`--address` 将该协议设为静态，每个静态协议提供一个 `--gateway`。指定静态地址时，未列出的协议默认关闭，可用 `--ipv4 auto|dhcp|off`、`--ipv6 auto|ra|dhcp|off` 明确指定（DHCPv6 需要 RA 提供网关）。`--dns IP` 替换检测到的 DNS，可重复指定。`--mtu BYTES` 覆盖网卡 MTU。

混合网络：DHCPv4 搭配固定 IPv6，或固定 IPv4 搭配 SLAAC。

```bash
bash reinstall.sh plan --ipv4 dhcp --address 2001:db8::10/128 --gateway fe80::1 --dns 1.1.1.1
bash reinstall.sh plan --ipv6 ra --address 192.0.2.10/32 --gateway 198.51.100.1 --dns 1.1.1.1
```

</details>

<details>
<summary>安装验证与救援</summary>

`plan` 不下载、不写入、不测试开机。分割前会再比对磁盘名称、容量及前 1 MiB 指纹。GRUB 失败时选回旧系统或用救援媒体；已覆写则从备份还原。RAW 首次 APT 失败时修正 DNS 或镜像，重启 `debian13-dd.service`（每 60 秒自动重试）。

```sh
test -f /var/lib/debian13-dd.ready
command -v wget sudo curl
infocmp -x xterm-ghostty
journalctl -u debian13-dd.service
```

</details>

<details>
<summary>构建与测试</summary>

Ghostty 为 `ncurses-term` 系统级 terminfo，不装图形界面、不强制改 `TERM`。`make build` 产生 `dist/reinstall.sh`。`make test` 需要 ShellCheck、cpio、GNU tar、xz、GRUB script-check / editenv。

在 amd64 Linux 主机安装 `qemu-system-arm` 和 `qemu-efi-aarch64`（Debian 软件包名）。固件不在 `/usr/share/AAVMF` 时请设置 `AAVMF_DIR`。

```bash
make build
bash tests/vm.sh /tmp/dd-net netboot 2222 arm64
bash tests/vm.sh /tmp/dd-raw raw 2223 arm64
```

每台 VM 各开一个终端。测试 x86 时把 `arm64` 换成 `amd64`。Netboot 使用 DHCP，测试私钥在 `/tmp/dd-net/key`；RAW 使用 `/32`，测试密码在 `/tmp/dd-raw/password`。用 root 连接本机的 2222 或 2223 端口。请使用新目录，关机后清理。QEMU 测试不涵盖物理固件或服务商特殊网络。

静态网络测试需要 QEMU 7.2 以上、支持 `--map-host-loopback` 的 `passt`，以及各协议可用的主机 DNS 和网络。验证 RAW 还需要 `sshpass`。等虚拟机首次启动完成后，在另一个终端执行对应的 `verify-vm.sh`，逐一检查 SSH、地址、路由、预装工具和 HTTPS。

```bash
bash tests/vm.sh /tmp/dd-v6 netboot 2224 amd64 ipv6
bash tests/verify-vm.sh /tmp/dd-v6 2224 ipv6

bash tests/vm.sh /tmp/dd-dual raw 2225 arm64 dual
bash tests/verify-vm.sh /tmp/dd-dual 2225 dual
```

</details>

## 致谢

感谢以下两个项目的维护者和贡献者，为 debian13-dd 的设计提供灵感：

- [bohanwood/debi](https://github.com/bohanwood/debi) — 通过 GRUB 启动 Debian 安装程序，并用 preseed 自动完成安装。
- [bin456789/reinstall](https://github.com/bin456789/reinstall) — RAW 镜像部署与 VPS 网络配置，尤其是 `/32` 和 `/128` 路由的处理方式。
