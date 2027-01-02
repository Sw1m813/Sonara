# Changelog

所有面向 `feat/connect-and-theme`（基于 `YesPlayMusic v3.1.1` + `JMusic v3.1.2` 冻结基线）的重要变更均记录于此。

## [未发布 / Unreleased]

## [v1.8.0] — 开发中 / In development

### Sonara 1.8.0 · Sw1m813, Rhinemor & 9mb-Project

本节汇总自 `v1.7.7` 标签以来的改动，包含 1.7.8 开发构建。部分 Windows 和 Android 改动已随 1.7.7 安装包提供。

- **歌词**
  - iPhone、iPad 和 Mac 可从播放页为本地或在线歌曲导入、替换和移除 LRC。手动选择的歌词保存在本机，优先使用，原音频和同名歌词文件保持不变。
  - 同目录的 `歌名.lrc` 和 `歌名.trans.lrc` 分别用作原文和译文。播放时可识别新增、修改或删除的歌词。导入撞名歌曲时，随附歌词跟随新文件名。
  - Apple TV 接力沿用当前已加载的歌词、译文和逐字时间。
- **iOS 与 iPadOS**
  - 根据 iPhone、iPad 和 iPhone Duo 的窗口尺寸与折叠姿态调整导航、资料库、发现、搜索和设置。播放控件避开折叠区域，关闭歌词时封面居中，切换歌词时保留播放进度。
- **桌面与移动端**
  - 播放页可用模糊专辑封面作为背景，保留自定义歌词背景和减少模糊设置。
  - Mac 恢复控件形状选择。在播放歌词页或「歌词与悬浮窗」设置页按 Esc 可返回上一层。切换网络后，Connect 刷新配对地址。
  - Windows 使用原生 Acrylic 安装程序并支持迁移旧安装目录。Windows 和 Android 支持调节液态玻璃强度，悬停或轻点可预览图标动画。
- **电视与 Sonara Connect**
  - 新增 [Apple TV 客户端](apps/tvos/README.md)，支持双语歌词、逐字高亮、房间校正及多来源连接。可从手机或电脑发起重连、在局域网发送插件包。断开后清除来源设备共享的登录状态。
  - 新增 Android TV 客户端，支持遥控器操作、同步歌词、房间声学和多种配对方式。Android 手机可扫码配对并接力播放，Connect 支持转发音频、封面和歌词。

### English · Sonara 1.8.0

This section covers changes since the `v1.7.7` tag, including the 1.7.8 development builds. Some Windows and Android changes were already available in the 1.7.7 installers.

- **Lyrics**
  - Import, replace or remove timed LRC lyrics for local and online tracks on iPhone, iPad and Mac. Your choice takes priority on this device and leaves the audio and existing lyric files intact.
  - Place `Song.lrc` and `Song.trans.lrc` beside the audio for original and translated lyrics. Playback picks up additions, edits and removals. When a track is renamed to avoid an import conflict, its lyrics follow it.
  - Apple TV handoff carries the loaded lyrics, translations and word timings.
- **iOS and iPadOS**
  - Navigation, library, discovery, search and settings adapt to window size and fold position on iPhone, iPad and iPhone Duo. Player controls avoid the fold. Hiding lyrics centers the artwork without interrupting playback.
- **Desktop and mobile**
  - Now Playing can blur the album cover behind the controls while respecting custom backgrounds and reduced blur.
  - Mac restores the control shape selector and refreshes Connect pairing addresses when the network changes. Press Escape to return from Now Playing or Lyrics & Overlay settings.
  - The native Windows Acrylic installer migrates older installation paths. Windows and Android offer a glass intensity slider and animated icon previews on hover or tap.
- **TV and Sonara Connect**
  - The new [Apple TV client](apps/tvos/README.md) supports bilingual lyrics, word highlighting, room correction and multiple sources. Reconnect from a phone or computer and send plugin packages over the LAN. Disconnecting clears the shared sign-in session.
  - The new Android TV client supports remote controls, synced lyrics, room acoustics and several pairing methods. Android phones can pair by QR code and hand off playback. Connect can relay audio, artwork and lyrics.

## [v1.7.7] — 2027-01-01

### Sonara 1.7.7 (33) · Sw1m813, Rhinemor & 9mb-Project

- **实验性房间声学**
  - Mac、Windows 与 Android 在「设置 → 实验性」开启，iPhone 与 iPad 在「设置 → 播放与音频 → 房间声学」开启；支持按房间启用随音乐自动感知，或运行单点、三点扫频。
  - 通过 Sonara Connect 用 iPhone 为 Mac 音箱代测单点频响曲线：手机仅回传频响曲线与质量信息，原始录音仅在内存中处理；断开、截断或信噪比过低时保留原校准。Mac 也支持选择系统提供的连续互通麦克风。
- **macOS**
  - 隐藏主窗口后暂停绘制并释放闲置图形缓冲，恢复时保留导航和播放状态；限制封面缓存与调色板内存占用，减少系统封面与 Dock 图标重复刷新。
  - 改进退出迷你窗后窗口位置、大小和置顶状态的恢复；外观设置支持色谱与 HEX 强调色编辑及滚动顶部文字渐隐。
  - 悬浮歌词支持暂停时隐藏；改进本地曲库索引、歌单统计、歌词匹配与播放队列保存，Connect 交接保留播放进度与暂停状态。
- **iOS 与 iPadOS**
  - 修复本地歌曲与在线音源的进度条轻点跳转、拖动预览与松手定位，暂停时拖动保持暂停，切歌或切换输出设备时取消旧拖动。
  - 迷你播放器支持在封面或歌名上左右滑动切歌，播放页支持下滑收起并记住上次查看的封面或歌词页；歌词预览自适应空间并在间奏时保持滚动位置。
  - 播放页支持调整系统音量，远端音量松手发送；搜索和评论翻页过滤重复条目并支持失败重试；新增「设置 → 关于 → 导出日志」，移除主题包文件关联与 MusicKit 授权。
- **Windows**
  - 移除 Inno Setup，改用自研单文件 Windows 原生 Acrylic 安装与卸载程序（支持深浅色与中英文、单次 UAC 提权、覆盖保留配置、`MusicPlayerNext`/`YesPlayMusic` 旧目录自动迁移至 `...\Sonara`、进度驱动图标绘制动画）。
  - 液态玻璃三挡模式简化为单个开关 + `10%–100%` 强度滑块，自动兼容迁移旧挡位。
  - 「设置 → 外观」12 款官方图标新增悬停动态预览，修复设置页与关于页图标跟随全局圆角设置。
  - 切歌横幅支持锁定/重置位置、四向滑入或淡入及独立圆角调节；改进双语桌面歌词对齐、无边框全屏焦点处理与暂停隐藏；更新器同时兼容新版 `SonaraUninstall.exe` 与旧版 `unins000.exe`。
- **Android**
  - 与桌面端同步将液态玻璃简化为开关 + `10%–100%` 强度滑块。
  - 「设置 → 外观」12 款官方图标支持点选触发单次合成预览动画（重复点选重播、切换即取消上一个、遵循系统减弱动态效果），关于页同步更新。
  - 新增实验性房间声学（自动适配设备支持的麦克风采集模式）；优化低矮横屏双栏播放页、歌词预览高度自适应与窄屏设置页/评论区排版；搜索与评论翻页过滤重复条目并支持重试。

### English · Sonara 1.7.7 (33)

- **Experimental room acoustics**
  - Open Settings → Experimental on Mac, Windows and Android, or Settings → Playback & Audio → Room Acoustics on iPhone and iPad. Opt in to music-based sensing per room or run a one- or three-position sweep.
  - Calibrate Mac speakers using an iPhone over Sonara Connect (single-position sweep). Raw samples stay in memory; only the frequency response and quality metrics are returned, and interruptions or low SNR keep the previous calibration. Mac also supports Continuity microphones.
- **macOS**
  - Suspend rendering and release idle graphics buffers when the main window is hidden, preserving navigation and playback. Bound artwork and palette caches and avoid redundant system artwork and Dock icon updates.
  - Improved window size, position and always-on-top restoration after exiting mini mode; restored spectrum/HEX accent editing and top scrolling fade in Settings.
  - Floating lyrics can hide when paused. Improved local indexing, playlist summaries, lyric matching, queue persistence and Connect handoff state preservation.
- **iOS and iPadOS**
  - Fixed tap-to-seek, drag preview and release-to-seek for local tracks and online streams; paused drags stay paused and track/output changes cancel stale drags.
  - Added swipe-to-skip on the mini player, swipe-down dismissal, persisted artwork/lyrics tab and adaptive lyric previews that hold position during instrumental breaks.
  - Added system volume control alongside Sonara volume controls (remote volume sent on release), duplicate filtering and retry for search/comments paging, diagnostic log export, and removal of theme package associations and MusicKit authorization.
