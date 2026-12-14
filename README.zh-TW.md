# debian13-dd

[English](README.md) · [简体中文](README.zh-CN.md) · [下載](https://github.com/LangYa466/debian13-dd/releases) · [CI](https://github.com/LangYa466/debian13-dd/actions)

一支 Bash 腳本重裝 Debian 13，不需要 Python。 裝好就有 `wget`, `sudo`, `curl` 和 `xterm-ghostty` (terminfo).

> **實驗版。`debian` / `dd` 後下次開機會清空整顆磁碟。** 請先異機備份，確認救援主控台可用。

## 快速開始

以下用 `root` 操作，適用於單碟 GRUB 2 主機。腳本預設自動偵測網路，先用 `bash reinstall.sh plan` 核對結果。

<details>
<summary>系統需求與缺少套件時的安裝指令</summary>

- Linux amd64 BIOS／UEFI 或 arm64 UEFI，單一可寫磁碟 ≥4 GiB、512 位元組邏輯磁區。選一張乙太網卡。`/boot` 為一般 ext2/3/4 或 XFS。GRUB 必須載入 `custom.cfg`，支援 `next_entry` 且 `grubenv` 已存在並可寫。若已有自訂選單檔就停止。
- 不支援容器、Secure Boot、軟體 RAID、LVM、加密磁碟、橋接、綁定或 VLAN。`plan` 無法保證韌體、驅動與業者路由在重開機後可用。
- 需要 root、Bash 4.4+、GNU tar、xz、gzip、cpio、curl / wget、CA 憑證、gpgv、util-linux、GRUB 工具、公鑰用 ssh-keygen、密碼用 openssl。Debian／Ubuntu：

```bash
apt install bash iproute2 tar xz-utils gzip cpio curl wget ca-certificates gpgv util-linux grub-common grub2-common openssh-client openssl
```

不要為此更換開機載入程式。

| 模式 | 流程 | 記憶體 | `/boot` 可用空間 |
|---|---|---:|---:|
| `netboot`（預設） | Debian Installer＋preseed，自動分割 | 1 GiB | 128 MiB |
| `raw` | 將官方 generic `disk.raw` 暫存至記憶體，寫入後注入 NoCloud 與 SSH 設定 | 2 GiB | 1600 MiB |

兩種模式安裝時都要連網，RAW 首次開機也需要 APT。未來映像變大時需預留更多空間。程式用 Debian 簽署的 InRelease 驗證 SHA256SUMS 及核心、initrd，內含 Debian 12、13 自動簽署與 13 穩定版[公鑰](https://ftp-master.debian.org/keys.html)。雲端映像以 HTTPS 及同站 SHA512 核對，沒有獨立簽章。需要獨立核對時請搭配本機 `--image` 和可信來源的 `--sha512`。

</details>

### 1. 下載腳本

```bash
url=https://github.com/LangYa466/debian13-dd/releases/download/v0.5.0/reinstall.sh
curl -fsSLO "$url" || wget -O reinstall.sh "$url"
```

腳本會自動選取唯一的磁碟，多碟時停止。只想預覽可用 `bash reinstall.sh plan`。

### 2. 準備重裝 Debian 13

```bash
bash reinstall.sh debian 13
```

先核對畫面上的磁碟。**不再要求輸入清除確認。** 選一種 root 登入方式：

1. **密碼**：自動產生 16 碼，含大寫、小寫、數字及特殊字元。只顯示一次，請立即存好。
2. **SSH 公鑰**：貼上 `.pub` 檔的完整一行，停用密碼登入。不要貼私鑰。

腳本不會自動重開機。在選單按 `Ctrl+C` 可中止。

### 3. 重開機開始安裝

```bash
reboot
```

在業者主控台查看進度、核對新主機指紋，再用 `root` 登入 SSH（連接埠 22）。

## 取消重裝（限重開機前）

```bash
bash reinstall.sh reset
```

## 其他安裝方式

以下指令擇一取代第 2 步。

**中國大陸鏡像** · 若無法連 GitHub，先在其他電腦下載腳本再上傳。

```bash
bash reinstall.sh debian 13 --region cn
```

**RAW DD**（限 Debian 13 generic，也可用 `bash reinstall.sh debian --ci`） · 2 GiB RAM / 1600 MiB `/boot`

```bash
bash reinstall.sh dd
```

**SSH 公鑰** · 停用密碼登入。

```bash
bash reinstall.sh debian 13 --ssh-key ./admin.pub
```

<details>
<summary>固定 IPv4／IPv6、SSH 連接埠與所有參數</summary>

請替換範例位址。`plan` 只檢查不寫入，確認後把 `plan` 改成 `prepare`。

```bash
bash reinstall.sh plan --disk /dev/vda --mode raw --region cn --password --ssh-port 2222
bash reinstall.sh plan --disk /dev/sda --region global --key ./admin.pub \
  --interface ens3 --address 192.0.2.10/32 --gateway 198.51.100.1 --dns 1.1.1.1
bash reinstall.sh plan --disk /dev/nvme0n1 --key ./admin.pub \
  --address 2001:db8::10/128 --gateway fe80::1 --dns 2606:4700:4700::1111
```

**靜態雙棧**：請換成業者提供的位址、閘道與 DNS。純 IPv6 請省略整行 IPv4 設定，並使用 IPv6 可連線的鏡像。

```bash
bash reinstall.sh plan --ssh-key ./admin.pub \
  --address 192.0.2.10/32 --gateway 198.51.100.1 --dns 1.1.1.1 \
  --address 2001:db8::10/128 --gateway fe80::1 --dns 2606:4700:4700::1111
```

- `--region auto` 海外下載失敗時改試中國大陸，`cn`、`global` 限定區域。`--mirror HOST` 指定可信的 `/debian` 鏡像，不改雲端映像站。中國大陸預設南京大學、清華、中科大；雲端映像用南京大學、上海交大。安全更新用所選境內預設站或 deb.debian.org。`--mode raw --image FILE --sha512 HEX` 只接受相同架構的官方 Debian 13 generic `.tar.xz`。
- 跳過選單：`--password` 自動產生密碼，或 `--ssh-key FILE` 只用公鑰。可重複指定公鑰，不能與密碼並用。請先在防火牆放行 `--ssh-port`（預設 22）。
- 非互動安裝須提供公鑰和 `--confirm-erase DISK`。`/boot` 暫存密碼雜湊，請限制存取。
- 另有 `--hostname debian`、`--timezone UTC`、`--serial ttyS0|ttyAMA0|hvc0`。

腳本依 IPv4、IPv6 各自選擇 metric 最低的預設路由，以 MAC 配對同一張乙太網卡。讀取現有位址、前綴長度、閘道、上游 DNS 和 MTU。DHCP 與路由器公告（RA）會重新取得，不把租約寫成固定 IP。動態位址可能改變。

遇到不同出口網卡、同優先權路由、策略路由、位址來源衝突或缺少可用 DNS 時，偵測可能停止。請用 `--interface NAME` 指定單一網卡，並依下方範例手動設定。其他網卡、額外路由表及 VPN 不會移轉。重開機前請核對業者提供的設定。

`--address` 將該協定設為靜態，每個靜態協定提供一個 `--gateway`。指定靜態位址時，未列出的協定預設關閉，可用 `--ipv4 auto|dhcp|off`、`--ipv6 auto|ra|dhcp|off` 明確指定（DHCPv6 需要 RA 提供閘道）。`--dns IP` 取代偵測到的 DNS，可重複指定。`--mtu BYTES` 覆蓋網卡 MTU。

混合網路：DHCPv4 搭配固定 IPv6，或固定 IPv4 搭配 SLAAC。

```bash
bash reinstall.sh plan --ipv4 dhcp --address 2001:db8::10/128 --gateway fe80::1 --dns 1.1.1.1
bash reinstall.sh plan --ipv6 ra --address 192.0.2.10/32 --gateway 198.51.100.1 --dns 1.1.1.1
```

</details>

<details>
<summary>安裝驗證與救援</summary>

`plan` 不下載、不寫入、不測試開機。分割前會再比對磁碟名稱、容量及前 1 MiB 指紋。GRUB 失敗時選回舊系統或用救援媒體；已覆寫則從備份還原。RAW 首次 APT 失敗時修正 DNS 或鏡像，重啟 `debian13-dd.service`（每 60 秒自動重試）。

```sh
test -f /var/lib/debian13-dd.ready
command -v wget sudo curl
infocmp -x xterm-ghostty
journalctl -u debian13-dd.service
```

</details>

<details>
<summary>建置與測試</summary>

Ghostty 為 `ncurses-term` 系統級 terminfo，不裝圖形介面、不強制改 `TERM`。`make build` 產生 `dist/reinstall.sh`。`make test` 需要 ShellCheck、cpio、GNU tar、xz、GRUB script-check / editenv。

在 amd64 Linux 主機安裝 `qemu-system-arm` 和 `qemu-efi-aarch64`（Debian 套件名）。韌體不在 `/usr/share/AAVMF` 時請設定 `AAVMF_DIR`。

```bash
make build
bash tests/vm.sh /tmp/dd-net netboot 2222 arm64
bash tests/vm.sh /tmp/dd-raw raw 2223 arm64
```

每台 VM 各開一個終端。測 x86 時把 `arm64` 換成 `amd64`。Netboot 用 DHCP，測試私鑰在 `/tmp/dd-net/key`；RAW 用 `/32`，測試密碼在 `/tmp/dd-raw/password`。以 root 連線至本機的 2222 或 2223 埠。請使用新目錄，關機後清除。QEMU 測試不涵蓋實體韌體或業者特殊網路。

靜態網路測試需 QEMU 7.2 以上、支援 `--map-host-loopback` 的 `passt`，以及各協定可用的主機 DNS 和網路。驗證 RAW 另需 `sshpass`。等客體首次開機完成後，在另一個終端執行對應的 `verify-vm.sh`，逐一檢查 SSH、位址、路由、預裝工具和 HTTPS。

```bash
bash tests/vm.sh /tmp/dd-v6 netboot 2224 amd64 ipv6
bash tests/verify-vm.sh /tmp/dd-v6 2224 ipv6

bash tests/vm.sh /tmp/dd-dual raw 2225 arm64 dual
bash tests/verify-vm.sh /tmp/dd-dual 2225 dual
```

</details>

## 致謝

感謝以下兩個專案的維護者與貢獻者，為 debian13-dd 的設計提供靈感：

- [bohanwood/debi](https://github.com/bohanwood/debi) — 透過 GRUB 啟動 Debian 安裝程式，並以 preseed 自動完成安裝。
- [bin456789/reinstall](https://github.com/bin456789/reinstall) — RAW 映像部署與 VPS 網路設定，尤其是 `/32` 和 `/128` 路由的處理方式。
