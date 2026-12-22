# Sonara

<img src="apps/desktop/assets/app_icon.png" alt="Sonara" width="96" />

> **上游原仓库 / Upstream Repositories**：基于 [qier222/YesPlayMusic](https://github.com/qier222/YesPlayMusic)（`v3.1.1`，最后一个 Flutter 稳定版）与 [zhuzhengjundev/JMusic](https://github.com/zhuzhengjundev/JMusic)（`v3.1.2`）构建，原项目版权归原作者所有。  
> Built on [qier222/YesPlayMusic](https://github.com/qier222/YesPlayMusic) (`v3.1.1`, last Flutter release) and [zhuzhengjundev/JMusic](https://github.com/zhuzhengjundev/JMusic) (`v3.1.2`). All credit for the base players belongs to the original authors.

跨设备 **Connect 无感接力** + **`.ypmtheme` 外观主题引擎** 增强版音乐播放器（Flutter 双端/三端同构 Monorepo，GPL-3.0）。  
A cross-device **Connect** & **`.ypmtheme` Theme Engine** music player monorepo built on Flutter (GPL-3.0).

<p align="center">
  <a href="#简体中文">简体中文</a> · <a href="#english">English</a> · <a href="https://github.com/Sw1m813/music-player-next/releases">Releases</a> · <a href="./CHANGELOG.md">Changelog</a> · <a href="./yesplaymusic_jmusic_fork.md">Roadmap (v2.2)</a>
</p>

<p align="center">
  <img alt="License: GPL-3.0" src="https://img.shields.io/badge/license-GPL--3.0-blue.svg" />
  <img alt="Flutter 3.50.1" src="https://img.shields.io/badge/Flutter-3.50.1-02569B.svg?logo=flutter&logoColor=white" />
  <img alt="Dart 3.14.0" src="https://img.shields.io/badge/Dart-3.14.0-0175C2.svg?logo=dart&logoColor=white" />
  <img alt="Latest Pre-release" src="https://img.shields.io/badge/pre--release-v1.2.0--rc.2-orange.svg" />
</p>

---

## 简体中文

> **名称变更**：MusicPlayerNext 现已更名为 **Sonara**。下方列出的历史测试包仍使用旧文件名。
> **最新测试版**：[`v1.2.0-rc.2`](https://github.com/Sw1m813/music-player-next/releases/tag/v1.2.0-rc.2)（隐藏/最小化彻底停绘与停采、`audio_tap.c` 线程安全、任务栏软件 D2D1 自动恢复、`player.json` 降频至 15s + `.tmp` 清理、IPC/Analytics 修复及硬编码中文彻底清零）。

### 核心特性

- **跨设备 Connect（对标 Spotify Connect + AirPlay PIN 体验）**
  - **零配置局域网自动发现**：专用 UDP `37422` 端口多网卡子网广播 + 全局广播 + `5353` mDNS 兜底（避开 Windows `dnscache` 冲突），自动过滤 Clash/Mihomo/`wintun`/WSL/`vgate`/Fake-IP/IPv6 ULA（如 `fdfd::`）虚拟网卡干扰。
  - **一次配对，永久记住**：首次点击附近设备名，对端屏幕自动弹出大字号 6 位 PIN 码卡片（`POST /pair/request`，限流且永不回传 PIN 明文）；输满 6 位自动配对并双向保存，后续同局域网打开即自动静默重连并刷新 DHCP IP。
  - **端到端加密与钉扎**：基于 `pointycastle` 的自签 RSA-2048 TLS（`wss://` + `https://`）、常量时间 SHA-256 证书指纹钉扎与 Bearer Token 鉴权。
  - **三级接力与无损串流**：
    - **L1** 同插件音源直调（优先）
    - **L2** 跨音源模糊搜索匹配
    - **L3** 本地无损音频 HTTP `Range 206` 分块直传（经 `127.0.0.1` 回环 TLS 代理喂给 `libmpv`），含只读封面与时间戳 LRC 歌词代理
  - **原生平台增强**：Android 集成 `WifiManager.MulticastLock` 组播锁、`MediaSession` `VolumeProvider`（侧边物理音量键遥控对端音量）与 `mobile_scanner` 相机扫码；Windows 安装包支持**自动检测原地覆盖升级**与 **`profile=any` 防火墙自动放行/卸载清理**。
  - **跨网与高级工具**：二维码、配对串（`ypmconnect://`）、手动 IP/IPv6/Tailscale 直连、回环自测与最近 50 条信令诊断日志均收纳于「设置 → Connect」。
- **`.ypmtheme` 外观与主题插件引擎（P0–P2）**
  - 声明式 `.ypmtheme`（ZIP）包格式，后台静态 `Isolate.run` 安全解包（防路径穿越、Zip Bomb 上限保护、WCAG 2.1 对比度警告）。
  - 支持独立 **UI 字体** 与 **歌词字体** 多字重动态加载（`FontLoader`）。
  - 完整样式定制：明/暗色令牌、毛玻璃模糊与透明度、全局圆角、封面圆角、歌词对齐/字号/行距/译文缩放/非当前行模糊、紧凑列表密度、可折叠侧边栏与 P2 封面动态取色。
  - 内置 2 套 SIL OFL 示范主题：**Minimal Glass**（暗色毛玻璃）与 **Warm Paper**（暖色浅主题 + 紧凑列表）。
  - 崩溃防砖保护：`applying.lock` 首帧哨兵 + `YPM_SAFE_THEME=1` 安全模式自动回退 + 一键恢复默认外观。
- **插件生态、低功耗与实用增强**
  - **QuickJS 插件向后兼容**：严格保留 `v3.1` 插件 API（`appVersion` 保持 `3.1.1`/`3.1.2`），并增量兼容 `v3.2` 的 `followedArtists` 双模式回退、`AudioStream.expiresAt` 续期/截断重试与独立歌词插件来源选择。
  - **低功耗与体验增强**：Connect 插值按需启停、UDP 发现后台自适应退避（`3s` ↔ `25s`）、后台暂停高斯模糊与图片缓存上限；支持**按本地顶层文件夹听歌**、**Windows 单实例托盘唤醒**与 **Android 应用内更新下载安装**。
  - **升级说明**：Android、macOS 和 Linux 的应用标识为 `com.sw1m813.sonara`。Android 将作为新应用安装，不会自动迁移旧版私有数据。桌面端优先使用 `Sonara` 目录，若仅有 `MusicPlayerNext` 目录则沿用。Windows 安装器保留原 `AppId`。

### 下载与安装

前往 [Releases](https://github.com/Sw1m813/music-player-next/releases/tag/v1.2.0-rc.2) 下载对应安装包：

- **Windows (x64)**：`MusicPlayerNext-1.2.0-rc.2-windows-x64-setup.exe`
  - 首次运行完整安装；后续升级运行会自动跳过许可/目录/任务页直接原地覆盖升级，保留全部设置、已配对设备与主题。
  - 自动添加 Windows 防火墙入站放行规则（`profile=any`：TCP `37421`、UDP `37422`、UDP `5353`），卸载时自动清理。
- **Android (arm64-v8a)**：`MusicPlayerNext-android-arm64.apk`
  - 可与原版 JMusic 共存安装。*注：当前 Pre-release 测试包暂使用本地 debug key 签名，正式版将切换独立 release keystore。*
- 建议下载后对照附件 `SHA256SUMS.txt` 校验文件完整性。

### 仓库结构

```text
├── packages/ypm_extensions_core/   # 共享纯 Dart 核心包（Connect 协议/TLS/发现 + Theme Engine，GPL-3.0）
├── apps/desktop/                   # 桌面端（基于 YesPlayMusic v3.1.1 Flutter 基线，含 macOS 工程目录）
├── apps/android/                   # Android 端（基于 JMusic v3.1.2 基线）
├── docs/                           # 架构审计与真机验收清单
├── .github/workflows/ci.yml        # CI 工作流（core / desktop / desktop-macos / android / compliance）
├── CHANGELOG.md                    # 版本变更记录
├── PATCHES.md                      # 相对 upstream-ref 修改的上游原文件清单
└── yesplaymusic_jmusic_fork.md     # 完整架构规划与 v1.1.0 路线图（v2.2）
```

### 本地构建与测试

环境要求：**Flutter `3.50.1`**、**Dart `3.14.0`**、Android 构建需 **JDK 17** 与 **Android SDK 36**，Windows 安装包需 **VS 2022 C++ Build Tools** 与 **Inno Setup 6**。

```bash
# 1. 共享核心包（纯 Dart）
cd packages/ypm_extensions_core
dart pub get && dart analyze && dart test

# 2. Windows 桌面端
cd apps/desktop
flutter pub get && flutter analyze
flutter test test/extensions
flutter build windows --release

# 3. Android 端
cd apps/android
flutter pub get && flutter analyze
flutter test test/extensions
flutter build apk --release
```

### 与上游项目的关系 & 架构定案

本项目基于 [qier222/YesPlayMusic](https://github.com/qier222/YesPlayMusic)（`v3.1.1`，最后一个 Flutter 稳定版）与 [zhuzhengjundev/JMusic](https://github.com/zhuzhengjundev/JMusic)（`v3.1.2`）的冻结快照进行二次开发，原版核心架构、基础界面与 QuickJS 插件沙箱均归原作者及贡献者所有。

> **为什么不跟进上游 `v3.2.0` 的 Go/MyGo 重写？**  
> 上游 `v3.2.0` 已将桌面端重写为 Go + `egoist/mygo`（仅桌面端），而 Android 端 `JMusic` 仍为 Flutter；同时上游明确声明插件 JS API 保持不变。本项目定案**坚守 Flutter 三端同构架构**（Windows / 未来 macOS / Android 共享 `ypm_extensions_core`），避免双语言双套维护，详见 [yesplaymusic_jmusic_fork.md](./yesplaymusic_jmusic_fork.md#10-v110-升级规划与架构定案2026-12-20)。

### 已交付（`v1.1.0-rc.1`）

- [x] **Phase A — 低功耗与能效优化**：Connect 500ms 插值按需启停、UDP 发现后台自适应退避（`3s` ↔ `25s`）、最小化/后台冻结模糊与图片缓存上限。
- [x] **Phase B — macOS 原生与 CI**：补齐 macOS 15+ 局域网权限（`NSLocalNetworkUsageDescription` / `NSBonjourServices` / `network.server`）、Bundle ID 隔离、`macos-latest` CI 自动构建。
- [x] **Phase C — 上游 `v3.2.0` 插件增量兼容**：在严禁破坏 3.1 API 的前提下，增量兼容 `followedArtists` 双模式回退、`AudioStream.expiresAt` 自动续期与截断重试、独立歌词插件选择。
- [x] **实用增强**：按本地顶层文件夹听歌（顺序/随机）、Windows 单实例防多开与托盘唤醒、Android 应用内 GitHub Release APK 更新安装。

### 分支说明

- `upstream-ref`：干净的上游基线快照（`YesPlayMusic v3.1.1` + `JMusic v3.1.2`），仅用于 `git diff` 对照。
- `feat/connect-and-theme`：日常功能开发分支。
- `main`：稳定主线分支（已通过 SSH 签名合入）。

---

## English

> **New name**: MusicPlayerNext is now **Sonara**. Historical downloads below retain their original filenames.
> **Latest Pre-release**: [`v1.1.0-rc.3`](https://github.com/Sw1m813/music-player-next/releases/tag/v1.1.0-rc.3) — fixes shuffle Connect handoff corruption plus 7 hidden Connect/queue/media-key bugs.

### Features

- **Cross-Device Connect (Spotify Connect + AirPlay PIN Experience)**
  - **Zero-config LAN discovery**: Dedicated UDP port `37422` multi-NIC subnet directed broadcast + global broadcast + `5353` mDNS fallback (avoids Windows `dnscache` conflicts). Filters out virtual adapters and unreachable addresses (Clash/Mihomo/`wintun`/WSL/`vgate`, Fake-IP `198.18.0.0/15`, IPv6 ULA such as `fdfd::`).
  - **Pair once, remember forever**: Tapping a nearby device name pops a large 6-digit PIN card on the peer (`POST /pair/request`, rate-limited, PIN never leaked in HTTP responses). Both devices remember each other permanently and silently auto-reconnect on the LAN (with automatic DHCP IP refresh).
  - **Pinned TLS security**: Self-signed RSA-2048 TLS (`wss://` + `https://`) via `pointycastle`, constant-time SHA-256 certificate fingerprint pinning, and Bearer token authentication.
  - **3-Tier Track Handoff & Lossless Streaming**:
    - **L1**: Direct plugin-source handoff (preferred)
    - **L2**: Cross-source fuzzy metadata matching
    - **L3**: Uncompressed local HTTP `Range 206` streaming (via `127.0.0.1` loopback TLS proxy into `libmpv`), plus read-only artwork & timestamped LRC lyrics proxies
  - **Native integrations**: Android `WifiManager.MulticastLock`, `MediaSession` `VolumeProvider` (hardware volume keys control remote volume), and `mobile_scanner` QR scanner; Windows Inno Setup installer supports **smart in-place upgrades** and **automatic `profile=any` firewall rule setup/cleanup**.
  - **Advanced tools**: QR codes, `ypmconnect://` URIs, manual IP/IPv6/Tailscale direct connect, loopback health checks, and the last 50 signaling diagnostic logs live under *Settings → Connect*.
- **`.ypmtheme` Theme Engine (P0–P2)**
  - Declarative `.ypmtheme` (ZIP) package format parsed safely in a background static `Isolate.run` (path-traversal protection, Zip-bomb limits, WCAG 2.1 contrast warnings).
  - Dynamic multi-weight font loading (`FontLoader`) with **separate UI and lyrics fonts**.
  - Full customization tokens: light/dark palettes, glass blur/opacity, global & cover corner radii, lyrics alignment/size/line-height/translation-scale/inactive-line blur, compact track lists, collapsible sidebar, and P2 dynamic cover-art accents.
  - Ships with 2 SIL OFL demo themes: **Minimal Glass** and **Warm Paper**.
  - Safe-mode crash protection: `applying.lock` first-frame sentinel + `YPM_SAFE_THEME=1` fallback + one-click reset.
- **Plugin Compatibility, Efficiency & Utilities**
  - **Backward-compatible QuickJS plugins**: Keeps `v3.1` plugin compatibility intact (`appVersion` stays at `3.1.1`/`3.1.2`) while adding optional `v3.2` support for `followedArtists` fallback, `AudioStream.expiresAt` refresh/truncation retry, and standalone lyrics plugin selection.
  - **Low-power & UX upgrades**: On-demand interpolation timer, adaptive UDP discovery backoff (`3s` ↔ `25s`), background blur pause, image cache caps, **local top-level folder playback**, **Windows single-instance window wake**, and **Android in-app APK updates**.
  - **Upgrading**: Android, macOS and Linux use `com.sw1m813.sonara`. Android installs separately and does not automatically migrate private data. Desktop builds use `Sonara` for new data and reuse `MusicPlayerNext` if it is the only existing profile. The Windows installer retains its `AppId`.

### Download & Install

Grab builds from [Releases](https://github.com/Sw1m813/music-player-next/releases/tag/v1.1.0-rc.3):

- **Windows (x64)**: `MusicPlayerNext-1.1.0-rc.3-windows-x64-setup.exe`
  - Auto-detects existing installations and performs an in-place upgrade (preserving settings, paired devices, and themes).
  - Automatically configures Windows Firewall inbound rules (`profile=any`: TCP `37421`, UDP `37422`, UDP `5353`) and removes them on uninstall.
- **Android (arm64-v8a)**: `MusicPlayerNext-android-arm64.apk`
  - Installs cleanly alongside upstream JMusic. *Note: Pre-release APKs currently use a local debug keystore; a dedicated release keystore will be used for stable public releases.*
- Verify downloads with the attached `SHA256SUMS.txt`.

### Repository Layout

```text
├── packages/ypm_extensions_core/   # Shared pure-Dart core (Connect protocol/TLS/discovery + Theme Engine, GPL-3.0)
├── apps/desktop/                   # Desktop app (YesPlayMusic v3.1.1 Flutter baseline, includes macOS project)
├── apps/android/                   # Android app (JMusic v3.1.2 baseline)
├── docs/                           # Architecture audit & acceptance checklist
├── .github/workflows/ci.yml        # CI workflow (core / desktop / desktop-macos / android / compliance)
├── CHANGELOG.md                    # Release changelog
├── PATCHES.md                      # Registry of modified upstream files
└── yesplaymusic_jmusic_fork.md     # Full design spec & v1.1.0 roadmap (v2.2)
```

### Build & Test Locally

Requirements: **Flutter `3.50.1`**, **Dart `3.14.0`**, **JDK 17** & **Android SDK 36** (Android), **VS 2022 C++ Build Tools** & **Inno Setup 6** (Windows installer).

```bash
# 1. Shared pure-Dart core
cd packages/ypm_extensions_core
dart pub get && dart analyze && dart test

# 2. Windows desktop
cd apps/desktop
flutter pub get && flutter analyze
flutter test test/extensions
flutter build windows --release

# 3. Android
cd apps/android
flutter pub get && flutter analyze
flutter test test/extensions
flutter build apk --release
```

### Relationship to Upstream & Architecture Decision

This project is a derivative work based on frozen snapshots of [qier222/YesPlayMusic](https://github.com/qier222/YesPlayMusic) (`v3.1.1`, the last Flutter stable release) and [zhuzhengjundev/JMusic](https://github.com/zhuzhengjundev/JMusic) (`v3.1.2`). The core player architecture, base UI, and QuickJS plugin sandbox belong to the original authors and contributors.

> **Why stay on Flutter instead of following upstream `v3.2.0` (Go / MyGo)?**  
> Upstream `v3.2.0` rewrote the desktop app in Go + `egoist/mygo` (desktop-only), while `JMusic` remains Flutter and the JS plugin API is unchanged. Staying on **Flutter** keeps Windows, future macOS, and Android sharing a single `ypm_extensions_core` package with zero rewrite overhead. See [yesplaymusic_jmusic_fork.md](./yesplaymusic_jmusic_fork.md#10-v110-升级规划与架构定案2026-12-20) for details.

### Delivered in `v1.1.0-rc.1`

- [x] **Phase A — Power & Efficiency**: on-demand 500ms interpolation timer, adaptive UDP discovery backoff (`3s` ↔ `25s` in background/connected), pause blur when minimized, and explicit image cache caps.
- [x] **Phase B — macOS Native & CI**: macOS 15+ local network permissions (`NSLocalNetworkUsageDescription`, `NSBonjourServices`, `network.server`), isolated bundle ID, and a `macos-latest` CI job.
- [x] **Phase C — Additive `v3.2.0` Plugin API Compatibility**: non-breaking extensions (`followedArtists` dual-mode fallback, `AudioStream.expiresAt` refresh & truncation retry, standalone lyrics plugin selector).
- [x] **Bonus Utilities**: local top-level folder playback (in order / shuffle), Windows single-instance wake, and Android in-app GitHub Release APK updater.

### Branches

- `upstream-ref`: clean upstream baseline snapshot (`YesPlayMusic v3.1.1` + `JMusic v3.1.2`) for diff reference only.
- `feat/connect-and-theme`: active development branch.
- `main`: stable main branch (SSH-signed fast-forward merges).

---

## 开源协议 / License

本项目遵循 [GPL-3.0](./LICENSE) 开源协议。所有新增模块版权归本项目作者所有，第三方组件许可证详见各应用目录下的 `THIRD_PARTY_NOTICES.md`。  
Licensed under [GPL-3.0](./LICENSE). See `THIRD_PARTY_NOTICES.md` under each app directory for third-party licenses.
