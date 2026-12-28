---
name: sonara-theme-and-plugin
description: Unified guide for building, validating, packaging, and debugging Sonara v1.7.5 `.ypmtheme` full-app themes (Schema v3, backward-compatible with v1/v2) and QuickJS plugins (Plugin API 3.2.0 + Sonara extensions). Use whenever creating or modifying a Sonara theme, font/wallpaper/icon bundle, desktop lyrics theme, music source plugin, standalone lyrics provider (`lookupLyrics`), scrobbler (`playEnded`), or declarative UI/theme extension.
---

# Sonara Theme & Plugin Development Skill

Unified developer & agent skill for **Sonara** (`Sw1m813/Sonara`, GPL-3.0). Both **theme packages** and **QuickJS plugins** live under this directory:

- **App release version**: `1.7.5` (Desktop: Windows / macOS / Linux + Android; watchOS companion)
- **Theme Engine**: `.ypmtheme` **Schema v3** (dual-slot `full` / `ui` / `lyrics` declarative styling, full Latin + CJK font replacement, Liquid Glass `off`/`standard`/`ultra` support, desktop floating lyrics styling; backward-compatible with v1 & v2)
- **Plugin API level**: `pluginApiVersion = '3.2.0'` (checked against `minAppVersion` on both desktop and Android, completely decoupled from `appVersion = '1.7.5'`)

## Directory Map

- [sonara_dev_guide.md](sonara_dev_guide.md) — End-to-end Chinese developer guide covering `.ypmtheme` Schema v3, Plugin API 3.2.0, Sonara extensions, packaging, and pre-release checklist.
- [references/theme-v3-schema.md](references/theme-v3-schema.md) — Complete `.ypmtheme` Schema v3 specification: `scope` (`full`/`ui`/`lyrics`), palette & semantic tokens, `shape`, `background` (wallpapers/gradients/grain), `typography` + CJK font slots (`.ttf`/`.otf`/`.ttc`), `icons` (60 overridable names + `logo` + SVG safety filter), `motion`, independent `nowPlaying` domain, `desktopLyrics` overlay styling, `layout`, `dynamicPalette`, clamped ranges, and packaging rules.
- [references/plugin-api-3.2.md](references/plugin-api-3.2.md) — Complete QuickJS Plugin API 3.2.0 + Sonara extensions: `plugin.json`, permissions & `PluginPermissionAudit`, exported ops, `lookupLyrics` (6 formats & limits), `playEnded`, `followedArtists`, `AudioStream.expiresAt`, `Track`/`Album.contentRating`, `host.*` (including `host.player.*`, `host.ui.*`, `host.theme.*`), and debugging workflow.
- [templates/theme-v3/theme.json](templates/theme-v3/theme.json) — Full-app (`scope: "full"`) starter manifest.
- [templates/theme-v3/theme-ui.json](templates/theme-v3/theme-ui.json) — UI-only (`scope: "ui"`) starter manifest.
- [templates/theme-v3/theme-lyrics.json](templates/theme-v3/theme-lyrics.json) — Lyrics-only (`scope: "lyrics"`) starter manifest.
- [templates/plugin-3.2/plugin.json](templates/plugin-3.2/plugin.json) & [templates/plugin-3.2/index.js](templates/plugin-3.2/index.js) — Minimal Plugin API 3.2.0 starter.

---

## Quick Start: Dual-Slot Theme (`.ypmtheme` Schema v3)

1. Choose a template matching your scope:
   - `templates/theme-v3/theme.json` (`"scope": "full"` — fills **both** UI and Lyrics slots on import; users can swap or export either slot independently afterward)
   - `templates/theme-v3/theme-ui.json` (`"scope": "ui"` — modifies **only** the main UI slot without touching Lyrics / Now Playing)
   - `templates/theme-v3/theme-lyrics.json` (`"scope": "lyrics"` — modifies **only** the Lyrics / Now Playing slot without touching main UI palette `P`, accent, or Android light/dark mode)
