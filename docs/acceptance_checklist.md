# 验收清单与发版记录（v1.2.0-rc.1）

> 完成 Windows 开机自启动与静默托盘启动、双列设置重构与零硬编码、歌词抗锯齿修复、主题色覆盖修复、快捷背景图/字体/主题包导出定制，以及带风险审阅/运行时权限开关/一键安全模式的插件扩展平台。双端安装包已本地顺序编出并校验通过（当前仓库仍为 **Private**）。

---

## 一、Release 构建产物（已附 `SHA256SUMS.txt`）

| 平台 | 安装包 | 大小 | SHA-256 | 状态 |
| :--- | :--- | :--- | :--- | :--- |
| **Windows 安装包（x64 Inno Setup）** | `MusicPlayerNext-1.2.0-rc.1-windows-x64-setup.exe`（`version: 3.1.1+7`） | **20.92 MB**（21,938,700 bytes） | `aae5718e89f76d563c6cfaa866ef1692399aa158b425e30620d4c030fa2948ff` | ✅ 编译成功（ISCC 6.7.3，exit 0） |
| **Android Release APK（arm64-v8a）** | `MusicPlayerNext-android-arm64.apk`（`version: 3.1.2+7`，沿用 debug key 覆盖升级） | **41.03 MB**（43,021,676 bytes） | `562c23c2f0513c3f75da169e2fc16c00f35a968b57d5de88c39b6ad4df917932` | ✅ 编译成功（Gradle，exit 0） |

---

## 二、自动化测试与静态分析结果

| 模块 | `analyze` | 测试结果 | 说明 |
| :--- | :--- | :--- | :--- |
| **`packages/ypm_extensions_core`** | ✅ 0 issues | ✅ **34/34 通过** | 新增 `ExtConfig`、`ExtStrings`、`PluginPermissionAudit`、`PluginPermissionPolicy`、声明式 UI 模型与 `.ypmtheme` 导出回读测试 |
| **`apps/desktop`** | ✅ 0 issues | ✅ **22/22 通过**（`test/extensions` + `version_test.dart`） | 新增主题色覆盖 `.ypmtheme`、快捷外观序列化限幅、`PluginManifest` 扩展权限兼容性、`pluginSafeMode` 与权限策略持久化测试 |
| **`apps/android`** | ✅ 0 issues | ✅ **23/23 通过**（`test/extensions` + `version_test.dart`） | 同桌面端完整覆盖 + Android 音量键回归与默认暗色主题验证 |
| **合规检查** | ✅ 0 违规 | ✅ 通过 | 扩展与核心包零 `package:flutter/material.dart` 引入 |

---

## 三、`v1.2.0-rc.1` 需求逐项核对

- [x] **Windows 开机自启动与静默托盘启动**：`HKCU\Software\Microsoft\Windows\CurrentVersion\Run\MusicPlayerNext`（无需管理员权限）+ `--minimized` 首帧隐藏到托盘。
- [x] **设置排版重构与零硬编码**：`ThemeSettingsSection` 与 `ConnectSettingsSection` 升级为双列 `squircle(24)` 卡片（窄屏/手机自动单列）；新增 `ExtConfig` 与双语 `ExtStrings`（`zh`/`en`）消除硬编码。
- [x] **歌词抗锯齿修复**：静止行跳过 `Transform.scale`，缩放动画启用 `filterQuality: FilterQuality.high`。
- [x] **主题色覆盖修复**：基础色块与精选色块均可立即覆盖活跃 `.ypmtheme` 的 `customAccent`，并提供「跟随主题默认色」切换。
- [x] **易上手外观定制（双端）**：直接更换主页/界面背景图（模糊/压暗）、直接切换 UI/歌词字体（系统预设或本地 `.ttf`/`.otf`）、一键导出当前外观为 `.ypmtheme`，保留主题包导入作为进阶功能。
- [x] **高扩展且安全的插件平台**：向后兼容扩展 `player:control`、`player:queue`、`ui` 声明式插槽、`theme` 桥接；新增安装前风险评级与通配符网络/进程红色告警、单插件运行时权限开关（含真实 `allowNetwork`/`allowProcess` 拦截）与一键「插件安全模式」。
- [x] **GPL-3.0 合规**：保持 `appVersion` 为 `3.1.1`/`3.1.2`，完全兼容 `v3.1` 社区插件。
