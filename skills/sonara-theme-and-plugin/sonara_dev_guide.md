# Sonara 开放开发文档（插件与主题）

> 适用版本：**Sonara `v1.7.5`**（桌面端 Windows / macOS / Linux + Android 移动端）  
> 主题引擎：**`.ypmtheme` Schema v3**（兼容 v1/v2） · 插件契约：**QuickJS / Plugin API `3.2.0`** + Sonara 扩展

Sonara 提供两套完全解耦的开放扩展体系：
1. **`.ypmtheme` 主题包（Schema v3）**：纯声明式 ZIP 包，支持**主界面槽（`ui`）**与**歌词界面槽（`lyrics`）**独立组合，覆盖配色、圆角、液态玻璃适配、壁纸/渐变/胶片颗粒、中英文字体、60+ 内置图标、播放页布局以及桌面悬浮歌词主题。
2. **QuickJS 插件（Plugin API `3.2.0`）**：运行在隔离的 QuickJS 沙箱中，完整对齐上游 YesPlayMusic Plugin API `3.2.0`（在线音源、独立歌词源 `lookupLyrics`、听歌结束回调 `playEnded`、`followedArtists`、音频流过期续签 `expiresAt`、`Track`/`Album` `contentRating`、受控播放 `host.player.play()/pause()`），并叠加 Sonara 声明式 UI 槽位、队列读取与主题桥接扩展。`minAppVersion` 校验始终比对 `pluginApiVersion = '3.2.0'`，与应用版本号 `1.7.5` 解耦。

---

## 第一部分：`.ypmtheme` 主题开发（Schema v3）

### 1.1 包结构与安全限制

`.ypmtheme` 是标准 ZIP 压缩包，**`theme.json` 必须位于 ZIP 根目录**（不可多套一层目录）：

```text
my-theme.ypmtheme (ZIP)
├── theme.json
└── assets/
    ├── preview.png          # 可选：主题选择器缩略图
    ├── bg-dark.webp         # 可选：深色模式背景图
    ├── bg-light.webp        # 可选：浅色模式背景图
    ├── ui-400.ttf           # 可选：界面拉丁字体
    ├── ui-cjk.ttc           # 可选：中文/CJK 回落字体
    └── icons/
        ├── play.svg         # 可选：覆盖内置图标
        └── heart-filled.png
```

| 校验项 | 硬性限制 |
| :--- | :--- |
| ZIP 条目数 / 单文件 / 解压总大小 | 最多 `256` 个文件 · 单文件 `<= 12 MB` · 总解压体积 `<= 40 MB` |
| 路径安全 | 仅允许相对路径，禁止 `..`、开头 `/` 或盘符 `:` |
| `id` 命名规则 | 匹配 `^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$`（不含 `..`），**不得复用**内置保留 ID（`theme-minimal-glass`、`theme-warm-paper`、`theme-vinyl-noir`、`theme-editorial-sharp`、`theme-lyrics-vinyl-stage`、`theme-lyrics-neon-immersive`） |
| 允许的文件格式 | 字体：`.ttf` / `.otf` / `.ttc`；图片：`.png` / `.jpg` / `.jpeg` / `.webp`；图标：`.png` / `.svg` |
| SVG 安全过滤 | 严格 UTF-8 解码，包含 `<!doctype`、`<!entity`、`<script`、`javascript:` 或内联事件 `on*=` 时直接拒绝 |

### 1.2 双槽机制（`scope`）与核心字段

通过根节点 `scope` 控制主题作用范围（未填写的字段自动回退默认值）：
- `"full"`（默认）：导入时同时填入 **UI 槽** 与 **歌词槽**，用户后续可独立替换或单独导出任一槽位。
- `"ui"`：仅作用于主界面（配色、卡片、侧栏/底栏、界面字体），不改动播放页与歌词样式。
- `"lyrics"`：仅作用于播放页与歌词域（独立背景、歌词配色、布局、逐字高亮、歌词字体），不影响主界面深浅模式与强调色。

#### 根节点字段速查

