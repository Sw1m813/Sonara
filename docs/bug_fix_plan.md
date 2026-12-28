# MusicPlayerNext 全量 Bug 修复与体验升级规划

> 基于 2026-12-22 全源码静态审查结果整理。排序规则：**先按严重性，再按用户体验影响排序**。
>
> 状态说明：审计发现均需通过自动化测试、桌面窗口测试、Android 真机测试及 macOS/Linux 构建验证后，才能标记为“已修复”。

## 0. 总体原则

1. **先保证不放错歌、不爆音、不丢数据、不越权，再增加新功能。**
2. P0 修复完成前，不扩大音频 DSP、Connect 或插件权限面。
3. 修复必须同时覆盖 Windows、Android、macOS、Linux；平台差异通过共享核心逻辑和平台适配层收敛。
4. 所有异步播放、缓存、连接、安装流程都使用代次令牌、取消令牌或串行队列，禁止用“最后一次状态猜测”解决竞态。
5. 所有持久化写入采用临时文件 + flush（可行时）+ 原子替换，并保留损坏文件恢复策略。
6. 每个 Bug 必须附带回归测试；无法在 CI 复现的原生问题必须有手工验收步骤。

---

# P0：阻断性稳定性、安全与数据保护

## P0.1 播放绝不放错歌

### 已发现问题

- 快速切歌 A→B、A→B→A 可能产生幽灵音频或并发打开多个引擎实例。
- 队列下一首加载失败后，`onCompleted` 可能被永久吞掉，播放卡死。
- 播放相同曲目、重复曲目或上一首时，UI 进度归零但 mpv 没有真正 seek/restart。
- 桌面端遇到不可用歌曲可能直接停止，而 Android 已有自动跳过逻辑。
- 远端 Connect 模式下，部分 seek、音量、队列变更仍作用于本机。

### 修复方法

1. 在桌面和 Android `AppState._sync()` 引入单调递增的 `syncGeneration`，每次目标曲目或播放意图变化都递增。
2. 每个 `open/stop/seek/play` 只允许当前 generation 提交结果；旧请求完成后必须主动停止/释放其引擎资源。
3. 将 `_loadedKey` 与“正在加载的目标”分离，避免用空 key 判断是否需要停止旧引擎。
4. 对 `onCompleted` 使用显式状态机：`armed → opening → playing → failed → fallback/skip`，下一曲打开失败时清除 queued 标记并继续执行完成处理。
5. `playTrack`、`prev`、循环模式和重复 key 场景统一调用 `_restartLoadedTrack()`，确保真实 seek 到 0。
6. 把 Android 的 unavailable 自动跳过逻辑抽到共享播放策略；连续播放自动跳过，用户直接点击不可用歌曲时给出明确错误。
7. 所有远端播放 API（seek、setVolume、addNext、addToQueue、removeQueueAt、clearQueue、play mode）统一经过 `isControllingRemote` 路由。

### 验收

- 连续执行 100 次 A/B/A 快速切换，最终只有目标曲目有声音。
- 删除队列下一曲、断网、过期 URL、缓存文件缺失时，队列继续或明确跳过，不死停。
- 本机播放和远端播放各自执行 seek、音量、队列修改，不能串台。

## P0.2 消除爆音、错误音量与音频焦点问题

### 已发现问题

- 睡眠淡出结束时可能先恢复音量、后完成暂停，产生音量爆发。
- Android 未完整处理 AudioFocus 与耳机/蓝牙断开。
- EQ 滑动更新并发执行，可能造成 DSP 链状态错乱。
- ReplayGain `on_load` 在预取下一曲时可能读取当前曲目的增益。

### 修复方法

1. 睡眠定时器使用串行 fade 状态机：先等待 `pause` 完成，再恢复内部 fade；暂停/跳曲也加入 30–60ms 微淡出。
2. Android `PlaybackService` 请求/释放 `AudioFocus`，处理 duck、transient loss、永久 loss 和 `ACTION_AUDIO_BECOMING_NOISY`。
3. `setEq` 使用单写者队列或 debounce + generation，只提交最新参数；禁止并发 `af`/`af-command` 重建。
4. ReplayGain 不读取全局 `playlist-pos` 判断 on_load 曲目，改用 mpv 当前媒体 path/key 或明确的 track token。
5. 给输出音量增加限幅、NaN/Infinity 防护和恢复时的最大斜率。

