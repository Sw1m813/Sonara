# YesPlayMusic & JMusic 双端互通与外观扩展开发规划（v2.2）

## v2.2 核心决策摘要

| 维度 | v2.2 最终定稿 |
| :--- | :--- |
| **仓库与交付节奏** | **单一私有 Monorepo（`Sw1m813/music-player-next`，定名后更名并转 Public）** + `feat/connect-and-theme` 单主分支，**全量完成后统一发版** |
| **冻结上游基线** | **`YesPlayMusic v3.1.1`**（最后一个 Flutter 稳定版；注：上游 `main`/3.2 已切换 Go/MyGo）+ **`JMusic v3.1.2`**，双端同构 Flutter |
| **上游快照策略** | 不导入上游完整历史；仅在 **`upstream-ref` 基线分支** 保存干净源码快照并保留 `LICENSE`/`THIRD_PARTY_NOTICES.md`，配置 `upstream-ypm` & `upstream-jmusic` 参考远端 |
| **主题 UI 侵入度** | 放开 `≤5 处` 限制，允许在双端代码中完整改造播放页/歌词页/列表以落地 **P0+P1+P2** 全部定制能力 |
| **传输安全** | **自签 TLS（`wss://` + `https://`）+ 配对时证书指纹钉扎**，兼顾防窃听与规避 Android 9+ 明文限制 |
| **插件兼容性红线** | **100% 兼容上游全部社区插件（QuickJS 插件 API 零改动）**；接力时优先直接复用曲库音源同步 |
| **状态同步模型** | **对等双写模型**（`revision` + `timestampMs` + `deviceId` 确定性仲裁 + `originDeviceId` 防回环 + `queueVersion` 增量队列） |
| **本地文件兜底** | L1 插件直调 → L2 跨音源搜索 → **L3 纯 Dart 无转码 HTTP Range 原始流 + `/artwork` & `/lyrics` 只读代理** |
| **主题包规范** | **`.ypmtheme`（ZIP）**：含 `schemaVersion`、`weights` 多字重、UI/歌词字体分离、安全校验与启动安全模式 |
| **技术栈与语言** | **全程 Dart/Flutter + 极薄 Android 原生胶水**（Kotlin / JNIgen），不引入 Rust / Go / C++；解码继续交由 `libmpv` |

---

## 1. 项目背景与核心需求

由于上游官方（`qier222/YesPlayMusic`）已将移动端/跨端接力（`#2678`）与外观主题插件接口（`#2666`）标记为 `not planned`，本项目基于 **GPL-3.0** 协议，在桌面端（YesPlayMusic 3.x）与安卓移植版（JMusic）基础上构建一套**双端互通、外观高度可定制、且 100% 兼容上游社区插件生态**的增强版音乐播放器。

### 核心需求清单
1. **跨端无缝接力与远程控制（对标 Spotify Connect 体验）**：
   - 局域网 mDNS 自动发现，支持二维码多地址配对、手动 IP / IPv6 / Tailscale 跨网直连。
   - 实时同步播放状态、进度、播放列表/队列、循环模式与音量（支持 Android 侧边物理音量键遥控桌面音量）。
   - 一键切换音频输出设备（桌面端 ⇄ 移动端），目标端真正出声后再暂停原设备。
   - 100% 兼容上游社区插件：曲库来源于插件时优先直调音源同步，辅以跨音源搜索与本地无损原始串流兜底。
2. **外观与主题插件引擎（P0 + P1 + P2 全量定制）**：
   - 声明式 `.ypmtheme` 主题包（Design Tokens）：明/暗色配色、毛玻璃模糊度与透明度、全局圆角。
   - 自定义字体：支持系统字体及主题包内 `.ttf` / `.otf` 多字重字体，**全局 UI 字体**与**歌词字体**分离配置。
   - 播放页与组件深度定制：歌词对齐、字号、行距、译文缩放、非当前行模糊度、封面圆角、列表密度、侧边栏显隐及封面动态取色钩子。
3. **生态兼容与可维护性约束**：
   - **上游 QuickJS 插件 API 零破坏**：所有已有社区插件直接安装即用。
   - 冻结上游大版本 Tag，独立维护改造区域与冲突热点清单，控制跨大版本移植成本。
