# debian13-dd

[English](README.md) · [繁體中文](README.zh-TW.md) · [下载](https://github.com/LangYa466/debian13-dd/releases) · [CI](https://github.com/LangYa466/debian13-dd/actions)

从现有 Linux 服务器重装 Debian 13（Trixie）。单档 Bash 程序设置 GRUB 2 下次开机，传到 VPS 后不必连 GitHub。参考 [debi](https://github.com/bohanwood/debi) 与 [reinstall](https://github.com/bin456789/reinstall) 的设计，独立实作。

> **实验版。`prepare` 后下次开机会清除指定磁盘的所有分割区。** 先异机备份、确认救援主控台可用，再用抛弃式 VM 试装。开始分割后无法撤销，也不是安全抹除工具。

## 需求

- Linux amd64 BIOS／UEFI 或 arm64 UEFI，单一可写磁盘 ≥4 GiB、512 字节逻辑磁区。选一张以太网卡。`/boot` 为一般 ext2/3/4 或 XFS。GRUB 必须加载 `custom.cfg`，支持 `next_entry` 且 `grubenv` 可写。若已有自订菜单档就停止。
- 不支持容器、Secure Boot、软件 RAID、LVM、加密磁盘、桥接、绑定或 VLAN。`plan` 无法保证固件、驱动与业者路由在重开机后可用。
- 需要 root、Bash 4.4+、GNU tar、xz、gzip、cpio、curl / wget、CA 凭证、gpgv、util-linux、GRUB 工具、公钥用 ssh-keygen、密码用 openssl。Debian／Ubuntu：`apt install bash tar xz-utils gzip cpio curl wget ca-certificates gpgv util-linux grub-common grub2-common openssh-client openssl`。不要为此更换开机引导程序。

| 模式 | 流程 | 内存 | `/boot` 可用空间 |
|---|---|---:|---:|
| `netboot`（预设） | Debian Installer＋preseed，自动分割 | 1 GiB | 128 MiB |
| `raw` | 将官方 generic `disk.raw` 暂存至内存，写入后注入 NoCloud 与 SSH 设置 | 2 GiB | 1600 MiB |

两种模式安装时都要连网，RAW 首次开机也需要 APT。未来映像变大时需预留更多空间。程序用 Debian 签署的 InRelease 验证 SHA256SUMS 及内核、initrd，内含 Debian 12、13 自动签署与 13 稳定版[公钥](https://ftp-master.debian.org/keys.html)。云端映像以 HTTPS 及同站 SHA512 核对，没有独立签章。需要独立核对时请搭配本机 `--image` 和可信来源的 `--sha512`。

## 安装

1. 在可信任的电脑下载。若 VPS 无法连 GitHub，将两个文件一起上传，在运行前核对发行档摘要。

```sh
base=https://github.com/LangYa466/debian13-dd/releases/latest/download
curl -fSLO "$base/debian13-dd.sh" || wget "$base/debian13-dd.sh"
curl -fSLO "$base/SHA256SUMS" || wget "$base/SHA256SUMS"
sha256sum -c SHA256SUMS
chmod +x debian13-dd.sh
```

2. 先看 `lsblk`、`ip route`。替换范例磁盘、公钥。只有业者支持时才使用预设 DHCP／SLAAC。`prepare` 要带相同参数。

```sh
sudo ./debian13-dd.sh plan --disk /dev/vda --key ./admin.pub
sudo ./debian13-dd.sh prepare --disk /dev/vda --key ./admin.pub
```

3. 核对后输入 `ERASE /dev/vda`。程序不会自行重开机。**重开机前**可用 `sudo ./debian13-dd.sh cancel` 取消；要安装才手动重开机。从业者主控台观察进度并确认新 SSH 主机指纹，再用 `root` 登录。

### 唯读范例

```sh
sudo ./debian13-dd.sh plan --disk /dev/vda --mode raw --region cn --password --port 2222
sudo ./debian13-dd.sh plan --disk /dev/sda --region global --key ./admin.pub \
  --interface ens3 --address 192.0.2.10/32 --gateway 198.51.100.1 --dns 1.1.1.1
sudo ./debian13-dd.sh plan --disk /dev/nvme0n1 --key ./admin.pub \
  --address 2001:db8::10/128 --gateway fe80::1 --dns 2606:4700:4700::1111
```

- `--region auto` 海外下载失败时改试中国大陆，`cn`、`global` 限定区域。`--mirror HOST` 指定可信的 `/debian` 镜像，不改云端映像站。中国大陆预设南京大学、清华、中科大；云端映像用南京大学、上海交大。安全更新用所选境内预设站或 deb.debian.org。`--mode raw --image FILE --sha512 HEX` 只接受相同架构的官方 Debian 13 generic `.tar.xz`。
- `--key FILE` 可重复，一档一把公钥；仅指定公钥就关闭密码登录。`--password` 在 `prepare` 交互输入两次（12–127 字节），可与公钥并用。无预设密码。`/boot` 暂存密码哈希，请限制访问。先在防火墙放行 `--port`（预设 22）。
- `--interface NAME` 依 MAC 配对。静态网络需要 CIDR、每个地址族一个闸道、可达的 DNS。双栈重复传入 `--address`、`--gateway`、`--dns`。静态模式不自动设置未指定的地址族。另有 `--hostname debian`、`--timezone UTC`、`--serial ttyS0|ttyAMA0|hvc0`。自动化可用 `--confirm-erase DISK` 代替手动确认，请慎用。

## 验证与救援

`plan` 不下载、不写入、不测试开机。分割前会再比对磁盘名称、容量及前 1 MiB 指纹。GRUB 失败时选回旧系统或用救援媒体；已覆写则从备份还原。RAW 首次 APT 失败时修正 DNS 或镜像，重启 `debian13-dd.service`（每 60 秒自动重试）。

```sh
test -f /var/lib/debian13-dd.ready
command -v wget sudo curl
infocmp -x xterm-ghostty
journalctl -u debian13-dd.service
```

Ghostty 为 `ncurses-term` 系统级 terminfo，不装图形界面、不强制改 `TERM`。`make build` 产生 `dist/debian13-dd.sh`。`make test` 需要 ShellCheck、cpio、GNU tar、xz、GRUB script-check。`bash tests/vm.sh /tmp/dd-lab netboot 2222` 创建隔离的 QEMU amd64 测试机；改用 `bash tests/vm.sh /tmp/dd-raw raw 2223` 测 `/32`。新目录含私密密钥与纪录，验证完关闭 VM。arm64、业者特殊网络与固件组合请先自行实测。

## 致谢

感谢以下两个项目的维护者和贡献者，为 debian13-dd 的设计提供灵感：

- [bohanwood/debi](https://github.com/bohanwood/debi) — 通过 GRUB 启动 Debian 安装程序，并用 preseed 自动完成安装。
- [bin456789/reinstall](https://github.com/bin456789/reinstall) — RAW 镜像部署与 VPS 网络配置，尤其是 `/32` 和 `/128` 路由的处理方式。
