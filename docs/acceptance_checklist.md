# 验收清单与发版记录（v1.2.0-rc.2）

> 完成 6 项底层稳定性/线程安全/原生渲染/写盘降频/IPC/Analytics 修复、残留硬编码中文彻底清零与全项目 Bug 排查。双端安装包已本地顺序编出并校验通过（当前仓库仍为 **Private**）。

---

## 一、Release 构建产物（已附 `SHA256SUMS.txt`）

| 平台 | 安装包 | 大小 | SHA-256 | 状态 |
| :--- | :--- | :--- | :--- | :--- |
| **Windows 安装包（x64 Inno Setup）** | `MusicPlayerNext-1.2.0-rc.2-windows-x64-setup.exe`（`version: 3.1.1+8`） | **20.93 MB**（21,941,642 bytes） | `8dc634879418d99be58c3b473fc473265dcbd11cb93782e94c56b8ce33cc12e4` | ✅ 编译成功（ISCC 6.7.3，exit 0） |
| **Android Release APK（arm64-v8a）** | `MusicPlayerNext-android-arm64.apk`（`version: 3.1.2+8`，沿用 debug key 覆盖升级） | **41.03 MB**（43,021,676 bytes） | `0984c6f2c44728314a6a7e9d77e5b02b60c713bf9371b44186d5a809dc2ceae5` | ✅ 编译成功（Gradle，exit 0） |

---

## 二、自动化测试与静态分析结果

| 模块 | `analyze` | 测试结果 | 说明 |
| :--- | :--- | :--- | :--- |
| **`packages/ypm_extensions_core`** | ✅ 0 issues | ✅ **34/34 通过** | 新增 `playerStateSaveIntervalSeconds` 与完整 Connect/QR `ExtStrings` |
| **`apps/desktop`** | ✅ 0 issues | ✅ **56/56 通过** | 含 `v1_2_rc2_stability_test`、`analytics_test`、`player_state_store_test`、`cover_color_test`、`version_test` 与全部 `extensions` 测试 |
| **`apps/android`** | ✅ 0 issues | ✅ **57/57 通过** | 同桌面端完整覆盖 + Android 音量键与默认暗色主题验证 |
| **合规与零硬编码检查** | ✅ 0 违规 | ✅ 通过 | 扩展目录零 `package:flutter/material.dart` 引入、**零硬编码中文字符** |

---

## 三、`v1.2.0-rc.2` 逐项核对

- [x] **隐藏/失活/最小化彻底停绘**：`flutter_window.cpp` 上报 `minimized`/`hidden`；`FrameClock.setPaused`、`LiveSpectrum.setVisible`（立即停止 WASAPI 采集）与双端 `main.dart` 原地重建树联动。
- [x] **`audio_tap.c` 线程安全**：`SRWLOCK` + `stop_event` 消除双生产者写 `ring[]` 风险；`pub_seq`/`pub_output` seqlock 消除 `ypm_tap_bands` 锁竞争撕裂读。
- [x] **`cover_color.dart` 句柄释放**：双端 `try / finally` 释放 `ui.Codec` / `ui.Image` 并清理失败 `.tmp`。
- [x] **`taskbar_controls.cpp` 软件 D2D1 恢复**：切换 `D2D1_RENDER_TARGET_TYPE_SOFTWARE` 并捕获 `D2DERR_RECREATE_TARGET` 自动重建重试。
- [x] **`player.json` 写盘降频与 `.tmp` 清理**：进度落盘周期 `2s → 15s`、`pause()` 立即落盘；`static _encodeInIsolate` 与失败必删 `.tmp`。
- [x] **IPC 隔离、Analytics 彻底关闭与 `--warp` 静默兜底**：`_PipeConnection` / `LocalSource.lyrics` 隔离 `this`；双端清空 `G-QY9X326Z43` 且默认 `enabled = false`；`main.cpp` 支持 `--warp` / `YPM_WARP=1`。
- [x] **零硬编码彻底清零**：`apps/{desktop,android}/lib/extensions/**` 实现零硬编码中文字符。
- [x] **扩展目录 Bug 排查**：核查全部 `setState` 调用均有 `mounted` 守卫，无残留 `YesPlayMusic`/`JMusic` 品牌引用。