- **Windows**
  - Replaced Inno Setup with a single-file native Windows Acrylic installer/uninstaller (light/dark & bilingual UI, upfront UAC elevation, in-place upgrade keeping settings, legacy `MusicPlayerNext`/`YesPlayMusic` path migration to `...\Sonara`, and progress-driven icon drawing animation).
  - Simplified Liquid Glass tiers into a single toggle plus a `10%–100%` intensity slider with automatic migration.
  - Added compose hover animations for all 12 official app icons in Settings → Appearance and aligned icon corners with the global corner radius in Settings and About.
  - Added customizable track banners (lock/reset, directional slide or fade, independent radii), improved bilingual desktop lyrics alignment and borderless fullscreen focus handling, and updated the updater to recognize both `SonaraUninstall.exe` and `unins000.exe`.
- **Android**
  - Synced the Liquid Glass toggle plus `10%–100%` intensity slider from desktop.
  - Added tap-triggered one-shot compose animations for all 12 official app icons in Settings → Appearance (replays on re-tap, cancels prior animation on switch, respects reduced motion) and updated the About icon.
  - Added experimental room acoustics with device-supported microphone capture selection, two-column short landscape player layout, adaptive lyric previews, narrower Settings/comments layout fixes, and duplicate filtering/retry for search and comment paging.

## [v1.7.6] — 2026-12-29

### Sonara 1.7.6 (32) · Sw1m813, Rhinemor & 9mb-Project

- **界面与外观**
  - 移除所有卡片内按钮的液态玻璃效果，视觉层次更清爽。
  - 精简外观设置：移除「迷你播放条样式」「侧边栏样式」与「圆角轮廓风格」，仅保留悬浮迷你播放条与标准侧边栏（侧边栏圆角与全局设置统一）。
  - 移除进阶 `.ypmtheme` 主题包引擎（完整保留外观与个性化自定义以及 QuickJS 插件体系）。
  - 全局统一圆角设置：迷你播放条、音量条、播放页播控与进度条（含播放进度白条）、开关、首页推荐歌单翻页按钮、发现页顶栏、歌单页右上角按钮、插件菜单按钮及 Connect 输入框与日志区均严格跟随圆角设置。
  - 恢复专辑页未展开专辑的液态玻璃质感（调整透明度避免过透）与封面取色，以及展开卡片内的主题色。
  - 设置 → 外观与主题 → 应用图标预览改为 SVG 矢量渲染（保留 PNG 供系统窗口/Dock 图标切换）。
- **歌词体验**
  - 移除桌面悬浮歌词「字体与描边 → 逐字柔光效果」开关。
  - 修复页内歌词逐字柔光效果（高斯模糊光晕、低动效兼容与已唱完余晕），设置预览与播放页均正常生效。
- **稳定性与安全修复（Windows）**
  - **P0-01**：自定义缓存目录隔离至 `SonaraCache` 子目录并写入 `.sonara_cache_marker` 归属标记，拒绝接管非空无标记目录，防止误删用户文件。
  - **P1-15**：`PluginPermissionPolicy.allowPlayerControl` 默认改为关闭，需用户显式授权。
  - **P1-01 / P2-20**：`prefs.json` 改用防御式类型解析，单字段类型异常不再导致启动崩溃；保存改为临时文件 + 原子替换。
  - **P1-02**：本地歌单读盘或解析失败时不再缓存空列表，写操作拒绝覆盖原文件，文件恢复后可自动恢复读写。
  - **P1-03**：修复桌面端加载流中途暂停再恢复播放时因 `_loadedKey` 提前写入导致引擎永不打开的问题。
  - **P1-05**：音频缓存命中与清理阶段校验文件长度，自动淘汰截断缓存并在恢复重试时先行移除坏文件。
  - **P1-07 / P1-08**：预取流与可编辑歌单缓存按账号空间隔离，登出或切换账号时立即清理。
  - **P1-13**：修复 QuickJS 插件 `fetch` 的 POST 301/302/307/308 重定向处理（301/302/303 转 GET 时移除请求体头，307/308 保留方法与请求体）。
  - **P1-14**：个人页缓存改用 `Policies.profile`（5 分钟新鲜期），避免 `Loaded` 重建时持续循环刷新。
  - **P2-18 / P2-19**：为 `Lyrics.fromJson` 与 YRC/QRC/TTML 解析统一补齐体积/行数/词数上限；为 ReplayGain 补齐 `isFinite` 检查与 `±24 dB` 限幅。

### English · Sonara 1.7.6 (32)

- **UI & Appearance**
  - Removed Liquid Glass styling from buttons inside cards for cleaner contrast.
  - Simplified appearance settings by removing mini-player style, sidebar style, and shape style selectors; standard sidebar and floating mini-player now follow the global corner radius setting.
  - Removed the `.ypmtheme` theme package engine while keeping Quick Appearance customization and QuickJS plugins.
  - Unified global corner radius across the mini-player, volume slider, Now Playing controls and seek bar fill, switches, home carousel paging buttons, Explore header, playlist actions, plugin menu button, and Connect inputs/logs.
  - Restored album shelf Liquid Glass on collapsed spines (with tuned opacity) and theme tinting inside expanded album cards.
  - Switched App Icon picker previews in Settings to vector SVG assets (keeping PNGs for native window/Dock icon switching).
- **Lyrics**
  - Removed the desktop overlay word-glow toggle.
  - Fixed in-app karaoke soft glow rendering (Gaussian halo, reduce-motion visibility, and lingering halo after completion) in both preview and Now Playing.
- **Stability & Security Fixes (Windows)**
  - **P0-01**: Isolated custom cache roots into a `SonaraCache` subfolder guarded by `.sonara_cache_marker`, refusing to adopt unmarked non-empty directories.
  - **P1-15**: Changed `PluginPermissionPolicy.allowPlayerControl` default to `false` so plugins require explicit user permission.
  - **P1-01 / P2-20**: Hardened `prefs.json` parsing against wrong-typed fields and switched saves to atomic temp-file replacement.
  - **P1-02**: Protected local playlists from being overwritten after read/parse failures, with automatic recovery once fixed.
  - **P1-03**: Fixed desktop playback failing to open the engine when paused mid-load and resumed.
  - **P1-05**: Evicted truncated audio cache files during lookup, trim, and stream recovery.
  - **P1-07 / P1-08**: Scoped prefetched streams and editable playlists per account and cleared them on sign-out / account switch.
  - **P1-13**: Fixed QuickJS plugin `fetch` POST redirects for 301/302/307/308 (stripping body headers on POST-to-GET downgrade, preserving method/body on 307/308).
  - **P1-14**: Gave `DataReq.profile` a 5-minute freshness policy (`Policies.profile`) to prevent continuous refresh loops.
  - **P2-18 / P2-19**: Enforced lyric byte/line/word caps across `Lyrics.fromJson` and YRC/QRC/TTML parsers, and added `isFinite` + `±24 dB` clamping in ReplayGain.

## [v1.7.5] — 2026-12-28

### Sonara 1.7.5 (31) · Sw1m813 & Rhinemor

- Apple Watch 可通过局域网直接遥控已配对的 Mac，浏览歌单和专辑。初次同步后，iPhone 锁屏时仍可直连。 / Apple Watch can browse playlists and albums and control a paired Mac over the local network after initial setup, including when iPhone is locked.
- 手表可用数码表冠浏览专辑，按首字母、年代或添加时间跳转，并缓存各设备的专辑封面。 / Use the Digital Crown to browse cached album covers and jump by initial, decade or date added.
- 修复自动更新下载完成后按钮仍显示下载并重复下载的问题：下载校验完成后按钮切换为「安装更新」，点击后直接拉起安装程序并倒计时 5 秒自动退出应用。 / Fixed auto-update re-downloading after completion: once verified, the button switches to "Install update", launching the installer directly and closing the desktop app after a 5-second countdown.

## [v1.7.4] — 2026-12-27

### iPhone 与 iPad 版登场，逐字歌词更流畅

#### 🍎 macOS · Apple Silicon 与 Intel

- **播放页与桌面歌词**　修复了长句换行时，上一行的高亮和辉光提前照亮下一行文字的问题。即使两行字形靠得很近，逐字高亮也会沿着当前行推进。
- **Dock 图标**　播放时可在 Dock 显示专辑封面。暂停播放、关闭封面显示或歌曲没有封面时，Dock 会恢复你在设置中选好的图标。切回默认图标后，外观跟随系统。
- **Intel 版**　为 Intel Mac 提供独立的 x64 安装包。使用 Apple 芯片的 Mac 请选择 ARM64 版。

#### 📱 iOS 与 iPadOS

