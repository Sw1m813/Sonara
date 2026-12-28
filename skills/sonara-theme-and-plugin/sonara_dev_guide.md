# Sonara 插件与主题开发文档

> 适用版本：**Sonara `v1.7.5+`** · 主题引擎 **`.ypmtheme` Schema v3** · 插件运行时 **QuickJS / Plugin API `3.2.0`**

Sonara 提供两套互相解耦的扩展体系：
1. **`.ypmtheme` 主题包（Schema v3）**：纯声明式 ZIP 包，支持**主界面槽（`ui`）**与**歌词界面槽（`lyrics`）**彻底分离，覆盖配色、圆角、壁纸、中英文字体、60+ 图标与播放页布局，向后兼容 v1/v2。
2. **QuickJS 插件（API `3.2.0`）**：运行在隔离的 QuickJS 沙箱中，用于接入在线音源、独立歌词源（`lookupLyrics`）、听歌上报（`playEnded` / `scrobble`）以及 Sonara 声明式 UI/主题扩展。应用版本号与 `pluginApiVersion = '3.2.0'` 完全解耦，校验 `minAppVersion` 时以 API 版本为准。

---

## 第一部分：`.ypmtheme` 主题开发（Schema v3）

### 1.1 包结构与硬性安全限制

`.ypmtheme` 本质是标准 ZIP 压缩包，**`theme.json` 必须位于压缩包根目录**（不要多套一层父文件夹）：

```text
my-theme.ypmtheme (ZIP)
├── theme.json
└── assets/
    ├── preview.png          # 可选：主题选择器缩略图
    ├── bg-dark.webp         # 可选：深色模式背景图
    ├── bg-light.webp        # 可选：浅色模式背景图
    ├── ui-400.ttf           # 可选：界面字体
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

通过根节点 `scope` 控制主题作用范围（省略的字段全部自动回退到默认值）：

- `"full"`（默认）：导入时同时填入 **UI 槽** 与 **歌词槽**，用户后续可单独替换或导出其中任意一个槽位。
- `"ui"`：仅修改主界面（配色、卡片、侧栏、界面字体等），不改动播放页与歌词样式。
- `"lyrics"`：仅修改播放页 / 歌词视觉域（独立背景、歌词配色、布局、逐字高亮、歌词字体），不影响主界面深浅模式与强调色。

#### 根节点字段速查

| 字段 | 类型 | 必填 | 说明 |
| :--- | :--- | :---: | :--- |
| `schemaVersion` | `int` | 否 | 建议填 `3`（支持 `1..3`） |
| `scope` | `string` | 否 | `"full"` \| `"ui"` \| `"lyrics"` |
| `id` / `name` | `string` | **是** | 唯一标识 / 展示名称 |
| `version` / `author` / `description` | `string` | 否 | 版本号（默认 `"1.0.0"`）、作者、简介 |
| `previewImage` | `string` | 否 | 包内相对路径预览图 |
| `tokens` | `object` | 否 | `{ "dark": {...}, "light": {...} }`，**建议同时提供深浅两套**以支持跟随系统切换 |
| `shape` | `object` | 否 | `style`（`squircle`/`rounded`/`sharp`/`pill`）、`radiusScale`（`0–2`）、`cardRadius`、`buttonRadius` |
| `background` | `object` | 否 | `darkImage`、`lightImage`、`gradientColors`（`>=2` 色）、`lightGradientColors`、`gradientAngleDeg`、`blur`（`0–24`）、`dim`（`0–0.95`）、`noiseOpacity`（`0–0.25`） |
| `typography` / `fonts` | `object` | 否 | 全局缩放（`fontScale: 0.85–1.25`、`letterSpacingOffset: -0.5–2.0`、`weightOffset: -1/0/1`）及 `ui`/`lyrics` 独立字体与 CJK 回落链 |
| `icons` | `object` | 否 | `tintMode`（`tint`/`original`）、`scale`（`0.8–1.25`）、`overrides`（映射图标名到 `.png`/`.svg`） |
| `motion` | `object` | 否 | `speedScale`（`0–2`，`0` 为无动画）、`curve`（`spring`/`snappy`/`smooth`/`linear`） |
| `layout` | `object` | 否 | `trackListDensity`（`comfortable`/`compact`）、`showSidebar`、`sidebarStyle`（`rail`/`floating`/`compact`/`hidden`）、`sidebarWidth`（`56–108`）、`miniPlayerStyle`（`floating`/`docked`/`compact`）、`mobileNavStyle`（`docked`/`floating`）、`contentPaddingScale`（`0.75–1.35`） |
| `nowPlaying` | `object` | 否 | 独立歌词视觉域：详见下表 |
| `dynamicPalette` | `object` | 否 | 封面取色控制：`enabled`、`maxSaturation`（`0–1`）、`enforceMinContrast`（`1–12`，默认 `4.5`） |

#### `tokens.dark` / `tokens.light` 常用颜色与表面参数

颜色支持 `#RRGGBB` 或 `#AARRGGBB`：
- **基础色**：`background`（背景底色）、`surface`（卡片/列表）、`raised`（输入框/按钮）、`hover`、`line`（分割线）、`textPrimary`（主文字，系统会校验与 `background` 的 WCAG 2.1 对比度 `>= 4.5:1`）、`textSecondary`、`textFaint`、`accent`（主强调色）。
- **语义与表面参数（v3）**：`accentSecondary`、`floating`、`thumb`、`tip`、`heart`（默认 `#FF5C7A`）、`danger`、`warning`、`success`、`buttonPrimaryBg`、`buttonPrimaryFg`、`borderColor`、`shadowColor`、`radiusMd`（`0–32`）、`glassBlur`（`0–24`）、`glassOpacity`（`0.15–1.0`）、`surfaceOpacity`（`0.2–1.0`）、`borderWidth`（`0–3`）、`shadowStrength`（`0–2`）。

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
| 独立背景与配色 | `backgroundColor`、`backgroundImage`、`backgroundGradient`、`backgroundGradientAngleDeg`、`backgroundBlur`、`backgroundDim`、`backgroundNoiseOpacity`、`textColor`、`secondaryTextColor`、`accentColor` | `null`（跟随封面/默认） |

