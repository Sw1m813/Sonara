# Phase 0 双端架构与接口审计报告

基线版本：`apps/desktop/`（`qier222/YesPlayMusic v3.1.1`）与 `apps/android/`（`zhuzhengjundev/JMusic v3.1.2`），对照分支：`upstream-ref`。

## 1. 关键惊喜发现（修正原规划假设）

> **双端均不使用 Material / Cupertino 设计库**。
> 检索 `apps/desktop/lib/` 与 `apps/android/lib/` 后确认：`package:flutter/material.dart` 与 `package:material_ui/` 均为 **0 处引用**。双端全部基于纯 `package:flutter/widgets.dart` + `WidgetsApp`（`apps/desktop/lib/main.dart:149`、`apps/android/lib/main.dart:209`）及自定义全局 Design Token 模块 `lib/theme.dart` 构建。

这意味着：
1. **Flutter 3.50 的 `material_ui` / `cupertino_ui` 包解耦不会影响双端基线**，升级维护风险显著低于预期。
2. **`theme_engine` 应直接对接 `lib/theme.dart` 的 `Palette` / `accent` / `glass()` / `ts()` / `CjkText` 模型**，而不是原规划中的 `MaterialApp` `ThemeData` / `ThemeExtension`。

## 2. SDK 与依赖对比

| 项目 | `apps/desktop/pubspec.yaml` | `apps/android/pubspec.yaml` |
| :--- | :--- | :--- |
| **应用版本** | `3.1.1+1` | `3.1.2+2` |
| **Dart SDK 约束** | `^3.14.0` | `^3.14.0` |
| **核心共有依赖** | `archive ^4.0.7`, `crypto ^3.0.6`, `media_kit ^1.2.6`, `media_kit_libs_audio ^1.0.7`, `pointycastle ^4.0.0`, `qr_flutter ^4.1.0`, `audio_metadata_reader 1.8.1`, `ffi ^2.1.4`, `hooks ^2.2.0` | 完全一致（另增 `path_provider ^2.1.5` 与 dev 依赖 `file_selector_platform_interface ^2.7.0`） |
| **桌面特有覆写** | `dependency_overrides`: `media_kit_libs_windows_audio` 锁定 Git commit `e9abf3b9...`（Windows ARM64 libmpv 支持） | 无 |
| **构建要求（来自各目录 `AGENTS.md`）** | Flutter `3.50.1+` | Flutter `3.50.1+` + **JDK 17**（仅 `arm64-v8a`） |

> 利好：`pointycastle`（生成自签 TLS 证书）、`qr_flutter`（多地址配对二维码）、`archive`（`.ypmtheme` ZIP 解包）、`crypto`（SHA-256 指纹钉扎）双端均已内置，几乎无需新增重型三方依赖。

## 3. 播放控制与 MCP 接入面（`connect` 挂载点）

双端代码结构高度 **1:1 同构**：

- **核心状态容器**：`apps/desktop/lib/state.dart` (`AppState extends ChangeNotifier`, L107) 与 `apps/android/lib/state.dart` (`AppState extends ChangeNotifier`, L114)。
- **播放器封装**：`apps/desktop/lib/music/player.dart` 与 `apps/android/lib/music/player.dart`（配套 `lib/player_state_store.dart`）。
- **已封装的 MCP 工具层**（双端文件与行号完全一致！）：
  - `lib/mcp/tools_core.dart`：
    - `get_now_playing` (L96)
    - `control_playback` (L133)
    - `search_music` (L232)
    - `play_tracks` (L353)
    - `manage_queue` (L495)
    - `ypm_discover_tools` (L609) / `ypm_call_tool` (L665)
  - 其余同构文件：`lib/mcp/mcp_server.dart`、`lib/mcp/config.dart`、`lib/mcp/json_rpc.dart`、`lib/mcp/playback_artwork.dart`、`lib/mcp/resources.dart`、`lib/mcp/tool_registry.dart`、`lib/mcp/tools_source.dart`。
- **Android 特有音频/图片辅助模块**：`apps/android/lib/music/images.dart`、`apps/android/lib/music/phone_spectrum.dart`、`apps/android/lib/music/local/mediastore.dart`。
- **结论**：Phase 1–3 的 `connect` 胶水层可直接复用 `AppState` + `nowPlayingSnapshot` + `tools_core.dart` 现有播放与队列操作，无需重写状态机，双端适配代码几乎可对称编写。