- **原生界面与迷你播放器**　使用 SwiftUI 和系统液态玻璃控件。在 iPhone 上，轻点底部迷你播放器即可展开播放页。在宽屏布局下，iPad 的底部播放栏可以直接切歌、暂停和打开队列。
- **本地音乐库**　从「文件」导入歌曲、整个文件夹和 LRC 歌词。切到其他应用后可继续播放，也可在锁定屏幕和控制中心切歌或调整进度。
- **逐字歌词**　歌词高亮跟随屏幕刷新，保留原始逐字时间。长句换行时，高亮会顺着歌词继续移动。暂停、拖动进度或切换歌词来源后，画面会重新对齐播放位置。

#### 🪟 Windows

- 播放页改用半透明胶囊播控与圆头进度条，拖动时预览时间。鼠标滚轮支持平滑滚动。
- 桌面歌词可跟随歌词字体或单独选择字体。修复窗口锁定时字体不更新，以及歌词、译文和柔光边缘被裁切的问题。
- 减少最小化和托盘播放时的重绘与封面解码。修复静音与全局减音量快捷键冲突、列表圆角被裁切、子菜单箭头方向错误和图标预览空白的问题。

#### 📱 Android

**构建 30 · 12 月 28 日补充更新**

- **发现页**　分类标签和歌单排版向桌面版看齐。常见手机宽度下一排能看全三张封面，小屏或大字号下会自动减少列数。横滑歌单后进入其他页面，再回来时会保留浏览位置。
- **滚动与切换**　滑到附近再加载歌单和封面。切换分类时保留顶部标签，避免同时绘制新旧两页内容。
- **后台播放**　锁屏或切到后台后，暂停首页和发现页的自动刷新，只为紧接着要播放的歌曲预取音频，保留当前歌词和无缝切歌。长队列播放时，进度更新不再遍历整张歌单。
- **睡眠定时与 Connect**　睡眠定时进入最后 20 秒才开始渐弱音量。修复 Connect 在后台启动且未连接设备时仍主动广播，以及设备发现启动失败后可能持续占用 Wi-Fi 多播锁的问题。

**构建 29 · 首次发布**

- 迷你播放器为封面留出更多间距，底部进度条改为圆头。左右滑动歌名或播控按钮即可切歌。
- 播放页记住上次打开的封面或歌词页。拖动歌词可预览时间，点按可跳转。下拉顶部把手或使用系统返回键即可收起。
- 修复 Connect 音量条无法拖动和远程播放时音量键调错设备的问题。

#### 🎧 Windows 与 Android

- 连续调节 Connect 音量时使用播放设备的音量值，减少跳变。精简字体选择，移除内置示例主题、直角选项和频谱显示，保留自定义主题导入与导出。

#### 🎨 应用图标

- iPhone、iPad 和 Mac 沿用 Sonara 原版声波、金色点缀和 12 款配色，默认使用蓝色的 03 号。图标按 Apple 的分层格式制作，支持系统的浅色、深色和着色外观。

iPhone 和 iPad 共用未签名 IPA，需要自行签名后才能安装。详见 [Xcode 本地签名指南](apps/android/ios/SIGNING.md)。

### English · Sonara comes to iPhone and iPad with smoother lyrics

#### 🍎 macOS · Apple Silicon and Intel

- **Now Playing and desktop lyrics** — Fixed a highlight and glow that could spill onto the next line before it was sung. The highlight now follows the current line even when letters on adjacent lines nearly touch.
- **Dock icon** — When playback pauses, you turn off Dock artwork or a track has no cover, Sonara restores the icon you chose in Settings. Choosing the default icon again lets macOS manage its appearance.
- **Intel Macs** — A separate x64 disk image is available for Intel Macs. Choose ARM64 for a Mac with Apple silicon.

#### 📱 iOS and iPadOS

- **Native controls and mini-player** — Sonara uses SwiftUI and system Liquid Glass controls. Tap the mini-player on iPhone to open Now Playing. On a wide iPad layout, skip tracks, pause playback and open the queue directly from the bottom bar.
- **Local library** — Import songs, entire folders and LRC lyrics from Files. Keep listening in the background and skip tracks or seek from the Lock Screen and Control Center.
- **Word-by-word lyrics** — Highlights follow the display refresh rate and preserve the original word timings across line breaks. They resync with playback when you pause, seek or switch lyric sources.

#### 🪟 Windows

- Now Playing groups playback controls in a translucent capsule. Drag the rounded seek bar to preview a time. Mouse wheel scrolling is smoother.
- Desktop lyrics can follow the lyrics font or use their own. Fixed font changes in locked windows and clipping at the edges of lyrics, translations and glow.
- Reduced redraws and artwork decoding when minimized or in the tray. Fixed conflicting mute and volume shortcuts, clipped hover backgrounds, submenu arrow direction and blank icon previews.

#### 📱 Android

**Build 30 · December 28 update**

- **Discover** — The category tabs and playlists now follow the desktop layout. Most phones show three full covers per row, with fewer columns on narrow screens or at larger text sizes. When you return, each shelf remembers how far you scrolled.
- **Scrolling and switching tabs** — Playlists and artwork load as they approach the screen. Switching categories keeps the tabs in place and avoids drawing two feeds at once.
- **Background playback** — Home and Discover stop refreshing when the screen locks or the app moves to the background. Only the next track's audio is prefetched. Current lyrics and gapless playback stay available. Progress updates no longer scan the entire queue.
- **Sleep timer and Connect** — The volume fade starts in the final 20 seconds. Fixed Connect advertising when started in the background without a connected peer and holding the Wi-Fi multicast lock after discovery failed to start.

**Build 29 · Initial release**

- The mini-player gives artwork more room and rounds the progress bar ends. Swipe across the title or controls to skip tracks.
- Now Playing remembers your last artwork or lyrics tab. Drag through lyrics to preview a time, then tap to seek. Pull down on the handle or use Android’s back gesture to close the player.
- Fixed an unresponsive Connect volume slider and volume keys adjusting the wrong device during remote playback.

#### 🎧 Windows and Android

- Repeated Connect volume adjustments use the playback device’s volume to reduce jumps. Simplified font selection and removed bundled themes, square corners and the spectrum display. Custom theme import and export remain available.

#### 🎨 App icons

- Sonara keeps its original waveform, gold accent and all 12 color choices on iPhone, iPad and Mac. Blue 03 remains the default. The icons use Apple’s layered format for light, dark and tinted appearances.

The iPhone and iPad IPA requires signing before installation. See the [Xcode signing guide](apps/android/ios/SIGNING.md).

## [v1.7.3] — 2026-12-26

### 更流畅的液态玻璃，焕然一新的 Android

#### 🪟 Windows

- 优化标准与超高画质下的液态玻璃渲染，减少重复背景采样和模糊计算。
- 改善高刷新率屏幕上的切页动画、播放页展开与收起，以及多个玻璃控件同时显示时的实时折射。
- 首页与发现页按可见区域加载内容，降低大量歌单和封面的渲染开销。
- 修复转场时玻璃闪烁、背景冻结和画面跳变，以及部分页面返回后滚动位置恢复异常的问题。

#### 📱 Android

- 新增标准与超高两档液态玻璃，支持实时折射、色散、高光和触控反馈。可在「设置 → 外观与主题」中开启。
- 新增 iOS 风格悬浮底栏、独立搜索按钮和悬浮迷你播放器。
- 首页、发现、音乐库、播放页、设置、卡片、弹窗及菜单适配液态玻璃。
- 按需加载卡片，减少重复采样和被遮挡内容的绘制。
- 修复自定义背景重启后丢失、冷启动不显示，以及部分主题和圆角设置未生效的问题。
- 修复部分输入框无法长按粘贴的问题，为插件安装界面新增快捷粘贴按钮。

### English · Smoother Liquid Glass and a fresh look for Android

#### 🪟 Windows

- Reduced redundant backdrop sampling and blur calculations in Standard and Ultra modes.
- Smoothed page transitions and Now Playing animations on high-refresh-rate displays, and improved real-time refraction across multiple glass controls.
- Home and Discover now load visible rows on demand to reduce rendering work in large collections.
- Fixed glass flicker, frozen or jumping backdrops during transitions, and incorrect scroll positions when navigating back.

#### 📱 Android

- Introduced Standard and Ultra Liquid Glass with real-time refraction, dispersion, highlights, and touch feedback. Enable it in Settings → Appearance & Themes.
- Added an iOS-inspired floating navigation bar, a dedicated search button, and a floating mini-player.
- Extended Liquid Glass to Home, Discover, Library, Now Playing, settings, cards, dialogs, and menus.
- Added on-demand card loading and reduced repeated sampling and rendering of hidden content.
- Fixed missing custom backgrounds after restarts and on cold launches, and corrected theme and corner radius settings that failed to apply.
- Restored long-press paste in text fields and added a Paste button to the plugin installer.

