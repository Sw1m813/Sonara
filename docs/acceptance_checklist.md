# 验收清单与发版记录（v1.0.0）

> Sonara 首个正式版：完成插件 API `3.2.0` 独立版本解耦与关键接口对齐、2 项核心交互 Bug 修复（搜索重选当前曲目、进度条取消拖动），以及 Windows 安装包脚本修复。双端安装包已本地构建并校验 SHA-256（仓库现已公开）。

---

## 一、Release 构建产物（已附 `SHA256SUMS.txt`）

| 平台 | 安装包 | 大小 | SHA-256 | 状态 |
| :--- | :--- | :--- | :--- | :--- |
| **Windows 安装包（x64 Inno Setup）** | `Sonara-1.0.0-windows-x64-setup.exe`（`version: 1.0.0+9`） | **20.78 MB**（21,792,611 bytes） | `8ae11e2ab115b01b769bf840a61b6a626bd5eee00952d54ca0dc063a7802316a` | ✅ 编译成功（ISCC，18s） |
| **Android Release APK（arm64-v8a）** | `Sonara-1.0.0-android-arm64.apk`（`version: 1.0.0+9`） | **40.83 MB**（42,811,780 bytes） | `9b2056b9217c2dc3a7bd9eeff1fab0f62532e887f4f93b22f5b799624435add3` | ✅ 编译成功（Gradle，148.7s） |

> 注：macOS / Linux 暂不随本版发布。

---

## 二、自动化分析与定向测试结果

| 模块 | `analyze` | 定向测试结果 | 覆盖范围 |
| :--- | :--- | :--- | :--- |
| **`apps/desktop`** | ✅ 0 issues | ✅ **32/32 通过**（另 `local_plugin_sync_test` 20/20 通过，1 skip） | `version_test`、`v1_1_features_test`、`plugin_api_32_test`、`image_tiers_test`、`scrobble_test`、`scrubber_cancel_test`、`scrubber_test`、`local_plugin_sync_test` |
| **`apps/android`** | ✅ 0 issues | ✅ **32/32 通过**（另 `local_plugin_sync_test` 20/20 通过，1 skip） | `version_test`、`v1_1_features_test`、`plugin_api_32_test`、`scrobble_test`、`scrubber_cancel_test`、`scrubber_test`、`local_plugin_sync_test` |

---

## 三、`v1.0.0` 变更与验收核对

- [x] **版本号解耦**：`pubspec.yaml`、`appVersion` 与 `forkReleaseTag` 统一为 `1.0.0+9` / `v1.0.0`；新增独立 `pluginApiVersion = '3.2.0'`，`installer.dart` 与 `plugin_source.dart` 均改用其校验 `minAppVersion`。
- [x] **插件 API `3.2.0` 对齐**：
  - [x] `playEnded` 生命周期事件（开始播放后结束/切歌/重置均上报最终收听时长，低于 scrobble 阈值亦触发）。
  - [x] `lookupLyrics` 独立歌词提供商接口（支持 `text`、`lrc`/`elrc`、`ttml`、`yrc`、`qrc` 及原有 `{lrc}`/`{lines}`；修复了空白 `lrc` 未判 miss 及 TTML `<p end>` 相对父级 `parentBase` 的计算错误）。
  - [x] `host.player.play()` / `host.player.pause()` 快捷方法（仍受 `player: ["control"]` 权限与用户授权守卫）。
  - [x] 桌面端 `images` 分级字段缺失 `imageUrl` 时回退最大尺寸（`large` → `medium` → `small`）。
- [x] **核心交互修复**：
  - [x] 搜索结果重选当前曲目：仅打开正在播放页，不改变播放状态与进度。
  - [x] 进度条拖动取消（cancel）：`Scrubber` 新增 `onCancel` 与 `onCommit` 解耦，取消拖动调用 `cancelScrub()` 恢复原始进度。
- [x] **构建脚本修复**：修复 `apps/desktop/windows/packaging/installer.iss` 中 `CurStepChanged` 的 `const`/`var` 顺序错误（Inno Setup Pascal Script 编译报错）。

### 已知差异与未验证项
- 未对齐的上游 v3.2 特性：`contentRating`（显式 E 标记展示）、桌面端完整 `ImageSet` 多档按渲染像素宽度动态选图、以及 `library` 彻底移除 `artists` 的行为切换。
- 本轮未在真机/真实第三方在线插件下执行端到端网络播放、搜索、取流与歌词联调；也未重跑全量 `flutter test`（仅跑受影响测试集）。
- 已知遗留问题：内置主题 `warm_paper` / `minimal_glass` 导出漏打包字体资源、俄语曲库页 `1280×800` 下两栏边框轻微相交、Android 专辑日期比较器双空违规。