4. **公开开源合规与署名保护**：
   - 严格遵守 GPL-3.0 协议，保留上游版权声明与许可文件，完成品牌、包名与数据目录隔离。
   - 通过独立仓库、GPL-3.0 共享包、统一文件版权头、Commit 密码学签名与 Tag/Release 留痕，确保衍生作品同协议开源并保留署名。

---

## 2. 总体架构与技术栈

### 2.1 单仓 Monorepo 拓扑与单主分支

```text
music-player-next/                    # 私有 Monorepo（定名后更名并转 Public，GPL-3.0）
├── packages/
│   └── ypm_extensions_core/          # 共享纯 Dart 核心包（Connect 协议、Theme Schema）
├── apps/
│   ├── desktop/                      # 基于 qier222/YesPlayMusic v3.1.1（Flutter 稳定基线）
│   │   └── lib/extensions/           # 胶水层、设备弹窗、主题设置、网络诊断页（+ 定向 UI 改造）
│   └── android/                      # 基于 zhuzhengjundev/JMusic v3.1.2
│       ├── lib/extensions/           # 胶水层、底部弹窗、主题设置、网络诊断页（+ 定向 UI 改造）
│       └── android/...               # 极薄原生胶水（MulticastLock、VolumeProviderCompat、前台保活）
├── docs/                             # Phase 0 审计与设计文档
└── PATCHES.md                        # 上游原文件修改清单
```

### 2.2 依赖引用与 Flutter 3.50 注意事项
* **本地路径依赖**：双端 `pubspec.yaml` 在 Monorepo 内直接通过相对路径 `path: ../../packages/ypm_extensions_core` 引用共享核心包，单分支一次提交即可联调双端，无需跨仓 Git SHA 锁；开发期临时覆盖仍可通过已加入 `.gitignore` 的 `pubspec_overrides.yaml` 处理。
* **Flutter 3.50 包解耦兼容**：Flutter 3.50（Dart 3.14）已弃用 SDK 内置的 `package:flutter/material.dart` 与 `cupertino.dart`，拆分为独立 `material_ui` / `cupertino_ui` 包。`packages/ypm_extensions_core` 保持纯 Dart（零 Flutter UI 依赖），并在 Phase 0 对齐双端 Flutter 与设计包版本，防止后续版本锁死。
* **为何不改用 Rust / Go / C++**：选定基线双端均为 Flutter + Dart（注：上游 `qier222/YesPlayMusic` `main`/3.2 已改用 Go/MyGo 重写，但尚未稳定且与 Flutter 版 `JMusic` 无法共享代码），音频解码已由原生 `libmpv`（C）承担；`dart:io` 处理 WebSocket 信令与单设备 FLAC Range 串流（1–5 MB/s）远未触及性能瓶颈。仅 Android 系统级能力使用极薄 Kotlin / JNIgen 原生胶水。

---

## 3. 上游基线冻结与快照管理策略

### 3.1 仓库创建与分支管理
* **单仓私有起步 + 干净基线快照**：不导入上游完整 Git 历史，也不点击 GitHub Fork；在 `Sw1m813/music-player-next`（Private）内仅以干净源码快照方式保存选定 Tag，同时保留完整 `LICENSE`、`THIRD_PARTY_NOTICES.md` 与源码版权注释，并配置参考远端：
  - `upstream-ypm` → `https://github.com/qier222/YesPlayMusic.git`
  - `upstream-jmusic` → `https://github.com/zhuzhengjundev/JMusic.git`
* **分支模型**：
  - `upstream-ref`（只读快照）：干净保存 `YesPlayMusic v3.1.1`（`apps/desktop/`）与 `JMusic v3.1.2`（`apps/android/`）原始源码树，方便随时 `git diff upstream-ref..feat/connect-and-theme -- apps/` 审阅全部侵入改动。
  - `main`：Monorepo 骨架与稳定基线（根文档、`packages/ypm_extensions_core` 基础框架）。
  - `feat/connect-and-theme`（开发主线）：承载全量二开与 UI 改造，完成后统一打 Release Tag 发版。

