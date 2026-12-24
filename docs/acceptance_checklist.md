# 验收清单与发版记录（v1.2.0）

> 升级 **双槽主题引擎（UI 界面主题 / Lyrics 歌词界面主题独立解耦）** 与 **中英文全字符集字体替换（`.ttf`/`.otf`/`.ttc` + 独立 CJK 回落槽位）**，新增 **Vinyl Stage** 与 **Neon Immersive** 两套独立歌词内置主题，支持分域导出（`full` / `ui` / `lyrics`），并同步更新统一开发 Skill 与 `README.md`。

---

## 一、Release 构建产物（已附 `SHA256SUMS-v1.2.0.txt`）

| 平台 | 安装包 | 大小 | SHA-256 | 状态 |
| :--- | :--- | :--- | :--- | :--- |
| **Windows 安装包（x64 Inno Setup）** | `Sonara-1.2.0-windows-x64-setup.exe`（`version: 1.2.0+13`） | **20.84 MB**（21,847,534 bytes） | `091dccd57959de952242c81c4ea3c017dde615b2dbf88732934afd6cf506bdd4` | ✅ 编译成功（Flutter 70.7s + ISCC 26.5s） |
| **Android Release APK（arm64-v8a）** | `Sonara-1.2.0-android-arm64.apk`（`version: 1.2.0+13`） | **41.46 MB**（43,475,992 bytes） | `3239725c630ea91f51219e3646b7959ea70d0ff51b64bd6abd19b9c0b91493d4` | ✅ 编译成功（Gradle 96.6s） |

> 注：macOS / Linux 暂不随本版发布。

---

## 二、自动化分析与定向测试结果

| 模块 | `analyze` | 测试结果 |
| :--- | :--- | :--- |
| **`packages/ypm_extensions_core`** | ✅ 0 issues | ✅ **44/44 通过**（`dart test`） |
| **`apps/desktop`** | ✅ 0 issues | ✅ **48/48 通过**（含 `theme_v3_integration_test.dart` **3/3**） |
| **`apps/android`** | ✅ 0 issues | ✅ **49/49 通过**（含 `theme_v3_integration_test.dart` **3/3**） |

扩展规范检查：`apps/{desktop,android}/lib/extensions/**` 零 `package:flutter/material.dart` 引入、零硬编码中文。

---

## 三、`v1.2.0` 逐项核对

- [x] **双槽主题解耦（`scope: "full" | "ui" | "lyrics"`）**：导入总主题同时填入 UI 与 Lyrics 双槽；之后可独立替换、重置或导出任一槽位。歌词主题独立控制背景图/纯色/渐变/模糊/压暗/颗粒、文字/次要文字/强调色、布局、进度条、高亮与频谱着色，不干扰主界面 `P`、`accent` 与 Android `isDark`。
- [x] **清除 `now_playing.dart` 残留 `.hasPackage` 串扰**：双端统一改用 `hasLyricsPackage` / `hasUiPackage`，Android 桌面/平板分支接入 `LyricsThemeBackdropLayer`。
- [x] **中英文全字符集字体替换**：`ThemeFontConfig` 扩展 `cjkFamily` / `cjkWeights` / `fallback`；允许 `.ttc`；双端 UI 与歌词均提供独立 CJK 槽位与 10+ 常见中文预设；译文统一走 `tsLyrics()`、`LyricsGeometrySpec` 纳入 `fontFamilyFallback` 缓存键、移除 `settings.dart` 硬编码 `'ArchivoWide'`。
- [x] **6 套内置示范 `.ypmtheme`（零对比度警告）**：4 套总主题（`Minimal Glass`、`Warm Paper`、`Vinyl Noir`、`Editorial Sharp`）+ 2 套独立歌词主题（`Vinyl Stage`、`Neon Immersive`）。
- [x] **统一开发 Skill**：更新 `skills/sonara-theme-and-plugin/`（新增 `theme-ui.json` 与 `theme-lyrics.json` 模板），已覆盖同步至本机 `C:\Users\Sw1m\.agents\skills\sonara-theme-and-plugin\`，并更新 `README.md`。
- [x] **版本号**：`1.2.0+13` / `v1.2.0`，保持 `pluginApiVersion = '3.2.0'`。

### 待实测项（诚实记录）
- **真机视觉与 GPU 表现**：当前无 USB 连接 Android 真机，2 套新独立歌词主题、歌词专属背景图模糊与 CJK `.ttc` 字体加载在实机高刷屏下的渲染效果与帧率仅完成自动化测试与静态验证，待安装实测。
- **未重跑历史全量 `flutter test`**：原有未提交文件（`docs/bug_fix_plan.md`、`apps/desktop/lib/l10n/app_localizations_tr.dart` 及 8 个历史测试文件）保持未动且未纳入本次提交。
