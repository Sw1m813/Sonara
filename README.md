# music-player-next

> **状态说明**：当前处于私有开发阶段（临时仓库名，正式公开前将完成品牌重命名与包名切割）。

基于双端 Flutter 同构基线整合的跨平台音乐播放器实验与二次开发仓库（Monorepo）。本项目将桌面端与安卓端统一纳入单仓管理，通过共享 Dart 核心包 `ypm-extensions-core` 探索跨设备播放同步、接力及扩展能力。

---

## 项目来源与致谢 (Credits & Upstream)

本项目基于以下两个优秀的开源项目进行整合与二次开发，谨向原作者及所有社区贡献者致谢：

| 模块 | 上游项目 | 冻结基线版本 | 对应 Commit SHA | 原仓库协议 |
| :--- | :--- | :--- | :--- | :--- |
| **桌面端基础** | [qier222/YesPlayMusic](https://github.com/qier222/YesPlayMusic) | `v3.1.1` (Flutter) | `<填入 v3.1.1 Commit SHA>` | `<填入原仓库协议，见子目录 LICENSE>` |
| **安卓端基础** | [zhuzhengjundev/JMusic](https://github.com/zhuzhengjundev/JMusic) | `v3.1.2` (Flutter) | `<填入 v3.1.2 Commit SHA>` | `<填入原仓库协议，见子目录 LICENSE>` |

### 历史记录与溯源说明
为保持 Monorepo 主分支提交记录清晰并控制仓库体积，本项目未将上游完整历史合并至 `main` 分支，而是采用以下方式保留完整溯源：
1. 完整拷贝上述冻结版本的源码，并严格保留原目录的 `LICENSE` 文件及源码版权声明头；
2. 仓库内另建只读参考分支 `upstream-ref`，用于留存上游基线对照与审计查证；
3. 首次导入提交的 Commit Message 中已记录上游仓库地址、确切版本 Tag 与 Commit SHA。

> **免责声明 (Disclaimer)**
> 本项目为独立维护的社区衍生版本，与 `YesPlayMusic`、`JMusic` 原作者及上游仓库**无任何官方隶属或背书关系**。使用或构建过程中遇到的任何问题、Bug 或功能建议，请直接在本仓库提交 Issue，**请勿反馈至上游仓库打扰原作者**。

---

## 本项目的主要改动

在保留上游基础播放与交互能力的前提下，本仓库的增量工作集中在：

- **双端同构单仓化**：以同为 Flutter 架构的 `v3.1.1` / `v3.1.2` 为统一起点，消除双端技术栈割裂；
- **共享核心包 `ypm-extensions-core`**：抽离跨端通用的状态协议、同步逻辑与扩展基础设施，由桌面端与安卓端共同复用；
- **跨设备体验整合**：围绕桌面端与移动端之间的播放状态同步与控制接力进行适配；
- **工程化规范**：统一单仓目录结构、本地开发流程与构建配置。

---

## 仓库结构与分支约定

### 目录概览
```text
music-player-next/
├── packages/
│   └── ypm-extensions-core/   # 双端共享的 Dart 核心与扩展包
├── apps/
│   ├── desktop/               # 桌面端（基于 YesPlayMusic v3.1.1，保留原 LICENSE）
│   └── android/               # 安卓端（基于 JMusic v3.1.2，保留原 LICENSE）
├── docs/                      # 架构规划文档（v2.1+）与协议说明
└── README.md