### 验收

- 睡眠倒计时结束、暂停、跳曲、拔耳机、导航播报均无爆音。
- 连续拖动 EQ 10 秒，最终 DSP 参数与 UI 完全一致。
- 随机播放和预取模式下每首歌的 ReplayGain 都对应自身元数据。

## P0.3 设置、队列、主题和插件数据不丢失

### 已发现问题

- `prefs.json`、插件设置等存在非原子写入。
- 主题 `applying.lock` 在托盘/最小化启动时可能误触发安全模式并清空外观设置。
- 播放进度保存反复序列化完整大队列。
- 插件卸载先删目录再停进程，Windows 上可能静默失败并重新加载插件。

### 修复方法

1. 建立共享 `AtomicJsonStore`：写入 `.tmp`，flush 后原子替换；启动时校验 JSON，损坏则从 `.bak` 恢复。
2. prefs 在内存中缓存，getter 不再同步读盘；写入通过串行队列批处理。
3. 将 `player.json` 拆为静态队列快照和轻量进度 checkpoint，减少频繁序列化。
4. `applying.lock` 只在真正应用第三方主题时建立，并写入时间、PID、版本；托盘启动不因“尚未首帧”清空用户设置。
5. 插件卸载顺序固定为：禁用入口 → 停止 isolate/子进程 → 等待句柄释放 → 删除目录 → 清理权限和 UI 槽位 → 重新加载。

### 验收

- 强制结束进程、断电模拟、重复安装/卸载后，设置、队列和主题可恢复。
- 卸载插件后首页卡片、菜单、播放页横幅和权限策略全部消失。

## P0.4 修复插件沙箱越权

### 已发现问题

- 插件自动重启丢失 `allowNetwork: false`。
- `host.openURL`、`host.webSignIn` 缺少权限和域名校验。
- `permissionsGrow` 漏检 UI/theme 权限提升。
- 撤销歌词权限后仍可能广播歌词。
- Windows IPC 关闭时存在句柄回收竞态。

### 修复方法

1. 重启插件完整传递 `allowNetwork`、`allowProcess`、player/UI/theme 策略。
2. `openURL` 仅允许用户授权的网络域名；默认弹出一次确认并限频；Android 使用 `ACTION_VIEW` Intent。
3. `webSignIn` 同时校验 URL host、cookiesOf、allowNetwork，并在 Android 实现原生 WebView 登录流程。
4. `permissionsGrow` 比较全部权限集合，包括 UI、theme、hosts，并统一 trim/lowercase。
5. 广播 playback/lyrics/scrobble 前统一检查 `pluginSafeMode` 和当前 policy。
6. IPC 关闭先取消并等待 worker 完成，再 CloseHandle；避免 isolate 直接持有可回收的裸 handle。
7. 给插件文件、响应缓存、进程、IPC、store 设置总配额，并清理失败 `.tmp`。

### 验收

- 权限撤销后自动重启、热重载、崩溃恢复都不能恢复权限。
- 恶意 URL、越权 cookies、超大响应和无限循环插件均被限制并显示原因。

## P0.5 Connect 接力必须连续可靠

### 已发现问题

- L3 只注册当前曲目，第二首使用发送端文件路径而失败。
- L3 可能携带错误歌曲歌词，所有格式被标记成 FLAC。
- 双方可能建立双连接；入站连接无法正确断开或撤销。
- 失败连接可能等待约 4 秒，错误信息不显示。
- 设备时钟偏移未补偿，重启后 revision 可能永久 stale。

### 修复方法

1. L3 改为按队列批量注册安全 track token，或按需注册下一首；禁止传输原始 OS 路径。
2. payload 为每首曲目独立携带 MIME、时长、歌词 token 和封面 token；歌词按 selected track 读取。
3. 连接层实现确定性单连接选举，替换旧 socket 前先关闭；Disconnect/Revoke 同时关闭 client 与 server peer。
4. 修复 initial connect 的异常抛出顺序、onError/onDone 去重和 HttpClient 生命周期。
5. 使用 ping/pong 的 serverAtMs 估算时钟偏移，所有进度仲裁使用单调时间或校正后的时间。
6. hello/helloAck 同步时允许新会话接管 revision，避免设备重启后永久丢状态。
7. 所有连接、配对、扫码、接力操作显示 loading、成功、失败和可重试入口。
8. 给 L3 route、封面、歌词设置 TTL/LRU 回收，并排除 LAN 流进入永久音频缓存。