| 字段 | 类型 | 必填 | 说明 |
| :--- | :--- | :---: | :--- |
| `schemaVersion` | `int` | 否 | 推荐 `3`（兼容 `1..3`） |
| `scope` | `string` | 否 | `"full"` \| `"ui"` \| `"lyrics"` |
| `id` / `name` | `string` | **是** | 唯一标识 / 展示名称 |
| `version` / `author` / `description` | `string` | 否 | 版本号（默认 `"1.0.0"`）、作者、简介 |
| `previewImage` | `string` | 否 | 包内相对路径预览图 |
| `tokens` | `object` | 否 | `{ "dark": {...}, "light": {...} }`，**强烈建议同时提供深浅两套**以支持跟随系统切换 |
| `shape` | `object` | 否 | `style`（`squircle` / `rounded` / `pill`；历史值 `sharp` 加载时自动归一为 `pill`）、`radiusScale`（`0–2`）、`cardRadius`、`buttonRadius` |
| `background` | `object` | 否 | `darkImage`、`lightImage`、`gradientColors`（`>=2` 色）、`lightGradientColors`、`gradientAngleDeg`、`blur`（`0–24`）、`dim`（`0–0.95`）、`noiseOpacity`（`0–0.25`） |
| `typography` / `fonts` | `object` | 否 | 全局缩放（`fontScale: 0.85–1.25`、`letterSpacingOffset: -0.5–2.0`、`weightOffset: -1/0/1`）及 `ui`/`lyrics` 独立拉丁 + CJK 字体链 |
| `icons` | `object` | 否 | `tintMode`（`tint`/`original`）、`scale`（`0.8–1.25`）、`overrides`（映射图标名到 `.png`/`.svg`） |
| `motion` | `object` | 否 | `speedScale`（`0–2`，`0` 为无动画）、`curve`（`spring`/`snappy`/`smooth`/`linear`） |
| `layout` | `object` | 否 | `trackListDensity`（`comfortable`/`compact`）、`showSidebar`、`sidebarStyle`（`rail`/`floating`/`compact`/`hidden`）、`sidebarWidth`（`56–108`）、`miniPlayerStyle`（`floating`/`docked`/`compact`）、`mobileNavStyle`（`docked`/`floating`）、`contentPaddingScale`（`0.75–1.35`） |
| `nowPlaying` | `object` | 否 | 独立播放页与歌词视觉域，详见下表 |
| `desktopLyrics` | `object` | 否 | 桌面端（Windows / macOS）悬浮歌词样式覆盖（`style`、`backgroundColor`、`backgroundOpacity`、`borderColor`、`textColor`、`secondaryTextColor`、`accentColor`、`progressColor`、`cornerRadius`、`coverRadius`、`fontFamily`、`glow`） |
| `dynamicPalette` | `object` | 否 | 封面取色控制：`enabled`、`maxSaturation`（`0–1`）、`enforceMinContrast`（`1–12`，默认 `4.5`） |

#### `tokens.dark` / `tokens.light` 配色与表面参数

颜色支持 `#RRGGBB` 或 `#AARRGGBB`：
- **基础色**：`background`、`surface`、`raised`、`hover`、`line`、`textPrimary`（校验与 `background` 的 WCAG 2.1 对比度 `>= 4.5:1`）、`textSecondary`、`textFaint`、`accent`。
- **语义与表面参数（v3）**：`accentSecondary`、`floating`、`thumb`、`tip`、`heart`（默认 `#FF5C7A`）、`danger`（默认 `#E5484D`）、`warning`、`success`、`buttonPrimaryBg`、`buttonPrimaryFg`、`borderColor`、`shadowColor`、`radiusMd`（`0–32`）、`glassBlur`（`0–24`）、`glassOpacity`（`0.15–1.0`）、`surfaceOpacity`（`0.2–1.0`）、`borderWidth`（`0–3`）、`shadowStrength`（`0–2`）。

> **视觉与平台提示（v1.7.5）**：
> - 安卓端歌曲/专辑封面在任意圆角倍率下都会被自动钳位为**圆角方形**（`<= 0.38 × 边长`），仅歌手/用户头像呈圆形。
> - 安卓端自定义壁纸会自动按屏幕宽度降采样解码并使用 `TileMode.clamp` 模糊，避免高分辨率图片触发显存尖峰或闪白。
> - 安卓端提供原生 `SYSTEM_ALERT_WINDOW` 桌面悬浮歌词（在**设置 → 歌词与悬浮窗**中配置，支持独立字号、颜色、对齐、切换动画、点击穿透锁定，以及**横竖屏独立 X / Y / Z 轴**管理，横屏默认水平居中）。

