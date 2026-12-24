# Sonara QuickJS Plugin API 3.2.0 Reference

Reference for writing plugins compatible with **Sonara** (`pluginApiVersion = '3.2.0'`, decoupled from `appVersion = '1.1.0'`) and upstream YesPlayMusic Plugin API 3.2.0, plus Sonara's declarative UI/theme extensions.

---

## 1. `plugin.json` Manifest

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

### Permission Scopes & Risk Audit (`PluginPermissionAudit`)

- `permissions.network`: Exact hosts (`api.example.com`), subdomain wildcards (`*.example.net`), `{setting:key}`, or `*` (**high-risk**). Empty = no network access.
- `permissions.process`: Allowed executables for `host.spawn` (`true` == `["*"]`, **high-risk**; requires explicit user grant).
- `permissions.ipc`: Allowed local IPC channels for `host.ipc.connect` (e.g. `"discord-ipc-*"`).
- `permissions.player`:
  - `"state"` — `host.player.current()`
  - `"lyrics"` — `host.player.lyrics()` & `lyricsChanged`
  - `"control"` — `host.player.play()`, `host.player.pause()`, `host.player.control(...)` *(requires separate user grant)*
  - `"queue"` — `host.player.queue()` *(Sonara extension)*
- `permissions.ui` *(Sonara extension)*: `"homeWidget"`, `"contextMenu"`, `"nowPlayingBanner"`.
- `permissions.theme` *(Sonara extension)*: `"read"`, `"override"`.

All permissions are enforced at runtime with per-plugin toggles. **Plugin Safe Mode** disables all third-party plugins without deleting data.

---

## 2. Exported Operations (`index.js`)

Export only the functions your plugin implements:

| Category | Exports |
| :--- | :--- |
| **Account / Setup** | `signIn`, `signOut`, `account`, `testConnection`, `profile` |
| **Discovery & Search** | `home`, `browse`, `search`, `suggest`, `hotSearches` |
| **Library** | `library`, `recent`, `played`, `liked`, `isLiked`, `like`, `savedAlbums`, `saveAlbum`, `followedArtists`, `followArtist` |
| **Detail Pages** | `album`, `artist`, `playlists`, `playlist`, `savePlaylist`, `createPlaylist`, `renamePlaylist`, `deletePlaylist`, `addToPlaylist`, `removeFromPlaylist`, `movePlaylistTrack` |
| **Playback & Audio** | `stream`, `lyrics`, `similar`, `station`, `dislike` |
| **Social / Menus** | `comments`, `postComment`, `likeComment`, `trackMenu`, `menuAction` |
| **Lifecycle Events** | `nowPlaying`, `scrobble`, `playEnded` *(3.2)*, `playback`, `lyricsChanged` *(needs `"lyrics"`)* |
| **Independent Lyrics** | `lookupLyrics` *(3.2)* |

---

## 3. Key API 3.2.0 Contracts

### `playEnded({ track, startedAt, played })`
- Emitted once per started play when a track ends, is skipped, restarted, or stopped — even if `played` is below scrobble threshold.
- Do **not** double-count `scrobble` and `playEnded` as separate listens.

### `lookupLyrics({ title, artists, album, duration })`
- Independent lyrics provider (no track IDs exposed).
- Return `null` when there is no confident match or text is blank.
- Return `{ format, text, translation? }` where `format` is one of:
  - `"lrc"`, `"elrc"`, `"text"` *(untimed, non-seekable)*, `"ttml"`, `"yrc"`, `"qrc"`
  - Or legacy `{ lrc, translation? }` / `{ lines: [...] }`.
- Local tracks prefer sidecar/embedded lyrics first, falling back to `lookupLyrics` only when missing.
- Security limits: `<= 256 KiB`, `<= 2048` lines, `<= 1024` words/line; TTML `<!DOCTYPE`/`<!ENTITY` rejected.

### `host.player.play()` / `host.player.pause()`
- Resumes/pauses the active track. Requires `"control"` in `permissions.player` plus user grant.

### `AudioStream.expiresAt`
- Optional Unix epoch ms (seconds or relative `expiresIn` seconds also accepted). Expired URLs refresh automatically before opening/seeking.

### `images` Size Tiers
- Desktop falls back to the largest provided tier (`large` → `medium` → `small`) when `imageUrl` is omitted. Always include `imageUrl` for maximum compatibility.

### Known Unaligned v3.2 Gaps
- `contentRating` (`"clean"` / `"explicit"` badge display)
- Dynamic per-pixel-width `images` tier selection on desktop (`ImageSet`)
- Removal of `library({ kind: "artists" })` fallback behavior

---

## 4. Sonara Declarative Theme & UI Extensions

- **`theme:read`**: Read current brightness (`dark`/`light`), accent color, and base sizing.
- **`theme:override`**: Submit bounded override tokens (`accentArgb`, `radiusMd`, `glassBlur`, `glassOpacity`). Values are strictly clamped to safe `ExtConfig` ranges.
- **`ui`**: Register safe JSON home widgets, context menu actions, and Now Playing banner strips (strict character & slot limits apply).

---

## 5. Debugging Workflow

1. Install via **Settings → Plugins → Install from local folder / `.zip`** (or paste a GitHub repository URL).
2. Open **Settings → Plugins → `<plugin>` → Diagnostics** to inspect `console.*`, lifecycle errors, stack traces, and call latency.
3. Verify every host called with `fetch()` is declared in `permissions.network` (exact domain, `*.wildcard`, or `{setting:key}`).
4. Test `lookupLyrics` with `null` (miss), empty string, large payload, and a local track that already has embedded lyrics.
5. Keep `"minAppVersion": "3.2.0"` unless targeting a newer API level.
