# Upstream File Patches (`PATCHES.md`)

记录相对 `upstream-ref` 基线（`YesPlayMusic v3.1.1` + `JMusic v3.1.2`）修改过的全部上游原有文件。

> 红线核查：`apps/desktop/lib/plugin/**` 与 `apps/android/lib/plugin/**` 均为 **0 字节改动**，100% 保留上游 QuickJS 社区插件兼容性。

| App | File Path | Module | Reason | Added In Phase |
| :--- | :--- | :--- | :--- | :--- |
| desktop | `apps/desktop/pubspec.yaml` | core / theme | 添加 `ypm_extensions_core` 本地路径依赖、注册 `assets/themes/` 并递增至 `3.1.1+3` | Phase 0 / 4 / RC2 / RC3 |
| desktop | `apps/desktop/pubspec.lock` | core | 锁定 Flutter 3.50.1 与 `ypm_extensions_core` 依赖 | Phase 0 |
| desktop | `apps/desktop/lib/main.dart` | core / theme | 启动时调用 `state.initExtensions()`，监听 `themeRevision` 原地重建树，窗口标题隔离为 `MusicPlayerNext` | Phase 2–4 |
| desktop | `apps/desktop/lib/state.dart` | isolation / connect / theme | 隔离 `supportDir()` 与 `_cacheDir()` 为 `MusicPlayerNext`（保留 `_testRoot`）；挂载 `connect` 与 `themeEngine`；接入 `connect_l3` 流与歌词；升级 `isDark` 与 `applyTheme()`（含 P2 动态取色）；`dispose()` 释放 | Phase 2–4 |
| desktop | `apps/desktop/lib/theme.dart` | theme | 新增 `ActiveThemeStyle activeTheme` 全局配置、`tsLyrics(...)` 歌词独立字体、`uiFontFamily` 与 `glassOpacity` 覆盖（默认状态与上游 100% 一致） | Phase 4 |
| desktop | `apps/desktop/lib/shell.dart` | connect / theme | `MiniPlayer` 增加 `ConnectGlyph` 按钮弹窗（仅已连设备时高亮）；根 `Stack` 挂载 `ConnectPinPromptOverlay`；支持折叠侧边栏 | Phase 2 / 4 / RC2 |
| desktop | `apps/desktop/lib/pages/settings.dart` | connect / theme | 新增 `SettingsTab.appearance`（主题引擎）与 `SettingsTab.connect`（Connect 配对与诊断），使用自定义矢量图标 | Phase 2 / 4 |
| desktop | `apps/desktop/lib/pages/now_playing.dart` | theme | 接入 `coverRadius`、`lyricsFontSize`、`lyricsLineHeight`、`lyricsAlign`、`tsLyrics`、`paletteMixStrength`、`translationScale` 与受 `reducedBlurMode` 保护的 `ImageFiltered` 非当前行模糊 | Phase 4 / RC1 |
| desktop | `apps/desktop/lib/pages/lyrics_geometry.dart` | theme | `LyricsGeometrySpec` 纳入 `lineHeight`/`fontFamily` 缓存键并使用 `tsLyrics` 测量主歌词行，修复行距/字体切换重叠 | RC1 |
| desktop | `apps/desktop/windows/packaging/installer.iss` | packaging | 独立 `AppId`/`AppUserModelId` 共存安装器、自动检测原地覆盖升级、自动添加/卸载防火墙规则（`profile=any`，TCP 37421 / UDP 37422 / UDP 5353） | RC1 / RC2 / RC3 |
| desktop | `apps/desktop/lib/pages/playlist.dart` | theme | 接入 `activeTheme.compactTrackList` 紧凑歌曲列表行高 | Phase 4 |
| android | `apps/android/pubspec.yaml` | core / connect / theme | 添加 `ypm_extensions_core` 本地依赖、`mobile_scanner ^7.5.1`、注册 `assets/themes/` 并递增至 `3.1.2+3` | Phase 0 / 2 / 4 / RC2 |
| android | `apps/android/pubspec.lock` | core / connect | 锁定 Flutter 3.50.1、`ypm_extensions_core` 与 `mobile_scanner` | Phase 0 / 2 |
| android | `apps/android/lib/l10n/app_localizations.dart` | l10n | 由 Flutter 3.50.1 `flutter pub get` 自动重新生成 | Phase 0 |
| android | `apps/android/android/app/build.gradle.kts` | isolation | 将 `applicationId` 改为 `com.sw1m813.musicplayernext` 实现与原版 JMusic 共存安装 | Phase 2 |
| android | `apps/android/android/app/src/main/AndroidManifest.xml` | isolation / connect | 标签改为 `MusicPlayerNext`；新增 `CHANGE_WIFI_MULTICAST_STATE`（mDNS）与 `CAMERA`（扫码配对）权限 | Phase 2 |
| android | `apps/android/android/gradle/wrapper/gradle-wrapper.properties` | build | 上游腾讯云 Gradle 镜像下载损坏（988B），切回官方 `services.gradle.org` 以兼容本地与 CI 构建 | Phase 5 |
| android | `apps/android/android/app/src/main/kotlin/com/yesplaymusic/yesplaymusic/MainActivity.kt` | connect | 新增 `yesplaymusic/connect` `MethodChannel`：`acquireMulticastLock` / `releaseMulticastLock` / `setRemoteVolumeMode` / `ensureForeground` | Phase 2–3 |
| android | `apps/android/android/app/src/main/kotlin/com/yesplaymusic/yesplaymusic/PlaybackService.kt` | connect | 新增 `VolumeProvider` 远端音量模式支持手机物理侧边音量键遥控电脑音量 | Phase 3 |
| android | `apps/android/lib/main.dart` | core / theme | 启动时调用 `state.initExtensions()`，监听 `themeRevision` 原地重建树，标题隔离为 `MusicPlayerNext` | Phase 2–4 |
| android | `apps/android/lib/state.dart` | isolation / connect / theme | 隔离 `_appDirName` 为 `MusicPlayerNext(-dev)`；挂载 `connect` 与 `themeEngine`；接入 `connect_l3` 流与歌词；升级 `isDark` 与 `applyTheme()`（含 P2 动态取色）；`dispose()` 释放 | Phase 2–4 |
| android | `apps/android/lib/theme.dart` | theme | 同桌面端：新增 `ActiveThemeStyle activeTheme`、`tsLyrics(...)`、`uiFontFamily` 与 `glassOpacity` 覆盖 | Phase 4 |
| android | `apps/android/lib/shell.dart` | connect | 在 `MiniPlayer` 与 `MobileMiniPlayer` 增加 `ConnectGlyph`（仅已连设备时高亮），根 `Stack` 挂载 `ConnectPinPromptOverlay` | Phase 2 / RC2 |
| android | `apps/android/lib/pages/settings.dart` | connect / theme | 在移动端与平板/桌面布局均新增 `SettingsTab.appearance` 与 `SettingsTab.connect` | Phase 2 / 4 |
| android | `apps/android/lib/pages/now_playing.dart` | theme | 同桌面端：接入 `coverRadius`、`lyricsFontSize`、`lyricsLineHeight`、`lyricsAlign`、`tsLyrics`、`paletteMixStrength`、`translationScale` 与 `reducedBlurMode` 保护模糊 | Phase 4 / RC1 |
| android | `apps/android/lib/pages/lyrics_geometry.dart` | theme | 同桌面端：`LyricsGeometrySpec` 纳入 `lineHeight`/`fontFamily` 缓存键并使用 `tsLyrics` 测量主歌词行 | RC1 |
| android | `apps/android/lib/pages/playlist.dart` | theme | 接入 `activeTheme.compactTrackList` 紧凑歌曲列表行高 | Phase 4 |
