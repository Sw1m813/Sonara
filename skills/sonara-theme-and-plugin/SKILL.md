---
name: sonara-theme-and-plugin
description: Build, validate, package, and debug Sonara `.ypmtheme` theme packages (schema v2) and QuickJS plugins (compatible with YesPlayMusic Plugin API 3.2.0 plus Sonara extensions). Use when creating or modifying a Sonara theme, font bundle, music source plugin, standalone lyrics provider (`lookupLyrics`), scrobbler (`playEnded`), or declarative UI extension.
---

# Sonara Theme & Plugin Development Skill

Guide for developing **`.ypmtheme` theme packages** and **QuickJS plugins** for **Sonara** (`Sw1m813/Sonara`, GPL-3.0).

- **App release version**: `1.0.0+9` (`v1.0.0`)
- **Plugin API level**: `pluginApiVersion = '3.2.0'` (checked against `minAppVersion` on both desktop and Android, independent of `appVersion`)
- **Upstream plugin reference**: [apps/desktop/docs/plugins.md](../../apps/desktop/docs/plugins.md)
- **Theme engine source**: [theme_schema.dart](../../packages/ypm_extensions_core/lib/theme_engine/theme_schema.dart), [theme_package.dart](../../packages/ypm_extensions_core/lib/theme_engine/theme_package.dart)

---

## Part 1: `.ypmtheme` Theme Development (Schema v2)

A `.ypmtheme` file is a **ZIP archive** with `theme.json` at the root and optional `.ttf`/`.otf` font assets.

### Security & Package Limits

Enforced by `YpmThemePackageLoader.loadFromBytes`:

| Limit | Value |
| :--- | :--- |
| Max archive entries | `128` |
| Max single file size | `12 MB` (`12 * 1024 * 1024` bytes) |
| Max total uncompressed size | `30 MB` (`30 * 1024 * 1024` bytes) |
| Allowed font extensions | `.ttf`, `.otf` only |
| Path safety | Relative paths only; no `..`, leading `/`, or drive letters |
| Contrast check | Warns (non-fatal) if `textPrimary` / `background` WCAG 2.1 contrast `< 4.5:1` |

### `theme.json` Schema (v2)

```json
{
  "schemaVersion": 2,
  "id": "com.example.my-theme",
  "name": "My Theme",
  "version": "1.0.0",
  "type": "theme",
  "author": "Your Name",
  "description": "Clean dark glass theme with custom fonts.",
  "fonts": {
    "ui": {
      "family": "MyUIFont",
      "weights": {
        "400": "assets/ui-regular.ttf",
        "700": "assets/ui-bold.ttf"
      }
    },
    "lyrics": {
      "family": "MyLyricsFont",
      "weights": {
        "600": "assets/lyrics-semibold.ttf"
      }
    }
  },
  "tokens": {
    "dark": {
      "background": "#FF0B0B0D",
      "surface": "#FF18181B",
      "raised": "#FF242428",
      "hover": "#FF303036",
      "line": "#0FFFFFFF",
      "textPrimary": "#FFF7F7F8",
      "textSecondary": "#FFA1A1AA",
      "textFaint": "#FF85858F",
      "accent": "#FFD6B0FA",
      "radiusMd": 14,
      "glassBlur": 16,
      "glassOpacity": 0.72
    },
    "light": {
      "background": "#FFFFFFFF",
      "surface": "#FFF4F4F5",
      "raised": "#FFE4E4E7",
      "hover": "#FFD9D9DE",
      "line": "#120B0B0D",
      "textPrimary": "#FF0B0B0D",
      "textSecondary": "#FF52525B",
      "textFaint": "#FF71717A",
      "accent": "#FF7C4FD6",
      "radiusMd": 14,
      "glassBlur": 12,
      "glassOpacity": 0.85
    }
  },
  "nowPlaying": {
    "lyricsAlign": "left",
    "lyricsFontSize": 40,
    "lyricsLineHeight": 1.28,
    "translationScale": 0.45,
    "inactiveLyricsBlur": 1.5,
    "coverRadius": 24,
    "paletteMixStrength": 0.55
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

### Field Reference & Clamped Ranges

- **Required root fields**: `id` (non-empty), `name` (non-empty). `schemaVersion` accepts `1` or `2` (default `1`).
- **`tokens.dark` / `tokens.light`**: ARGB hex strings (`#AARRGGBB`). Provide one or both; if only `light` is present, `prefersLight` is `true`.
  - `radiusMd`: `0.0 – 32.0` (default `12.0`)
  - `glassBlur`: `0.0 – 24.0` (default `16.0`)
  - `glassOpacity`: `0.15 – 1.0` (default `0.72`)
