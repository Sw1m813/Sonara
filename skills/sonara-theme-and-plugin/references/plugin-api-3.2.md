# Sonara QuickJS Plugin API 3.2.0 Reference

Reference for writing QuickJS plugins compatible with **Sonara `v1.7.5`** (`pluginApiVersion = '3.2.0'`, decoupled from `appVersion = '1.7.5'`) and upstream YesPlayMusic Plugin API 3.2.0, plus Sonara's declarative UI, queue, and theme extensions.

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

| Permission | Allowed Values & Scope | Risk / Grant Rules |
| :--- | :--- | :--- |
| `permissions.network` | Exact hosts (`api.example.com`), subdomain wildcards (`*.example.net`), `{setting:key}`, or `*`. Empty = no network access. | `"*"` triggers a **high-risk** audit warning. |
| `permissions.process` | Allowed executable names for `host.spawn` (`true` equals `["*"]`). | **High-risk**; requires explicit user grant. |
| `permissions.ipc` | Allowed local IPC channel patterns for `host.ipc.connect` (e.g. `"discord-ipc-*"`). | Declare minimal channel pattern only. |
| `permissions.player` | `"state"` (`host.player.current()`), `"lyrics"` (`host.player.lyrics()`, `lyricsChanged`), `"control"` (`play()`, `pause()`, `control()`), `"queue"` (`host.player.queue()`, *Sonara extension*). | `"control"` is off by default and requires a separate per-plugin user grant (**Allow play and pause**). Unknown values invalidate the manifest. |
| `permissions.ui` *(Sonara)* | `"homeWidget"`, `"contextMenu"`, `"nowPlayingBanner"`. | Enforced per plugin via runtime UI toggle + strict slot & character limits. |
| `permissions.theme` *(Sonara)* | `"read"` (`host.theme.getTokens()`), `"override"` (`host.theme.setOverrides()`). | Override tokens are clamped to safe `ExtConfig` ranges. |

All permissions are enforced at runtime with per-plugin toggles. **Plugin Safe Mode** disables all third-party plugins without deleting data or settings.

---

## 2. Complete `host` Runtime API

Global `fetch`, `URL`, `URLSearchParams`, `TextEncoder`, `TextDecoder`, `AbortController`, `setTimeout`, `clearTimeout`, `console.*` are provided alongside the frozen `host` object:

| API | Permission | Description |
| :--- | :--- | :--- |
| `host.platform`, `host.arch`, `host.dir`, `host.dataDir`, `host.pid` | — | Runtime metadata (`platform`, CPU arch, plugin install dir, data dir, app PID). |
| `host.storage.get(k)` / `set(k, v)` / `remove(k)` | — | Persistent JSON key-value store scoped to this plugin. |
| `host.files.write(name, data)` / `read(name)` / `readText(name)` / `url(name)` / `remove(name)` | — | Read/write files inside `host.dataDir` (string or `Uint8Array`). |
| `host.cache.invalidate(paths?)` | — | Invalidate cached pages (`undefined` clears all; string or `string[]`, e.g. `"library/artists"`, `"album/123"`). |
| `host.setting(key)` / `host.language()` / `host.t(text)` / `host.openURL(url)` | — | Read plugin settings, current UI locale, translate helper, open external URL. |
| `host.crypto.md5(text)` / `host.crypto.aesEcbEncrypt(key, text)` | — | Native crypto helpers for API signing. |
| `host.signInPrompt({ qr, text })` / `host.webSignIn({ url, cookiesOf, until, userAgent? })` | `network` | QR/text sign-in modal or embedded browser cookie login. |
| `host.spawn(command, args?)` | `process` | Start a whitelisted local process (`pid`, `write`, `closeStdin`, `readLine`, `wait`, `kill`, `errorOutput`). |
| `host.ipc.connect(name)` | `ipc` | Connect to a local named pipe / Unix domain socket (`write`, `read`, `close`). |
| `host.player.current()` | `player: "state"` | Read-only current playback snapshot `{ track, playing, position, duration }`. |
| `host.player.lyrics()` | `player: "lyrics"` | Read-only current lyrics snapshot `{ track, loading, lyrics }`. Untimed lyrics include `untimed: true` with `start: 0`. |
| `host.player.play()` / `host.player.pause()` | `player: "control"` + grant | Idempotent resume / pause for the active track (no-op if no queue or already in requested state). |
| `host.player.control(action, arg?)` *(Sonara)* | `player: "control"` + grant | Extended control: `"play"`, `"pause"`, `"toggle"`, `"next"`, `"prev"`, `"seek"` (seconds), `"volume"` (`0..1`). |
| `host.player.queue()` *(Sonara)* | `player: "queue"` | Read current queue `{ index, items: [{ id, title, artist }] }` (capped at 100 items). |
| `host.ui.toast(text)` | — | Short toast attributed to the plugin. |
| `host.ui.dialog({ title?, message?, confirmText?, cancelText?, danger? })` | — | Confirmation dialog returning `Promise<boolean>`. |
| `host.ui.registerHomeCards(cards)` *(Sonara)* | `ui: "homeWidget"` | Up to `4` declarative cards: `{ id, title, subtitle?, badge?, actionId? }`. Empty array clears. |
| `host.ui.registerMenuActions(actions)` *(Sonara)* | `ui: "contextMenu"` | Up to `6` track context menu items: `{ id, label, icon?, actionId }`. Empty array clears. |
| `host.ui.setNowPlayingBanner(banner)` *(Sonara)* | `ui: "nowPlayingBanner"` | Status strip on Now Playing: `{ text, badge?, actionId? }`. Empty `text` clears. |
| `host.theme.getTokens()` *(Sonara)* | `theme: "read"` | Returns `{ isDark, accentArgb, lyricsFontSize, radiusMd, glassBlur, glassOpacity }`. |
| `host.theme.setOverrides(tokens)` *(Sonara)* | `theme: "override"` | Bounded overrides: `{ accentArgb?, radiusMd?, glassBlur?, glassOpacity? }` (clamped to `ExtConfig`). |

