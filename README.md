# music-player-next（临时仓库名）

> 本仓库为**私有开发 Monorepo**，正式品牌名称与 Logo 确定后再更名并转为公开仓库分发。

## 目录结构

```text
├── packages/ypm_extensions_core/   # 共享纯 Dart 核心包（Connect 协议与 Theme Engine Schema，GPL-3.0）
├── apps/desktop/                   # 桌面端（基于 qier222/YesPlayMusic v3.1.1 Flutter 稳定基线）
├── apps/android/                   # Android 端（基于 zhuzhengjundev/JMusic v3.1.2 基线）
├── docs/                           # Phase 0 架构审计与设计文档
├── PATCHES.md                      # 上游原文件修改清单
└── yesplaymusic_jmusic_fork.md     # v2.1 开发规划文档
```

## 与上游项目的关系

本项目基于 [qier222/YesPlayMusic](https://github.com/qier222/YesPlayMusic)（`v3.1.1`，最后一个 Flutter 稳定版本）与 [zhuzhengjundev/JMusic](https://github.com/zhuzhengjundev/JMusic)（`v3.1.2`）的冻结快照进行二次开发，原版播放器核心架构、基础界面与 QuickJS 插件沙箱均归原作者及贡献者所有。

> 注：`qier222/YesPlayMusic` 上游 `main`（3.2+）已转向 Go/MyGo 重写；本项目当前锁定 `v3.1.1` + `JMusic v3.1.2` 双端同构 Flutter 基线，以确保 100% 兼容上游现有社区插件并共享同一套 `ypm_extensions_core` 核心包。

本项目主要新增与改造了以下特性：
- **跨设备无缝接力与远程控制**：完整兼容上游社区插件生态，支持局域网自动发现、自签 TLS 指纹钉扎直连、实时状态与队列同步、多级曲目接力（插件直调 / 跨音源匹配 / 本地无损原始串流与封面歌词代理）。
- **外观与主题插件引擎**：支持 `.ypmtheme` 声明式主题包、多字重 UI/歌词字体分离配置、播放页/列表深度样式定制、动态封面取色及安全模式回退。

## Git 分支说明

- `upstream-ref`：干净的上游基线快照分支（`YesPlayMusic v3.1.1` + `JMusic v3.1.2`），仅用于对照 `git diff`。
- `main`：Monorepo 骨架与稳定基线。
- `feat/connect-and-theme`：全量二开主线分支。

## 开源协议

本项目遵循 [GPL-3.0](./LICENSE) 开源协议。所有新增模块版权归本项目作者所有，第三方组件许可证详见各应用目录下的 `THIRD_PARTY_NOTICES.md`。