#### `nowPlaying` 独立歌词视觉域字段

| 字段 | 可选值 / 范围 | 默认值 |
| :--- | :--- | :--- |
| `layoutStyle` | `"classic"` \| `"centered"` \| `"vinyl"` \| `"immersive"` | `"classic"` |
| `scrubberStyle` | `"bar"` \| `"pill"` \| `"thin"` | `"bar"` |
| `lyricHighlight` | `"standard"` \| `"glow"` \| `"accent"` | `"standard"` |
| `lyricsAlign` | `"left"` \| `"center"` \| `"right"` | `"left"` |
| `lyricsFontSize` / `lyricsLineHeight` | `18–56` / `1.1–2.4` | `40.0` / `1.28` |
| `translationScale` / `inactiveLyricsBlur` | `0.4–1.0` / `0–4.0` | `0.45` / `0.0`（移动端默认 `3.5`） |
| `coverRadius` / `paletteMixStrength` | `0–48` / `0–1.0` | `24.0` / `0.55` |
| 独立背景与配色 | `backgroundColor`、`backgroundImage`、`backgroundGradient`、`backgroundGradientAngleDeg`、`backgroundBlur`、`backgroundDim`、`backgroundNoiseOpacity`、`textColor`、`secondaryTextColor`、`accentColor`、`spectrumColor` | `null` |

<details>
<summary><strong>可覆盖的 60 个内置图标名清单（<code>icons.overrides</code>）</strong></summary>

`arrow-left`, `arrow-right`, `broadcast`, `check`, `check-circle`, `chevron-down`, `chevron-left`, `chevron-right`, `chevron-up`, `clock`, `close`, `compass`, `coverflow`, `database`, `download`, `edit`, `eye`, `eye-off`, `folder`, `gear`, `globe`, `grid`, `headphones`, `heart`, `heart-filled`, `home`, `info`, `keyboard`, `library`, `link`, `logo`, `mcp`, `moon`, `more`, `music`, `mute`, `next`, `pause`, `play`, `plugin`, `plus`, `plus-circle`, `previous`, `queue`, `refresh`, `repeat`, `repeat-one`, `search`, `settings`, `shuffle`, `sidebar`, `sign-in`, `terminal`, `thumbs-down`, `thumbs-up`, `trash`, `trending`, `user`, `volume`, `warning`

</details>

### 1.3 打包与导入验证

```bash
# macOS / Linux（在 theme.json 所在目录执行）
zip -r ../midnight-azure.ypmtheme theme.json assets/
```

```powershell
# Windows PowerShell
Compress-Archive -Path theme.json,assets -DestinationPath midnight-azure.zip -Force
Move-Item -Force midnight-azure.zip midnight-azure.ypmtheme
```

在 Sonara 中打开 **设置 → 外观与主题 → 导入 `.ypmtheme`**，确认无 WCAG 对比度警告，并在桌面端、移动端以及液态玻璃（关闭 / 标准 / 极致）模式下核验显示效果。

---

## 第二部分：QuickJS 插件开发（Plugin API 3.2.0）

### 2.1 目录结构与 `plugin.json`

```text
sonara-plugin-example/
├── plugin.json
├── index.js
└── assets/
    └── icon.png     # 可选：插件图标
```

```json
{
  "id": "example-source",
  "name": "Example Source",
  "version": "1.0.0",
  "minAppVersion": "3.2.0",
  "main": "index.js",
  "description": "示例音源与独立歌词插件",
  "author": "Your Name",
  "icon": "assets/icon.png",
  "repository": "https://github.com/you/sonara-plugin-example",
  "permissions": {
    "network": ["api.example.com", "*.example.net", "{setting:serverUrl}"],
    "player": ["state", "lyrics"],
    "ui": ["homeWidget"],
    "theme": ["read"]
  },
  "settings": [
    { "key": "serverUrl", "label": "服务器地址", "type": "text" },
    { "key": "token", "label": "API Token", "type": "password" }
  ]
}
```

### 2.2 权限模型与运行时审计（`PluginPermissionAudit`）