- **`nowPlaying`**:
  - `lyricsAlign`: `"left"` | `"center"` | `"right"` (default `"left"`)
  - `lyricsFontSize`: `18.0 – 56.0` (default `40.0`)
  - `lyricsLineHeight`: `1.1 – 2.4` (default `1.28`)
  - `translationScale`: `0.4 – 1.0` (default `0.45`)
  - `inactiveLyricsBlur`: `0.0 – 4.0` (default `0.0` in schema; Android phone default theme applies progressive `3.5 px` blur)
  - `coverRadius`: `0.0 – 48.0` (default `24.0`)
  - `paletteMixStrength`: `0.0 – 1.0` (default `0.55`)
- **`layout`**: `trackListDensity` (`"compact"` | `"comfortable"`), `showSidebar` (`bool`, default `true`).
- **`dynamicPalette`**: `enabled` (`bool`), `maxSaturation` (`0.0 – 1.0`), `enforceMinContrast` (`1.0 – 12.0`).

### Packaging & Testing Checklist

1. Place `theme.json` at the **archive root** (do NOT wrap inside a top-level subfolder).
2. Ensure every path under `fonts.ui.weights` and `fonts.lyrics.weights` exists in the ZIP and ends in `.ttf` or `.otf`.
3. Zip and rename to `<id>.ypmtheme`:
   ```bash
   cd my-theme && zip -r ../my-theme.ypmtheme theme.json assets/
   ```
4. Test importing in Sonara (**Settings → Appearance → Import `.ypmtheme`**) on both dark/light modes and verify contrast warnings.
5. **Known caveat**: When using built-in themes (`warm_paper`, `minimal_glass`) and exporting without custom user font overrides, verify bundled font files are included inside the exported archive before redistributing.

---

## Part 2: QuickJS Plugin Development (Plugin API 3.2.0)

Sonara runs plugins inside an isolated **QuickJS** sandbox. A plugin is a directory (or `.zip` / GitHub repo) containing `plugin.json` and an ES module entry file (usually `index.js`).

### `plugin.json` Manifest

```json
{
  "id": "example-source",
  "name": "Example Source",
  "version": "1.0.0",
  "minAppVersion": "3.2.0",
  "main": "index.js",
  "description": "Short one-line description.",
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
    { "key": "serverUrl", "label": "Server URL", "type": "text" },
    { "key": "token", "label": "API Token", "type": "password" }
  ]
}
```

### Permission Scopes

Sonara evaluates risk statically via `PluginPermissionAudit` and enforces runtime grants per plugin:

- `permissions.network`: Exact hosts (`api.example.com`), subdomain wildcards (`*.example.net`), `{setting:key}`, or `*` (high-risk warning). Empty = no network.
- `permissions.process`: Allowed executables for `host.spawn` (`true` == `["*"]`, high-risk; requires user grant).
- `permissions.ipc`: Allowed local IPC channels for `host.ipc.connect` (e.g. `"discord-ipc-*"`).
- `permissions.player`:
  - `"state"` — read playback snapshot (`host.player.current()`)
  - `"lyrics"` — read lyrics snapshot (`host.player.lyrics()`) & receive `lyricsChanged`
  - `"control"` — call `host.player.play()` / `host.player.pause()` / `host.player.control(...)` (requires separate user grant)
  - `"queue"` — read queue via `host.player.queue()` (Sonara extension)
