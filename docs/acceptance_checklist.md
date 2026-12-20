# 验收清单与发版记录（v1.1.0-rc.2）

> 已完成安卓物理音量键误控电脑修复、完整 Spotify Connect 单一活跃输出模型、双端主题视觉拉齐，以及应用界面残留 `JMusic` / `YesPlayMusic` 主页与仓库链接清理。双端安装包均已本地编出并完成 SSH 签名发布（当前仓库仍为 **Private**）。

---

## 一、Release 构建产物（已附 `SHA256SUMS.txt`）

| 平台 | 安装包 | 大小 | SHA-256 | 状态 |
| :--- | :--- | :--- | :--- | :--- |
| **Windows 安装包（x64 Inno Setup）** | `MusicPlayerNext-1.1.0-rc.2-windows-x64-setup.exe`（`version: 3.1.1+5`，含完整 Spotify Connect 远端接管、悬浮栏毛玻璃与品牌链接清理） | **20.75 MB**（21,760,052 bytes） | `143ba31b91af610765d73635cbf1e2b2ad1e50e3b3872c124d9d1484181050bb` | ✅ 编译成功（ISCC 6.7.3，exit 0） |
| **Android Release APK（arm64-v8a）** | `MusicPlayerNext-android-arm64.apk`（`version: 3.1.2+5`，修复本机播放音量键误控电脑、Spotify Connect 状态条与音量滑块、暗色基线与毛玻璃对齐、清理 JMusic 链接，沿用 debug key 覆盖升级） | **40.47 MB**（42,431,848 bytes） | `8b8e3f316cd07fbee3bd8ef5a6c669f81b8026e7a39e660b3104f66905e1b468` | ✅ 编译成功（Gradle，exit 0） |

---

## 二、自动化测试与静态分析结果

| 模块 | `analyze` | 测试结果 | 说明 |
| :--- | :--- | :--- | :--- |
| **`packages/ypm_extensions_core`** | ✅ 0 issues | ✅ **24/24 通过** | 含自适应退避与 TTL 缩放、虚拟网卡/`fdfd::` 过滤、配对限流等 |
| **`apps/desktop`** | ✅ 0 issues | ✅ **16/16 通过**（`test/extensions` + `version_test.dart`） | 覆盖 Spotify Connect 单一活跃输出、`playTrack` 远端拦截、切回本机释放、`v1.1` 低功耗/文件夹/插件兼容与版本一致性 |
| **`apps/android`** | ✅ 0 issues | ✅ **17/17 通过**（`test/extensions` + `version_test.dart`） | 同桌面端完整覆盖，并验证 `shouldInterceptAndroidVolume` 回归与默认暗色主题对齐 |
| **合规检查** | ✅ 0 违规 | ✅ 通过 | 扩展与核心包零 `package:flutter/material.dart`；`apps/{android,desktop}/lib` 零残留 `zhuzhengjundev` / `jmusic.` / `yesplaymusic.com` 主页与仓库地址 |

---

## 三、`v1.1.0-rc.2` 逐项验收对照

- [x] **修复 Android 物理音量键误控电脑**：`shouldInterceptAndroidVolume` 严格限定为 `isControllingRemote && !app.playing`，`PlaybackService.kt` 增加 `remoteVolumeEnabled` 回调守卫。
- [x] **完整 Spotify Connect 单一活跃输出交互（双端对等）**：`ConnectActiveBanner` 底部状态条、`ConnectVolumeSlider` 滑块、迷你播放栏/全屏播放页接管远端进度与控制、歌单点播直发远端（含本地 L3 串流）、切回本机立即拉回播放并恢复本地音量键。
- [x] **双端主题与视觉统一**：Android 默认 `themeMode = 'dark'` 与初始 `Palette.darkPalette`；手机端封面圆角/歌词字体/0.72× 缩放/紧凑队列与双端毛玻璃/圆角令牌全面拉齐。
- [x] **清理残留 `JMusic` / `YesPlayMusic` 主页与仓库链接**：双端关于页标题与文档/主页链接全部指向 `MusicPlayerNext` / `Sw1m813/music-player-next`（保留 GPL-3.0 `LICENSE`、`THIRD_PARTY_NOTICES.md` 与内置社区插件源地址）。
- [x] **GPL-3.0 合规**：各包许可证文件完好保留，仓库当前仍为 **Private**。

---

## 四、后续真机快速复核清单

1. **Android 音量键回归测试**：连上电脑后先在手机本机播放音乐 → 按侧边音量键确认只调手机媒体音量；切到电脑播放后按手机音量键确认遥控电脑音量；点「切回本机」确认立刻恢复手机音量键。
2. **Spotify Connect 完整体验**：电脑播放时手机底部应常驻「正在『XX』上播放」条 → 打开迷你栏/全屏页测试进度拖拽、滑块调音量、以及在手机歌单点新歌直接切歌到电脑。
3. **主题一致性**：双端均切换为 **Minimal Glass** 与 **Warm Paper** 对比封面圆角、毛玻璃与歌词字号比例。
4. **品牌与链接**：在安卓与桌面「设置 → 关于」确认标题均为 `MusicPlayerNext`，GitHub/主页/插件文档均指向 `Sw1m813/music-player-next`。
