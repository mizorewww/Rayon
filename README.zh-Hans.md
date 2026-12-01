<p align="center">
  <img src="./Resources/Icon.png" width="128" height="128" alt="Rayon 应用图标">
</p>

# Rayon

[English](./README.md) · **简体中文** · [繁體中文](./README.zh-Hant.md)

为管理 Linux 和 macOS 服务器而生的原生 macOS 应用：基于 [Ghostty](https://ghostty.org)
的 SSH 终端、SFTP 文件传输、代码编辑、实时资源监控与远程桌面，每台服务器并排可用。

[![License](https://img.shields.io/badge/license-MIT-blue)](./LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2015%2B-lightgrey)
![Swift](https://img.shields.io/badge/Swift-6.2-orange)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./Resources/Screenshots/home-dark.jpg">
  <img alt="macOS 上的 Rayon 主界面，在半透明桌面材质上展示快速连接与侧边栏。" src="./Resources/Screenshots/home-light.jpg">
</picture>

## 安装

```sh
brew install --cask mizorewww/tap/rayon          # 稳定版
brew install --cask mizorewww/tap/rayon@nightly  # Nightly 预览版
```

需要 macOS 15 或更高版本。通用二进制，已签名并经过公证；也可以在
[Releases](https://github.com/mizorewww/Rayon/releases) 下载磁盘映像。

## 功能

- **每台服务器集成终端、文件、编辑器、监控与远程桌面**，工具栏一键切换。
- **原生 Ghostty 终端**：GPU 渲染、600+ 主题、半透明背景与可视化设置（[Ghostty 配置覆盖说明](Foundation/RayonTerminal/CONFIGURATION.md)）。
- **快速连接、ProxyJump 与 Cloudflare Access**：支持 `user@host:port`、服务器名称或完整 `ssh` 命令，直连 Cloudflare Tunnel 主机无需安装 `cloudflared`。
- **无 Agent 服务器监控**：支持 Linux 与 macOS 的 CPU、内存、磁盘、网络和 NVIDIA GPU，并提供菜单栏监控。
- **远程桌面**：内置 VNC 与 UU 远程支持。
- **共享身份、批量代码片段、端口转发、文件夹分组**及可选 **iCloud 同步**。
- **iPhone 与 iPad 版**共享同一套终端、数据与设置，可从源码构建。

## 从源码构建

需要 Xcode 26 或更高版本（Swift 6.2）。

```sh
git clone https://github.com/mizorewww/Rayon.git
cd Rayon
bash Workflow/Scripts/install-macos.sh   # Release 构建并安装到 /Applications
```

也可以打开 `App.xcworkspace`，选择 Mac 或 iOS 18+ 目标运行 **Rayon** scheme。
iCloud 同步签名说明见 [docs/icloud-sync.md](docs/icloud-sync.md)。

## 参与贡献

欢迎在 [issues](https://github.com/mizorewww/Rayon/issues) 提交反馈或发起 Pull Request，提交前请先运行测试：

```sh
make test
```

## 许可证

[MIT](./LICENSE)。第三方许可证见 [Resources/LICENSE](./Resources/LICENSE)。
