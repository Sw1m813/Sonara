# Sonara

<img src="apps/desktop/assets/app_icon.png" alt="Sonara" width="96" />

> **上游原仓库 / Upstream Repositories**：基于 [qier222/YesPlayMusic](https://github.com/qier222/YesPlayMusic)（`v3.1.1`，最后一个 Flutter 稳定版）与 [zhuzhengjundev/JMusic](https://github.com/zhuzhengjundev/JMusic)（`v3.1.2`）构建，原项目版权归原作者所有。  
> Built on [qier222/YesPlayMusic](https://github.com/qier222/YesPlayMusic) (`v3.1.1`, last Flutter release) and [zhuzhengjundev/JMusic](https://github.com/zhuzhengjundev/JMusic) (`v3.1.2`). All credit for the base players belongs to the original authors.

跨设备 **Connect 无感接力** + **`.ypmtheme` 外观主题引擎** + **Plugin API v3.2 兼容** 的跨平台音乐播放器（Flutter 同构 Monorepo，GPL-3.0）。  
A cross-device **Connect**, **`.ypmtheme` Theme Engine**, and **Plugin API v3.2-compatible** music player monorepo built on Flutter (GPL-3.0).
>上游插件链接/Plugin Link [yesplaymusic-plugin](https://github.com/topics/yesplaymusic-plugin)

<p align="center">
  <a href="#简体中文">简体中文</a> · <a href="#english">English</a> · <a href="https://github.com/Sw1m813/Sonara/releases/tag/v1.1.0">Releases (v1.1.0)</a> · <a href="./skills/sonara-theme-and-plugin/SKILL.md">Theme & Plugin Skill</a> · <a href="./CHANGELOG.md">Changelog</a>
</p>

<p align="center">
  <img alt="Release: v1.1.0" src="https://img.shields.io/badge/release-v1.1.0-brightgreen.svg" />
  <img alt="Theme Schema: v3" src="https://img.shields.io/badge/theme--schema-v3-ff7a59.svg" />
  <img alt="Plugin API: 3.2.0" src="https://img.shields.io/badge/plugin--api-3.2.0-8A2BE2.svg" />
  <img alt="License: GPL-3.0" src="https://img.shields.io/badge/license-GPL--3.0-blue.svg" />
  <img alt="Flutter 3.50.1" src="https://img.shields.io/badge/Flutter-3.50.1-02569B.svg?logo=flutter&logoColor=white" />
  <img alt="Dart 3.14.0" src="https://img.shields.io/badge/Dart-3.14.0-0175C2.svg?logo=dart&logoColor=white" />
</p>

---

## 简体中文

> **最新正式版**：[`v1.1.0`](https://github.com/Sw1m813/Sonara/releases/tag/v1.1.0)（全域 Theme Engine v3 深度自定义、4 套内置示范主题、重构后的统一主题与插件 Skill）。  
> **AI 开发指南 / 统一主题与插件 Skill**：[`skills/sonara-theme-and-plugin/SKILL.md`](./skills/sonara-theme-and-plugin/SKILL.md)

### 下载与安装

前往 [GitHub Releases (`v1.1.0`)](https://github.com/Sw1m813/Sonara/releases/tag/v1.1.0) 下载：

- **Windows (x64)**：`Sonara-1.1.0-windows-x64-setup.exe`
  - 自动检测旧版安装并原地升级，保留设置、已配对 Connect 设备与主题。
  - 自动配置并卸载清理 Windows 防火墙入站规则（`profile=any`：TCP `37421`、UDP `37422`、UDP `5353`）。
- **Android (arm64-v8a)**：`Sonara-1.1.0-android-arm64.apk`
  - 应用标识为 `com.sw1m813.sonara`，可与原版 JMusic 并存安装。
- 建议下载后对照附件 `SHA256SUMS-v1.1.0.txt` 校验文件完整性。
- *注：macOS 与 Linux 构建暂不随 `v1.1.0` 发布。*

### 核心特性

- **跨设备 Connect 无感接力**
  - 零配置局域网自动发现（UDP `37422` 多网卡广播 + `5353` mDNS 兜底，过滤代理/虚拟网卡）。
  - 6 位 PIN 码一次性配对，双向记住设备并自动刷新 DHCP IP。
  - 自签 RSA-2048 TLS（`wss://` + `https://`）+ SHA-256 指纹钉扎 + Bearer Token 鉴权。
  - L1 同音源直调 / L2 跨源匹配 / L3 本地无损 HTTP `Range 206` 串流，支持 Android 物理音量键遥控对端音量。
- **`.ypmtheme` 全域外观与主题引擎（Schema v3）**
  - 声明式 `.ypmtheme`（ZIP）包格式（Schema v3，向后兼容 v1/v2），支持内嵌 **字体**（`.ttf`/`.otf`）、**暗/亮双壁纸与预览图**（`.png`/`.jpg`/`.webp`）、**渐变与模拟颗粒背景**、以及 **60+ 图标覆写**（`.png`/`.svg`，含 SVG 安全校验）。
  - 全局接管语义色、表面不透明度、边框宽度与阴影强度、圆角轮廓（超椭圆/圆角/锐利/胶囊）、排版缩放/字距/字重偏移与动效曲线速度。
  - 支持桌面侧边栏形态（标准/悬浮/紧凑/隐藏）、迷你播放条（悬浮/贴底/紧凑）、手机底栏（贴底/悬浮胶囊）以及 4 套播放页布局（经典/居中/黑胶旋转/全幅沉浸）、3 种进度条与歌词高亮（标准/柔光/主题色）。
  - 内置 4 套风格鲜明的 v3 示范主题：**Minimal Glass**、**Warm Paper**、**Vinyl Noir**、**Editorial Sharp**（双暗/亮模式）。
- **QuickJS 插件生态 & API `3.2.0` 兼容**
  - 应用版本（`1.1.0+12`）与插件 API 级别（`pluginApiVersion = '3.2.0'`）彻底解耦，正常兼容声明 `minAppVersion: "3.2.0"` 的上游插件。
  - 已实现 `playEnded`、`lookupLyrics`（支持 `text` / `lrc` / `elrc` / `ttml` / `yrc` / `qrc` 及旧版 `{lrc}`/`{lines}`）、`host.player.play()` / `host.player.pause()`、`AudioStream.expiresAt` 自动续期与 `images` 分级字段回退。
  - 内置静态权限风险审计（`PluginPermissionAudit`）、单插件运行时权限开关与一键「插件安全模式」。
- **移动端与桌面端体验**
  - Android 手机端沉浸式歌词（支持靠左/居中/右对齐、字号/行距调节与非当前行渐进模糊，预览行同步对齐与双语显示）。
  - 本地顶层文件夹听歌、Windows 单实例托盘唤醒、开机自启动与静默托盘启动、低功耗后台暂停模糊与采集。

### 主题与插件开发

请直接阅读本仓库内置的 Agent / 开发者 Skill 文档：

- **[Sonara 统一主题与插件开发 Skill (`skills/sonara-theme-and-plugin/SKILL.md`)](./skills/sonara-theme-and-plugin/SKILL.md)**  
  同目录包含：
  - [`references/theme-v3-schema.md`](./skills/sonara-theme-and-plugin/references/theme-v3-schema.md)（Schema v3 全量字段表、60+ 图标名清单与安全限制）
  - [`references/plugin-api-3.2.md`](./skills/sonara-theme-and-plugin/references/plugin-api-3.2.md)（Plugin API `3.2.0` 与权限/扩展接口完整说明）
  - [`templates/`](./skills/sonara-theme-and-plugin/templates/)（`theme-v3` 与 `plugin-3.2` 最小起手模板）
- 上游插件完整参考：[apps/desktop/docs/plugins.md](./apps/desktop/docs/plugins.md)

### 仓库结构

```text
├── skills/sonara-theme-and-plugin/ # 主题与插件开发 Skill（SKILL.md）
├── packages/ypm_extensions_core/   # 共享纯 Dart 核心（Connect / TLS / Theme Engine）
├── apps/desktop/                   # 桌面端（Windows / macOS 工程目录）
├── apps/android/                   # Android 端
├── docs/                           # 验收清单与排查规划文档
├── CHANGELOG.md                    # 版本变更记录
└── PATCHES.md                      # 相对 upstream-ref 修改的上游文件清单
```

### 本地构建与测试

环境要求：**Flutter `3.50.1`**、**Dart `3.14.0`**、Android 需 **JDK 17** 与 **Android SDK 36**，Windows 安装包需 **VS 2022 C++ Build Tools** 与 **Inno Setup 6**。

```bash
# 1. 共享核心包
cd packages/ypm_extensions_core
dart pub get && dart analyze && dart test

# 2. Windows 桌面端
cd apps/desktop
flutter pub get && flutter analyze
flutter build windows --release

# 3. Android 端
cd apps/android
flutter pub get && flutter analyze
flutter build apk --release --target-platform android-arm64
```

### 已知差异与说明

- 尚未对齐的上游 v3.2 特性：`contentRating`（显式 E 标记展示）、桌面端完整 `ImageSet` 按渲染像素宽度动态选图、以及 `library` 彻底移除 `artists` 的行为切换。
- 本仓库保留 Flutter 跨端同构架构（不跟进上游 `v3.2.0` 仅桌面端的 Go/MyGo 重写），详见 [yesplaymusic_jmusic_fork.md](./yesplaymusic_jmusic_fork.md)。

---

## English

> **Latest Release**: [`v1.1.0`](https://github.com/Sw1m813/Sonara/releases/tag/v1.1.0) — full-app Theme Engine v3 customization, 4 built-in v3 themes, and unified Theme & Plugin Skill.  
> **Theme & Plugin Development Skill**: [`skills/sonara-theme-and-plugin/SKILL.md`](./skills/sonara-theme-and-plugin/SKILL.md)

### Download & Install

Get builds from [GitHub Releases (`v1.1.0`)](https://github.com/Sw1m813/Sonara/releases/tag/v1.1.0):

- **Windows (x64)**: `Sonara-1.1.0-windows-x64-setup.exe` (smart in-place upgrade, automatic `profile=any` firewall rules)
- **Android (arm64-v8a)**: `Sonara-1.1.0-android-arm64.apk` (`com.sw1m813.sonara`, installs alongside upstream JMusic)
- Verify downloads against the attached `SHA256SUMS-v1.1.0.txt`.
- *Note: macOS and Linux builds are not included in `v1.1.0`.*

### Highlights

- **Cross-Device Connect**: Zero-config LAN discovery (UDP `37422` + mDNS `5353`), 6-digit PIN pairing, pinned RSA-2048 TLS (`wss://` + `https://`), L1/L2/L3 handoff & lossless HTTP `Range 206` streaming, and Android hardware volume-key control.
- **`.ypmtheme` Theme Engine v3 (Full-App Customization)**: Schema v3 (backward-compatible with v1/v2) covering semantic colors, surface opacity/borders/shadows, contour shapes (`squircle`/`rounded`/`sharp`/`pill`), bundled dark/light wallpapers, gradients & analog grain, 60+ PNG/SVG icon overrides (with SVG safety validation), typography scaling, motion curves/speed, shell chrome (`rail`/`floating`/`compact`/`hidden` sidebar, `floating`/`docked`/`compact` mini player, `docked`/`floating` mobile nav), and 4 Now Playing layouts (`classic`/`centered`/`vinyl`/`immersive`). Includes 4 built-in themes: **Minimal Glass**, **Warm Paper**, **Vinyl Noir**, and **Editorial Sharp**.
- **QuickJS Plugins & API `3.2.0` Compatibility**:
  - `appVersion` (`1.1.0+12`) is decoupled from `pluginApiVersion` (`3.2.0`), so plugins declaring `minAppVersion: "3.2.0"` load cleanly on both desktop and Android.
  - Supports `playEnded`, `lookupLyrics` (`text` / `lrc` / `elrc` / `ttml` / `yrc` / `qrc` and legacy `{lrc}`/`{lines}`), `host.player.play()` / `host.player.pause()`, `AudioStream.expiresAt`, and desktop `images` fallback.
  - Includes static risk auditing (`PluginPermissionAudit`), per-plugin runtime permission toggles, and one-click Plugin Safe Mode.
- **Refined Playback UX**: Immersive phone lyrics (customizable alignment, size, line height, progressive inactive-line blur, and synced translation preview), local top-level folder playback, Windows single-instance tray wake, and auto-start.

### Theme & Plugin Development

Jump straight into the bundled developer/agent skill guide:

- **[Sonara Theme & Plugin Development Skill (`skills/sonara-theme-and-plugin/SKILL.md`)](./skills/sonara-theme-and-plugin/SKILL.md)**  
  Unified directory containing [`references/theme-v3-schema.md`](./skills/sonara-theme-and-plugin/references/theme-v3-schema.md), [`references/plugin-api-3.2.md`](./skills/sonara-theme-and-plugin/references/plugin-api-3.2.md), and [`templates/`](./skills/sonara-theme-and-plugin/templates/).
- Upstream plugin guide: [apps/desktop/docs/plugins.md](./apps/desktop/docs/plugins.md)

### Build Locally

Requirements: **Flutter `3.50.1`**, **Dart `3.14.0`**, **JDK 17** & **Android SDK 36** (Android), **VS 2022 C++ Build Tools** & **Inno Setup 6** (Windows installer).

```bash
cd packages/ypm_extensions_core && dart pub get && dart analyze && dart test
cd ../../apps/desktop && flutter pub get && flutter analyze && flutter build windows --release
cd ../android && flutter pub get && flutter analyze && flutter build apk --release --target-platform android-arm64
```

### Known Gaps

- Not yet aligned with upstream v3.2: `contentRating` (`explicit` badge display), per-pixel-width `ImageSet` tier selection on desktop, and removal of `library({ kind: "artists" })`.

---

## 开源协议 / License

本项目遵循 [GPL-3.0](./LICENSE) 开源协议。所有新增模块版权归本项目作者所有，第三方组件许可证详见各应用目录下的 `THIRD_PARTY_NOTICES.md`。  
Licensed under [GPL-3.0](./LICENSE). See `THIRD_PARTY_NOTICES.md` under each app directory for third-party licenses.