## [v1.7.2] — 2026-12-25

### 外观 / Appearance

- 桌面端和 Android 新增 12 款应用图标。在「设置 → 外观 → 应用图标」中选择，重启后保留选择，默认使用 03。 / On desktop and Android, choose from 12 app icons in Settings → Appearance → App icon. Sonara remembers your choice and defaults to 03.
- 侧栏改用黑白波形标志，随深浅主题自动反色。 / The sidebar waveform logo switches between black and white to match the theme.

### Windows 液态玻璃 / Liquid Glass for Windows

- 新增「标准」和「超高」两档液态玻璃，默认关闭。开启后，侧栏、播放器、专辑和歌单卡片、菜单及设置开关会随背景呈现折射与高光。 / Choose Standard or Ultra for backdrop refraction and highlights on the sidebar, player, album and playlist cards, menus and settings switches. Liquid Glass is off by default.
- 减少同屏多张卡片的重复绘制，让滚动更流畅。减弱边缘白光，保留歌单详情左侧卡片的封面色调。 / Scrolling through grids is smoother thanks to fewer redraws. Glass edges have softer highlights, and the playlist detail panel retains its cover tint.
- 修复切页时玻璃效果延迟出现、专辑两侧出现黑条，以及个性化设置中红色按钮文字难以辨认的问题。 / Fixed glass appearing late during page transitions, black bars beside albums and low-contrast text on red buttons in personalization settings.

## [v1.3.0] — 2026-12-24（专业音频、PEQ/AutoEQ、信号链、桌面悬浮歌词、Mini 窗、命令面板与 P0 稳定性加固）

### 新增与改进（Added & Improved）
1. **专业音频与透明信号链（Pro Audio / PEQ / Signal Path）**：
   - 桌面端新增输出设备枚举与切换、WASAPI/CoreAudio 独占模式（失败自动提示并安全回退共享模式）。
   - 独占模式默认保留 EQ 与音量保护上限，并提供可选 **纯直通 Bit-Perfect** 开关（绕过 EQ、PEQ 与 ReplayGain）。
   - 新增 **参数均衡器（PEQ）**（支持 `peaking` / `lowshelf` / `highshelf` / `lowpass` / `highpass`、自动前置衰减防削波、**AutoEQ / EqualizerAPO 文本导入**）；自动探测 `libmpv` 内置 `ffmpeg` 滤镜能力并在精简构建下安全回退至 `equalizer` 近似方案。
   - **按输出设备独立记忆** 图形 EQ、PEQ、独占模式、直通与最大音量保护上限（原子写入 `pro_audio.json`）。
   - 双端展示实时 **Signal Path 信号链卡片**（`音源 → 解码 → 音效处理 → 重采样 → 输出`）。
2. **桌面端效率三件套（Windows 原生悬浮歌词 / Mini 窗 / 命令面板）**：
   - 新增 Windows 原生独立透明置顶分层 **桌面悬浮歌词窗**（GDI+ 抗锯齿、双语译文、拖动与锁定点击穿透、右键菜单、位置记忆、主窗口最小化到托盘后仍常驻显示）。
   - 新增 **紧凑置顶 Mini 播控窗**（`380×104`，`WM_GETMINMAXINFO` 动态放宽最小尺寸、支持置顶切换与恢复大窗）。
   - 新增全局 **`Ctrl/Cmd+K` 命令面板**（中英文模糊搜索播控、输出设备、EQ/独占/直通、悬浮歌词、Mini 窗与页面导航）。
3. **P0 稳定性、安全加固与 Android AudioFocus**：
   - 桌面端 `AppState._sync()` 补齐 `_syncGeneration` 代次令牌防止快速切歌竞态；双端 Connect L3 流按真实 `mimeType` 传递格式。
   - Android `PlaybackService.kt` 完整接入 `AudioManager` 音频焦点（抢占暂停、临时闪避 `audioDuck`、恢复播放）与 `ACTION_AUDIO_BECOMING_NOISY` 拔耳机/蓝牙断开自动暂停。
   - 双端 `permissionsGrow()` 补齐 `ui`/`theme` 权限增量校验；`_openURL` 与 `_webSignIn` 增加运行时 `allowNetwork` 与域名白名单校验（Android `_openURL` 改走系统 Intent）。
   - Connect 客户端接入 pong `serverAtMs` **时钟偏移补偿（`ClockSyncEstimator`）**，消除跨设备接力进度漂移。
   - Android `build.gradle.kts` 支持可选 `key.properties` / `SONARA_*` 环境变量正式签名（无配置时回退 debug 签名以便 `v1.2.0` 老用户无缝升级）。
4. **Plugin API v3.2 对齐、渐进式架构减债与 CI 升级**：
   - 双端补齐 `contentRating`（显式 `E` 标记解析与展示）；桌面端同步共享 **`ImageSet` / `ImageVariants`** 按渲染像素宽度动态选图。
   - 共享纯 Dart 核心统一沉淀至 `packages/ypm_extensions_core`（`pro_audio`、`image_variants`、`ClockSyncEstimator`、`permissionsGrowCheck`、`ExtStrings`）。
   - 清理非迁移用途的 `MusicPlayerNext` 单实例互斥量标识，保留旧版数据迁移路径；升级 `.github/workflows/ci.yml` 为三端全量 `flutter test` + Linux 构建检查。

### 版本号
- `1.3.0+14`（发行 Tag：`v1.3.0`），保持 `pluginApiVersion = '3.2.0'`。

---

## [v1.2.0] — 2026-12-24（界面与歌词主题双槽解耦、中英文全字符集字体替换与 `.ttc` 支持）

### 新增与改进（Added & Improved）
1. **界面主题与歌词界面主题彻底分离（Dual-Slot Theme Engine）**：
   - `.ypmtheme` Schema v3 新增 `scope` 字段（`"full"` / `"ui"` / `"lyrics"`）。导入 `"full"` 总主题时同时填入界面槽与歌词槽，此后可独立替换、重置或导出任一槽位（总主题 / 仅界面主题 / 仅歌词主题）。
   - 歌词界面主题独立控制专属背景（`backgroundColor` / `backgroundImage` / `backgroundGradient` / `backgroundGradientAngleDeg` / `backgroundBlur` / `backgroundDim` / `backgroundNoiseOpacity`）、歌词文字/次要文字/强调色（`textColor` / `secondaryTextColor` / `accentColor`）、布局、进度条、歌词高亮与频谱着色，不干扰主界面配色 `P`、主题色 `accent` 与 Android 浅深模式。
   - 新增 2 套独立歌词内置主题：**Vinyl Stage**（`theme-lyrics-vinyl-stage`）与 **Neon Immersive**（`theme-lyrics-neon-immersive`），连同 4 套总主题共 6 套内置示范主题。
   - 清除 `now_playing.dart` 中残留的 `.hasPackage` 串扰（统一改用 `.hasLyricsPackage` / `.hasUiPackage`），并同步更新双端外观设置面板。
2. **中英文全字符集字体替换**：
   - `ThemeFontConfig` 扩展 `cjkFamily`、`cjkWeights`、`fallback`，`.ypmtheme` 包加载与本地导入统一支持 `.ttf` / `.otf` / `.ttc`（TrueType Collection）。
   - 界面与歌词均提供主字体 + 独立中文/CJK 回落字体槽位，并扩展 10+ 常见中文系统字体预设（微软雅黑/等线/黑体/宋体/楷体/仿宋/思源黑体/思源宋体/更纱黑体/苹方）。
   - 修复字体绕过问题：译文统一使用 `tsLyrics()` 与 `resolvedLyricsFontFallback`、`LyricsGeometrySpec` 纳入 `fontFamilyFallback` 缓存键、移除 `settings.dart` 中硬编码的 `'ArchivoWide'` `StrutStyle`。
3. **更新统一开发 Skill 与模板**：更新 `skills/sonara-theme-and-plugin/` 并新增 `theme-ui.json` 与 `theme-lyrics.json` 起手模板，同步更新 `README.md`。

### 版本号
- `1.2.0+13`（发行 Tag：`v1.2.0`），保持 `pluginApiVersion = '3.2.0'`。

---

## [v1.1.0] — 2026-12-24（全域 Theme Engine v3 深度自定义与统一开发 Skill）