### 验收

- 本地 FLAC/MP3/M4A 混合队列从桌面接力到 Android，连续播放完整队列。
- 断开、撤销、重连、双方同时启动都不会出现双播或双状态广播。

---

# P1：高影响体验、跨端一致性与可恢复操作

## P1.1 修复 Android 触屏与系统媒体体验

- CoverFlow、Similar、菜单、队列全部提供单击、长按、可见操作按钮；禁止依赖 hover 或右键。
- 修复播放页 PageView 代次切换、歌词横竖手势冲突、小屏/分屏/大字体溢出。
- Android 返回键按优先级关闭菜单、对话框、扫码层、队列层，再返回页面。
- 修复歌单吸顶工具栏透明背景。
- 补齐 Android 播放、ReplayGain、更新器和音频设置入口。
- APK 下载写入 `.tmp` 后校验长度/哈希，再原子替换；按 ABI 选择正确包并降低进度通知频率。

## P1.2 修复四端窗口、主题和无障碍交互

- 所有固定宽度页面改为 breakpoint + `Flexible`/`Wrap`/滚动容器；覆盖设置、MCP、歌单、曲库、播放页、艺术家页和底部播放栏。
- 修复浅色主题弹窗、播放页、状态栏和插件弹窗对比度；使用统一 `surface/ink/accent` token。
- 进度条处理零尺寸、取消不提交、多指锁定 pointer、拖出边界清理 hover。
- CoverFlow 处理 drag cancel、触控板滚动节流和触屏操作。
- 基础控件接入 Focus、Tab、Enter、Escape、方向键和语义状态；快捷键编辑器捕获物理修饰键并检查内置冲突。
- 所有硬编码中文、非本地化分隔符和上游品牌残留收口到 l10n。

## P1.3 修复搜索、远程详情、歌单和曲库正确性

- 搜索请求增加 generation；旧请求不能覆盖新 query/source。
- 搜索分页补齐 liked 状态、停止空页死循环、断源时结束 loading；提供 Retry。
- `Loaded<T>` 在 route 变化时取消旧请求并重置 loading；错误页保留 Back 和 Retry。
- 歌单播放使用排序/过滤后的 rows；重复曲目按 entry id 删除；修正 compact itemExtent。
- 桌面/Android 都过滤或明确置灰 unavailable 曲目。
- 专辑列表缓存排序结果，修复 comparator、空/加载/错误状态和滚动恢复。
- 远端详情错误页、评论错误、空筛选歌单都提供可恢复操作。

## P1.4 修复主题包和本地资源可靠性

- `.ypmtheme` 导出打包实际字体和背景资源，并保存 blur/dim 等完整参数。
- 统一 schema 与 `ExtConfig` 范围，导入导出 round-trip 保持数值不变。
- Android 复制字体/背景到应用 themes assets，禁止保存临时 picker 路径。
- ZIP 先流式计数真实解压字节再落盘，限制文件数、压缩比、总大小。
- Theme UI 提供实时预览、失败提示和分区重置。

## P1.5 缓存、代理和性能

- SWR 内存缓存使用 LRU/容量上限；JSON 编码、目录扫描、封面解析移到 isolate。
- 统一总缓存预算，分别分配音频、图片、SWR；trim 排除 `.tmp` 并与写入串行化。
- 下载使用背压、取消检查和完整性校验；clear/setDir 使 in-flight 请求失效。
- Windows 读取系统代理注册表，支持运行中刷新和无 scheme 地址；修复 CIDR 解析异常。
- 文件夹分组、艺术家云布局、专辑排序缓存化，避免每次状态通知 O(N) 重算。

---

# P2：专业音频与大型曲库能力

## P2.1 高保真输出与透明信号链