2. Set a unique `id` matching `^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$` (no `..`, `/`, `\`, `:`, and do NOT reuse reserved built-in IDs: `theme-minimal-glass`, `theme-warm-paper`, `theme-vinyl-noir`, `theme-editorial-sharp`, `theme-lyrics-vinyl-stage`, `theme-lyrics-neon-immersive`).
3. Customize any subset of v3 sections (omitted sections fall back cleanly to defaults):
   - `scope`: `"full"` (default) | `"ui"` | `"lyrics"`
   - `tokens.dark` / `tokens.light` (provide **both** for automatic Light/Dark/System switching; optional for `scope: "lyrics"`)
   - `shape`: `style` (`"squircle"` | `"rounded"` | `"pill"`; legacy `"sharp"` is normalized to `"pill"`), `radiusScale`, `cardRadius`, `buttonRadius`
   - `background`: main UI dark/light wallpapers, multi-stop gradients, angle, blur, dim, analog grain (`noiseOpacity`)
   - `typography` + `fonts.ui` / `fonts.lyrics` (`.ttf`/`.otf`/`.ttc`, plus dedicated `cjkFamily`, `cjkWeights`, and `fallback` for full Latin + CJK replacement)
   - `icons`: `tintMode` (`"tint"`/`"original"`), `scale`, `overrides` (icon name → `.png`/`.svg`)
   - `motion`: `speedScale`, `curve` (`"spring"`/`"snappy"`/`"smooth"`/`"linear"`)
   - `layout`: `trackListDensity`, `showSidebar`, `sidebarStyle`, `sidebarWidth`, `miniPlayerStyle` (`"floating"`/`"docked"`/`"compact"`), `mobileNavStyle` (`"docked"`/`"floating"`), `contentPaddingScale`
   - `nowPlaying`: independent backdrop, colors, `layoutStyle` (`"classic"`/`"centered"`/`"vinyl"`/`"immersive"`), `scrubberStyle`, `lyricHighlight`, `spectrumColor`, lyrics sizing/blur/align, `coverRadius` (non-avatar square covers are automatically clamped to rounded squares on Android so they never turn circular)
   - `desktopLyrics`: optional desktop floating overlay styling (`style`: `"classic"`/`"card"`, colors, opacity, corner/cover radius, `fontFamily`, `glow`)
   - `previewImage`: optional PNG/JPG/WebP thumbnail shown in the theme picker
4. Package with `theme.json` at the **ZIP root** (never inside a nested subfolder):
   ```powershell
   # PowerShell (Windows)
   Compress-Archive -Path theme.json,assets -DestinationPath my-theme.zip -Force
   Move-Item -Force my-theme.zip my-theme.ypmtheme
   ```
   ```bash
   # macOS / Linux
   zip -r ../my-theme.ypmtheme theme.json assets/
   ```
5. Import via **Settings → Appearance → Import `.ypmtheme`** and verify:
   - WCAG 2.1 contrast warnings (`textPrimary` vs `background` >= `4.5:1`)
   - Both desktop & Android layouts, including Liquid Glass (`off` / `standard` / `ultra`) and floating mini player (desktop-style full-height translucent progress fill)
   - SVG icons pass safety checks (no `<!DOCTYPE`, `<!ENTITY`, `<script`, `javascript:`, or `on*=`).

---

## Quick Start: QuickJS Plugin (API 3.2.0)

1. Copy `templates/plugin-3.2/plugin.json` and `templates/plugin-3.2/index.js` into a new folder.
2. Set `"minAppVersion": "3.2.0"` (checked against Sonara's `pluginApiVersion = '3.2.0'`, NOT `appVersion = '1.7.5'`).
3. Declare minimal `permissions` (`network`, `player`, `process`, `ipc`, `ui`, `theme`). Wildcard `"*"` network and `process` trigger high-risk warnings in `PluginPermissionAudit`.
4. Export only the operations your plugin supports (`home`, `search`, `stream`, `followedArtists`, `lookupLyrics`, `playEnded`, etc.). See [references/plugin-api-3.2.md](references/plugin-api-3.2.md).
5. Install via **Settings → Plugins → Install from local folder / `.zip`** (or paste a GitHub repo / Release URL).
6. Inspect **Settings → Plugins → `<plugin>` → Diagnostics** for `console.*`, lifecycle errors, stack traces, and call latency.

---

## Security & Hard Limits Summary

| Area | Limits & Rules |
| :--- | :--- |
| `.ypmtheme` ZIP | Max `256` entries, `12 MB`/file, `40 MB` total uncompressed; relative paths only |
| Theme Fonts | `.ttf`, `.otf`, `.ttc` (both primary `weights` and `cjkWeights`) |
| Theme Images | `.png`, `.jpg`, `.jpeg`, `.webp` only (wallpapers auto-downsampled on Android for GPU stability) |
| Theme Icons | `.png`, `.svg` only; key `^[a-zA-Z0-9._-]{1,64}$`; SVGs reject `<!DOCTYPE`, `<!ENTITY`, `<script`, `javascript:`, `on*=` |
| `lookupLyrics` | `<= 256 KiB`, `<= 2048` lines, `<= 1024` words/line; TTML `DOCTYPE`/`ENTITY` rejected |
| Plugin UI Slots | Max `4` home cards / plugin, `6` context menu actions / plugin, bounded string lengths |
| Plugin Runtime | Isolated QuickJS sandbox; per-plugin runtime permission toggles; Safe Mode disables all third-party plugins without deleting data |

## Source Files (for maintainers)

- Theme schema: [packages/ypm_extensions_core/lib/theme_engine/theme_schema.dart](../../packages/ypm_extensions_core/lib/theme_engine/theme_schema.dart)
- Theme loader/builder: [packages/ypm_extensions_core/lib/theme_engine/theme_package.dart](../../packages/ypm_extensions_core/lib/theme_engine/theme_package.dart)
- Built-in v3 themes: [packages/ypm_extensions_core/lib/theme_engine/builtin_themes.dart](../../packages/ypm_extensions_core/lib/theme_engine/builtin_themes.dart)
- Plugin security & UI slot models: [packages/ypm_extensions_core/lib/plugins/plugin_security.dart](../../packages/ypm_extensions_core/lib/plugins/plugin_security.dart)
- Open plugin documentation: [apps/android/docs/plugins.md](../../apps/android/docs/plugins.md) · [apps/android/docs/plugins.zh-CN.md](../../apps/android/docs/plugins.zh-CN.md) · [apps/desktop/docs/plugins.md](../../apps/desktop/docs/plugins.md)