---

## 3. Exported Operations (`index.js`)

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

## 4. Key API 3.2.0 Contracts

### `lookupLyrics({ title, artists, album, duration })`
- Standalone lyrics provider (works even without being a music source; no track/source/account IDs or file paths are exposed).
- `duration` is in **milliseconds** (`0` if unknown). Return `null` when there is no confident match.
- Return `{ format, text, translation? }` where `format` is one of:
  - `"lrc"`, `"elrc"` (inline word timestamps), `"text"` *(untimed, non-seekable)*, `"ttml"`, `"yrc"`, `"qrc"`
  - Or `{ lrc, translation? }` / `{ lines: [{ start, end?, text?, translation?, words?: [{ start, end?, text }] }] }` (times in absolute milliseconds).
- Local tracks prefer sidecar/embedded lyrics first, falling back to `lookupLyrics` only when missing.
- Security limits: `<= 256 KiB` serialized payload, `<= 2,048` lines, `<= 1,024` words/line; TTML `<!DOCTYPE`/`<!ENTITY` rejected.
- For untimed lyrics (`"text"`), `host.player.lyrics()` and `lyricsChanged` add `untimed: true` and normalize line `start` to `0`.

### `playEnded({ track, startedAt, played })`
- Emitted once per started play when a track ends, is skipped, repeated, or stopped — even below the scrobble threshold.
- `startedAt` is ISO 8601 UTC; `played` is actual listening time in **milliseconds**; track title is `track.name`.
- Do **not** double-count `scrobble` and `playEnded` as two separate listens.

### `followedArtists({ offset, limit })` & `followArtist({ id, on })`
- `followedArtists` receives `{ offset, limit }` (default `limit: 100`) and may return either `{ artists, more }` or `Artist[]`.
- For `Artist[]` array responses, pagination ends on an empty array (`more: list.isNotEmpty`).
- Library invalidation key for followed artists is `"library/artists"`.

### `AudioStream.expiresAt`
- Optional Unix epoch timestamp in **milliseconds** (e.g. `Date.now() + lifetimeMs`; Unix seconds and relative `expiresIn` seconds are also normalized).
- Before opening or seeking an expired URL, Sonara calls `stream()` again to renew the URL and headers.

### `contentRating` (`Track` & `Album`) & `ImageSet`
- Both `Track` and `Album` accept `contentRating?: "clean" | "explicit"` (or boolean `explicit: true`). Only `"explicit"` renders an `E` badge.
- Artwork objects accept optional `images: { small?, medium?, large? }` alongside `imageUrl`. Always include `imageUrl` as the canonical fallback.

---

## 5. Debugging Workflow

1. Install via **Settings → Plugins → Install from local folder / `.zip`** (or paste a GitHub repository / Release URL).
2. Open **Settings → Plugins → `<plugin>` → Diagnostics** to inspect `console.*`, lifecycle errors, stack traces, and call latency.
3. Verify every `fetch()` target host is declared in `permissions.network` (exact domain, `*.wildcard`, or `{setting:key}`).
4. Test `lookupLyrics` with `null` (miss), blank text, oversized payloads, and a local track that already has embedded lyrics.
5. Keep `"minAppVersion": "3.2.0"` unless targeting a newer API level.
