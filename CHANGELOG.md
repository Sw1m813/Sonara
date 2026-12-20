# Changelog

所有面向 `feat/connect-and-theme`（基于 `YesPlayMusic v3.1.1` + `JMusic v3.1.2` 冻结基线）的重要变更均记录于此。

## [v1.0.0-rc1] — 2026-12-20（本地已完成，待审阅推送）

### 新增（Added）
- **共享纯 Dart 核心包 `packages/ypm_extensions_core`（GPL-3.0）**：
  - Connect 通信与安全协议：能力协商握手（`protocolVersion` + `capabilities`）、对等双写状态仲裁（`revision → timestampMs → deviceId` + `originDeviceId` 防回环 + `HandoffGuard` 暂停回环抑制）、`queueVersion` 增量队列模型、基于 `pointycastle` 的 RSA-2048 自签 TLS X.509 证书生成与常量时间 SHA-256 指纹钉扎、6 位配对码（含有效期与尝试次数限流）、Bearer Token 鉴权。
  - L3 无损本地串流与元数据代理：`LocalMediaWhitelist`（不透明随机 `streamId` + 时效 Token，防目录穿越）、`GET /stream/:id` HTTP `Range` `206 Partial Content`（严格 `File.openRead(start, end)` 流式分块直传）、`GET /artwork/:id` 封面代理、`GET /lyrics/:id` 歌词代理（保留 `[mm:ss.xx]` 时间戳 LRC）。
  - 客户端与回环代理：`ConnectClient`（严格证书指纹钉扎、多候选地址故障转移、15s 心跳、RTT 估算、指数退避重连）与 `LoopbackTlsProxy`（`127.0.0.1` 终止已钉扎 TLS 后喂给 `libmpv`，避免禁用播放器 TLS 校验）。
  - 局域网发现与三层匹配：`ConnectMdnsDiscovery`（`_ypmconnect._tcp` 广播/发现，遇网络拦截优雅降级）与 `TrackHandoffMatcher`（L1 插件音源直调、L2 跨音源模糊搜索、L3 本地流路径生成）。
  - Theme Engine 核心：`.ypmtheme` v2 JSON Schema 与安全范围钳位、WCAG 2.1 对比度计算与 P2 动态封面主色推导、`YpmThemePackageLoader` ZIP 安全加载器（防路径穿越、防 Zip Bomb 30MB/12MB/128 条目上限、低对比度警告）。
- **双端 Connect 业务层与 UI（纯 `widgets.dart`，零 `material.dart` 引入）**：
  - 播放栏 Connect 图标入口与设备接力/遥控弹窗（实时进度本地平滑插值、播放/暂停/切歌/音量、一键将本机播放接力到对端或拉取对端播放）。
  - 设置页新增 **Connect** 标签页：服务开关（默认关闭）、端口配置、多地址配对二维码（`qr_flutter`）、6 位配对码、配对串复制/粘贴、手动 IP/IPv6/Tailscale 直连、Windows 防火墙检查引导、L3 电脑休眠断流提示、网络自检与最近 50 条信令诊断日志。
  - Android 原生能力扩展：新增 `yesplaymusic/connect` `MethodChannel`、`WifiManager.MulticastLock` 组播锁、`MediaSession` `VolumeProvider` 物理音量键遥控远端音量，以及 `mobile_scanner 7.5.1` 真机相机扫码配对页面。
- **双端 Theme Engine P0–P2 运行时与内置示范主题包**：
  - 后台 `Isolate.run`（静态入口，无闭包捕获风险）异步解包校验 `.ypmtheme`。
  - 多字重 `FontLoader` 动态加载并支持 **UI 字体** 与 **歌词字体** 独立配置。
  - 内置 2 个合规 SIL OFL（复用 `Archivo` 字重）`.ypmtheme` 示范主题包：`Minimal Glass`（暗色毛玻璃）与 `Warm Paper`（暖色浅主题 + 紧凑列表）。
  - 安全模式与防砖机制：`applying.lock` 崩溃哨兵（首帧渲染回调后清理）+ `YPM_SAFE_THEME=1` 环境变量触发自动回退默认主题，以及设置页一键恢复默认主题。
  - 设置页新增 **外观主题** 标签页：预设切换、外部 `.ypmtheme` 导入、低配/省电简化模糊开关、P2 封面动态取色开关、紧凑列表密度、侧边栏显隐（隐藏后左上角保留一键恢复按钮）、歌词对齐/字号/行距/非当前行模糊与封面圆角实时微调。
- **CI/CD 与文档**：
  - 新增 `.github/workflows/ci.yml`（覆盖 `core`、`desktop`、`android` 与 `compliance` 插件红线自动检查）。
  - 新增双端集成测试：`test/extensions/connect_integration_test.dart`、`test/extensions/theme_engine_integration_test.dart`。
  - 更新 `PATCHES.md`，新增 `docs/acceptance_checklist.md`。

### 变更（Changed）
- **共存隔离**：Android `applicationId` 改为 `com.sw1m813.musicplayernext`、应用标签改为 `MusicPlayerNext`；桌面端配置与缓存目录 leaf 改为 `MusicPlayerNext`（保留测试 `_testRoot` 隔离），窗口标题改为 `MusicPlayerNext`，可与原版 YesPlayMusic / JMusic 并存安装。
- **构建镜像修复**：`apps/android/android/gradle/wrapper/gradle-wrapper.properties` 从下载损坏（988B）的腾讯云镜像切换至官方 `services.gradle.org/distributions/gradle-9.5.0-all.zip`。

### 安全（Security）
- Connect 默认关闭监听端口；开启后强制自签 TLS + 证书指纹钉扎 + Bearer Token/时效流 Token 鉴权。
- 严禁传输本地文件系统绝对路径；`/stream`、`/artwork`、`/lyrics` 仅服务白名单不透明 ID 并拦截 `..`、`/`、`\`、`:` 目录穿越。
- `.ypmtheme` 包解压强制校验路径穿越、总大小（30MB）、单文件大小（12MB）、条目数（128）与字体扩展名（`.ttf`/`.otf`）。

### 性能（Performance）
- 进度条采用事件驱动 + 客户端本地倍速插值 + 6s 低频漂移校验，队列拆分 `queueVersion` 懒加载。
- 主题包解析卸载至后台 `Isolate`；非当前行模糊置于 `RepaintBoundary` 内并受 `reducedBlurMode` 低配开关保护；动态强调色计算结果按 `(theme, dark, seed, bg)` 缓存。
- L3 音频串流严格使用 `File.openRead(start, end)` 分块直传，严禁整文件读入内存。

### 兼容性与合规（Compatibility & Compliance）
- **QuickJS 社区插件 API 100% 零改动**：`git diff upstream-ref..HEAD -- apps/desktop/lib/plugin apps/android/lib/plugin` 为空。
- 完整保留根目录、`packages/ypm_extensions_core` 与双端 `LICENSE`、`THIRD_PARTY_NOTICES.md`；全部新增源码文件包含 SPDX `GPL-3.0-or-later` 版权头。
- 所有本地提交均使用 SSH ed25519 签名（未推送，保持仓库为 Private）。