## 4. 主题与播放页 UI 接入面（`theme_engine` 改造目标）

- **全局入口**：
  - `apps/desktop/lib/main.dart`（`runApp` L54、`WidgetsApp` L149）
  - `apps/android/lib/main.dart`（`runApp` L62、`WidgetsApp` L209）
- **Token 与字体核心**：`apps/{desktop,android}/lib/theme.dart`
  - `Palette` 类（`dark` / `light`：`ground`, `surface`, `raised`, `hover`, `line`, `ink`, `muted`, `faint`, `thumb`, `floating`, `tip`）
  - 全局当前变量 `P` (L70)、`accent` (L73)、预设色板 `swatchesDark` / `swatchesLight`
  - 毛玻璃合成函数 `glass(Color solid)` (L111)
  - 字体与样式构建函数 `_families` (L154)、`_fallback` (L159)、`ts(...)` (L170)、`CjkText` (L302)
- **封面动态取色**：`apps/{desktop,android}/lib/cover_color.dart`
- **P1/P2 主要页面目标**：
  - 播放页与歌词：`lib/pages/now_playing.dart`、`lib/pages/lyrics_geometry.dart`
  - 歌单与列表：`lib/pages/playlist.dart`、`lib/pages/library.dart`、`lib/pages/album.dart`、`lib/pages/artist.dart`、`lib/pages/common.dart`
  - 设置与导航：`lib/pages/settings.dart`、`lib/pages/source_switcher.dart`

## 5. QuickJS 插件宿主红线（禁止修改）

为确保 100% 兼容上游全部社区插件，以下目录双端完全一致，原则上 **只读调用、禁止破坏性修改**：

- `apps/{desktop,android}/lib/plugin/`：
  `cache_invalidation.dart`, `diagnostics.dart`, `installer.dart`, `ipc.dart`, `locale.dart`, `manifest.dart`, `plugin_source.dart`, `prelude.dart`, `process.dart`, `qjs.dart`, `runtime.dart`, `ui_controller.dart`
- 音源抽象与本地索引：`lib/music/source.dart`、`lib/music/models.dart`、`lib/music/local/local_index.dart`、`lib/music/local/local_source.dart`

## 6. Android 原生接入面（`apps/android/android/`）

| 文件 | 现状与后续挂载点 |
| :--- | :--- |
| `android/app/build.gradle.kts` | `namespace` 与 `applicationId` 当前均为 `"com.yesplaymusic.yesplaymusic"`（发版前需改为独立包名实现共存安装）；Java/Kotlin target 已设为 `JVM_17`；`abiFilters` 仅保留 `arm64-v8a` |
| `android/app/src/main/AndroidManifest.xml` | 已有 `INTERNET`、`ACCESS_NETWORK_STATE`、`WAKE_LOCK`、`FOREGROUND_SERVICE`、`FOREGROUND_SERVICE_MEDIA_PLAYBACK`、`POST_NOTIFICATIONS`；**待新增 `CHANGE_WIFI_MULTICAST_STATE`**（供 mDNS `MulticastLock` 使用）；`android:label="JMusic"` 待定名后更换 |
| `android/app/src/main/kotlin/.../MainActivity.kt` | 注册了 `yesplaymusic/storage`、`yesplaymusic/library`、`yesplaymusic/window`、`yesplaymusic/back`、`yesplaymusic/media` 等 `MethodChannel`；后续可在 `yesplaymusic/media` 或新建 `connect` channel 挂载 `WifiManager.MulticastLock` 与远端音量模式开关 |
| `android/app/src/main/kotlin/.../PlaybackService.kt` | 已持有 `MediaSession(this, "YesPlayMusic")` 与 `startForegroundCompat(...)`；Phase 2–3 将在此挂载 `VolumeProviderCompat`（物理音量键遥控）并将 WebSocket 心跳/重连生命周期绑定至此服务 |

## 7. 国际化与代码约定备忘

两套基线 `AGENTS.md` 约定：
- 无硬编码 UI 文案：新增文案同步写入 `lib/l10n/app_zh.arb` 及所有其他 `.arb` 后运行 `flutter gen-l10n`。
- 代码注释与提交信息使用英文，遵循 Conventional Commits。