&lt;details&gt;
&lt;summary&gt;&lt;strong&gt;可覆盖的 60 个内置图标名清单（&lt;code&gt;icons.overrides&lt;/code&gt;）&lt;/strong&gt;&lt;/summary&gt;

`arrow-left`, `arrow-right`, `broadcast`, `check`, `check-circle`, `chevron-down`, `chevron-left`, `chevron-right`, `chevron-up`, `clock`, `close`, `compass`, `coverflow`, `database`, `download`, `edit`, `eye`, `eye-off`, `folder`, `gear`, `globe`, `grid`, `headphones`, `heart`, `heart-filled`, `home`, `info`, `keyboard`, `library`, `link`, `logo`, `mcp`, `moon`, `more`, `music`, `mute`, `next`, `pause`, `play`, `plugin`, `plus`, `plus-circle`, `previous`, `queue`, `refresh`, `repeat`, `repeat-one`, `search`, `settings`, `shuffle`, `sidebar`, `sign-in`, `terminal`, `thumbs-down`, `thumbs-up`, `trash`, `trending`, `user`, `volume`, `warning`

&lt;/details&gt;

### 1.3 最小可用 `theme.json` 示例

```json
{
  "schemaVersion": 3,
  "scope": "full",
  "id": "midnight-azure",
  "name": "Midnight Azure",
  "version": "1.0.0",
  "author": "Your Name",
  "description": "深邃蓝调玻璃主题，含独立中文回落字体与居中辉光歌词。",
  "tokens": {
    "dark": {
      "background": "#0B0E14",
      "surface": "#151A24",
      "raised": "#1E2533",
      "hover": "#273042",
      "line": "#1AFFFFFF",
      "textPrimary": "#F5F7FA",
      "textSecondary": "#9AA6BC",
      "textFaint": "#6B768C",
      "accent": "#8EC5FF",
      "glassBlur": 18,
      "glassOpacity": 0.72
    },
    "light": {
      "background": "#F7F9FC",
      "surface": "#FFFFFF",
      "raised": "#EEF2F8",
      "hover": "#E2E8F2",
      "line": "#140B0E14",
      "textPrimary": "#0F172A",
      "textSecondary": "#475569",
      "textFaint": "#64748B",
      "accent": "#2F7DE1"
    }
  },
  "fonts": {
    "ui": {
      "family": "Archivo",
      "weights": {},
      "cjkFamily": "Noto Sans CJK SC",
      "cjkWeights": {},
      "fallback": ["PingFang SC", "Microsoft YaHei UI"]
    },
    "lyrics": {
      "family": "Archivo",
      "weights": {},
      "cjkFamily": "Noto Serif CJK SC",
      "cjkWeights": {},
      "fallback": ["PingFang SC"]
    }
  },
  "nowPlaying": {
    "layoutStyle": "centered",
    "scrubberStyle": "pill",
    "lyricHighlight": "glow",
    "lyricsAlign": "center",
    "inactiveLyricsBlur": 2.5
  }
}
```

