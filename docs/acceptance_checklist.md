# 验收清单与发版记录（v1.1.0）

> 升级 **Theme Engine v3（`.ypmtheme` Schema v3）** 实现全软件高度自定义化（语义色、材质、边框/阴影、圆角轮廓、双壁纸/渐变/颗粒、60+ 图标 PNG/SVG 覆写、排版/动效、壳层导航/迷你播放条及 4 套播放页布局），新增 **Vinyl Noir** 与双模式 **Editorial Sharp** 内置示范主题，重构并同步统一主题+插件开发 Skill 至仓库及本机 `~/.agents/skills/`。

---

## 一、Release 构建产物（已附 `SHA256SUMS-v1.1.0.txt`）

| 平台 | 安装包 | 大小 | SHA-256 | 状态 |
| :--- | :--- | :--- | :--- | :--- |
| **Windows 安装包（x64 Inno Setup）** | `Sonara-1.1.0-windows-x64-setup.exe`（`version: 1.1.0+12`） | **20.82 MB**（21,834,553 bytes） | `ea0a3243668f6ea2319b6293760bbcddc53e0e9b65eabcecd434f57c0751a3dd` | ✅ 编译成功（Flutter 75.6s + ISCC 35.6s） |
| **Android Release APK（arm64-v8a）** | `Sonara-1.1.0-android-arm64.apk`（`version: 1.1.0+12`） | **41.28 MB**（43,289,771 bytes） | `c7bc427ba86dd716958f0decc5ecf63d6157e1d698a90234dcaad95b4d59a73b` | ✅ 编译成功（Gradle 115.7s） |

> 注：macOS / Linux 暂不随本版发布。

---

## 二、自动化分析与定向测试结果

| 模块 | `analyze` | 测试结果 |
| :--- | :--- | :--- |
| **`packages/ypm_extensions_core`** | ✅ 0 issues | ✅ **43/43 通过**（`dart test`） |
| **`apps/desktop`** | ✅ 0 issues | ✅ **46/47**（并发时 `regression_bugs_test.dart` 计时抖动，单独重跑 **3/3 通过**） |
| **`apps/android`** | ✅ 0 issues | ✅ **48/48 通过** |

扩展规范检查：`apps/{desktop,android}/lib/extensions/**` 零 `package:flutter/material.dart` 引入、零硬编码中文。

---

## 三、`v1.1.0` 逐项核对

- [x] **`.ypmtheme` Schema v3 核心**（`theme_schema.dart`, `theme_package.dart`）：向后兼容 v1/v2；扩展语义色与表面令牌；新增 `shape`/`background`/`typography`/`icons`/`motion` 及 `nowPlaying`/`layout` v3 字段；支持 256 条目 / 40 MB 解包限制、壁纸/预览图及 PNG/SVG 图标覆写（SVG 拒绝 `<!DOCTYPE`/`<!ENTITY`/`<script`/`javascript:`/`on*=`）。
- [x] **双端全域接入**（`theme.dart`, `ui/*`, `ext_settings_widgets.dart`, `shell.dart`, `pages/now_playing.dart`, `theme_controller.dart`, `theme_ui.dart`）：`squircle()`/`resolveRadius()`/`ts()`/`Ico`/`Cover`/`ThemeBackdropLayer`/侧边栏/迷你播放条/手机底栏/播放页 4 套布局（含旋转黑胶与全幅沉浸）/进度条 3 款/歌词高亮 3 款/频谱着色。
- [x] **4 套内置 v3 示范主题**（零对比度警告）：`Minimal Glass`、`Warm Paper`、`Vinyl Noir`、`Editorial Sharp`（双暗/亮模式）。
- [x] **统一开发 Skill**：`skills/sonara-theme-and-plugin/`（含 `SKILL.md`、`references/`、`templates/`）已同步至本机 `C:\Users\Sw1m\.agents\skills\sonara-theme-and-plugin\`，并更新 `README.md` 链接。
- [x] **版本号**：`1.1.0+12` / `v1.1.0`，保持 `pluginApiVersion = '3.2.0'`。

### 待实测项（诚实记录）
- **真机视觉与交互体验**：当前无 USB 连接 Android 真机，4 套新主题与 `floating` 手机底栏、旋转黑胶、SVG 图标覆写在实机 GPU/高刷屏下的帧率与视觉表现仅完成自动化测试与静态验证，待安装实测。
- **未重跑历史全量 `flutter test`**：原有未提交文件（`docs/bug_fix_plan.md`、`apps/desktop/lib/l10n/app_localizations_tr.dart` 及 8 个历史测试文件）保持未动且未纳入本次提交。