| 权限键 | 允许值与作用 | 风险与授权要求 |
| :--- | :--- | :--- |
| `permissions.network` | 精确域名（`api.example.com`）、泛子域（`*.example.net`）、动态设置项（`{setting:key}`）或 `"*"`；留空禁止联网 | `"*"` 触发高风险提示 |
| `permissions.process` | `host.spawn` 允许启动的可执行文件白名单（`true` 等价 `["*"]`） | 高风险，需用户显式授权 |
| `permissions.ipc` | `host.ipc.connect` 允许连接的本机 IPC 通道（如 `"discord-ipc-*"`） | 仅按需声明 |
| `permissions.player` | `"state"`（`host.player.current()`）、`"lyrics"`（`host.player.lyrics()` / `lyricsChanged`）、`"control"`（`play()`/`pause()`/`control()`）、`"queue"`（`host.player.queue()`，*Sonara 扩展*） | `"control"` 默认关闭，须在插件设置中单独开启并保存 |
| `permissions.ui` *(Sonara 扩展)* | `"homeWidget"`（最多 4 张卡片）、`"contextMenu"`（最多 6 个菜单项）、`"nowPlayingBanner"` | 严格字符截断与槽位数量上限 |
| `permissions.theme` *(Sonara 扩展)* | `"read"`（`host.theme.getTokens()`）、`"override"`（`host.theme.setOverrides()`） | 仅允许 `accentArgb`/`radiusMd`/`glassBlur`/`glassOpacity`，数值自动钳位 |

### 2.3 常用 `host.*` 宿主 API 速查

- **存储与文件**：`host.storage.{get,set,remove}`、`host.files.{write,read,readText,url,remove}`、`host.cache.invalidate(paths?)`
- **环境与设置**：`host.platform` / `arch` / `dir` / `dataDir` / `pid`、`host.setting(key)`、`host.language()`、`host.t(text)`、`host.openURL(url)`
- **加密与登录**：`host.crypto.{md5,aesEcbEncrypt}`、`host.signInPrompt({ qr, text })`、`host.webSignIn({ url, cookiesOf, until, userAgent? })`
- **进程与 IPC**：`host.spawn(cmd, args?)`、`host.ipc.connect(name)`
- **播放器**：`host.player.current()`、`host.player.lyrics()`、`host.player.play()`、`host.player.pause()`、`host.player.control(action, arg?)` *(Sonara)*、`host.player.queue()` *(Sonara)*
- **交互与声明式 UI**：`host.ui.toast(text)`、`host.ui.dialog(options)`、`host.ui.registerHomeCards(cards)` *(Sonara)*、`host.ui.registerMenuActions(actions)` *(Sonara)*、`host.ui.setNowPlayingBanner(banner)` *(Sonara)*
- **主题桥接**：`host.theme.getTokens()` *(Sonara)*、`host.theme.setOverrides(tokens)` *(Sonara)*

### 2.4 可导出函数（`index.js`）

| 分类 | 可导出函数 |
| :--- | :--- |
| **账户与连通性** | `signIn`, `signOut`, `account`, `testConnection`, `profile` |
| **首页与搜索** | `home`, `browse`, `search`, `suggest`, `hotSearches` |
| **个人曲库** | `library`, `recent`, `played`, `liked`, `isLiked`, `like`, `savedAlbums`, `saveAlbum`, `followedArtists`, `followArtist` |
| **详情与歌单** | `album`, `artist`, `playlists`, `playlist`, `savePlaylist`, `createPlaylist`, `renamePlaylist`, `deletePlaylist`, `addToPlaylist`, `removeFromPlaylist`, `movePlaylistTrack` |
| **音频与推荐** | `stream`, `lyrics`, `similar`, `station`, `dislike` |
| **评论与菜单** | `comments`, `postComment`, `likeComment`, `trackMenu`, `menuAction` |
| **播放事件** | `nowPlaying`, `scrobble`, `playEnded` *(3.2)*, `playback`, `lyricsChanged` *(需 `player:lyrics`)* |
| **独立歌词源** | `lookupLyrics` *(3.2)* |

### 2.5 API 3.2.0 关键契约