### 1.4 打包与导入验证

```bash
# macOS / Linux（在 theme.json 所在目录执行）
zip -r ../midnight-azure.ypmtheme theme.json assets/
```

```powershell
# Windows PowerShell
Compress-Archive -Path theme.json,assets -DestinationPath midnight-azure.zip -Force
Move-Item -Force midnight-azure.zip midnight-azure.ypmtheme
```

在 Sonara 中打开 **设置 → 外观与主题 → 导入 `.ypmtheme`**，确认无 WCAG 对比度警告，并分别在桌面端和移动端检查深浅模式与播放页效果。

---

## 第二部分：QuickJS 插件开发（Plugin API 3.2.0）

### 2.1 目录结构与 `plugin.json`

一个插件就是一个包含 `plugin.json` 和入口 JS（ES Module）的目录或 `.zip` 包：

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

### 2.2 权限模型与安全审计（`PluginPermissionAudit`）

所有权限在运行时按插件粒度独立开关强制校验，**请坚持最小权限原则**：

| 权限键 | 允许值与作用 | 风险提示 |
| :--- | :--- | :--- |
| `permissions.network` | 精确域名（`api.example.com`）、泛子域（`*.example.net`）、动态引用设置项（`{setting:key}`）或 `"*"`；留空则禁止联网 | `"*"` 会触发高风险警告 |
| `permissions.process` | `host.spawn` 允许调用的可执行文件白名单（`true` 等价 `["*"]`） | 高风险，需用户单独显式授权 |
| `permissions.ipc` | `host.ipc.connect` 允许连接的本地 IPC 通道（如 `"discord-ipc-*"`） | 仅按需声明 |
| `permissions.player` | `"state"`（`host.player.current()`）、`"lyrics"`（`host.player.lyrics()` 与 `lyricsChanged`）、`"control"`（`play()`/`pause()`/`control()`，需额外授权）、`"queue"`（`host.player.queue()`，Sonara 扩展） | `"control"` 需二次确认 |
| `permissions.ui` *(Sonara 扩展)* | `"homeWidget"`、`"contextMenu"`、`"nowPlayingBanner"` | 受严格字符与槽位数量限制 |
| `permissions.theme` *(Sonara 扩展)* | `"read"`（读取深浅模式/强调色）、`"override"`（提交受限的 `accentArgb`/`radiusMd`/`glassBlur`/`glassOpacity` 覆盖） | 数值会被钳位在安全区间 |

### 2.3 可导出的生命周期与业务接口（`index.js`）

按需导出，未实现的功能直接省略即可：

| 分类 | 可导出函数 |
| :--- | :--- |
| **账户与连通性** | `signIn`, `signOut`, `account`, `testConnection`, `profile` |
| **首页与搜索** | `home`, `browse`, `search`, `suggest`, `hotSearches` |
| **个人曲库** | `library`, `recent`, `played`, `liked`, `isLiked`, `like`, `savedAlbums`, `saveAlbum`, `followedArtists`, `followArtist` |
| **详情与歌单管理** | `album`, `artist`, `playlists`, `playlist`, `savePlaylist`, `createPlaylist`, `renamePlaylist`, `deletePlaylist`, `addToPlaylist`, `removeFromPlaylist`, `movePlaylistTrack` |
| **音频与推荐** | `stream`, `lyrics`, `similar`, `station`, `dislike` |
| **评论与菜单** | `comments`, `postComment`, `likeComment`, `trackMenu`, `menuAction` |
| **播放事件（含 3.2）** | `nowPlaying`, `scrobble`, `playEnded` *(3.2)*, `playback`, `lyricsChanged` *(需 `player:lyrics`)* |
| **独立歌词源（3.2）** | `lookupLyrics` *(3.2)* |