1. 增加输出设备列表和设备切换。
2. 默认共享输出；按设备开启 WASAPI/CoreAudio 独占，失败时明确提示并允许回退共享。
3. 独占模式默认保留耳机 EQ 和音量保护；提供用户可选的原样输出。
4. 展示真实 codec、采样率、位深、声道、码率、输出采样率、ReplayGain/EQ/重采样状态。
5. 建立 Signal Path 卡片，明确 Source → Decode → DSP → Resample → Output。
6. 频谱改为跟随实际输出设备/进程，独占模式下避免系统混音干扰。

## P2.2 耳机调音和 DSP

- 在现有十段 EQ 之外增加参数 EQ：频率、增益、Q、peaking/shelf/filter 类型。
- 按输出设备保存 EQ、ReplayGain、独占和音量保护配置。
- 增加 AutoEQ 导入，但默认不自动改变用户声音；显示 preamp 和削波保护。
- 增加目标响度设置与本地 ReplayGain 扫描，避免只依赖远端标签。

## P2.3 大型曲库专业管理

- 曲库歌曲增加可选虚拟表格：标题、艺术家、专辑、年份、格式、码率、采样率、位深、播放次数、日期。
- 增加库内即时筛选和 faceted filters：无损、Hi-Res、未播放、年份、文件夹、缺封面/标签。
- 支持多选、批量加入队列/歌单、批量修改“播放器内部元数据”；**绝不写回原文件**。
- 重复检测只生成待核对清单；不自动删除，不默认折叠不同版本。
- 文件夹改为惰性多级树、搜索、添加文件夹、重扫和排除规则。
- 这些操作必须使用分页/虚拟化，不把万首曲目一次性推入播放队列或 UI。

---

# P3：体验增强与长期产品能力

## P3.1 普通用户体验

- 首次启动向导：本地文件夹、自托管服务、在线插件三种路径。
- 跨音源统一搜索，不要求先切换全局音源。
- unavailable 曲目自动跨音源匹配并显示“正在使用备用音源”。
- 可选自动电台/相似歌曲续播。
- 睡眠定时器快捷预设、结束前提醒、恢复淡入。
- 移动端 mini-player 左右滑切歌、下拉关闭播放页、队列拖拽和滑动移除。
- 搜索、评论、远程详情、空曲库全部提供明确错误、重试、返回和空状态。

## P3.2 专业用户效率

- 队列快照、撤销/恢复、Play Next 优先队列、保存当前队列为歌单。
- Ctrl/Cmd+K 命令面板，覆盖播放、EQ、输出设备、Connect、设置和曲库动作。
- A–B 循环、变速不变调、精细 seek、歌词偏移、逐字卡拉 OK、罗马音/翻译层。
- 桌面悬浮歌词和紧凑 mini-player 窗口。
- 私有播放历史、统计、智能歌单和 MCP/AI DJ 批量队列工具。
- 插件健康卡：成功率、p50/p95 延迟、内存、最近错误、权限变更和一键单插件重载。

---

# 交付顺序与门禁

## 里程碑 M0：基线与复现

- 固化当前 commit、Flutter/Dart/Android/桌面构建环境。
- 为 A01–A15、B01–B12、C01–C20 建立复现清单。
- 运行 core、desktop、android analyze/test，并补充原生构建检查。

## 里程碑 M1：P0 播放、数据、安全

- 完成 P0.1–P0.5。
- 门禁：核心测试、播放状态测试、插件权限测试、Connect 协议测试必须通过；异常退出恢复测试通过。

## 里程碑 M2：P1 跨端体验

- 完成触屏、响应式、主题、搜索、歌单、缓存和代理修复。
- 门禁：四端窄屏/高 DPI/浅色主题/返回键/键盘导航验收通过。

## 里程碑 M3：P2 专业能力

- 先实现真实 telemetry 和输出设备模型，再实现独占、PEQ 和信号链 UI。
- 门禁：共享/独占切换、失败回退、EQ 保护、采样率显示必须与实际 libmpv 状态一致。

## 里程碑 M4：P3 体验扩展

- 在稳定基线之上交付向导、统一搜索、智能队列、专业曲库和插件生态增强。

## 每个修复的完成定义

- 有明确文件与测试范围。
- 有自动化回归测试或可重复的手工验收步骤。
- 桌面、Android、macOS、Linux 的行为差异有记录。
- 不以“静态代码看起来正确”作为最终完成依据。
- 未复现的问题标记为“待验证”，不宣称零 Bug。
