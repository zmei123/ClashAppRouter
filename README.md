# ClashAppRouter

一款轻量级 **macOS 原生 SwiftUI 按应用独立代理分流工具**，直接复用本机已有的 Clash / Mihomo 订阅与内核，让你无需开启全局代理，即可为每个桌面应用或 CLI 命令行工具绑定指定国家/地区节点（非常适合同时使用多个不同国家/地区 AI 账号的场景）。

## 核心特性

- **按应用 / 进程精准分流**：支持 `.app` 应用目录（通过 `PROCESS-PATH-REGEX` 完整覆盖 Electron / Chromium Helper 子进程）、精确可执行文件路径与 CLI 进程名（`PROCESS-NAME`）。
- **每应用独立策略组（毫秒级切换）**：为每个托管应用生成专属 `AppRouter::<id>` 策略组，切换地区节点无需重载整个 Clash，仅断开该应用旧连接，不影响电脑其他软件联网。
- **断网保护（Kill Switch）**：当订阅更新导致绑定节点下线或改名时，自动将该应用切为 `REJECT` 阻断联网并弹出提醒，严防 IP 突变导致账号风控/封号。
- **多订阅读取 & 跨订阅选节点**：自动读取 Clash 中已有的全部订阅与流量进度，支持一键在线刷新远程订阅，并可将非当前激活订阅里的节点自动注入配置，实现多订阅混用。
- **本机回环 & 局域网直连保护**：前置 `127.0.0.0/8`、`::1/128`、`localhost`、`*.local` 与内网网段直连规则，保证 OAuth 本地回调与本地开发服务不受影响。
- **原生菜单栏 + 主窗口**：顶部菜单栏快捷面板（左键切节点/开关，右键快捷菜单），关闭主窗口后自动驻留后台，点击 Dock 图标随时重新弹出。
- **一键无损还原**：修改配置前自动按目录备份原始文件，随时可一键清除注入区块并还原 Clash 原始配置。

## 支持的 Clash 客户端

| Clash 客户端 | 控制协议 | 订阅/节点读取 | 分流规则模式 |
| :--- | :--- | :--- | :--- |
| **Clash Verge Rev** | Unix Socket / HTTP | `profiles.yaml` + 远程刷新 + 跨订阅注入 | Meta (`PROCESS-PATH-REGEX`) + `Script.js` 持久化 |
| **Mihomo Party** | Unix Socket / HTTP + Secret | `profile.yaml` + `profiles/*.yaml` + 远程刷新 | Meta (`PROCESS-PATH-REGEX`) |
| **Sparkle** | Unix Socket / HTTP + Secret | `profile.yaml` + `profiles/*.yaml` + 远程刷新 | Meta (`PROCESS-PATH-REGEX`) |
| **ClashX Meta** | HTTP Controller + Secret | 自动扫描 `~/.config/clash/*.yaml` | Meta (`PROCESS-PATH-REGEX`) |
| **ClashX Pro / ClashX** | HTTP Controller + Secret | 自动扫描 `~/.config/clash/*.yaml` | 自动识别非 Meta 旧内核并降级为 `PROCESS-NAME` |
| **FlClash** | Unix Socket / HTTP + Secret | 扫描 `profiles/*.yaml` 与活跃配置 | Meta (`PROCESS-PATH-REGEX`) |
| **自定义 Clash / Mihomo** | 任意 Unix Socket 或 HTTP + Secret | 自定义活跃 YAML 与订阅目录 | 自动探测内核能力 |

## 本地构建与打包

环境要求：macOS 13+，Apple Command Line Tools（Swift 5.9+）。

```zsh
# 1. 运行单元测试
DEVELOPER_DIR=/Library/Developer/CommandLineTools \
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
swift test

# 2. 构建并签名 ClashAppRouter.app（含自动生成 AppIcon.icns）
./scripts/build_app.sh

# 3. 打包 .dmg 与 .pkg 安装包（输出到 dist/）
./scripts/build_installer.sh
```

## 使用前提

1. Clash 客户端保持在后台运行，代理模式设为 **规则（Rule）** 模式（不要选全局）。
2. 建议开启 **TUN 模式**，以确保 Electron 应用与终端 CLI 流量均能被准确识别进程路径。