1. **`lookupLyrics({ title, artists, album, duration })`**
   - 独立歌词插件入口（不暴露 track ID 或本地路径）；`duration` 单位为**毫秒**；无高置信度匹配时返回 `null`。
   - 返回 `{ format, text, translation? }`（支持 `"lrc"`、`"elrc"`、`"text"`、`"ttml"`、`"yrc"`、`"qrc"`）或 `{ lrc, translation? }` / `{ lines: [...] }`。
   - 本地歌曲优先使用内嵌或同名 `.lrc`，缺失时再请求独立歌词源。
   - **安全限制**：序列化体积 `<= 256 KiB`、`<= 2,048` 行、单行 `<= 1,024` 词；TTML 拒绝 `<!DOCTYPE` 与 `<!ENTITY`。
   - 纯文本无时间轴歌词在 `host.player.lyrics()` 与 `lyricsChanged` 中自动附带 `untimed: true` 且行 `start` 为 `0`。
2. **`playEnded({ track, startedAt, played })`**
   - 每次开始播放后，在播完、切歌、重播或停止时触发一次（即使未达到 scrobble 门槛）。`startedAt` 为 UTC ISO 8601，`played` 为实际聆听**毫秒数**，曲名字段为 `track.name`。不要与 `scrobble` 重复计为两次听歌。
3. **`followedArtists({ offset, limit })`**
   - 接收 `{ offset, limit }`（默认 `limit: 100`）；支持返回 `{ artists, more }` 或数组 `Artist[]`（数组分页在返回空数组时结束）。缓存刷新路径为 `library/artists`。
4. **`AudioStream.expiresAt`**
   - 可选音频流过期时间戳（Unix 毫秒，也兼容 Unix 秒与相对秒 `expiresIn`）；打开或跳转已过期链接时 Sonara 自动重新调用 `stream()` 续签。
5. **`contentRating` 与 `ImageSet`**
   - `Track` 与 `Album` 均支持 `contentRating: "explicit" | "clean"`（及布尔 `explicit`），仅 `explicit` 渲染 `E` 标记。
   - 封面支持 `images: { small?, medium?, large? }` 按渲染像素宽自适应选图，仍建议保留 `imageUrl`。
6. **`host.player.play()` / `host.player.pause()`**
   - 幂等控制当前曲目（非切换开关；无当前曲目或已处于目标状态时静默空操作），需同时声明 `permissions.player: ["control"]` 并获用户单独授权。

### 2.6 最小插件示例（`index.js`）

```js
// Sonara Plugin API 3.2.0 最小起手模板

export async function testConnection() {
  return { ok: true, message: "Plugin loaded cleanly (API 3.2.0)" };
}

export async function lookupLyrics({ title, artists, album, duration }) {
  if (!title) return null;
  const q = encodeURIComponent(`${title} ${(artists || []).join(" ")}`);
  const res = await fetch(`https://api.example.com/lyrics?q=${q}`);
  if (!res.ok) return null;

  const data = await res.json();
  if (!data?.lrc) return null;
  return {
    format: "lrc",
    text: data.lrc,
    translation: data.tlyric || undefined,
  };
}

export async function playEnded({ track, startedAt, played }) {
  console.log("playEnded:", track?.name, "playedMs:", played, "startedAt:", startedAt);
}
```

### 2.7 安装与调试

1. 打开 **设置 → 插件 → 安装插件**（支持本地文件夹、`.zip` 或 GitHub 仓库 / Release 链接）。
2. 在 **设置 → 插件 → `<插件名>` → Diagnostics** 查看 `console.*` 日志、生命周期报错、堆栈与耗时。
3. 遇到异常插件可开启 **插件安全模式** 临时禁用全部第三方插件，不会删除任何配置与数据。

---

## 第三部分：发布前自检清单

- **主题包**：`theme.json` 位于 ZIP 根目录；未占用 6 个内置保留 ID；深浅两套 `tokens` 通过 WCAG 2.1（`>= 4.5:1`）；SVG 无脚本/事件属性；在桌面端、移动端及液态玻璃模式下均验证过页面、迷你播放条与播放页。
- **插件**：`minAppVersion` 设为 `"3.2.0"`；`permissions.network` 覆盖全部 `fetch()` 域名且避免 `"*"`；`lookupLyrics` 正确处理未匹配（返回 `null`）与体积上限；`playEnded` 使用 `track.name` 与毫秒 `played`，不与 `scrobble` 重复计数。