### 新增与重构（Added & Redesigned）
1. **`.ypmtheme` Schema v3 全域主题引擎**（向后兼容 v1 / v2）：
   - 扩展语义色与表面令牌：`accentSecondary`、`floating`、`thumb`、`tip`、`heart`、`danger`、`warning`、`success`、`buttonPrimaryBg/Fg`、`borderColor`、`shadowColor`、`surfaceOpacity`、`borderWidth`、`shadowStrength`。
   - 新增全域配置块：`shape`（`squircle`/`rounded`/`sharp`/`pill` + 全局缩放与卡片/按钮圆角）、`background`（暗/亮双壁纸、多段渐变、角度、模糊、压暗与颗粒质感）、`typography`（字号缩放、字距与字重偏移）、`icons`（60+ 图标 PNG/SVG 覆写，含 SVG 安全校验）、`motion`（全局动画速度与曲线）。
   - 壳层与正在播放页深度定制：桌面侧边栏形态（`rail`/`floating`/`compact`/`hidden`）、迷你播放条（`floating`/`docked`/`compact`）、手机底栏（`docked`/`floating`）；播放页 4 套布局（`classic`/`centered`/`vinyl` 旋转黑胶/`immersive` 全幅模糊封面）、3 种进度条（`bar`/`pill`/`thin`）、3 种当前歌词高亮（`standard`/`glow`/`accent`）及频谱着色。
2. **4 套内置示范 v3 主题**：升级 `Minimal Glass`、`Warm Paper` 至 v3，新增 **`Vinyl Noir`** 与双暗/亮模式 **`Editorial Sharp`**。
3. **升级双端外观设置界面**：新增「形状与布局」「排版与动效」卡片、表面不透明度/边框宽度调节及播放页/进度条/歌词高亮快速切换。
4. **重构统一开发 Skill**：在 `skills/sonara-theme-and-plugin/` 集中维护主题与插件开发文档（`SKILL.md`、`references/theme-v3-schema.md`、`references/plugin-api-3.2.md` 及 `templates/` 脚手架），并同步更新 `README.md`。

### 版本号
- `1.1.0+12`（发行 Tag：`v1.1.0`），保持 `pluginApiVersion = '3.2.0'`。

---

## [v1.0.2] — 2026-12-24（修复 Theme 与 Connect 12 项高危 Bug 及关键中危体验问题）

