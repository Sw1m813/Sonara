# 验收清单与发版记录（v1.0.2）

> 修复 Theme（5 项高危）与 Connect（7 项高危）共 12 项高危 Bug 及关键中危体验/溢出问题，补齐三端回归测试并构建双端安装包校验 SHA-256。

---

## 一、Release 构建产物（已附 `SHA256SUMS-v1.0.2.txt`）

| 平台 | 安装包 | 大小 | SHA-256 | 状态 |
| :--- | :--- | :--- | :--- | :--- |
| **Windows 安装包（x64 Inno Setup）** | `Sonara-1.0.2-windows-x64-setup.exe`（`version: 1.0.2+11`） | **20.79 MB**（21,803,954 bytes） | `85e6737a49600ea0dd96e0ca9f7622dcb0000fa70d0f15801e9a1528f845ff01` | ✅ 编译成功（Flutter 84.9s + ISCC 24.1s） |
| **Android Release APK（arm64-v8a）** | `Sonara-1.0.2-android-arm64.apk`（`version: 1.0.2+11`） | **40.89 MB**（42,877,316 bytes） | `44a1d2538e20ef907f0d68b18b9c14984f7d9f04eacb4215cf426da21eef13e5` | ✅ 编译成功（Gradle 177.8s） |

> 注：macOS / Linux 暂不随本版发布。

---

## 二、自动化分析与定向测试结果

| 模块 | `analyze` | 测试结果 |
| :--- | :--- | :--- |
| **`packages/ypm_extensions_core`** | ✅ 0 issues | ✅ **39/39 通过**（`dart test`） |
| **`apps/desktop`** | ✅ 0 issues | ✅ **45/45 通过**（`test/version_test.dart`, `test/extensions`, `test/music/plugin_api_32_test.dart`, `test/app/scrubber_cancel_test.dart`） |
| **`apps/android`** | ✅ 0 issues | ✅ **46/46 通过**（同上定向集） |

扩展规范检查：`apps/{desktop,android}/lib/extensions/**` 零 `package:flutter/material.dart` 引入、零硬编码中文。

---

## 三、`v1.0.2` 逐项核对

### 主题引擎（Theme）
- [x] **路径穿越与异常包装**：`YpmThemeManifest.fromJson` 严格校验 `id`（禁止 `..`、`/`、`\`、`:` 等）；`YpmThemePackageLoader` 统一将字段类型错误包装为 `ThemePackageException`；禁止导入覆盖内置主题 ID。
- [x] **导出/再导入保留字体与动态色参数**：缓存激活包字体字节，导出时拷贝并过滤缺失权重，保留 `maxSaturation` / `enforceMinContrast`。
- [x] **解耦 `hasPackage` 与快捷覆盖 + 双配色模式切换**：未加载 `.ypmtheme` 时始终遵循浅/深/跟随系统与手机默认 `3.5 px` 渐进歌词模糊；双配色主题包随用户模式切换。
- [x] **封面动态取色实时刷新**：双端 `main.dart` 订阅 `CoverColors.instance`，动态强调色变化时触发重建。
- [x] **`applying.lock` 安全回滚与并发防护**：仅用户显式保存/切换时写锁，隐藏/托盘立即清锁；Safe Mode 仅清 `activeThemeId`；新增 `_applySerial`；捕获文件选择器异常；修复桌面歌词译文对齐/模糊及窄屏 `ExtSettingRow` 溢出。

### 跨设备接力（Connect）
- [x] **播放页队列请求节流**：新增 `ensureRemoteQueueRequested()` 并在 `addPostFrameCallback` 调用，消除 `build()` 内无限发包。
- [x] **Android 12+ 前台服务崩溃防护**：`MainActivity.kt` 跟踪前后台状态，仅在前台且启用远程音量时启动前台服务并捕获异常；`MediaSession` 在远程音量接管时不清除服务。
- [x] **消除 `LateInitializationError`**：`ConnectController` 立即初始化 `config` 与 `_arbiter`。
- [x] **多曲队列 L3 接力与歌词错配修复**：复用 `HandoffRequestPayload.l3Tracks` 批量注册最多 200 首本地队列曲目并在接收端完整解码；仅当前已加载曲目附带歌词；接力/断开/销毁时清理旧 L3 路由与临时封面。
- [x] **时钟偏差与快照覆盖修复**：基于对端播放状态/曲目变更判定接管；`recordLocalOutgoing` 不覆盖更新的远端快照（保留 `acceptAuthoritative` 在对端重启时的重置语义，确保重启后对端消息不被误判陈旧）。
- [x] **重连竞态、僵尸连接与配对限流**：`ConnectClient` 增加 `_connectGen` 与 `35s` 心跳超时；`ConnectServer` 新增 `disconnectPeer()`、关闭重复入站 socket、剥离 IPv6 `%zoneId`；新增 `/pair` 限流与 PIN 耗尽 30s 冷却。
- [x] **远控语义对齐**：`seekTo`、`setVolume`、`toggleMute`、`setLoopMode` 统一转发至远端；`switchOutputToThisDevice()` 先发起拉取再清状态；`emitLocalState()` 避免重复发包。

### 版本号
- [x] `1.0.2+11` / `v1.0.2`，保持 `pluginApiVersion = '3.2.0'`。

### 待实测项（诚实记录）
- **多设备局域网实机 Connect 联调**：当前无 USB 连接 Android 真机及双机 LAN 环境，多曲 L3 队列接力、Android 12+ 前后台切歌与 `/pair` PIN 冷却仅通过单元测试与静态审查验证，待真机实测确认。
- **未重跑历史全量 `flutter test`**：仓库中原有未提交的历史测试改动与 `docs/bug_fix_plan.md`、`apps/desktop/lib/l10n/app_localizations_tr.dart` 均保持未动且未纳入本次提交。
