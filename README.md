# ClashAppRouter

[![Latest Release](https://img.shields.io/github/v/release/zmei123/ClashAppRouter?style=flat-square&label=Release)](https://github.com/zmei123/ClashAppRouter/releases/latest)
[![Platform](https://img.shields.io/badge/macOS-13%2B%20Apple%20Silicon-0A84FF?style=flat-square)](https://github.com/zmei123/ClashAppRouter/releases/latest)

一款轻量级 **macOS 原生 SwiftUI 按应用独立代理分流工具**，直接复用本机已有的 Clash / Mihomo 订阅与内核，让你无需开启全局代理，即可为每个桌面应用或 CLI 命令行工具绑定指定国家/地区节点（非常适合同时使用多个不同国家/地区 AI 账号的场景）。

## 下载与安装

前往 **[GitHub Releases 最新版本页面](https://github.com/zmei123/ClashAppRouter/releases/latest)** 下载预编译好的 macOS 安装包（也可查看 [全部历史版本](https://github.com/zmei123/ClashAppRouter/releases)）：

- **DMG 安装包（推荐）**：下载 `ClashAppRouter-x.y.z-arm64.dmg`，双击打开后将 `ClashAppRouter.app` 拖入 `Applications` 文件夹即可。
- **PKG 安装包**：下载 `ClashAppRouter-x.y.z-arm64.pkg`，双击按安装向导一步步安装到 `/Applications`。

> **首次打开说明**：由于开源自签名应用未经过 Apple 公证，首次打开如遇到 macOS 安全提示，可右键点击应用选择「打开」，或在终端运行：
> ```zsh
> xattr -cr /Applications/ClashAppRouter.app
> ```

## 核心特性

- **按应用 / 进程精准分流**：支持 `.app` 应用目录（通过 `PROCESS-PATH-REGEX` 完整覆盖 Electron / Chromium Helper 子进程）、精确可执行文件路径与 CLI 进程名（`PROCESS-NAME`）。
- **每应用独立策略组（毫秒级切换）**：为每个托管应用生成专属 `AppRouter::<id>` 策略组，切换地区节点无需重载整个 Clash，仅断开该应用旧连接，不影响电脑其他软件联网。
- **断网保护（Kill Switch）**：当订阅更新导致绑定节点下线或改名时，自动将该应用切为 `REJECT` 阻断联网并弹出提醒，严防 IP 突变导致账号风控/封号。
- **订阅管理 & 实时节点测速**：自动读取 Clash 中的本地订阅与流量进度，支持一键在线刷新远程订阅和全节点并发测速（应用分流使用 Clash 当前激活订阅中的节点，暂不支持跨订阅混用；如需切换订阅请直接在 Clash 客户端中切换）。
- **本机回环 & 局域网直连保护**：前置 `127.0.0.0/8`、`::1/128`、`localhost`、`*.local` 与内网网段直连规则，保证 OAuth 本地回调与本地开发服务不受影响。
- **原生菜单栏 + 主窗口**：顶部菜单栏快捷面板（左键切节点/开关，右键快捷菜单），关闭主窗口后自动驻留后台，点击 Dock 图标随时重新弹出。
- **一键无损还原**：修改配置前自动按目录备份原始文件，随时可一键清除注入区块并还原 Clash 原始配置。

## 支持的 Clash 客户端

| Clash 客户端 | 控制协议 | 订阅/节点读取 | 分流规则模式 |
| :--- | :--- | :--- | :--- |
| **Clash Verge Rev** | Unix Socket / HTTP | `profiles.yaml` + 远程刷新 | Meta (`PROCESS-PATH-REGEX`) + `Script.js` 持久化 |
| **Mihomo Party** | Unix Socket / HTTP + Secret | `profile.yaml` + `profiles/*.yaml` + 远程刷新 | Meta (`PROCESS-PATH-REGEX`) |
| **Sparkle** | Unix Socket / HTTP + Secret | `profile.yaml` + `profiles/*.yaml` + 远程刷新 | Meta (`PROCESS-PATH-REGEX`) |
| **ClashX Meta** | HTTP Controller + Secret | 自动扫描 `~/.config/clash/*.yaml` | Meta (`PROCESS-PATH-REGEX`) |
| **ClashX Pro / ClashX** | HTTP Controller + Secret | 自动扫描 `~/.config/clash/*.yaml` | 自动识别非 Meta 旧内核并降级为 `PROCESS-NAME` |
| **FlClash** | Unix Socket / HTTP + Secret | 扫描 `profiles/*.yaml` 与活跃配置 | Meta (`PROCESS-PATH-REGEX`) |
| **自定义 Clash / Mihomo** | 任意 Unix Socket 或 HTTP + Secret | 自定义活跃 YAML 与订阅目录 | 自动探测内核能力 |

## 本地构建与打包

环境要求：macOS 13+，Apple Command Line Tools / Xcode（Swift 5.9+）。

```zsh
# 1. 运行单元测试
swift test

# 2. 构建并签名 ClashAppRouter.app（含自动生成 AppIcon.icns）
./scripts/build_app.sh

# 3. 打包 .dmg 与 .pkg 安装包（输出到 dist/）
./scripts/build_installer.sh
```

## 使用前提

1. Clash 客户端保持在后台运行，代理模式设为 **规则（Rule）** 模式（不要选全局）。
2. 建议开启 **TUN 模式**，以确保 Electron 应用与终端 CLI 流量均能被准确识别进程路径。