### 主题引擎修复（Theme）
1. **路径穿越与内置 ID 覆盖防护**：`YpmThemeManifest.fromJson` 严格校验 `id` 格式（禁止 `..`、`/`、`\`、`:`）；`YpmThemePackageLoader` 将异常字段类型统一包装为 `ThemePackageException`；禁止导入覆盖内置主题 ID。
2. **修复导出/再导入漏打包字体资源**：`ThemeController` 缓存当前激活包的字体字节，导出时完整拷贝并过滤缺失权重，保留 `dynamicPalette` 参数（`maxSaturation` / `enforceMinContrast`）。
3. **解耦 `hasPackage` 与快捷外观覆盖 + 双配色模式自动切换**：未加载 `.ypmtheme` 时始终尊重浅色/深色/跟随系统与手机默认 `3.5 px` 歌词模糊；加载同时含 `dark`/`light` 双配色的主题包时随系统/用户设置切换；正在播放页背景色与圆角不再因无关快捷项突变。
4. **修复封面动态取色不刷新**：双端 `main.dart` 订阅 `CoverColors.instance` 并在封面变更/取色完成后刷新 `accent` 与 `const` 子树。
5. **修复 `applying.lock` 误清配置与并发竞态**：仅在用户触发保存/切换主题时写锁，隐藏/托盘启动时立即清锁；安全模式仅重置 `activeThemeId`；新增 `_applySerial` 防止并发乱序覆盖；包裹文件选择器异常并修复桌面歌词译文对齐/模糊及窄屏 `ExtSettingRow` 溢出。

### 跨设备接力修复（Connect）
1. **修复桌面端播放页队列 Tab 无限发包循环**：新增 `ensureRemoteQueueRequested()` 节流去重并在 `addPostFrameCallback` 中调用。
2. **修复 Android 12+ 后台 `ForegroundServiceStartNotAllowedException` 崩溃**：`MainActivity.kt` 跟踪前后台状态，仅在前台且开启远程音量时启动前台服务并捕获异常；`MediaSession` 在远程音量接管时不停止服务。
3. **消除 `LateInitializationError`**：`ConnectController` 构造时立即初始化 `config` 与 `_arbiter` 默认值。
4. **多曲队列 L3 接力与歌词错配修复**：复用 `HandoffRequestPayload.l3Tracks` 批量注册最多 200 首本地队列曲目并在接收端完整解码；仅在准备当前已加载曲目时附带歌词；接力/断开/销毁时自动清理旧 L3 代理路由与临时封面。
5. **修复跨设备时钟偏差强制暂停本机与 `recordLocalOutgoing` 快照覆盖**：改为基于对端播放状态/曲目变更判定接管；`recordLocalOutgoing` 不再覆盖更新的远端快照（保留 `acceptAuthoritative` 在对端重启时的重置语义，避免重启后对端修订号被误判陈旧）。
6. **修复重连竞态、僵尸连接与断开/撤销漏洞**：`ConnectClient` 引入 `_connectGen` 与 `35s` 心跳超时；`ConnectServer` 新增 `disconnectPeer()`、关闭重复入站 socket、剥离 IPv6 `%zoneId`；新增 `/pair` 限流与 PIN 耗尽 30s 冷却。
7. **远控语义对齐**：`seekTo`、`setVolume`、`toggleMute`、`setLoopMode` 在远控模式下统一转发至远端；`switchOutputToThisDevice()` 先发起拉取再清活跃状态；`emitLocalState()` 避免双发重复包。

### 版本号
- `1.0.2+11`（发行 Tag：`v1.0.2`），保持 `pluginApiVersion = '3.2.0'`。

---

## [v1.0.1] — 2026-12-23（Windows 网页登录崩溃修复、Android 沉浸式歌词与双端生命周期帧阶段保护）

### 修复与改进（Fixed & Improved）
1. **修复 Windows 网页登录崩溃（`0xc0000005` in `EmbeddedBrowserWebView.dll`）**：`web_sign_in.cpp` 通过 `PostMessageW(window_, WM_APP + 1)` 延迟执行 `Shutdown()`，确保所有 WebView2 COM 回调干净返回后再关闭 `controller_` 与销毁 `HWND`，并加 `shutdown_keepalive_` 保活与幂等保护。
2. **双端生命周期与 Connect 状态通知帧阶段保护**：桌面与 Android `main.dart` 统一改为 `_markTreeNeedsBuild()`（处于 `persistentCallbacks`/`midFrameMicrotasks` 时延迟至下一帧，并校验 `e.mounted`）；双端 `ConnectController._notify()` 同步增加 `SchedulerBinding` 帧阶段保护，避免帧构建期内重入触发 `markNeedsBuild()` 异常。
3. **Android 手机端沉浸式歌词**：默认靠左对齐 + `anchorRatio: 0.36` + 字号 `30/16` / 行距 `28` + 非当前行按距离渐进动态模糊（默认最大 `3.5 px`，浏览/后台/减少模糊模式自动关闭）；封面 3 行预览 `_PhoneLyricPeek` 同步跟随对齐方式与双语/仅译文模式。
4. **版本号递增**：`1.0.1+10`（发行 Tag：`v1.0.1`），保持 `pluginApiVersion = '3.2.0'` 不变；仓库 URL 已统一指向 `Sw1m813/Sonara`。

---

## [v1.0.0] — 2026-12-23（Sonara 首个正式版、插件 API v3.2 兼容与核心交互修复）

### 变更与新增（Added & Changed）
1. **品牌正式更名为 Sonara**：全语言界面统一使用 `Sonara` 英文名称并替换简洁版应用图标；Dart 包名 `sonara`，Android/macOS/Linux 应用标识 `com.sw1m813.sonara`，Windows AUMID `Sw1m813.Sonara`。
2. **版本号体系解耦 & 插件 API `3.2.0` 兼容**：
   - 应用自身版本正式设为 `1.0.0+9`（发行 Tag：`v1.0.0`），旧 `MusicPlayerNext` `rc` 版本视为历史预发布。
   - 新增独立常量 `pluginApiVersion = '3.2.0'`（桌面 + Android 双端），插件 `minAppVersion` 兼容性校验改用 `pluginApiVersion`，不再与自身 `appVersion` 耦合。
   - 对照上游 `YesPlayMusic v3.2.0` 插件规范补齐关键 API：
     - `playEnded` 事件（每次开始播放结束时上报最终收听时长，即使低于 scrobble 阈值）。
     - `lookupLyrics` 独立歌词提供商接口（支持 `text`、`lrc`/`elrc`、`ttml`、`yrc`、`qrc` 及原有 `{lrc}`/`{lines}` 格式；本地曲目优先内置/同目录歌词，缺失时回退查询；无时间轴文本不可点击跳转；内置大小与 XML 实体/DOCTYPE 安全限制）。
     - `player.play()` / `player.pause()` JS 宿主快捷方法（需声明 `player: ["control"]` 且用户授权）。
     - 桌面端 `images` 分级字段缺失 `imageUrl` 时自动回退最大尺寸（`large` → `medium` → `small`）。
   - **尚未对齐的 v3.2 差异（如实记录）**：`contentRating`（显式 E 标记展示）、桌面端完整 `ImageSet` 多档按渲染像素宽度动态选图、完整 `library` 移除 `artists` 行为切换等仍保留现有向后兼容实现。

### 修复（Fixed）
1. **搜索结果重选当前曲目不再重启播放**：桌面端与 Android 端 `search_idle.dart` 识别到与当前播放曲目相同时，仅打开正在播放页，不改变播放状态与进度。
2. **进度条拖动取消（cancel）不再误提交 seek**：双端 `Scrubber` 新增 `onCancel` 回调并将 `onPointerCancel` 与 `onCommit` 解耦，取消拖动时调用 `cancelScrub()` 恢复原始播放进度。

### 已知问题（Known Issues）
- 本次发布聚焦上述核心体验修复与插件 API v3.2 兼容；以下项暂不阻塞 `v1.0.0`：内置主题 `warm_paper` / `minimal_glass` 导出漏打包字体资源、俄语曲库页 `1280×800` 下两栏矩形轻微相交、Android 专辑日期比较器双空违规、以及部分预置/历史回归测试待整理。
- 本版仅提供 **Windows x64** 与 **Android arm64-v8a** 构建产物；macOS / Linux 暂不随本版发布。

---

## [v1.2.0-rc.2] — 2026-12-21（隐藏/最小化彻底停绘、audio_tap 线程安全、D2D1 恢复、写盘降频、IPC/Analytics 修复与零硬编码彻底清零）

### 修复与加固（Fixed & Hardened）
1. **窗口隐藏/最小化/失活彻底停绘**：
   - `flutter_window.cpp` 新增 `minimized` 与 `hidden` 窗口状态上报（覆盖 `WM_SIZE`、`WM_SHOWWINDOW`、`WM_CLOSE` 隐藏托盘与 `RestoreWindow()`）。
   - `FrameClock` 新增 `setPaused(bool)`；`LiveSpectrum` 新增 `setVisible(bool)` 在隐藏/最小化期间立即停止 Windows WASAPI 环回采集、恢复显示后按需续采。
   - `main.dart`（双端）统一 `_syncRenderPaused` / `_setRenderPaused` 同步暂停模糊/时钟并原地标记整棵树重建（而非仅修改布尔标志）。
2. **`audio_tap.c` 线程安全与锁竞争修复**：
   - 为 `ypm_tap_bands` 竞争读路径引入无撕裂 **seqlock** 快照缓冲（`pub_seq` + `pub_output`），消除并发读 `spec.output` 竞态。
   - 为 Windows WASAPI 启停引入 `SRWLOCK` + `stop_event` 快速唤醒；仅在 `WaitForSingleObject == WAIT_OBJECT_0` 时 `CloseHandle` 并清空线程句柄，超时绝不并发启动第二个生产者线程写 `ring[]`。
3. **`cover_color.dart` 句柄释放与 `.tmp` 清理（双端）**：`_extract` / `_extractFrom` 使用 `try / finally` 确保 `ui.Codec` 与 `ui.Image` 在异常路径也必释放；磁盘缓存写失败时清理 `.tmp`。
4. **`taskbar_controls.cpp` 软件 D2D1 与 `D2DERR_RECREATE_TARGET` 自动恢复**：任务栏小图标渲染切换为 `D2D1_RENDER_TARGET_TYPE_SOFTWARE` 避免与 Flutter D3D11/ANGLE 争抢；捕获 `D2DERR_RECREATE_TARGET` 自动重建渲染目标并重试一次。
5. **`player.json` 写盘降频与 `.tmp` 清理（双端）**：播放进度落盘周期由 `2s` 调整为 `15s`（`ExtConfig.playerStateSaveIntervalSeconds`），`pause()` 立即落盘；`_encodeInIsolate` 改为 `static` 避免捕获 `this`，写盘/重命名异常时必清理残留 `.tmp`。
6. **IPC 隔离、Analytics 彻底关闭与静默 `--warp` 诊断钩子**：
   - `_PipeConnection`（`ipc.dart`）与 `LocalSource.lyrics`（`local_source.dart`）改为 `static` 辅助函数调 `Isolate.run`，消除捕获 `this`。
   - 双端 `analytics.dart` 清空上游 GA4 ID（`G-QY9X326Z43` → `''`）且默认 `enabled = false`。
   - `main.cpp` 支持可选静默 `--warp` 参数 / `YPM_WARP=1` 环境变量切换 `ANGLE_DEFAULT_PLATFORM=warp` 兜底（无冗余设置项）。
7. **彻底清零残留硬编码中文**：清理 `connect_ui.dart`（双端）、`connect_qr_scanner.dart`、`connect_controller.dart`、`folder_library.dart`、`theme_ui.dart` 及 `now_playing.dart` 全部剩余硬编码中文并收口至 `ExtStrings`。

### 版本与测试（Versions & Tests）
- 版本号递增：桌面端 `3.1.1+8`，Android 端 `3.1.2+8`（发行 Tag：`v1.2.0-rc.2`）。
- 自动化测试：`packages/ypm_extensions_core` **34/34 通过**，`apps/desktop` **56/56 通过**，`apps/android` **57/57 通过**，三端 `analyze` 均为 0 issues，扩展目录零 `material.dart` 引入、零硬编码中文字符。

---

## [v1.2.0-rc.1] — 2026-12-21（开机自启、设置重构与去硬编码、歌词抗锯齿、主题色修复、快捷外观定制与插件安全扩展平台）

### 新增（Added）
1. **Windows 桌面端开机自启动与静默托盘启动**：通过 `yesplaymusic/window` 写入/清理 `HKCU\Software\Microsoft\Windows\CurrentVersion\Run\MusicPlayerNext`（无需管理员权限）；开启「启动时静默到托盘」后附加 `--minimized`，首帧保持隐藏并常驻托盘。
2. **快捷外观定制（桌面 + Android 双端）**：
   - 支持直接选择本地主页/界面背景图（PNG / JPG / WebP）并实时调节背景模糊度与压暗遮罩（受低功耗模式与后台暂停保护）。
   - 支持直接切换界面字体与歌词字体（内置跨平台字体预设 + 导入本地 `.ttf`/`.otf` 动态注册）。
   - 新增「精选主题色」色块与「跟随主题默认色」切换，以及一键导出当前外观为 `.ypmtheme` 主题包。
   - 封面动态取色现已支持在未加载 `.ypmtheme` 时直接生效。
3. **集中式配置与双语字典（零硬编码）**：在 `packages/ypm_extensions_core` 新增 `ExtConfig` 与 `ExtStrings`（`zh`/`en`），集中管理所有范围限制、默认端口、字体/配色预设与全部扩展界面文案。
4. **可扩展且安全的插件平台**：
   - 向后兼容扩展 `PluginManifest` / QuickJS 宿主 API：`player:control`、`player:queue`、`ui`（首页卡片 / 右键菜单项 / 播放页状态条）、`theme`（读取与受边界限制的样式微调）。
   - 新增静态风险评估 `PluginPermissionAudit`（低 / 中 / 高风险评级，针对通配符 `*` 网络与本地进程权限给出红色告警）以及安装前风险审阅弹窗。
   - 新增单插件运行时权限开关（含真正的 `allowNetwork` / `allowProcess` 运行时拦截）与一键「插件安全模式」（停用所有第三方插件而不删除数据）。

### 修复与优化（Fixed & Changed）
1. **修复歌词渲染锯齿**：`_LyricRow` 与手机端 `_PhoneLyricPeek` 在静止行（`scale ≈ 1.0`）跳过 `Transform.scale`，动画缩放期间启用 `filterQuality: FilterQuality.high`。
2. **修复应用 `.ypmtheme` 后更改主题色无效**：新增 `userAccentColor` 与 `preferUserSwatch` 优先级逻辑，点击任意基础色块或精选色均可立即覆盖当前主题色。
3. **重构设置页排版**：`ThemeSettingsSection` 与 `ConnectSettingsSection` 统一升级为上游同款双列 `squircle(24)` 卡片布局（窄屏与手机端自动回退单列），并将外观界面分层为「基础外观」与「进阶主题包（`.ypmtheme`）」。
4. **修复桌面端托盘默认名称残留**：`flutter_window.h` / `flutter_window.cpp` 默认提示由 `YesPlayMusic` 更新为 `MusicPlayerNext`。

### 版本与测试（Versions & Tests）
- 版本号递增：桌面端 `3.1.1+7`，Android 端 `3.1.2+7`（发行 Tag：`v1.2.0-rc.1`，保持 `appVersion` `3.1.1`/`3.1.2` 不变以兼容 `v3.1` 社区插件）。
- 自动化测试：`packages/ypm_extensions_core` **34/34 通过**，`apps/desktop` **22/22 通过**，`apps/android` **23/23 通过**，三端 `analyze` 均为 0 issues，零 `material.dart` 引入。

---

## [v1.1.0-rc.3] — 2026-12-20（修复随机播放 Connect 接力异常及 7 项隐藏 Bug）

### 修复（Fixed）
1. **修复随机播放 Connect 接力错歌与重排队列**：`AppState.playList` 新增 `preserveOrder: true` 参数；`_executeIncomingHandoff()` 在接力恢复队列时严格保留源端已洗牌顺序、当前曲目索引与 `shuffle` 状态，不再被重新洗牌并丢弃 L3 已解析轨道。
2. **修复遥控选歌随机播放首曲与队列错位**：`playListOnRemote(ts, shuffled: true)` 改为在发送端预先洗牌并置顶首曲（`queueIndex: 0`），确保双端队列与当前曲目完全一致。
3. **修复一端重启后 `PeerStateArbiter` 永久丢弃快照**：新增 `acceptAuthoritative()`（`helloAck` 接管权威初始版本，解决重启后 `revision` 归零被判 `dropStale`）与 `syncRevision()`（接力接收方立即 `emitLocalState(force: true)` 且版本严格递增）。
4. **修复遥控模式下空格/线控/媒体键误触本机播放**：`AppState.togglePlay()` / `play()` / `pause()` / `next()` / `prev()` / `toggleShuffle()` / `toggleRepeat()` 在 `isControllingRemote && !suppressRemoteIntercept` 时统一转发到远端设备。
5. **修复 `stateUpdate` 抹除已缓存远端队列与队列抽屉显示本机旧队列**：`_applyIncomingRemoteSnapshot` 同 `queueVersion` 下保留缓存 `queue`；新增 `requestRemoteQueue()`；Android 手机队列抽屉在遥控模式下显示远端队列并支持直接切歌。
6. **修复零时长插件歌曲接力丢失播放进度**：当 `target.durationMs == 0` 时回退使用 `snapshot.durationMs` 并在 `playbackDuration <= 0` 时直接预置 `app.position`，确保播放引擎从正确进度起播。
7. **修复 L3 本地串流可能连向旧 DHCP IP**：优先选用活跃连接 IP 或局域网在线发现的最新地址与端口。
8. **修复桌面与平板全屏播放页底部随机/循环按钮误控本机**：双端全屏播放页底部栏接管远端 `shuffle`/`repeat`、支持远端队列视图并新增 `ConnectGlyph` 设备切换按钮。

### 版本与测试（Versions & Tests）
- 版本号递增：桌面端 `3.1.1+6`，Android 端 `3.1.2+6`（发行 Tag：`v1.1.0-rc.3`）。
- 自动化测试：`packages/ypm_extensions_core` **25/25 通过**，`apps/desktop` **18/18 通过**，`apps/android` **19/19 通过**，零 `material.dart` 引入。

---

## [v1.1.0-rc.2] — 2026-12-20（Spotify Connect 完整交互、修复安卓音量键、双端主题统一与品牌清理）

### 修复（Fixed）
- **修复 Android 本机播放时物理音量键误控电脑的问题**：
  - `ConnectController` 此前在后台连上电脑时无条件启用 `setRemoteVolumeMode(true)`；现改为仅当 `isControllingRemote && !app.playing`（当前活跃输出设备为远端且本机未在播放）时才接管物理音量键。
  - `PlaybackService.kt` 的 `onSetVolumeTo` / `onAdjustVolume` 增加 `if (!remoteVolumeEnabled) return` 守卫，切换回本机时立即释放回手机本地媒体音量。
- **双端主题与视觉体验拉齐**：
  - Android 默认主题模式与初始调色板由 `system` / `lightPalette` 统一为 `dark` / `darkPalette`（仍保留「跟随系统 / 浅色 / 深色」手动切换）。
  - 手机播放页封面接入 `activeTheme.coverRadius`，封面页三行歌词预览改用 `tsLyrics(...)`，窄屏歌词字号按 `0.72×` 等比缩放对齐桌面端观感；队列行接入 `compactTrackList` 与 `radiusMd`。
  - 手机底部导航栏、迷你播放栏与桌面悬浮播放栏（`_Seg`）统一消费 `glassBlur` / `glassOpacity` / `radiusMd`（受 `reducedBlurMode` 与 `appRenderPaused` 保护）。
- **清理残留 `JMusic` / `YesPlayMusic` 主页与仓库链接**：
  - Android 关于页标题改为 `MusicPlayerNext`，文档与主页链接指向 `Sw1m813/music-player-next`，`analytics.dart` 事件标题改为 `MusicPlayerNext`。
  - 桌面端关于页标题改为 `MusicPlayerNext`（附 `forkReleaseTag` 显示），插件文档链接指向 `Sw1m813/music-player-next`（保留 GPL-3.0 协议、`THIRD_PARTY_NOTICES.md` 与内置社区插件源地址）。

### 新增（Added）
- **完整 Spotify Connect 单一活跃输出模型（双端对等）**：
  - 新增活跃输出状态机：仅一台设备处于活跃输出状态，远端开始播放且时间戳较新时自动接管并暂停本机。
  - 新增纯 `widgets.dart` 的 `ConnectActiveBanner`（底部常驻「正在『XX』上播放」+ 一键「切回本机」条）与 `ConnectVolumeSlider` 可拖拽音量滑块。
  - 远端控制期间，迷你播放栏、全屏播放页、进度条/Seek、音量条、播放模式按钮全部无缝接管控制远端；在手机或电脑歌单里点击新歌直接发往远端播放（支持本地歌曲 L3 串流，不打断本机静音状态）。
  - 优化 `playListOnRemote` 先行乐观更新 `remoteSnapshot`，切歌交互更跟手。

### 版本与测试（Versions & Tests）
- 版本号递增：桌面端 `3.1.1+5`，Android 端 `3.1.2+5`（发行 Tag：`v1.1.0-rc.2`）。
- 自动化测试：`packages/ypm_extensions_core` **24/24 通过**，`apps/desktop` **16/16 通过**，`apps/android` **17/17 通过**，零 `material.dart` 引入。

---

## [v1.1.0-rc.1] — 2026-12-20（低功耗优化、macOS CI、v3.2 插件兼容与实用增强）

### 新增（Added）
- **Phase A — 低功耗与能效优化**：
  - `ConnectMdnsDiscovery` 新增 `setLowPowerMode(bool)`，在已连接或后台状态自适应退避 UDP 发现信标（`3s` ↔ `25s`），并同步调整节点超时 TTL（`20s` ↔ `75s`）。
  - 双端 `ConnectController` 新增引用计数 `attachProgressUi()` / `detachProgressUi()` 与 `setAppBackgrounded(bool)`：500ms 进度插值定时器仅在 Connect 弹窗打开且前台可见时运行。
  - 双端 `main.dart` / `theme.dart` / `now_playing.dart` 接入 `AppLifecycleListener` 与 `appRenderPaused`：后台/最小化时暂停播放页 `ImageFiltered` 高斯模糊，并显式限制 `imageCache` 上限（桌面 `120` 张 / `120MB`，Android `80` 张 / `80MB`）。
- **Phase B — macOS 原生准备与 CI 自动化**：
  - 补齐 `apps/desktop/macos/Runner/Info.plist`（`NSLocalNetworkUsageDescription`、`NSBonjourServices: _ypmconnect._tcp`）与 `Release.entitlements`（`com.apple.security.network.server = true`）。
  - 隔离 `AppInfo.xcconfig`（`PRODUCT_NAME = MusicPlayerNext`、`PRODUCT_BUNDLE_IDENTIFIER = com.sw1m813.musicplayernext`）。
  - `.github/workflows/ci.yml` 新增 `desktop-macos`（`runs-on: macos-latest`）构建任务，并对齐 Windows/Android `flutter test test/extensions` 与 GPL-3.0/零 `material.dart` 合规检查。
- **Phase C — 上游 `v3.2.0` 插件增量向后兼容**：
  - 新增 `Op.followedArtists` 与 `Source.followedArtists({int offset})`，支持 `{artists, more}` 与裸 `List` 双格式，遇旧插件自动回退 `library(SearchKind.artists)`。
  - `AudioStream` 新增 `expiresAt`（Unix ms，解析毫秒/秒/`expiresIn`）与 `isExpiredAt(...)`；播放/Seek/预加载自动刷新过期直链，遇流截断或加载失败提供单次自动重试恢复。
  - 新增独立歌词插件来源选择（持久化 `lyricsSourceId`），在「设置 → 外观主题」可自由选择「跟随当前音源」或任意支持歌词的插件（自动使用 L2 匹配并回退原音源）。
  - **严格保留 `v3.1` 插件兼容性**：`appVersion` 保持 `3.1.1`/`3.1.2` 不变（发行版本通过 `forkReleaseTag = 'v1.1.0-rc.1'` 独立跟踪），零破坏性变更。
- **3 项实用增强**：
  - **按本地顶层文件夹听歌**：双端新增 `lib/extensions/folder_library.dart` 并在本地音乐库接入「文件夹」标签页，支持按顶层文件夹浏览、顺序播放与随机播放。
  - **Windows 单实例唤醒与窗口位置隔离**：`main.cpp` 使用具名互斥量 `Local\Sw1m813.MusicPlayerNext.SingleInstance` 与 `SetPropW`/`EnumWindows` 唤醒已有/托盘隐藏窗口；对齐 `notifications.cpp` 的 `AppUserModelId`，将 `window.json` 隔离至 `%APPDATA%\MusicPlayerNext\window.json`。
  - **Android 应用内 GitHub Release 更新器**：`updater.dart` 切换至 `Sw1m813/music-player-next` 并支持预发布标签比较；Android 端支持流式下载 APK 至 `cacheDir/updates/update.apk`（实时进度显示）、`FileProvider` 调起安装与按版本跳过。

### 修复（Fixed — 发版前代码审查）
1. 修复 Android `updater.dart` 下载目录使用 `AppState.resolvedCacheRoot()` 与 `file_paths.xml` `<cache-path>` 不匹配的问题，改为写入 `AppState.androidCacheDir`。
2. 修复 `theme_ui.dart` 仅监听 `ThemeController` 导致点击「独立歌词插件来源」后高亮不即时刷新的问题（改为 `Listenable.merge([controller, controller.app])`）。
3. 修复 `library.dart` 在「文件夹」标签页切离本地音源后仍停留 `FolderLibraryBody` 的问题（补充 `case 'folders' when app.sourceId == 'local':` 守卫）。

### 版本与测试（Versions & Tests）
- 版本号递增：桌面端 `3.1.1+4`，Android 端 `3.1.2+4`（发行 Tag：`v1.1.0-rc.1`）。
- 自动化测试：`packages/ypm_extensions_core` **24/24 通过**，`apps/desktop` `test/extensions` + `version_test.dart` **15/15 通过**，`apps/android` `test/extensions` + `version_test.dart` **15/15 通过**，零 `package:flutter/material.dart` 引入。

---

## [v1.0.0-rc.3] — 2026-12-20（Windows 公用网络防火墙规则修复）

### 修复（Fixed）
- **Windows 防火墙规则支持公用网络（`profile=any`）**：修复了 RC2 安装包仅在 `Private` 配置文件放行入站规则，导致 Windows 默认标为 `Public` 的 Wi-Fi / 以太网静默丢弃手机端 TCP `37421` 配对请求（3 秒超时）的问题。
- **虚拟网卡黑名单补充 `vgate`**：`packages/ypm_extensions_core` 的 `_virtualIfaceTokens` 新增 `'vgate'`，进一步避免虚拟网卡干扰候选地址排序。
- **防火墙诊断规则名对齐**：桌面端 `_checkWindowsFirewall()` 改为检测 `MusicPlayerNext Connect TCP`，提示命令同步带上 `profile=any`。
- **版本号递增**：桌面端 `3.1.1+3`（Android APK 未改动，沿用已验证的 `3.1.2+3`）。

---

## [v1.0.0-rc.2] — 2026-12-20（Spotify Connect 无感发现与 AirPlay PIN 配对）

### 新增与改进（Added / Changed）
- **根治虚拟网卡与 `fdfd::` 配对失败**：
  - `packages/ypm_extensions_core` 新增 `isIgnoredVirtualInterfaceName()`、`isExcludedAddress()`、`filterCandidateAddresses()`，自动过滤 Clash/Mihomo/wintun/WSL/VPN 虚拟网卡、Fake-IP（`198.18.0.0/15`）及 IPv6 ULA（`fc/fd`，如 `fdfd::1a51:589c`），真实局域网 IPv4 永远排在首位；服务端优先双栈监听（`anyIPv6`, `v6Only: false`），客户端报错优先保留真实 IPv4 错误。
- **独立 UDP 局域网无感发现**：
  - 启用专用 UDP 端口 `37422`（避开 Windows `dnscache` 对 `5353` 的占用），遍历所有真实物理网卡发送子网定向广播（`a.b.c.255`）+ 全局广播 + 组播，保留 `5353` mDNS 兜底；支持 `probe` 即时回包（弹窗打开 `<300ms` 发现设备）并以 UDP 实际来源 IP 置顶。
- **Spotify Connect 无感体验与 AirPlay 6 位 PIN 首次配对**：
  - 服务默认开启（带 `v2AutoEnabled` 标记，自动迁移未动过配置的 RC1 安装，手动关闭后永久保持关闭）。
  - 新增 `POST /pair/request`（带防刷限流且永不回传 PIN 明文）与全局 `ConnectPinPromptOverlay`：点击附近未配对设备名后，对端弹出大字号 6 位 PIN 卡片，本机输满 6 位自动提交并双向永久记住设备。
  - 已记住设备在局域网在线时后台自动静默重连（DHCP 换 IP 自动刷新持久化）；底部 Connect 弹窗精简为 Spotify Connect 设备列表，一键切换/拉回播放，二维码/Tailscale/手动 IP 与诊断日志保留在「设置 → Connect」。
- **Windows 智能覆盖升级与自动防火墙放行**：
  - 更新 `apps/desktop/windows/packaging/installer.iss`：自动检测已有安装并跳过协议/目录/任务页直接原地升级（保留设置、已配对设备与主题）；安装时自动配置专用网络入站防火墙放行规则（TCP `37421` / UDP `37422` / UDP `5353`），卸载时自动清理。
- **版本号递增**：桌面端 `3.1.1+2`，Android 端 `3.1.2+3`。
- **测试扩展**：`packages/ypm_extensions_core` **23/23 通过**，双端 `test/extensions/` 各 **8/8 通过**。

---

## [v1.0.0-rc.1] — 2026-12-20（Pre-release）

### 修复（Fixed — 发版前代码审计 7 项真实 Bug）
1. **歌词行高/字体切换重叠跳动**：`lyrics_geometry.dart`（双端）将 `lineHeight` 与 `fontFamily` 纳入 `LyricsGeometrySpec` 缓存键并用 `tsLyrics(...)` 测量主歌词行，消除自定义行距/字体下的错位重叠。
2. **「切到本机」Pull 接力不暂停原端且断 L3 本地流**：核心协议新增 `ConnectCommandAction.requestHandoff`；双端 `requestRemotePullHandoff()` 改为向原端发送接力请求指令，由原端注册 L3 白名单/Token/`handoffGuard` 后发起双向正式接力。
3. **跨端接力丢弃播放队列**：双端 `_executeIncomingHandoff()` 在 `snapshot.queue` 非空时改用 `app.playList(...)` 完整恢复队列、`queueIndex`、`shuffle` 与 `repeatMode`。
4. **正常播放每 1.5s 误触发 Seek 广播**：双端 `_onAppStateChanged()` 扣除正常播放流逝时间，仅在真实 Seek 跳变 `>= 1.5s` 时触发节流广播；并在 `emitLocalState()` 同步 `_lastBroadcastSig` / `_lastPositionSent`。
5. **纯 Client / 纯 Server 角色定时器缺失**：双端统一为 `_ensureTimersRunning()`，在 `startService()` 与 `_onClientConnectionChanged(true, ...)` 均确保漂移校验与 500ms 进度插值定时器启动。
6. **主题引擎 `paletteMixStrength` 与 `translationScale` 未在播放页生效**：双端 `now_playing.dart`（含桌面/平板/手机视图）接入背景封面混色强度与翻译字号比例。
7. **诊断页异步自测缺少 `mounted` 校验**：双端 `connect_ui.dart` 在 `await c.runLoopbackHealthCheck()` 后补充 `if (!mounted) return;`，防止关闭设置页触发 `setState() called after dispose()`。

### 安装包与测试（Packaging & Tests）
- **Windows Inno Setup 共存安装器**：更新 `apps/desktop/windows/packaging/installer.iss` 为独立 `AppId`、`AppUserModelId`、`MusicPlayerNext` 安装目录与快捷方式，可与官方 YesPlayMusic 并存安装。
- **回归单测补齐**：`packages/ypm_extensions_core`（20/20 通过）、双端 `test/extensions/`（各 7/7 通过，新增 `regression_bugs_test.dart` 覆盖歌词几何缓存、Pull 接力指令、完整队列恢复与正常播放非 Seek 抑制）。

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
- 所有提交均使用 SSH ed25519 签名，仓库保持 Private。
