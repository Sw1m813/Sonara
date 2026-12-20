# 验收清单与发版记录（v1.1.0-rc.3）

> 已彻底修复随机播放模式下 Connect 接力错歌/重排队列的核心 Bug 及顺带排查出的 7 项隐藏 Bug。双端安装包均已本地编出并完成 SSH 签名发布（当前仓库仍为 **Private**）。

---

## 一、Release 构建产物（已附 `SHA256SUMS.txt`）

| 平台 | 安装包 | 大小 | SHA-256 | 状态 |
| :--- | :--- | :--- | :--- | :--- |
| **Windows 安装包（x64 Inno Setup）** | `MusicPlayerNext-1.1.0-rc.3-windows-x64-setup.exe`（`version: 3.1.1+6`） | **20.75 MB**（21,759,336 bytes） | `cf771b0b4eb31995a7fa4fd82239bbe4944f20fb25f058d89cbbaf3e7f60cfa6` | ✅ 编译成功（ISCC 6.7.3，exit 0） |
| **Android Release APK（arm64-v8a）** | `MusicPlayerNext-android-arm64.apk`（`version: 3.1.2+6`，沿用 debug key 覆盖升级） | **40.53 MB**（42,497,388 bytes） | `ee65218ae7ea845b65768521b42d5706c7c03fdf11f4078da51d815f2a3ca0af` | ✅ 编译成功（Gradle，exit 0） |

---

## 二、自动化测试与静态分析结果

| 模块 | `analyze` | 测试结果 | 说明 |
| :--- | :--- | :--- | :--- |
| **`packages/ypm_extensions_core`** | ✅ 0 issues | ✅ **25/25 通过** | 新增 `acceptAuthoritative` 重启恢复与 `syncRevision` 单测 |
| **`apps/desktop`** | ✅ 0 issues | ✅ **18/18 通过**（`test/extensions` + `version_test.dart`） | 新增随机接力保序/索引/零时长 Seek、`playListOnRemote` 洗牌对齐、`helloAck` 复位、队列缓存与快捷键转发测试 |
| **`apps/android`** | ✅ 0 issues | ✅ **19/19 通过**（`test/extensions` + `version_test.dart`） | 同桌面端完整覆盖 + 音量键回归与默认暗色主题验证 |
| **合规检查** | ✅ 0 违规 | ✅ 通过 | 扩展与核心包零 `package:flutter/material.dart` 引入 |

---

## 三、`v1.1.0-rc.3` 修复逐项核对

- [x] **随机播放 Connect 接力保序与索引**：`playList(preserveOrder: true)` 保留源端已洗牌顺序、当前曲目索引与 `shuffle` 状态。
- [x] **遥控选歌随机播放对齐**：`playListOnRemote(ts, shuffled: true)` 在发送端洗牌并置顶首曲。
- [x] **重启后 `revision` 丢弃修复**：`PeerStateArbiter.acceptAuthoritative` + `syncRevision` + 接力完成后立即 `emitLocalState(force: true)`。
- [x] **遥控模式下空格/线控/媒体键转发远端**：`togglePlay`/`play`/`pause`/`next`/`prev`/`toggleShuffle`/`toggleRepeat` 全覆盖。
- [x] **远端队列缓存与抽屉同步**：同 `queueVersion` 保留缓存 `queue`，新增 `requestRemoteQueue()` 与手机远端队列抽屉。
- [x] **零时长歌曲接力进度保留**：回退 `snapshot.durationMs` 并预置 `app.position`。
- [x] **L3 本地串流优先最新在线 IP**：优先取活跃连接 IP 或局域网在线发现最新地址与端口。
- [x] **桌面与平板全屏播放页按钮接管与 Connect 入口**：随机/循环/队列视图接管远端并新增 `ConnectGlyph` 按钮。
- [x] **GPL-3.0 合规**：各包许可证文件完好保留。

---

## 四、后续真机快速复核清单

1. **随机播放接力**：手机开随机播放 → 听某首歌到 40s → 点 Connect 切到电脑 → 确认电脑直接从同一首歌的 40s 继续播，且下一首/上一首顺序与手机一致。
2. **重启后同步**：电脑退出重开 → 手机无需手动断开即可重新同步播放状态与队列。
3. **快捷键与队列抽屉**：电脑遥控手机时按空格键确认暂停/播放的是手机；手机遥控电脑时打开队列抽屉确认显示电脑队列并可点播切歌。
