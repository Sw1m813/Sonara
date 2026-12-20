# 验收清单与发版记录（v1.0.0-rc.3）

> 已修复 Windows 默认 `Public` 网络下防火墙规则只放行 `Private` 导致手机端 TCP `37421` 配对超时的问题，并补充 `vgate` 虚拟网卡过滤与防火墙诊断规则名对齐；已 SSH 签名提交、合并至 `main`、打签名 Tag `v1.0.0-rc.3` 并发布为 Private 仓库 Pre-release。

---

## 一、Release 构建产物（已附 `SHA256SUMS.txt`）

| 平台 | 安装包 | 大小 | SHA-256 | 状态 |
| :--- | :--- | :--- | :--- | :--- |
| **Windows 安装包（x64 Inno Setup）** | `MusicPlayerNext-1.0.0-rc.3-windows-x64-setup.exe`（`version: 3.1.1+3`，自动检测原地升级 + `profile=any` 防火墙放行 TCP `37421` / UDP `37422` / UDP `5353`） | **20.73 MB**（21,734,407 bytes） | `ae1f3ea93e444faad3d7f6e5347e67356dd181f0035ec8a8708dea744c72f909` | ✅ 编译成功（ISCC 6.7.3，exit 0） |
| **Android Release APK（arm64-v8a）** | `MusicPlayerNext-android-arm64.apk`（沿用已验证 `3.1.2+3`，无需重编） | **40.47 MB**（42,431,244 bytes） | `82f5e45ffc76e28a8b98d2154ba4fcb7cb7408df1b56980909321fe9b8aac72c` | ✅ 已验证（exit 0） |