### 3.2 冻结基线与跨版本移植流程
1. **已锁定基线 Tag**：桌面端 **`YesPlayMusic v3.1.1`**（最后一个 Flutter 稳定版）、Android 端 **`JMusic v3.1.2`**，日常开发期间不追 `upstream/main` 碎片提交。
2. **保护插件 API 红线**：严禁修改 QuickJS 插件沙箱宿主接口与插件 Manifest 结构，保证社区音源插件无缝迁移。
3. **维护冲突热点清单**：在仓库根目录维护 `PATCHES.md`，记录所有相对 `upstream-ref` 改动过的上游原文件路径及改动目的。
4. **周期性升级移植**：仅当上游发布重要更新（新插件能力、关键漏洞或性能升级）时，基于 `upstream-ref` 导入新快照（或定向移植特定补丁），通过回归测试后合回主线。
5. **Commit 签名**：启用 Git SSH 签名（`ed25519`）；由于不做高频 `rebase` 改写历史，所有已发布 Commit 与 `Verified` 签名哈希均可长期稳定追溯。

### 3.3 特性开关（Feature Flags）
* 新增的 `connect` 入口与 `theme_engine` 覆盖均受配置开关控制，便于排障时一键关闭或降级回上游默认外观。

---

## 4. 核心模块一：跨端无缝接力与远程控制 (`connect`)

### 4.1 通信架构、自签 TLS 与 `libmpv` 回环代理

| 组件 | 技术方案 | 设计说明 |
| :--- | :--- | :--- |
| **局域网发现** | `bonsoir` / `multicast_dns` | 广播 `_ypmconnect._tcp`；Android 申请 `CHANGE_WIFI_MULTICAST_STATE` 并持有 `MulticastLock` |
| **跨网/兜底直连** | 二维码多候选地址 + 手动输入 | 配对二维码同时携带 IPv4 / IPv6 / 虚拟局域网（Tailscale/WireGuard）地址列表，绕开 AP 隔离与 mDNS 失效 |
| **加密与鉴权** | 自签 TLS（`wss://` / `https://`）+ 指纹钉扎 + `Bearer Token` | 局域网监听端口默认关闭；首次配对通过 6 位配对码或扫码交换自签证书 SHA-256 指纹与 Token，防窃听且天然绕开 Android 9+ 明文限制 |
| **本地 `libmpv` 兼容** | 目标端 `127.0.0.1` 回环 HTTP 代理 | 在 L3 TLS 串流场景下，由目标端 Dart 进程内起轻量回环代理终止已钉扎的 TLS 连接，再以本地明文 HTTP 喂给 `libmpv`，避免禁用播放器 TLS 校验 |
| **实时信令通道** | `dart:io` `WebSocket` | 心跳保活（如 15s）+ 指数退避自动重连；断线恢复后自动拉取最新快照对齐 |

### 4.2 协议握手与对等双写仲裁模型
1. **能力协商握手**：建连时交换 `protocolVersion` 与 `capabilities`（如 `l3_stream`、`artwork_proxy`、`lyrics_proxy`、`remote_volume`），确保双端小版本不一致时优雅降级而非崩溃。
2. **对等双写仲裁（无主从锁死）**：
   - 双端均可随时修改播放状态、进度与队列，每条写入消息携带：
     - `originDeviceId`：来源设备 ID（用于丢弃自身回环消息，防抽搐）
     - `revision`：逻辑递增版本号（每次本地或远端采纳变更时 `+1`）
     - `timestampMs`：操作时间戳
   - 冲突判定顺序：**`revision` 高者优先 → `timestampMs` 新者优先 → `deviceId` 字典序兜底**，确保并发写入下双端最终收敛到同一状态。
3. **高低频通道分离**：
   - 高频轻包：播放/暂停、倍速、循环模式、音量、进度（拖动 100ms 节流）。
   - 低频增量：队列变更仅推送 `queueVersion` + delta（或按需拉取全量快照），避免大歌单反复全量序列化。
4. **防误播与回环保护**：
   - 接力发起时携带目标端 `handoffId`；目标端成功起播回发 `ack` 后，原端仅暂停自身本地输出，不触发新一轮全局暂停广播。

### 4.3 曲目接力三层策略与起播校准
发起接力时，原设备发送统一 `PlaybackSnapshot`（`sourceId`、`trackId`、`title`、`artist`、`album`、`durationMs`、`positionMs`、`positionCapturedAtMs`、`queueVersion`、`queueRef`），目标端按优先级处理，**成功出声后回发 `ack` 暂停原设备**：

