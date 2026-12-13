# debian13-dd

[English](README.md) · [简体中文](README.zh-CN.md) · [下載](https://github.com/LangYa466/debian13-dd/releases) · [CI](https://github.com/LangYa466/debian13-dd/actions)

從現有 Linux 伺服器重裝 Debian 13（Trixie）。單檔 Bash 程式設定 GRUB 2 下次開機，傳到 VPS 後不必連 GitHub。參考 [debi](https://github.com/bohanwood/debi) 與 [reinstall](https://github.com/bin456789/reinstall) 的設計，獨立實作。

> **實驗版。`prepare` 後下次開機會清除指定磁碟的所有分割區。** 先異機備份、確認救援主控台可用，再用拋棄式 VM 試裝。開始分割後無法撤銷，也不是安全抹除工具。

## 需求

- Linux amd64 BIOS／UEFI 或 arm64 UEFI，單一可寫磁碟 ≥4 GiB、512 位元組邏輯磁區。選一張乙太網卡。`/boot` 為一般 ext2/3/4 或 XFS。GRUB 必須載入 `custom.cfg`，支援 `next_entry` 且 `grubenv` 可寫。若已有自訂選單檔就停止。
- 不支援容器、Secure Boot、軟體 RAID、LVM、加密磁碟、橋接、綁定或 VLAN。`plan` 無法保證韌體、驅動與業者路由在重開機後可用。
- 需要 root、Bash 4.4+、GNU tar、xz、gzip、cpio、curl / wget、CA 憑證、gpgv、util-linux、GRUB 工具、公鑰用 ssh-keygen、密碼用 openssl。Debian／Ubuntu：`apt install bash tar xz-utils gzip cpio curl wget ca-certificates gpgv util-linux grub-common grub2-common openssh-client openssl`。不要為此更換開機載入程式。

| 模式 | 流程 | 記憶體 | `/boot` 可用空間 |
|---|---|---:|---:|
| `netboot`（預設） | Debian Installer＋preseed，自動分割 | 1 GiB | 128 MiB |
| `raw` | 將官方 generic `disk.raw` 暫存至記憶體，寫入後注入 NoCloud 與 SSH 設定 | 2 GiB | 1600 MiB |

兩種模式安裝時都要連網，RAW 首次開機也需要 APT。未來映像變大時需預留更多空間。程式用 Debian 簽署的 InRelease 驗證 SHA256SUMS 及核心、initrd，內含 Debian 12、13 自動簽署與 13 穩定版[公鑰](https://ftp-master.debian.org/keys.html)。雲端映像以 HTTPS 及同站 SHA512 核對，沒有獨立簽章。需要獨立核對時請搭配本機 `--image` 和可信來源的 `--sha512`。

## 安裝

1. 在可信任的電腦下載。若 VPS 無法連 GitHub，將兩個檔案一起上傳，在執行前核對發行檔摘要。

```sh
base=https://github.com/LangYa466/debian13-dd/releases/latest/download
curl -fSLO "$base/debian13-dd.sh" || wget "$base/debian13-dd.sh"
curl -fSLO "$base/SHA256SUMS" || wget "$base/SHA256SUMS"
sha256sum -c SHA256SUMS
chmod +x debian13-dd.sh
```

2. 先看 `lsblk`、`ip route`。替換範例磁碟、公鑰。只有業者支援時才使用預設 DHCP／SLAAC。`prepare` 要帶相同參數。

```sh
sudo ./debian13-dd.sh plan --disk /dev/vda --key ./admin.pub
sudo ./debian13-dd.sh prepare --disk /dev/vda --key ./admin.pub
```

3. 核對後輸入 `ERASE /dev/vda`。程式不會自行重開機。**重開機前**可用 `sudo ./debian13-dd.sh cancel` 取消；要安裝才手動重開機。從業者主控台觀察進度並確認新 SSH 主機指紋，再用 `root` 登入。

### 唯讀範例

```sh
sudo ./debian13-dd.sh plan --disk /dev/vda --mode raw --region cn --password --port 2222
sudo ./debian13-dd.sh plan --disk /dev/sda --region global --key ./admin.pub \
  --interface ens3 --address 192.0.2.10/32 --gateway 198.51.100.1 --dns 1.1.1.1
sudo ./debian13-dd.sh plan --disk /dev/nvme0n1 --key ./admin.pub \
  --address 2001:db8::10/128 --gateway fe80::1 --dns 2606:4700:4700::1111
```

- `--region auto` 海外下載失敗時改試中國大陸，`cn`、`global` 限定區域。`--mirror HOST` 指定可信的 `/debian` 鏡像，不改雲端映像站。中國大陸預設南京大學、清華、中科大；雲端映像用南京大學、上海交大。安全更新用所選境內預設站或 deb.debian.org。`--mode raw --image FILE --sha512 HEX` 只接受相同架構的官方 Debian 13 generic `.tar.xz`。
- `--key FILE` 可重複，一檔一把公鑰；僅指定公鑰就關閉密碼登入。`--password` 在 `prepare` 互動輸入兩次（12–127 位元組），可與公鑰並用。無預設密碼。`/boot` 暫存密碼雜湊，請限制存取。先在防火牆放行 `--port`（預設 22）。
- `--interface NAME` 依 MAC 配對。靜態網路需要 CIDR、每個位址族一個閘道、可達的 DNS。雙棧重複傳入 `--address`、`--gateway`、`--dns`。靜態模式不自動設定未指定的位址族。另有 `--hostname debian`、`--timezone UTC`、`--serial ttyS0|ttyAMA0|hvc0`。自動化可用 `--confirm-erase DISK` 代替手動確認，請慎用。

## 驗證與救援

`plan` 不下載、不寫入、不測試開機。分割前會再比對磁碟名稱、容量及前 1 MiB 指紋。GRUB 失敗時選回舊系統或用救援媒體；已覆寫則從備份還原。RAW 首次 APT 失敗時修正 DNS 或鏡像，重啟 `debian13-dd.service`（每 60 秒自動重試）。

```sh
test -f /var/lib/debian13-dd.ready
command -v wget sudo curl
infocmp -x xterm-ghostty
journalctl -u debian13-dd.service
```

Ghostty 為 `ncurses-term` 系統級 terminfo，不裝圖形介面、不強制改 `TERM`。`make build` 產生 `dist/debian13-dd.sh`。`make test` 需要 ShellCheck、cpio、GNU tar、xz、GRUB script-check。`bash tests/vm.sh /tmp/dd-lab netboot 2222` 建立隔離的 QEMU amd64 測試機；改用 `bash tests/vm.sh /tmp/dd-raw raw 2223` 測 `/32`。新目錄含私密金鑰與紀錄，驗證完關閉 VM。arm64、業者特殊網路與韌體組合請先自行實測。

## 致謝

感謝以下兩個專案的維護者與貢獻者，為 debian13-dd 的設計提供靈感：

- [bohanwood/debi](https://github.com/bohanwood/debi) — 透過 GRUB 啟動 Debian 安裝程式，並以 preseed 自動完成安裝。
- [bin456789/reinstall](https://github.com/bin456789/reinstall) — RAW 映像部署與 VPS 網路設定，尤其是 `/32` 和 `/128` 路由的處理方式。