### 2.4 API 3.2.0 关键契约与注意事项

1. **`lookupLyrics({ title, artists, album, duration })`**
   - 独立歌词插件入口（不暴露音源 track ID）；本地歌曲优先读内嵌/同名 `.lrc`，缺失时才回退调用 `lookupLyrics`。
   - 无高置信度匹配时必须返回 `null`。
   - 返回 `{ format, text, translation? }`，支持 `format`：`"lrc"`、`"elrc"`、`"text"`（无时间轴不可跳转）、`"ttml"`、`"yrc"`、`"qrc"`（亦兼容旧版 `{ lrc, translation? }` / `{ lines: [...] }`）。
   - **安全上限**：总文本 `<= 256 KiB`、`<= 2048` 行、单行 `<= 1024` 词；TTML 禁止 `<!DOCTYPE` 与 `<!ENTITY`。
2. **`playEnded({ track, startedAt, played })`**
   - 每次开始播放后，在曲目播完、切歌、重播或停止时触发一次（即使未达 scrobble 门槛）。若同时实现了 `scrobble` 与 `playEnded`，注意不要重复记两次听歌记录。
3. **`AudioStream.expiresAt`**
   - 返回音频流对象时可附带 `expiresAt`（Unix 毫秒时间戳，亦兼容秒或相对秒 `expiresIn`）；链接过期前 Sonara 会自动重新调用 `stream()` 续期。
4. **`ImageSet` 与 `contentRating`**
   - 封面对象支持 `images` 多尺寸档位（`small` / `medium` / `large`，双端已支持按渲染宽度选图），但仍建议同时保留 `imageUrl` 以保持最大兼容性。
   - 曲目支持 `contentRating: "explicit" | "clean"`，前端会自动渲染 `E` 标记。

### 2.5 最小插件起手模板（`index.js`）

```js
// Sonara Plugin API 3.2.0 最小示例（支持连通性测试、独立歌词与播放结束统计）

export async function testConnection() {
  return { ok: true, message: 'Plugin loaded cleanly (API 3.2.0)' };
}

export async function lookupLyrics({ title, artists, album, duration }) {
  if (!title) return null;
  // 确保请求的域名已声明在 plugin.json 的 permissions.network 中
  const q = encodeURIComponent(`${title} ${(artists || []).join(' ')}`);
  const res = await fetch(`https://api.example.com/lyrics?q=${q}`);
  if (!res.ok) return null;

  const data = await res.json();
  if (!data?.lrc) return null;
  return {
    format: 'lrc',
    text: data.lrc,
    translation: data.tlyric || undefined,
  };
}

export async function playEnded({ track, startedAt, played }) {
  console.log('playEnded:', track?.title, 'playedSec:', played);
}
```

### 2.6 安装与调试流程

1. 打开 **设置 → 插件 → 从本地文件夹 / `.zip` 安装**（也可直接粘贴 GitHub 仓库链接安装）。
2. 进入 **设置 → 插件 → `<插件名>` → Diagnostics** 查看 `console.*` 日志、调用耗时、生命周期异常与堆栈。
3. 若插件异常导致启动卡顿或报错，可一键开启 **插件安全模式**（临时禁用全部第三方插件，不会删除插件文件与配置）。

---

## 第三部分：发布前自检清单

- **主题包**：`theme.json` 位于 ZIP 根目录；未占用 6 个内置保留 ID；深浅两套 `tokens` 对比度通过 WCAG 2.1（`>= 4.5:1`）；SVG 无脚本/事件属性；桌面与移动端均验证过侧栏/底栏与歌词页。
- **插件**：`minAppVersion` 设为 `"3.2.0"`；`permissions.network` 覆盖所有 `fetch()` 目标域名且尽量避免 `"*"`；`lookupLyrics` 妥善处理无匹配（返回 `null`）与超大响应；`playEnded` 与 `scrobble` 不重复计数。