1. **L1 插件音源直调（主路径，兼容上游全部社区插件）**：双端均安装且启用相同 `sourceId` 插件时，直接调用目标端插件音源 API 获取播放流并 `seek`，无需中转音频数据。
2. **L2 跨音源搜索匹配**：目标端未安装同名插件、插件未登录或曲目不可用时，使用 `title + artist + album + durationMs` 触发目标端当前激活插件音源搜索匹配（复用 JMusic 外部歌单逐行匹配逻辑）。
3. **L3 本地无损原始串流 + 元数据代理（兜底）**：源端播放本地文件（FLAC/WAV/MP3 等）时，提供一次性 Token 保护且校验曲目 ID 白名单（严防目录穿越）的只读端点：
   - `/stream/:trackId`：支持 HTTP `Range`（`206 Partial Content`），`File.openRead(start, end)` 流式直传，零转码、零外部依赖。
   - `/artwork/:trackId`：代理本地内嵌/同目录封面图，保证手机端视觉完整。
   - `/lyrics/:trackId`：代理本地歌词文件/内嵌歌词，保证手机端歌词同步。
4. **精准进度衔接**：相比单纯用 `RTT / 2`，接力真正的偏差来自目标端**建流与首帧缓冲耗时**。做法为：目标端进入 `playing` 首帧回调后，结合 `positionCapturedAtMs` 与当前估算耗时做一次轻校准 `seek`（偏差超过阈值才微调，避免卡顿）。

### 4.4 平台专项适配与内置诊断
* **Android 后台保活**：将 WebSocket 心跳、重连与监听服务生命周期挂载至 JMusic 现有 Media Foreground Service，切回前台触发一次状态校验。
* **Android 物理音量键遥控**：处于遥控模式时，在 `MediaSession` 上挂载 `VolumeProviderCompat` 将硬件音量步进事件映射为远端音量指令。**注**：部分国产 ROM 对锁屏/后台接管限制严格，保留界面软件音量滑块作为主路径兜底。
* **Windows 防火墙与休眠提示**：首次开启局域网服务时检测并引导放行入站端口；当手机正在 L3 串流桌面本地文件时，界面提示“电脑休眠/合盖/退出将中断音频流”。
* **内置网络诊断页**：在设置内提供只读自检面板，实时显示监听端口、活跃网卡 IP（IPv4/IPv6/Tailscale）、mDNS 注册状态、端口连通性自测与最近 50 条信令/错误日志。

---

## 5. 核心模块二：外观与主题插件引擎 (`theme_engine`)

因已放开双端 UI 改造限制，本模块直接以声明式配置驱动全局 `ThemeData` 与定制 `ThemeExtension`，同时覆盖基础视觉与深度组件微调，不侵入 QuickJS 插件执行性能。

### 5.1 能力分层（P0 + P1 + P2）
* **P0（全局 Token 与字体）**：亮/暗色背景、表面色、主次文字色、强调色、全局圆角、毛玻璃模糊度与透明度；系统字体与包内 `.ttf`/`.otf` 多字重字体加载，**UI 字体**与**歌词字体**独立配置。
* **P1（播放页与通用组件微调）**：歌词对齐方式、字号、行距、译文缩放比例、非当前行模糊度、封面圆角、背景取色混合强度；歌曲列表紧凑/舒适密度、侧边栏显隐。
* **P2（动态取色钩子）**：基于封面主色（Palette）的动态 Token 推导规则（如饱和度上限、对比度自动校正、主次背景渐变参数）。

### 5.2 `.ypmtheme` 主题包规范
主题以 **`.ypmtheme`（标准 ZIP 压缩包）** 分发，根目录包含 `theme.json` 与 `assets/` 子目录，支持双端一键离线导入与热切换（免重启）：