- `permissions.ui` (Sonara extension): `"homeWidget"`, `"contextMenu"`, `"nowPlayingBanner"`.
- `permissions.theme` (Sonara extension): `"read"`, `"override"`.

### Exported Operations (`index.js`)

Export only the functions your plugin supports:

| Category | Exports |
| :--- | :--- |
| **Account / Setup** | `signIn`, `signOut`, `account`, `testConnection`, `profile` |
| **Discovery & Search** | `home`, `browse`, `search`, `suggest`, `hotSearches` |
| **Library** | `library`, `recent`, `played`, `liked`, `isLiked`, `like`, `savedAlbums`, `saveAlbum`, `followedArtists`, `followArtist` |
| **Detail Pages** | `album`, `artist`, `playlists`, `playlist`, `savePlaylist`, `createPlaylist`, `renamePlaylist`, `deletePlaylist`, `addToPlaylist`, `removeFromPlaylist`, `movePlaylistTrack` |
| **Playback & Audio** | `stream`, `lyrics`, `similar`, `station`, `dislike` |
| **Social / Menus** | `comments`, `postComment`, `likeComment`, `trackMenu`, `menuAction` |
| **Lifecycle Events (all plugins)** | `nowPlaying`, `scrobble`, `playEnded` *(3.2)*, `playback`, `lyricsChanged` *(requires `"lyrics"` permission)* |
| **Independent Lyrics (3.2)** | `lookupLyrics` |

### Key v3.2.0 APIs Implemented in Sonara

1. **`minAppVersion: "3.2.0"`**: Checked against `pluginApiVersion = '3.2.0'` (not `appVersion = '1.0.0'`).
2. **`playEnded({ track, startedAt, played })`**:
   - Sent once per started play when the track finishes, is skipped, restarted, or stopped — even if listening time is below the scrobble threshold.
   - Do NOT double-count both `scrobble` and `playEnded` as separate listens.
3. **`lookupLyrics({ title, artists, album, duration })`** (independent lyrics provider, no track IDs exposed):
   - Return `null` for no confident match.
   - Return `{ format, text, translation? }` with `format` in: `"lrc"`, `"elrc"`, `"text"` (untimed, non-seekable), `"ttml"`, `"yrc"`, `"qrc"`.
   - Or return existing `{ lrc, translation? }` / `{ lines: [...] }`.
   - Local songs prefer sidecar/embedded lyrics first and query the provider only when missing.
   - Security limits: `<= 256 KiB`, `<= 2048` lines, `<= 1024` words/line; TTML `DOCTYPE`/`ENTITY` declarations are rejected.
4. **`host.player.play()` / `host.player.pause()`**:
   - Resume/pause the current track (requires `"control"` in `permissions.player` and user grant).
5. **`AudioStream.expiresAt`**:
   - Optional Unix epoch ms timestamp (seconds or `expiresIn` relative seconds also accepted). Expired URLs refresh automatically before opening/seeking.
6. **`images` size tiers** (`{ small, medium, large }`):
   - On desktop, if `imageUrl` is omitted, Sonara falls back to the largest provided tier (`large` → `medium` → `small`). Always keep sending `imageUrl` for maximum compatibility.

### Known v3.2 Gaps (Be Transparent When Testing)

Not yet aligned in Sonara `v1.0.0`:
- `contentRating` (`"clean"` / `"explicit"` badge display)
- Dynamic per-pixel-width `images` tier selection on desktop (full `ImageSet` selection)
- Removal of `library({ kind: "artists" })` fallback behavior

### Plugin Debugging & Testing Workflow

1. Run **Settings → Plugins → Install from local folder / `.zip`** (or link a GitHub repository).
2. Inspect **Settings → Plugins → `<plugin>` → Diagnostics** for `console.*`, lifecycle errors, op timing, and stack traces.
3. Verify `permissions.network` includes every host you `fetch()` and check **Test Connection** if your plugin exports `testConnection`.
4. For `lookupLyrics`, verify edge cases: no match (`null`), blank string (`null`), large payload, and local songs with embedded lyrics.
5. For `minAppVersion`, verify `plugin.json` uses `"3.2.0"` (never higher unless the host supports it).
