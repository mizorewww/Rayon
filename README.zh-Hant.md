<p align="center">
  <img src="./Resources/Icon.png" width="128" height="128" alt="Rayon 應用程式圖示">
</p>

# Rayon

[English](./README.md) · [简体中文](./README.zh-Hans.md) · **繁體中文**

專為管理 Linux 和 macOS 伺服器打造的原生 macOS App：以 [Ghostty](https://ghostty.org)
為基礎的 SSH 終端機、SFTP 檔案傳輸、程式碼編輯、即時資源監控與遠端桌面，每台伺服器並排可用。

[![License](https://img.shields.io/badge/license-MIT-blue)](./LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2015%2B-lightgrey)
![Swift](https://img.shields.io/badge/Swift-6.2-orange)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./Resources/Screenshots/home-dark.jpg">
  <img alt="macOS 上的 Rayon 主畫面，在半透明桌面材質上展示快速連線與側邊欄。" src="./Resources/Screenshots/home-light.jpg">
</picture>

## 安裝

```sh
brew install --cask mizorewww/tap/rayon          # 穩定版
brew install --cask mizorewww/tap/rayon@nightly  # Nightly 預覽版
```

需要 macOS 15 或以上版本。通用二進位檔，已簽署並通過公證；也可以到
[Releases](https://github.com/mizorewww/Rayon/releases) 下載磁碟映像檔。

## 功能

- **每台伺服器整合終端機、檔案、編輯器、監控與遠端桌面**，工具列一鍵切換。
- **原生 Ghostty 終端機**：GPU 繪製、600+ 主題、半透明背景與視覺化設定（[Ghostty 設定支援範圍](Foundation/RayonTerminal/CONFIGURATION.md)）。
- **快速連線、ProxyJump 與 Cloudflare Access**：支援 `user@host:port`、伺服器名稱或完整 `ssh` 指令，直連 Cloudflare Tunnel 主機不需安裝 `cloudflared`。
- **免安裝 Agent 伺服器監控**：支援 Linux 與 macOS 的 CPU、記憶體、磁碟、網路和 NVIDIA GPU，並提供選單列監控。
- **遠端桌面**：內建 VNC 與 UU 遠端支援。
- **共用身分、批次程式碼片段、連接埠轉送、資料夾分組**與可選 **iCloud 同步**。
- **iPhone 與 iPad 版**共用同一套終端機、資料與設定，可從原始碼建置。

## 從原始碼建置

需要 Xcode 26 或以上版本（Swift 6.2）。

```sh
git clone https://github.com/mizorewww/Rayon.git
cd Rayon
bash Workflow/Scripts/install-macos.sh   # Release 建置並安裝到 /Applications
```

也可以開啟 `App.xcworkspace`，選擇 Mac 或 iOS 18+ 目標執行 **Rayon** scheme。
iCloud 同步簽署說明請見 [docs/icloud-sync.md](docs/icloud-sync.md)。

## 參與貢獻

歡迎到 [issues](https://github.com/mizorewww/Rayon/issues) 回報問題或送出 Pull Request，送出前請先執行測試：

```sh
make test
```

## 授權

[MIT](./LICENSE)。第三方授權請見 [Resources/LICENSE](./Resources/LICENSE)。