```json
{
  "schemaVersion": 2,
  "id": "theme-minimal-glass",
  "name": "Minimal Glass",
  "version": "1.0.0",
  "type": "theme",
  "fonts": {
    "ui": {
      "family": "CustomUI",
      "weights": {
        "400": "./assets/Inter-Regular.ttf",
        "600": "./assets/Inter-SemiBold.ttf",
        "700": "./assets/Inter-Bold.ttf"
      }
    },
    "lyrics": {
      "family": "CustomLyrics",
      "weights": {
        "400": "./assets/LyricsFont-Regular.otf",
        "700": "./assets/LyricsFont-Bold.otf"
      }
    }
  },
  "tokens": {
    "dark": {
      "background": "#0E1015",
      "surface": "#171A22",
      "textPrimary": "#F5F7FA",
      "textSecondary": "#9BA3B4",
      "accent": "#7C6CFF",
      "radiusMd": 12,
      "glassBlur": 20,
      "glassOpacity": 0.65
    }
  },
  "nowPlaying": {
    "lyricsAlign": "left",
    "lyricsFontSize": 28,
    "lyricsLineHeight": 1.6,
    "translationScale": 0.62,
    "inactiveLyricsBlur": 2.0,
    "coverRadius": 16,
    "paletteMixStrength": 0.45
  },
  "layout": {
    "trackListDensity": "comfortable",
    "showSidebar": true
  },
  "dynamicPalette": {
    "enabled": true,
    "maxSaturation": 0.55,
    "enforceMinContrast": 4.5
  }
}
```

### 5.3 安全校验、字体与安全模式
* **包安全校验**：解压与解析时严格校验 `source`/字体相对路径（禁止 `../`、绝对路径及符号链接逃逸）；限制解压后总大小与单文件上限（防范 zip bomb 与 OOM）。
* **多字重与 CJK 体积控制**：强制引导主题作者使用可再分发字体协议（如 OFL），避免完整大体积 CJK 字体（15–25MB+）拖垮移动端内存；字体通过 `FontLoader` 异步注册完成后触发安全重建并处理加载失败回退。
* **对比度与启动安全模式**：
  - 导入主题时自动检查关键前景/背景对比度并提示风险。
  - 提供**安全模式启动 / 一键回滚默认主题**（及环境变量/快捷键重置），防止损坏或低对比度主题锁死 UI。

---

## 6. 性能优化专项策略

围绕本项目新增模块与 Flutter 渲染瓶颈定向优化，不盲改上游播放内核：

1. **渲染与毛玻璃防掉帧**：
   - 封面模糊背景在**切歌时离屏渲染并缓存纹理**，禁止在滚动歌词每帧叠加全屏 `BackdropFilter`。
   - 滚动歌词列表、播放进度条、封面区域均包裹 `RepaintBoundary` 隔离重绘。
   - 对主题配置中的 `glassBlur` 和 `inactiveLyricsBlur` 设置安全上限，并提供「低配/省电简化模糊」开关。
2. **后台 Isolate 分流**：
   - `.ypmtheme` ZIP 解压与安全校验、`theme.json` 解析、封面 Palette 取色计算、大型歌单序列化/Diff 统一移入后台 `Isolate`，确保切歌与切主题主线程不掉帧。
3. **网络与移动端省电**：
   - 进度条采用**事件驱动 + 客户端本地按倍速平滑插值推进 + 5–10 秒低频漂移校准**，绝不靠高频 WebSocket 广播刷屏。
   - 队列同步只传 `queueVersion` 与 delta，避免千首大歌单反复全量推送。
4. **流式 I/O 与字体内存**：
   - `/stream/:trackId` 严格使用 `File.openRead(start, end)` 分块写入响应，严禁整文件读入内存。
   - 仅加载当前激活主题的字体文件；切换主题后及时清理临时缓存并提示未释放的旧资源。

---

## 7. 测试与质量保障

1. **协议与仲裁单测**（`ypm-extensions-core`）：
   - 覆盖 `revision` / `timestampMs` / `deviceId` 并发双写收敛、`originDeviceId` 回环丢弃、断线重连恢复、`queueVersion` 增量一致、协议版本降级与 `Bearer Token` 拒绝未授权请求。
2. **安全与鲁棒性测试**：
   - 主题包路径穿越（`../`）、超大 ZIP、缺失字段、非法颜色值与坏字体文件兜底测试。
   - `/stream`、`/artwork`、`/lyrics` 端点目录穿越与过期/伪造 Token 拦截测试。
3. **真机兼容矩阵**：
   - Windows 桌面端（含防火墙放行、休眠中断提示）× Android 真机（同 Wi-Fi、AP 隔离手动直连、IPv6、Tailscale 流量跨网、前台保活与国产 ROM 音量键降级验证）。

---

