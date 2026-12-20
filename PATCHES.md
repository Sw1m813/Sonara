# Upstream File Patches (`PATCHES.md`)

记录相对 `upstream-ref` 基线（`YesPlayMusic v3.1.1` + `JMusic v3.1.2`）修改过的全部上游原有文件。

> 兼容性核查：`apps/desktop/lib/plugin/plugin_source.dart` 与 `apps/android/lib/plugin/plugin_source.dart` 仅在 `v1.1.0-rc.1` 新增向后兼容的 `Op.followedArtists` 可选能力（零破坏性变更，100% 兼容上游 `v3.1` QuickJS 社区插件；`appVersion` 保持 `3.1.1` / `3.1.2` 不变）。

| App | File Path | Module | Reason | Added In Phase |
| :--- | :--- | :--- | :--- | :--- |
| desktop | `apps/desktop/pubspec.yaml` | core / theme | 添加 `ypm_extensions_core` 本地路径依赖、注册 `assets/themes/` 并递增至 `3.1.1+5` | Phase 0 / 4 / RC2–RC3 / v1.1 |
| desktop | `apps/desktop/pubspec.lock` | core | 锁定 Flutter 3.50.1 与 `ypm_extensions_core` 依赖 | Phase 0 |
| desktop | `apps/desktop/lib/main.dart` | core / theme / perf | 启动时调用 `state.initExtensions()`，监听 `themeRevision` 原地重建树，限制 `imageCache`（120 / 120MB），接入 `AppLifecycleListener` 后台冻结模糊与低功耗发现 | Phase 2–4 / v1.1 |
| desktop | `apps/desktop/lib/state.dart` | isolation / connect / theme / plugin | 隔离目录为 `MusicPlayerNext`；挂载 `connect`/`themeEngine`；接入 Spotify Connect 远端播放拦截、`followedArtists`、`AudioStream.expiresAt`、独立歌词源 | Phase 2–4 / v1.1 / RC2 |
| desktop | `apps/desktop/lib/theme.dart` | theme / perf | 新增 `ActiveThemeStyle activeTheme`、`tsLyrics(...)`、`uiFontFamily`、`glassOpacity` 及 `appRenderPaused` 后台暂停标志 | Phase 4 / v1.1 |
| desktop | `apps/desktop/lib/music/models.dart` | plugin | 为 `AudioStream` 增量添加 `expiresAt` 解析与 `isExpiredAt()` | v1.1 |
| desktop | `apps/desktop/lib/music/source.dart` | plugin | 新增 `Op.followedArtists` 与 `Source.followedArtists()` 默认签名 | v1.1 |
| desktop | `apps/desktop/lib/plugin/plugin_source.dart` | plugin | 向后兼容注册 `Op.followedArtists` 并支持 `{artists, more}` 与裸 `List` 响应 | v1.1 |
| desktop | `apps/desktop/lib/pages/library.dart` | library | 本地音源下新增「文件夹」标签页并接入 `FolderLibraryBody` | v1.1 |
| desktop | `apps/desktop/lib/updater.dart` | updater | 指向 `Sw1m813/music-player-next`，新增 `forkReleaseTag = 'v1.1.0-rc.2'` 与预发布标签比较 | v1.1 / RC2 |
| desktop | `apps/desktop/windows/runner/main.cpp` | isolation / ux | 更新 `AppUserModelId` / 标题为 `MusicPlayerNext`，新增具名互斥量与 `SetPropW`/`EnumWindows` 单实例窗口唤醒 | v1.1 |
| desktop | `apps/desktop/windows/runner/notifications.cpp` | isolation | 对齐 `kAppUserModelId = L"Sw1m813.MusicPlayerNext"` | v1.1 |
| desktop | `apps/desktop/windows/runner/window_frame.cpp` | isolation | 将 `window.json` 隔离至 `%APPDATA%\MusicPlayerNext\window.json` | v1.1 |
| desktop | `apps/desktop/macos/Runner/Info.plist` | macos | 新增 `NSLocalNetworkUsageDescription` 与 `NSBonjourServices` (`_ypmconnect._tcp`) | v1.1 |
| desktop | `apps/desktop/macos/Runner/Release.entitlements` | macos | 启用 `com.apple.security.network.server` | v1.1 |
| desktop | `apps/desktop/macos/Runner/Configs/AppInfo.xcconfig` | macos | 更新 `PRODUCT_NAME` 与 `PRODUCT_BUNDLE_IDENTIFIER` (`com.sw1m813.musicplayernext`) | v1.1 |
| desktop | `apps/desktop/lib/shell.dart` | connect / theme | `MiniPlayer` 增加 `ConnectGlyph`、`ConnectActiveBanner` 浮动条、远端接管控制及 `_Seg` 毛玻璃/圆角令牌 | Phase 2 / 4 / RC2 / v1.1-rc.2 |
| desktop | `apps/desktop/lib/pages/settings.dart` | connect / theme / brand | 新增 `SettingsTab.appearance`/`connect`；标题与文档链接切换至 `MusicPlayerNext` / `Sw1m813/music-player-next` | Phase 2 / 4 / v1.1-rc.2 |
| desktop | `apps/desktop/lib/pages/now_playing.dart` | theme / perf / connect | 接入主题样式令牌与 `appRenderPaused` 模糊保护；支持远端播放视图、进度与控制接管 | Phase 4 / RC1 / v1.1 / RC2 |
| desktop | `apps/desktop/lib/pages/lyrics_geometry.dart` | theme | `LyricsGeometrySpec` 纳入 `lineHeight`/`fontFamily` 缓存键并使用 `tsLyrics` 测量主歌词行，修复行距/字体切换重叠 | RC1 |
| desktop | `apps/desktop/windows/packaging/installer.iss` | packaging | 独立 `AppId`/`AppUserModelId` 共存安装器、自动检测原地覆盖升级、自动添加/卸载防火墙规则（`profile=any`，TCP 37421 / UDP 37422 / UDP 5353） | RC1 / RC2 / RC3 |
| desktop | `apps/desktop/lib/pages/playlist.dart` | theme | 接入 `activeTheme.compactTrackList` 紧凑歌曲列表行高 | Phase 4 |
| android | `apps/android/pubspec.yaml` | core / connect / theme | 添加 `ypm_extensions_core` 本地依赖、`mobile_scanner ^7.5.1`、注册 `assets/themes/` 并递增至 `3.1.2+5` | Phase 0 / 2 / 4 / RC2 / v1.1 |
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
| android | `apps/android/lib/state.dart` | isolation / connect / theme / plugin | 隔离目录为 `MusicPlayerNext(-dev)`；默认暗色基线；接入 Spotify Connect 远端播放拦截、`followedArtists`、`AudioStream.expiresAt`、独立歌词源 | Phase 2–4 / v1.1 / RC2 |
| android | `apps/android/lib/theme.dart` | theme / perf | 同桌面端：默认 `Palette.darkPalette`；新增 `ActiveThemeStyle`、`tsLyrics(...)`、`uiFontFamily`、`glassOpacity` 及 `appRenderPaused` | Phase 4 / v1.1 / RC2 |
| android | `apps/android/lib/music/models.dart` | plugin | 同桌面端：为 `AudioStream` 增量添加 `expiresAt` 解析与 `isExpiredAt()` | v1.1 |
| android | `apps/android/lib/music/source.dart` | plugin | 同桌面端：新增 `Op.followedArtists` 与 `Source.followedArtists()` | v1.1 |
| android | `apps/android/lib/plugin/plugin_source.dart` | plugin | 同桌面端：向后兼容注册 `Op.followedArtists` 并支持 `{artists, more}` 与裸 `List` 响应 | v1.1 |
| android | `apps/android/lib/pages/library.dart` | library | 同桌面端：本地音源下新增「文件夹」标签页并接入 `FolderLibraryBody` | v1.1 |
| android | `apps/android/lib/updater.dart` | updater | 指向 `Sw1m813/music-player-next`，支持预发布比较、流式下载 APK 至 `cacheDir/updates/update.apk`、调起安装与按版本跳过 | v1.1 |
| android | `apps/android/lib/shell.dart` | connect / theme | 在底部集成 `ConnectActiveBanner`、迷你栏远端播放接管、毛玻璃模糊与 `radiusMd` 圆角令牌 | Phase 2 / RC2 / v1.1-rc.2 |
| android | `apps/android/lib/pages/settings.dart` | connect / theme / updater / brand | 新增外观/Connect/应用内更新 UI；清理 `JMusic` 标题与官网/仓库链接并指向 `Sw1m813/music-player-next` | Phase 2 / 4 / v1.1 / RC2 |
| android | `apps/android/lib/pages/now_playing.dart` | theme / perf / connect | 手机端接入 `coverRadius`/`tsLyrics`/0.72× 歌词缩放/`compactTrackList`，并完整接管远端进度/控制/音量/设备选择器 | Phase 4 / RC1 / v1.1 / RC2 |
| android | `apps/android/lib/pages/lyrics_geometry.dart` | theme | 同桌面端：`LyricsGeometrySpec` 纳入 `lineHeight`/`fontFamily` 缓存键并使用 `tsLyrics` 测量主歌词行 | RC1 |
| android | `apps/android/lib/pages/playlist.dart` | theme | 接入 `activeTheme.compactTrackList` 紧凑歌曲列表行高 | Phase 4 |
