# 验收清单与发版记录（v1.1.0-rc.1）

> 已完成 `v1.1.0` 全部三大阶段（Phase A 低功耗优化、Phase B macOS 原生与 CI、Phase C 上游 `v3.2.0` 插件增量向后兼容）及 3 项实用增强（按文件夹听歌、Windows 单实例唤醒与隔离、Android 应用内 APK 更新器），双端安装包均已本地编出并完成 SSH 签名发布（当前仓库仍为 **Private**）。

---

## 一、Release 构建产物（已附 `SHA256SUMS.txt`）

| 平台 | 安装包 | 大小 | SHA-256 | 状态 |
| :--- | :--- | :--- | :--- | :--- |
| **Windows 安装包（x64 Inno Setup）** | `MusicPlayerNext-1.1.0-rc.1-windows-x64-setup.exe`（`version: 3.1.1+4`，含单实例唤醒、`window.json` 隔离、自动覆盖升级与 `profile=any` 防火墙规则） | **20.74 MB**（21,745,912 bytes） | `82e16ac955a5a4bfea344a0431d4b61a0d0ca0fd140473c21228b5d44bc809f2` | ✅ 编译成功（ISCC 6.7.3，exit 0） |
| **Android Release APK（arm64-v8a）** | `MusicPlayerNext-android-arm64.apk`（`version: 3.1.2+4`，含 `FileProvider` 应用内更新、低功耗优化与文件夹听歌，沿用 debug key 支持从 `v1.0.0-rc.3` 覆盖升级） | **40.47 MB**（42,431,852 bytes） | `9c7f84fb9c0021705d2cfdac6b77ce486143dccb5081a67041567264742db918` | ✅ 编译成功（Gradle，exit 0） |

---

## 二、自动化测试与静态分析结果

| 模块 | `analyze` | 测试结果 | 说明 |
| :--- | :--- | :--- | :--- |
| **`packages/ypm_extensions_core`** | ✅ 0 issues | ✅ **24/24 通过** | 含 `setLowPowerMode` 自适应退避与 TTL 缩放、虚拟网卡/`fdfd::` 过滤、配对限流等 |
| **`apps/desktop`** | ✅ 0 issues | ✅ **15/15 通过**（`test/extensions` + `version_test.dart`） | 覆盖 `v1.1` 低功耗、文件夹分组、`followedArtists` 回退、`AudioStream.expiresAt`、独立歌词源、Connect 回归与版本一致性 |
| **`apps/android`** | ✅ 0 issues | ✅ **15/15 通过**（`test/extensions` + `version_test.dart`） | 同桌面端完整覆盖，并验证 `updater.dart` 预发布比较与跳过逻辑 |
| **扩展合规检查** | ✅ `NO_MATERIAL_CLEAN` | ✅ 通过 | `apps/desktop/lib/extensions`、`apps/android/lib/extensions`、`packages/ypm_extensions_core/lib` 零 `package:flutter/material.dart` 引入 |

---

## 三、`v1.1.0-rc.1` 逐项验收对照

- [x] **Phase A — 低功耗与能效优化**：`500ms` 插值按需启停、UDP 发现 `3s` ↔ `25s` 自适应退避、后台/最小化暂停播放页高斯模糊、`imageCache` 上限封顶（桌面 120/120MB、Android 80/80MB）。
- [x] **Phase B — macOS 原生与 CI**：补齐 `Info.plist` / `Release.entitlements` / `AppInfo.xcconfig` 隔离，`.github/workflows/ci.yml` 新增 `desktop-macos`（`macos-latest`）构建任务。
- [x] **Phase C — 上游 `v3.2.0` 插件增量向后兼容**：`followedArtists` 双模式回退、`AudioStream.expiresAt`/`expiresIn` 自动续期与截断单次重试、独立歌词插件来源选择；`appVersion` 保持 `3.1.1` / `3.1.2` 不变。
- [x] **按本地顶层文件夹听歌**：双端本地音乐库新增「文件夹」标签页（支持顺序/随机播放及音源切换守卫）。
- [x] **Windows 单实例唤醒与数据隔离**：`Local\Sw1m813.MusicPlayerNext.SingleInstance` 互斥量 + `SetPropW`/`EnumWindows` 唤醒已有或托盘隐藏窗口；`window.json` 隔离至 `%APPDATA%\MusicPlayerNext\window.json`。
- [x] **Android 应用内 GitHub Release 更新器**：`Sw1m813/music-player-next` Release 检测、流式下载 APK 至 `cacheDir/updates/update.apk`、`FileProvider` 安装与按版本跳过。
- [x] **发版前审查修复（3 项）**：Android `updater.dart` 缓存路径对齐、`theme_ui.dart` `Listenable.merge` 即时高亮、`library.dart` 文件夹标签守卫。
- [x] **GPL-3.0 合规**：各包 `LICENSE` / `THIRD_PARTY_NOTICES.md` 完好保留，且零 `package:flutter/material.dart` 引入。

---

## 四、后续真机快速复核清单

1. **Windows 覆盖升级与单实例**：直接运行 `MusicPlayerNext-1.1.0-rc.1-windows-x64-setup.exe` 覆盖升级 → 最小化到托盘后再次双击快捷方式确认直接唤醒原窗口。
2. **Android 覆盖升级与更新器**：安装 `MusicPlayerNext-android-arm64.apk` 覆盖 `v1.0.0-rc.3` → 进入「设置 → 关于」点击检查更新确认正常读取 GitHub Releases。
3. **文件夹听歌与独立歌词源**：切换至本地音源打开「文件夹」标签测试顺序/随机播放；在「设置 → 外观主题」测试「独立歌词插件来源」切换高亮与回退。
4. **CI 状态（待账户解除计费/配额限制后重跑）**：Run `50620169862` 的 5 个任务均因 GitHub 账户 Billing & plans / Private 仓库配额限制未启动（非代码或测试失败）；解除限制或将仓库转为 Public 后点击 Re-run 即可验证含 `desktop-macos` 在内的全部 5 项 CI 任务。
