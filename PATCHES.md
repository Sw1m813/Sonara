# Upstream File Patches (`PATCHES.md`)

记录相对 `upstream-ref` 基线（`YesPlayMusic v3.1.1` + `JMusic v3.1.2`）修改过的全部上游原有文件。

> 兼容性核查：`apps/desktop/lib/plugin/plugin_source.dart` 与 `apps/android/lib/plugin/plugin_source.dart` 仅在 `v1.1.0-rc.1` 新增向后兼容的 `Op.followedArtists` 可选能力（零破坏性变更，100% 兼容上游 `v3.1` QuickJS 社区插件；`appVersion` 保持 `3.1.1` / `3.1.2` 不变）。

| App | File Path | Module | Reason | Added In Phase |
| :--- | :--- | :--- | :--- | :--- |
| desktop | `apps/desktop/pubspec.yaml` | core / theme | 添加 `ypm_extensions_core` 本地路径依赖、注册 `assets/themes/` 并递增至 `3.1.1+8` | Phase 0 / 4 / v1.1 / v1.2 |
| desktop | `apps/desktop/pubspec.lock` | core | 锁定 Flutter 3.50.1 与 `ypm_extensions_core` 依赖 | Phase 0 |
| desktop | `apps/desktop/lib/main.dart` | core / theme / perf | 启动时调用 `state.initExtensions()`，监听 `themeRevision` 原地重建树，限制 `imageCache`（120 / 120MB），接入 `AppLifecycleListener` 后台冻结模糊与低功耗发现 | Phase 2–4 / v1.1 |
| desktop | `apps/desktop/lib/state.dart` | isolation / connect / theme / plugin | 隔离目录；`playList(preserveOrder)`；遥控转发；`followedArtists` / `expiresAt`；Windows 自启状态；主题色覆盖优先级；插件安全模式、运行时权限策略与声明式插槽 | Phase 2–4 / v1.1 / v1.2 |
| desktop | `apps/desktop/lib/theme.dart` | theme / perf | 新增 `ActiveThemeStyle activeTheme`、`tsLyrics(...)`、`uiFontFamily`、`glassOpacity`、`userAccentColor`、`preferUserSwatch`、背景图模糊/压暗与 `appRenderPaused` | Phase 4 / v1.1 / v1.2 |
| desktop | `apps/desktop/lib/plugin/manifest.dart` | plugin | 向后兼容扩展 `player:control`/`queue`、`ui`、`theme` 权限与 `securityAudit` 风险评级 | v1.2 |
| desktop | `apps/desktop/lib/plugin/prelude.dart` | plugin | 增量暴露 `host.player.control/queue`、`host.ui` 声明式插槽与 `host.theme` 桥接 API | v1.2 |
| desktop | `apps/desktop/lib/plugin/runtime.dart` | plugin | 新增扩展权限校验与运行时 `allowNetwork` 拦截开关 | v1.2 |
| desktop | `apps/desktop/lib/plugin/plugin_source.dart` | plugin | 向后兼容注册 `Op.followedArtists` 并支持 `denyNetwork` 运行时网络拦截 | v1.1 / v1.2 |
| desktop | `apps/desktop/lib/menus.dart` | plugin | 在 `trackMenu` 追加授权插件的声明式 `pluginMenuActions` | v1.2 |
| desktop | `apps/desktop/lib/pages/plugin_install.dart` | plugin | 安装前风险评级徽章、通配符网络/进程红色告警与新权限说明 | v1.2 |
| desktop | `apps/desktop/lib/pages/plugin_settings.dart` | plugin | 风险徽章与单插件运行时权限开关（网络/进程/播放/UI/主题） | v1.2 |
| desktop | `apps/desktop/lib/pages/library.dart` | library / plugin | 本地音源「文件夹」标签页与 `PluginHomeCardsStrip` | v1.1 / v1.2 |
| desktop | `apps/desktop/lib/updater.dart` | updater | 指向 `Sw1m813/music-player-next`，递增至 `forkReleaseTag = 'v1.2.0-rc.2'` | v1.1 / v1.2 |
| desktop | `apps/desktop/native/audio_tap.c` | stability | `SRWLOCK` + `stop_event` 单生产者保护与 `ypm_tap_bands` seqlock 无撕裂快照 | v1.2-rc.2 |
| desktop | `apps/desktop/windows/runner/taskbar_controls.cpp` | stability | 任务栏小图标切换软件 D2D1 并捕获 `D2DERR_RECREATE_TARGET` 自动重建重试 | v1.2-rc.2 |
| desktop | `apps/desktop/lib/cover_color.dart` | stability | `try / finally` 释放 `ui.Codec` / `ui.Image` 并清理失败 `.tmp` | v1.2-rc.2 |
| desktop | `apps/desktop/lib/player_state_store.dart` | stability | `static _encodeInIsolate` 与失败必删 `.tmp` | v1.2-rc.2 |
| desktop | `apps/desktop/lib/plugin/ipc.dart` | stability | `_PipeConnection` 静态辅助函数调 `Isolate.run` 避免捕获 `this` | v1.2-rc.2 |
| desktop | `apps/desktop/lib/music/local/local_source.dart` | stability | 静态 `_readLyricsInIsolate` 避免捕获 `this` | v1.2-rc.2 |
| desktop | `apps/desktop/lib/analytics.dart` | privacy | 清空 `G-QY9X326Z43` 且默认 `enabled = false` | v1.2-rc.2 |
| desktop | `apps/desktop/lib/ui/frame_clock.dart` | perf | 新增 `setPaused(bool)` 支持窗口隐藏/最小化彻底停表 | v1.2-rc.2 |
| desktop | `apps/desktop/lib/music/live_spectrum.dart` | perf | 新增 `setVisible(bool)` 在隐藏/最小化期间停止 WASAPI 采集 | v1.2-rc.2 |
| desktop | `apps/desktop/windows/runner/main.cpp` | isolation / ux | `MusicPlayerNext` 单实例唤醒与 `--minimized` 启动参数解析 | v1.1 / v1.2 |
| desktop | `apps/desktop/windows/runner/flutter_window.h` | startup / brand | 新增 `start_minimized_` 构造参数并将默认托盘提示改为 `MusicPlayerNext` | v1.2 |
| desktop | `apps/desktop/windows/runner/flutter_window.cpp` | startup / brand | 新增 `getAutoStart`/`setAutoStart` 注册表接口与 `--minimized` 首帧静默托盘启动 | v1.2 |
| desktop | `apps/desktop/windows/runner/notifications.cpp` | isolation | 对齐 `kAppUserModelId = L"Sw1m813.MusicPlayerNext"` | v1.1 |
| desktop | `apps/desktop/windows/runner/window_frame.cpp` | isolation | 将 `window.json` 隔离至 `%APPDATA%\MusicPlayerNext\window.json` | v1.1 |
| desktop | `apps/desktop/macos/Runner/Info.plist` | macos | 新增 `NSLocalNetworkUsageDescription` 与 `NSBonjourServices` (`_ypmconnect._tcp`) | v1.1 |
| desktop | `apps/desktop/macos/Runner/Release.entitlements` | macos | 启用 `com.apple.security.network.server` | v1.1 |
| desktop | `apps/desktop/macos/Runner/Configs/AppInfo.xcconfig` | macos | 更新 `PRODUCT_NAME` 与 `PRODUCT_BUNDLE_IDENTIFIER` (`com.sw1m813.musicplayernext`) | v1.1 |
| desktop | `apps/desktop/lib/shell.dart` | connect / theme | 集成 `ThemeBackdropLayer`、双语侧边栏提示、`ConnectGlyph`、`ConnectActiveBanner` 与 `_Seg` 毛玻璃/圆角令牌 | Phase 2 / 4 / v1.1 / v1.2 |
| desktop | `apps/desktop/lib/pages/settings.dart` | connect / theme / startup / plugin | 新增 Windows 开机自启/静默托盘开关、`SettingsTab.appearance`/`connect`、插件安全模式卡片与品牌链接更新 | Phase 2 / 4 / v1.1 / v1.2 |
| desktop | `apps/desktop/lib/pages/now_playing.dart` | theme / perf / connect / plugin | `_crispScale` 高质量抗锯齿歌词渲染、`PluginNowPlayingBannerStrip`、远端队列/控制与 Connect 按钮 | Phase 4 / RC1 / v1.1 / v1.2 |
| desktop | `apps/desktop/lib/pages/lyrics_geometry.dart` | theme | `LyricsGeometrySpec` 纳入 `lineHeight`/`fontFamily` 缓存键并使用 `tsLyrics` 测量主歌词行，修复行距/字体切换重叠 | RC1 |
| desktop | `apps/desktop/windows/packaging/installer.iss` | packaging | 独立 `AppId`/`AppUserModelId` 共存安装器、自动检测原地覆盖升级、自动添加/卸载防火墙规则（`profile=any`，TCP 37421 / UDP 37422 / UDP 5353） | RC1 / RC2 / RC3 |
| desktop | `apps/desktop/lib/pages/playlist.dart` | theme | 接入 `activeTheme.compactTrackList` 紧凑歌曲列表行高 | Phase 4 |
| android | `apps/android/pubspec.yaml` | core / connect / theme | 添加 `ypm_extensions_core` 本地依赖、`mobile_scanner ^7.5.1`、注册 `assets/themes/` 并递增至 `3.1.2+8` | Phase 0 / 2 / 4 / v1.1 / v1.2 |
| android | `apps/android/pubspec.lock` | core / connect | 锁定 Flutter 3.50.1、`ypm_extensions_core` 与 `mobile_scanner` | Phase 0 / 2 |
| android | `apps/android/lib/l10n/app_localizations.dart` | l10n | 由 Flutter 3.50.1 `flutter pub get` 自动重新生成 | Phase 0 |
| android | `apps/android/android/app/build.gradle.kts` | isolation | 将 `applicationId` 改为 `com.sw1m813.musicplayernext` 实现与原版 JMusic 共存安装 | Phase 2 |
| android | `apps/android/android/app/src/main/AndroidManifest.xml` | isolation / connect / updater | 标签改为 `MusicPlayerNext`；新增 `CHANGE_WIFI_MULTICAST_STATE`、`CAMERA`、`REQUEST_INSTALL_PACKAGES` 与 `FileProvider` | Phase 2 / v1.1 |
| android | `apps/android/android/app/src/main/res/xml/file_paths.xml` | updater | 新增 `<cache-path name="updates" path="updates/" />` 供应用内 APK 安装使用 | v1.1 |
| android | `apps/android/android/gradle/wrapper/gradle-wrapper.properties` | build | 上游腾讯云 Gradle 镜像下载损坏（988B），切回官方 `services.gradle.org` 以兼容本地与 CI 构建 | Phase 5 |
| android | `apps/android/android/app/src/main/kotlin/com/yesplaymusic/yesplaymusic/MainActivity.kt` | connect / updater | 新增 `yesplaymusic/connect` 通道与 `yesplaymusic/window` 的 `installApk`（`FileProvider`）方法 | Phase 2–3 / v1.1 |
| android | `apps/android/android/app/src/main/kotlin/com/yesplaymusic/yesplaymusic/PlaybackService.kt` | connect | 新增 `VolumeProvider` 远端音量模式，并增加 `remoteVolumeEnabled` 回调守卫防止切回本机后误调远端音量 | Phase 3 / v1.1-rc.2 |
| android | `apps/android/lib/analytics.dart` | brand | 将事件标题 `dt` 由 `YesPlayMusic` 更新为 `MusicPlayerNext` | v1.1-rc.2 |
| android | `apps/android/lib/main.dart` | core / theme / perf | 启动时调用 `state.initExtensions()`，监听 `themeRevision` 原地重建树，限制 `imageCache`（80 / 80MB），接入 `AppLifecycleListener` 后台冻结模糊与低功耗发现 | Phase 2–4 / v1.1 |
| android | `apps/android/lib/state.dart` | isolation / connect / theme / plugin | 隔离目录；默认暗色；主题色覆盖优先级；插件安全模式、运行时权限策略与声明式插槽 | Phase 2–4 / v1.1 / v1.2 |
| android | `apps/android/lib/theme.dart` | theme / perf | 同桌面端：默认 `Palette.darkPalette`；新增 `userAccentColor`、`preferUserSwatch`、背景图模糊/压暗与 `appRenderPaused` | Phase 4 / v1.1 / v1.2 |
| android | `apps/android/lib/plugin/manifest.dart` | plugin | 同桌面端：向后兼容扩展 `player`/`ui`/`theme` 权限与 `securityAudit` | v1.2 |
| android | `apps/android/lib/plugin/prelude.dart` | plugin | 同桌面端：增量暴露 `host.player.control/queue`、`host.ui`、`host.theme` | v1.2 |
| android | `apps/android/lib/plugin/runtime.dart` | plugin | 同桌面端：扩展权限校验与运行时 `allowNetwork` 拦截 | v1.2 |
| android | `apps/android/lib/plugin/plugin_source.dart` | plugin | 同桌面端：向后兼容 `Op.followedArtists` 与 `denyNetwork` | v1.1 / v1.2 |
| android | `apps/android/lib/menus.dart` | plugin | 同桌面端：`trackMenu` 追加声明式 `pluginMenuActions` | v1.2 |
| android | `apps/android/lib/pages/plugin_install.dart` | plugin | 同桌面端：风险徽章、通配符网络/进程告警与新权限说明 | v1.2 |
| android | `apps/android/lib/pages/plugin_settings.dart` | plugin | 同桌面端：风险徽章与运行时权限开关 | v1.2 |
| android | `apps/android/lib/pages/library.dart` | library / plugin | 同桌面端：本地音源「文件夹」标签页与 `PluginHomeCardsStrip` | v1.1 / v1.2 |
| android | `apps/android/lib/updater.dart` | updater | 指向 `Sw1m813/music-player-next`，递增至 `forkReleaseTag = 'v1.2.0-rc.2'` | v1.1 / v1.2 |
| android | `apps/android/lib/cover_color.dart` | stability | `try / finally` 释放 `ui.Codec` / `ui.Image` 并清理失败 `.tmp` | v1.2-rc.2 |
| android | `apps/android/lib/player_state_store.dart` | stability | `static _encodeInIsolate` 与失败必删 `.tmp` | v1.2-rc.2 |
| android | `apps/android/lib/plugin/ipc.dart` | stability | `_PipeConnection` 静态辅助函数调 `Isolate.run` 避免捕获 `this` | v1.2-rc.2 |
| android | `apps/android/lib/music/local/local_source.dart` | stability | 静态 `_readLyricsInIsolate` 避免捕获 `this` | v1.2-rc.2 |
| android | `apps/android/lib/analytics.dart` | privacy | 清空 `G-QY9X326Z43` 且默认 `enabled = false` | v1.2-rc.2 |
| android | `apps/android/lib/ui/frame_clock.dart` | perf | 新增 `setPaused(bool)` 支持后台彻底停表 | v1.2-rc.2 |
| android | `apps/android/lib/shell.dart` | connect / theme | 集成 `ThemeBackdropLayer`、`ConnectActiveBanner`、迷你栏远端接管与毛玻璃令牌 | Phase 2 / RC2 / v1.2 |
| android | `apps/android/lib/pages/settings.dart` | connect / theme / updater / plugin | 外观/Connect/应用内更新 UI、插件安全模式卡片与品牌链接更新 | Phase 2 / 4 / v1.1 / v1.2 |
| android | `apps/android/lib/pages/now_playing.dart` | theme / perf / connect / plugin | `_crispScale` 高质量抗锯齿歌词渲染（含 `_PhoneLyricPeek`）、`PluginNowPlayingBannerStrip`、远端控制与 Connect 按钮 | Phase 4 / v1.1 / v1.2 |
| android | `apps/android/lib/pages/lyrics_geometry.dart` | theme | 同桌面端：`LyricsGeometrySpec` 纳入 `lineHeight`/`fontFamily` 缓存键并使用 `tsLyrics` 测量主歌词行 | RC1 |
| android | `apps/android/lib/pages/playlist.dart` | theme | 接入 `activeTheme.compactTrackList` 紧凑歌曲列表行高 | Phase 4 |