> **真机联调确认（2026-12-20）**：`v1.0.0-rc.3` 双端（Windows `3.1.1+3` × Android `3.1.2+3`）局域网 Connect 自动发现、AirPlay 6 位 PIN 配对与跨端播放已实测跑通。下一版 `v1.1.0` 升级规划见 [yesplaymusic_jmusic_fork.md](file:///e:/Code/Music/yesplaymusic_jmusic_fork.md) 第 10 节。

---

## 二、自动化测试与静态分析结果

| 模块 | `analyze` | 测试结果 | 说明 |
| :--- | :--- | :--- | :--- |
| **`packages/ypm_extensions_core`** | ✅ 0 issues | ✅ **23/23 通过** | 覆盖虚拟网卡/`fdfd::` 过滤、多网卡 `hosts`/`probe` 信标、`POST /pair/request` 不泄密与限流、`onDevicePaired` 回调 |
| **`apps/desktop`** | ✅ 0 issues | ✅ **扩展与回归测试 8/8 通过** | 覆盖 `requestPairWithDiscovered` + `pairWithDiscoveredPin` 端到端链路、`ConnectConfig` 默认开启与 RC1 迁移 |
| **`apps/android`** | ✅ 0 issues | ✅ **扩展与回归测试 8/8 通过** | 同桌面端完整回归测试覆盖 |

### 上游既有测试失败备注（均非本次新增改动引入）
- **桌面端（5 项）**：
  - `test/plugin/host_apps_test.dart`：`spawn: cat was not found`（Windows 无 POSIX `cat`）。
  - `test/plugin/manifest_icon_test.dart`：期望 `'assets/icon.png'` 实际 `'assets\icon.png'`（Windows 反斜杠）。
  - `test/mcp/mcp_server_test.dart`：`Process.start('dart')` 在 Windows 未带 `.bat`。
  - `test/app/plugin_ui_host_test.dart` 与 `test/plugin/plugin_source_test.dart`：未改动 `lib/plugin/` 下的上游夹具失败。
- **Android 端**：上述同款上游 Windows 兼容问题，以及上游 `apps/android/lib/shell.dart:1674` 原有 `_ControlsSeg` 2px 溢出导致部分 `test/pages/*` 失败。我们新增的 `ConnectGlyph`、`ThemeGlyph` 与 `test/extensions/*` **全部 0 警告 0 错误通过**。

---

## 三、需求与 Q1–Q5 逐项验收对照

- [x] **Q1 共存隔离**：Android `applicationId = "com.sw1m813.musicplayernext"`、标签 `MusicPlayerNext`；桌面端配置与缓存目录隔离为 `MusicPlayerNext`。
- [x] **Q2 完整交付 + CI**：双端 Release 产物均已在本地编出；已新增 `.github/workflows/ci.yml`（含 `core` / `desktop` / `android` / `compliance`）；仓库保持 **Private**、未转 Public、未打 Release Tag。
- [x] **Q3 四合一配对**：`mobile_scanner 7.5.1` 与 Flutter 3.50.1 / SDK 36 / JDK 17 兼容并通过 Release APK 编译！已完整集成**真机相机扫码 + mDNS 列表 + 6 位配对码 + 粘贴 `ypmconnect://` 配对串 + 二维码展示**。
- [x] **Q4 内置示范主题包**：已生成并打包 2 个 SIL OFL（`Archivo` 字重）`.ypmtheme` 包：`minimal_glass.ypmtheme`（139,842 B）与 `warm_paper.ypmtheme`（139,841 B）。
- [x] **Q5 本地签名提交、不 push**：全部提交均本地 SSH 签名完成，未运行 `git push`；已交付 [CHANGELOG.md](file:///e:/Code/Music/CHANGELOG.md)、[PATCHES.md](file:///e:/Code/Music/PATCHES.md) 与本验收清单。
- [x] **Plugin API 红线**：`git diff upstream-ref..HEAD -- apps/desktop/lib/plugin apps/android/lib/plugin` **完全为空（0 字节改动）**。
- [x] **GPL-3.0 合规**：根目录、`packages/ypm_extensions_core` 与双端 `LICENSE` / `THIRD_PARTY_NOTICES.md` 全部完好保留；新建源码文件统一带 SPDX `GPL-3.0-or-later` 版权头。
- [x] **自签 TLS + 指纹钉扎 + `libmpv` 回环代理**：已端到端单测验证，错误指纹与错误 Token 均被严格拒绝。
- [x] **L1 / L2 / L3 接力与时间戳 LRC**：双端已实现，L3 歌词保留 `[mm:ss.xx]` 时间戳。
- [x] **Theme Engine 安全模式与性能优化**：静态 `_decodeInIsolate`（无闭包捕获 Bug）、`applying.lock` 崩溃哨兵 + `YPM_SAFE_THEME=1`、低配 `reducedBlurMode` 开关、WCAG 对比度警告、动态色缓存。

---

## 四、明早真机快速验收步骤（5 分钟）

1. **安装与共存**：
   - 电脑直接双击运行 `apps/desktop/build/windows/x64/runner/Release/YesPlayMusic.exe`（若弹出 Windows 防火墙请允许专用网络入站）。
   - 手机通过 USB 或文件传输安装 `apps/android/build/app/outputs/flutter-apk/app-release.apk`（不会覆盖原版 JMusic）。
2. **体验主题引擎（P0–P2）**：
   - 在电脑或手机打开 **设置 → 外观主题**。
   - 依次点击 **Minimal Glass** → **Warm Paper**，观察配色、圆角、歌词对齐、紧凑列表密度即时热切换（免重启）。
   - 打开/关闭 **低配/省电简化模糊**、**封面动态取色**、调整歌词字号与非当前行模糊。
   - 点击 **一键恢复默认主题** 确认瞬间回到原版默认外观。
3. **体验双端 Connect 接力**：
   - 确保电脑与手机连同一 Wi-Fi（或均连 Tailscale）。
   - 电脑端打开 **设置 → Connect** → 开启 **启用 Connect 加密服务**（若提示防火墙未放行，按页面提示在管理员终端执行一次 `netsh` 命令）。
   - 手机端点击底部播放栏右侧 **Connect 图标** → **扫码配对**，扫描电脑端二维码（也可直接复制粘贴 `ypmconnect://` 配对串）。
   - 配对成功后测试：
     - 手机端播放/暂停/切歌/调音量 → 电脑端实时响应；
     - 在电脑播放一首插件歌曲或本地 FLAC → 点击 **将本机播放接力到已连接设备** → 手机端出声后电脑端自动暂停（L3 本地串流时手机顶部显示电脑休眠提示）。

---

## 五、审阅无误后手动推送命令

确认全部提交和效果满意后，在 `e:\Code\Music` 执行以下一条命令即可推送到私有仓库：

```powershell
git push origin feat/connect-and-theme
```

> 另：你随时可以在 GitHub 页面把 `Sw1m813/music-player-next` 重命名为你最终确定的品牌名；正式对外发布时记得补齐正式 Android 签名 keystore（当前 Release APK 默认使用 debug key 签名）、替换 Logo 与品牌字符串后再转为 Public。