## 8. 分阶段开发路线图（单主分支全量交付）

> 周期按**单人较专注开发**估算（业余时间建议乘以 1.5–2×），全阶段合入 `feat/connect-and-theme` 后统一发布 `v1.0.0`。

| 阶段 | 预计周期 | 核心交付物 | 验收标准 (DoD) |
| :--- | :--- | :--- | :--- |
| **Phase 0：审计与基线冻结** | 2–3 天 | 审计 `YesPlayMusic v3.1.1` 与 `JMusic v3.1.2` 的控制器接口、UI 结构、Flutter 3.50/设计包版本差异；初始化单仓、`upstream-ref`、`PATCHES.md`、核心包骨架与 SSH 签名 | 双端依赖挂载点与插件 API 零改动边界审计清晰，仓库与签名配置就绪（本地 SDK 安装完毕后即可干净编译） |
| **Phase 1：TLS 信令与单向遥控** | 4–6 天 | 自签 TLS（`wss://`）、证书指纹钉扎、能力协商握手、配对码、对等双写状态模型、桌面端胶水层与手机遥控页 | 手机扫码/输 IP 建立加密连接，实时查看封面/进度，完成播放/暂停、切歌、拖进度与调音量 |
| **Phase 2：双向接力与插件直调** | 6–8 天 | mDNS（含 Android `MulticastLock`）、多地址二维码、双端开放服务端、`queueVersion` 增量同步、L1 插件直调与 L2 跨音源搜索、起播校准、双端设备弹窗 | 局域网自动发现；**L1 同插件接力 ≤1.5s**、**L2 跨音源匹配 ≤3–5s**（视搜索网络），出声后再暂停原端 |
| **Phase 3：L3 串流、跨网与保活** | 5–7 天 | `/stream` Range 流式直传 + `/artwork` & `/lyrics` 代理、`libmpv` 回环 TLS 代理、Android 前台保活、物理音量键、Windows 防火墙引导、网络诊断页 | 本地 FLAC 切手机可出声且支持拖动并显示封面歌词（**L3 首帧 ≤3s 局域网**）；切流量走 IPv6/Tailscale 可接力 |
| **Phase 4：外观与主题引擎（P0–P2）** | 8–12 天 | `.ypmtheme` 解压校验、后台 Isolate 解析与 Palette 取色、多字重 `FontLoader`、安全模式、双端播放页/歌词页/列表全量改造、性能渲染优化 | 双端导入同一份 `.ypmtheme` 实时热生效（含分离 UI/歌词多字重字体、毛玻璃与歌词样式），低配不明显掉帧，坏主题可一键回退 |
| **Phase 5：测试打磨与统一发布** | 4–6 天 | 完成契约/安全单测与真机矩阵验证；GitHub Actions 自动构建（`.exe`/`.dmg`/`.apk`）；GPL-3.0 合规检查与文档收尾 | 全部测试通过，发布正式 Release `v1.0.0` 及完整合规声明，社区插件兼容性回归 100% 通过 |

---

## 9. 公开开源合规、版权保护与分发规范

### 9.1 版权声明与协议策略
1. **统一采用 GPL-3.0**：本 Monorepo（含 `packages/ypm_extensions_core` 与 `apps/desktop`、`apps/android`）统一采用 **GPL-3.0**。GPL-3.0 的核心保障是**要求任何分发衍生作品的个人或项目继续以 GPL-3.0 开源并保留原作者署名**（而非禁止他人合法复用或合并）。
   - 注意：`GPL-3.0-or-later` 允许下游选择升级至未来 GPL 版本；若希望严格锁定 v3，可改为 `GPL-3.0-only`（须与上游许可条款保持兼容）。
2. **统一文件版权头**：所有新建源码文件顶部统一添加：
```dart
// Copyright (c) 2026 <你的名字或 GitHub ID>
// SPDX-License-Identifier: GPL-3.0-or-later
```
3. **Commit 签名与 Release 留痕**：开启 GitHub SSH/GPG Commit 签名并保留 `Verified` 徽章；关键里程碑打语义化内部预发布 Tag 或 Release 固化公开时间线。

