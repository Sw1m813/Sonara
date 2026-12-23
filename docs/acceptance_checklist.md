# 验收清单与发版记录（v1.0.1）

> 修复 Windows 网页登录 WebView2 回调内同步销毁导致 `0xc0000005` 崩溃、为桌面与 Android 双端补齐生命周期与 Connect 状态通知帧阶段保护，并上线 Android 手机端沉浸式歌词样式。双端安装包已本地构建并校验 SHA-256。

---

## 一、Release 构建产物（已附 `SHA256SUMS-v1.0.1.txt`）

| 平台 | 安装包 | 大小 | SHA-256 | 状态 |
| :--- | :--- | :--- | :--- | :--- |
| **Windows 安装包（x64 Inno Setup）** | `Sonara-1.0.1-windows-x64-setup.exe`（`version: 1.0.1+10`） | **20.78 MB**（21,793,294 bytes） | `b4f8c2f1954ee89ab30339b5c68dc8f59a01ef4542bac2175227b4b945a19e21` | ✅ 编译成功（ISCC，32.1s） |
| **Android Release APK（arm64-v8a）** | `Sonara-1.0.1-android-arm64.apk`（`version: 1.0.1+10`） | **40.83 MB**（42,811,780 bytes） | `92ac7cc20379dd028221e9cf752d2bfbd8127275d2c8fcc707b9df9c34c80834` | ✅ 编译成功（Gradle，109.6s） |

> 注：macOS / Linux 暂不随本版发布。

---

## 二、自动化分析与定向测试结果

| 模块 | `analyze` | 定向测试结果 |
| :--- | :--- | :--- |
| **`apps/desktop`** | ✅ 0 issues | ✅ `40/41` 通过（其中 `v1_2_features_test.dart` 单独重跑 **4/4 通过**） |
| **`apps/android`** | ✅ 0 issues | ✅ **42/42 通过** |

---

## 三、`v1.0.1` 逐项核对

- [x] **Windows 网页登录崩溃修复**（`apps/desktop/windows/runner/web_sign_in.cpp`）：`PostMessageW(WM_APP + 1)` 延迟关闭 `controller_` 与销毁 `HWND`，避免 `EmbeddedBrowserWebView.dll` `0xc0000005` 重入崩溃。
- [x] **双端帧阶段保护**（`apps/{desktop,android}/lib/main.dart`、`apps/{desktop,android}/lib/extensions/connect_controller.dart`）：`_markTreeNeedsBuild()` 与 `_notify()` 均在 `persistentCallbacks`/`midFrameMicrotasks` 阶段延迟至下一帧并校验 `e.mounted`。
- [x] **Android 沉浸式歌词**（`apps/android/lib/pages/now_playing.dart`、`apps/android/lib/extensions/theme_ui.dart`）：默认靠左 + `anchorRatio: 0.36` + 字号 `30/16` + 行距 `28` + 非当前行渐进模糊（最大 `3.5 px`）；封面 3 行预览同步对齐与双语/仅译文模式。
- [x] **版本号与仓库地址**：`1.0.1+10` / `v1.0.1`，保持 `pluginApiVersion = '3.2.0'`；所有仓库链接均指向 `Sw1m813/Sonara`。

### 待实测项（诚实记录）
- **Android Connect 切电脑白屏**：当前无 USB 连接真机抓 `adb logcat`，已修复源码中静态定位到的生命周期/帧构建重入风险，待真机安装实测确认。
- **Windows Apple Music 网页登录**：已基于 Event Viewer `0xc0000005` 栈归因修复，待重新安装后实测完整登录流程。
- 未重跑全量 `flutter test`（历史既有失败项未动）。
