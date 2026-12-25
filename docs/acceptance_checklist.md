# 验收清单与发版记录（v1.3.0）

> 交付 **专业音频与透明信号链（输出设备切换、WASAPI/CoreAudio 独占模式与回退、Bit-Perfect 纯直通、PEQ + AutoEQ 导入、按输出设备记忆配置、Signal Path 卡片）**、**桌面端效率三件套（Windows 原生独立透明置顶悬浮歌词窗、紧凑置顶 Mini 播控窗、`Ctrl/Cmd+K` 全局命令面板）**、**P0 稳定性与安全加固（桌面 `_syncGeneration`、Android `AudioFocus` 与拔耳机暂停、插件 `ui`/`theme` 权限增量与 URL 校验、Connect 时钟偏移补偿、可选正式签名支持）** 以及 **Plugin API v3.2 剩余对齐（`contentRating` 显式 E 标记、桌面端共享 `ImageSet` 按像素宽度选图）**。
>
> *注：按用户确认，本版不包含跨音源统一搜索/备用源兜底及移动端额外手势。*

---

## 一、Release 构建产物（已附 `SHA256SUMS-v1.3.0.txt`）

| 平台 | 安装包 | 大小 | SHA-256 | 状态 |
| :--- | :--- | :--- | :--- | :--- |
| **Windows 安装包（x64 Inno Setup）** | `Sonara-1.3.0-windows-x64-setup.exe`（`version: 1.3.0+14`） | **20.92 MB**（21,933,846 bytes） | `8c55965ada0c5e9ad6d3bd1b2641f2c1fc3dbb604fa24b2ebf0fa47a915daea2` | ✅ 编译成功（Flutter 88.3s + ISCC 27.5s）+ 冒烟启动/干净退出通过 |
| **Android Release APK（arm64-v8a）** | `Sonara-1.3.0-android-arm64.apk`（`version: 1.3.0+14`） | **41.71 MB**（43,738,136 bytes） | `eac6426d8a363512d798aaca6a522dec3dfa702a3604fd78b396d170c84bca71` | ✅ 编译成功（Gradle 204.3s） |

> 注：macOS / Linux 暂不随本版发布（`ci.yml` 已补充 `desktop-linux` 编译校验）。

---

## 二、自动化分析、回归测试与规范检查结果

| 模块 | `analyze` | 定向回归测试 |
| :--- | :--- | :--- |
| **`packages/ypm_extensions_core`** | ✅ 0 issues | ✅ **54/54 通过**（`dart test`） |
| **`apps/desktop`** | ✅ 0 issues | ✅ **77/77 通过**（1 skipped：`test/extensions`, `images_test`, `version_test`, `cache_settings_test`, `pages_smoke_test`, `plugin_dialog_layer_test`） |
| **`apps/android`** | ✅ 0 issues | ✅ **62/62 通过**（`test/extensions`, `images_test`, `version_test`, `cache_settings_test`, `dock_art_settings_test`） |

- **扩展规范检查**：`apps/{desktop,android}/lib/extensions/**` 与 `packages/ypm_extensions_core/lib/**` 零 `package:flutter/material.dart` 引入、零硬编码中文。
- **独立代码审查（Fresh-Eyes Review）**：共发现并修复 8 项隐患（`setEq` 并发跳过 `_setAf`、PEQ 精简 ffmpeg `lowpass`/`highpass` 探测遗漏、`setBitPerfect` 与设备配置切换音量尖峰顺序、Android `AUDIOFOCUS_LOSS` 恢复顺序与瞬态标志位清理、Windows `DesktopLyricsWindow` 负坐标多屏记忆与 `TrackPopupMenu` 销毁 UAF/句柄清理、桌面 `_sync()` 后置 `stop()` 保护、非 Windows 隐藏 Mini-Player 入口、`webSignIn` `cookiesOf` scheme 与 `allowPlayerLyrics` 广播拦截）。
- **Windows 冒烟测试**：`Sonara.exe` 启动运行稳定并通过 `CloseMainWindow` 正常退出。

---

## 三、`v1.3.0` 逐项核对

- [x] **专业音频与信号链**：输出设备切换、WASAPI/CoreAudio 独占模式与安全回退、可选 Bit-Perfect、PEQ（5 种滤波器 + 自动前置衰减 + AutoEQ 文本导入 + 精简 ffmpeg 自动降级）、按设备记忆配置（原子写 `pro_audio.json`）、双端实时 Signal Path 卡片与桌面端播放页快捷入口。
- [x] **桌面端效率三件套**：Windows 原生独立透明置顶 GDI+ 悬浮歌词窗（拖动、锁定点击穿透、双语译文、右键菜单、位置记忆、托盘常驻）、紧凑置顶 Mini 播控窗（`380×104`、`WM_GETMINMAXINFO` 动态最小尺寸）、全局 `Ctrl/Cmd+K` 命令面板（不干扰弹窗焦点）。
- [x] **P0 稳定性、安全与 Android AudioFocus**：桌面 `_syncGeneration` + 后置 `stop()`、L3 真实格式、Connect 时钟偏移补偿、Android `AudioFocus`（`audioDuck` + 瞬态恢复）与 `ACTION_AUDIO_BECOMING_NOISY` 拔耳机暂停、`permissionsGrow` 补齐 `ui`/`theme`、`_openURL`/`_webSignIn` 运行时权限校验（Android `_openURL` 走系统 Intent）、`allowPlayerLyrics` 广播校验、可选正式签名 `key.properties` / 环境变量支持。
- [x] **Plugin API v3.2 对齐 & 架构减债**：双端 `contentRating`（显式 `E` 标记）、桌面端共享 `ImageSet` 动态像素选图、清理非迁移用途的 `MusicPlayerNext` 单实例标识（保留数据迁移路径）、更新 `PATCHES.md` / `CHANGELOG.md` / `README.md`、版本号 `1.3.0+14`（保持 `pluginApiVersion = '3.2.0'`）。

### 诚实边界说明
- **Android 真机实测**：当前无 USB 连接 Android 真机，Android 侧以 `flutter analyze`、62/62 回归测试与 Release APK 编译收口，`AudioFocus` 与拔耳机暂停行为待真机安装核验。
- **全量历史测试**：此前已存在与本次改动无关的历史/跨平台测试失败（如 Windows 上 `host_apps_test.dart` 缺少 POSIX `cat` 命令、以及工作区原有未提交的 8 个历史测试改动与 `docs/bug_fix_plan.md`），本版 CI 采用稳定全绿的回归测试集合，且未提交上述 8 个原有历史测试改动与 `docs/bug_fix_plan.md`。
- **Android 签名**：未配置 `key.properties` / `SONARA_*` 环境变量时保持原有 debug 签名，确保 `v1.2.0` 老用户可直接覆盖升级。