### 9.2 独立分发合规检查清单
公开发布安装包（`.exe` / `.dmg` / `.apk`）前逐项核对：
- [ ] 正式公开发布前将仓库设为 Public，以 **GPL-3.0** 完整开源并提供对应源码。
- [ ] 原样保留上游 `LICENSE`、`THIRD_PARTY_NOTICES.md` 及原源码文件版权注释（保留 `qier222` 与 `zhuzhengjundev` 署名）。
- [ ] 更换独立项目名称与 Logo，避免沿用「YesPlayMusic」原名造成品牌混淆。
- [ ] 隔离 Android `applicationId`（如 `com.你的域名.项目名`）及桌面端本地配置/缓存目录名，确保与原版可共存安装。
- [ ] 保持播放器本体纯净，**不内置任何盗版/破解/未授权在线音乐源**。
- [ ] 示例 `.ypmtheme` 包内若附带字体文件，确认其为可合法再分发的开源字体协议（如 SIL OFL）。

### 9.3 `README.md` 上游致谢与协议声明模板
```markdown
## 与上游项目的关系

本项目基于 [qier222/YesPlayMusic](https://github.com/qier222/YesPlayMusic)（桌面端）与 [zhuzhengjundev/JMusic](https://github.com/zhuzhengjundev/JMusic)（Android 移植版）的选定版本基线进行二次开发，原版播放器核心架构、基础界面与插件沙箱均归原作者及贡献者所有。

本项目主要新增与改造了以下特性：
- **跨设备无缝接力与远程控制**：完整兼容上游社区插件生态，支持局域网自动发现、自签 TLS 指纹钉扎直连、实时状态与队列同步、多级曲目接力（插件直调 / 跨音源匹配 / 本地无损原始串流与封面歌词代理）。
- **外观与主题插件引擎**：支持 `.ypmtheme` 声明式主题包、多字重 UI/歌词字体分离配置、播放页/列表深度样式定制、动态封面取色及安全模式回退。

## 开源协议

本项目遵循 [GPL-3.0](./LICENSE) 开源协议。所有新增模块版权归本项目作者所有，第三方组件许可证详见 [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md)。
```

---

## 10. `v1.1.0` 升级规划与架构定案（2026-12-20）

### 10.1 里程碑状态
- **`v1.0.0-rc.3` 双端真机联调已跑通**：Windows（`3.1.1+3`，`profile=any` 防火墙规则）× Android（`3.1.2+3`）在同一局域网下已验证**自动发现、AirPlay 式首次 6 位 PIN 配对、记住设备与跨端 Connect 接力**可用。

### 10.2 架构定案：坚守 Flutter 三端同构，不转 Go / MyGo（上游 `v3.2.0`）
上游 `qier222/YesPlayMusic v3.2.0`（2026-12-19）将桌面端从 Flutter 重写为 Go 1.27.3 + `egoist/mygo`，但 `zhuzhengjundev/JMusic` 仍停留在 Flutter `v3.1.2`。结合本项目核心诉求（**未来上 macOS、极致能效比、少折腾、兼容上游全部插件**），正式定案如下：

| 维度 | 结论与客观依据 |
| :--- | :--- |
| **双端 / 三端同构** | `packages/ypm_extensions_core`（Connect + Theme Engine）100% 共享于 Windows / macOS / Android；转 Go/MyGo 会导致桌面与 Android 永久分裂为两套代码 |
| **能效比与底层性能** | 音频解码（`libmpv` C）、插件沙箱（`QuickJS` C）、图形渲染（Metal/Skia C++）本身就是原生层；坚守 Flutter 仅多 ~40–80MB 常驻内存，通过后台零重绘与按需定时器即可达成极低功耗 |
| **维护成本** | `egoist/mygo` 为早期小众框架；坚守 Flutter 可零重写成本复用仓库现有 `apps/desktop/macos` 工程 |
| **插件生态兼容性** | 上游 `v3.2.0` 明确声明 `Plugins and their API are unchanged`（JS 协议与宿主语言无关）；只需按需增量补齐新接口即可 100% 通吃 |

### 10.3 Phase A：Flutter 极致能效比与低功耗优化（P0，不触碰 `lib/plugin/`）
目标：后台纯听歌时 **GPU 渲染归零、CPU 仅剩 `libmpv` 解码（<1%）**，内存平稳可控。

1. **Connect 500ms 进度插值按需启停**：在双端 `connect_controller.dart` 将 `_interpTimer` 改为引用计数 `attachRemoteProgressUi()` / `detachRemoteProgressUi()`，仅当 Connect 弹窗打开时才运行 500ms 节拍，关闭弹窗即零唤醒。
2. **局域网 UDP 发现自适应退避**：在 `packages/ypm_extensions_core/lib/connect/discovery.dart` 中，已连上设备或处于后台/最小化时，广播周期自动降频至 **20–30 秒**；打开 Connect 弹窗时仍立即 `sendProbeNow()` 保持 `<300ms` 秒发现。
3. **窗口最小化 / 后台零重绘守卫**：监听 `AppLifecycleState.hidden / paused`，后台听歌时暂停歌词非当前行高斯模糊、频谱跳动与封面动效，切回前台瞬间恢复。
4. **图片缓存上限与内存防膨胀**：在双端 `main.dart` 为 `PaintingBinding.instance.imageCache` 设定上限（桌面 120 张 / 120MB，Android 80 张 / 80MB），防止长歌单快速滚动后常驻内存持续爬升。
5. **验收指标**：后台连续播放 10 分钟，对比优化前后的 CPU 占用、GPU 唤醒次数与内存峰值。

### 10.4 Phase B：macOS 原生适配与 CI 自动构建检查（P0）
目标：借助 GitHub Actions `macos-latest` 提前打通 macOS 编译打包与 macOS 15+ 局域网权限暗坑。

1. **macOS 15+ 局域网 Connect 权限声明**：
   - `apps/desktop/macos/Runner/Info.plist` 新增 `NSLocalNetworkUsageDescription` 与 `NSBonjourServices`（`_ypmconnect._tcp`）。
   - `apps/desktop/macos/Runner/Release.entitlements` 补齐 `com.apple.security.network.server = true`。
2. **macOS 并存隔离核查**：
   - `apps/desktop/macos/Runner/Configs/AppInfo.xcconfig` 隔离 `PRODUCT_BUNDLE_IDENTIFIER` 为 `com.sw1m813.musicplayernext`、应用名 `MusicPlayerNext`。
   - 核查桌面端 `AppState.supportDir()` 在 `Platform.isMacOS` 下使用 `~/Library/Application Support/MusicPlayerNext`。
3. **CI 接入 `macos-latest` 构建**：
   - `.github/workflows/ci.yml` 新增 `desktop-macos` job（执行 `flutter analyze`、`flutter test test/extensions`、`flutter build macos --release` 并上传 `.app` artifact）。
   - 调整 Windows / Android CI job 优先运行 `flutter test test/extensions`，避免上游未改动的 POSIX 夹具导致 CI 误报。

### 10.5 Phase C：上游 `v3.2.0` 插件新能力向后兼容（P1，按需开关）
> **红线策略升级**：原约定为“零改动 `apps/*/lib/plugin/**`”。实施 Phase C 时调整为：**严禁破坏现有 3.1 插件 API，仅允许增量向后兼容扩展，且每个新接口必须补齐契约单测。**

| 优先级 | 插件 / 宿主特性 | 设计说明 |
| :--- | :--- | :--- |
| **高优** | `followedArtists` 艺人接口双模式兼容 | 优先调用 `followedArtists`；旧版插件仅支持 `library({kind: "artists"})` 时自动回退，新老插件 100% 通吃 |
| **高优** | `AudioStream.expiresAt` 自动续期 + 截断重试 | 播放地址过期或流被截短提前结束时，保留当前进度重新请求 `stream()` 续播一次 |
| **中优** | 独立歌词插件选择 | 允许在设置中指定支持 `lyrics` 的插件作为全局独立歌词来源（与当前音源解耦） |
| **低优（可选）** | `player: ["control"]` 插件控播权限 | 默认关闭、按插件独立授权/撤销；无外部桥接需求可延后 |

### 10.6 可选附加项（后续版本按需合入）
- **Android 应用内更新**（借鉴 `JMusic main` 分支）：检测 GitHub Release 新版本并应用内下载安装 APK。
- **按一级文件夹听歌**（借鉴 `YesPlayMusic v3.2.0`）：在本地音乐库新增可开关的「文件夹」页签。
- **Windows 单实例唤窗**：再次启动 `YesPlayMusic.exe` 时自动唤回已有窗口。
