# Sonara `.ypmtheme` Schema v3 Reference

Complete specification for **Sonara Theme Engine v3** (`schemaVersion: 3`, **Sonara `v1.7.5`**). Backward-compatible with `schemaVersion: 1` and `2`.

---

## 1. Archive Structure & Limits

A `.ypmtheme` file is a standard ZIP archive with `theme.json` at the **root**:

```text
my-theme.ypmtheme (ZIP)
├── theme.json
└── assets/
    ├── preview.png          (optional)
    ├── bg-dark.webp         (optional)
    ├── bg-light.webp        (optional)
    ├── ui-400.ttf           (optional)
    ├── ui-700.ttf           (optional)
    ├── ui-cjk.ttc           (optional)
    ├── lyrics-600.ttf       (optional)
    └── icons/
        ├── play.svg         (optional)
        └── heart-filled.png (optional)
```

| Limit | Value |
| :--- | :--- |
| Max archive entries | `256` |
| Max single file size | `12 MB` (`12,582,912` bytes) |
| Max total uncompressed size | `40 MB` (`41,943,040` bytes) |
| Font extensions | `.ttf`, `.otf`, `.ttc` (primary `weights` + `cjkWeights`) |
| Image extensions (`previewImage`, `background.*Image`, `nowPlaying.backgroundImage`) | `.png`, `.jpg`, `.jpeg`, `.webp` |
| Icon extensions (`icons.overrides.*`) | `.png`, `.svg` |
| Path safety | Relative paths only; no `..`, leading `/`, or drive letters (`:`) |
| `id` pattern | `^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$` (cannot contain `..`) |
| Reserved built-in IDs | `theme-minimal-glass`, `theme-warm-paper`, `theme-vinyl-noir`, `theme-editorial-sharp`, `theme-lyrics-vinyl-stage`, `theme-lyrics-neon-immersive` |

### SVG Icon Safety Filter
Every `.svg` icon is decoded as strict UTF-8 and rejected if it matches (case-insensitive):
- `<!doctype`
- `<!entity`
- `<script`
- `javascript:`
- `on[a-z]+\s*=` (inline event handlers)

---

## 2. Root Manifest Fields

| Field | Type | Required | Description |
| :--- | :--- | :--- | :--- |
| `schemaVersion` | `int` | No (default `1`) | Use `3` for full v3 features (`1..3` accepted) |
| `scope` | `string` | No (default `"full"`) | Target slot(s): `"full"` (fills UI & Lyrics), `"ui"` (main UI only), `"lyrics"` (Now Playing / Lyrics only) |
| `id` | `string` | **Yes** | Unique identifier matching `id` pattern |
| `name` | `string` | **Yes** | Display name |
| `version` | `string` | No (default `"1.0.0"`) | SemVer string |
| `type` | `string` | No | `"theme"` |
| `author` | `string` | No | Author name |
| `description` | `string` | No | Short summary |
| `previewImage` | `string` | No | Archive-relative image path for theme picker preview |
| `fonts` | `object` | No | `{ "ui": FontConfig, "lyrics": FontConfig }` |
| `tokens` | `object` | No | `{ "dark": PaletteTokens, "light": PaletteTokens }` |
| `shape` | `object` | No | Global contour & corner scaling |
| `background` | `object` | No | Wallpapers, gradients, angle, blur, dim, grain |
| `typography` | `object` | No | Global font scale, letter spacing & weight offset |
| `icons` | `object` | No | Icon tint mode, scale & PNG/SVG overrides |
| `motion` | `object` | No | Animation speed scale & curve |
| `nowPlaying` | `object` | No | Independent Now Playing / Lyrics backdrop, colors, layout, scrubber & sizing |
| `layout` | `object` | No | Sidebar, mini player, mobile nav & density |
| `dynamicPalette` | `object` | No | Cover-art dominant color derivation |
| `desktopLyrics` | `object` | No | Optional Windows / macOS floating desktop lyrics overlay styling |

> **Dual-Mode Support**: Provide **both** `tokens.dark` and `tokens.light` so Sonara switches palettes automatically with Light / Dark / System mode.

---

## 3. `tokens.dark` / `tokens.light`

Colors accept `#RRGGBB` or `#AARRGGBB` hex strings.

### Core Colors (v1–v3)
- `background` — main window/page ground
- `surface` — cards, list rows, panels
- `raised` — inputs, chips, buttons, tracks
- `hover` — hovered controls
- `line` — hairline dividers
- `textPrimary` — main text & icons (checked for WCAG 2.1 `>= 4.5:1` vs `background`)
- `textSecondary` — subtitles & muted copy
- `textFaint` — tertiary metadata
- `accent` — primary highlight color

### Extended Semantic & Surface Tokens (v3)
| Field | Type | Default / Manifest Range | User Override (`ExtConfig`) | Purpose |
| :--- | :--- | :--- | :--- | :--- |
| `accentSecondary` | hex | `null` | — | Secondary accent tone |
| `floating` | hex | `surface` | — | Floating bars, dialogs, menus |
| `thumb` | hex | dark `#F7F7F8` / light `#FFFFFF` | — | Segmented/switch knob |
| `tip` | hex | dark `#2E2E33` / light `#1F1B16` | — | Tooltip pill background |
| `heart` | hex | `#FF5C7A` | — | Favorite/like heart color |
| `danger` | hex | `#E5484D` | — | Destructive buttons & menu items |
| `warning` | hex | `#F6C453` | — | Warning banners |
| `success` | hex | `#22C55E` | — | Success indicators |
| `buttonPrimaryBg` | hex | `null` | — | Primary button fill override |
| `buttonPrimaryFg` | hex | `null` | — | Primary button label override |
| `borderColor` | hex | `line` | — | Global border color when `borderWidth > 0` |
| `shadowColor` | hex | `null` | — | Shadow tint override |
| `radiusMd` | `number` | `12.0` (`0.0 – 32.0`) | `0.0 – 28.0` | Base component radius |
| `glassBlur` | `number` | `16.0` (`0.0 – 24.0`) | `0.0 – 24.0` | Backdrop blur sigma for glass chrome |
| `glassOpacity` | `number` | `0.72` (`0.15 – 1.0`) | `0.35 – 1.0` | Opacity for frosted / Liquid Glass surfaces |
| `surfaceOpacity` | `number` | `1.0` (`0.2 – 1.0`) | `0.2 – 1.0` | Alpha multiplier on `surface`/`raised`/`floating`/`hover` |
| `borderWidth` | `number` | `0.0` (`0.0 – 3.0`) | `0.0 – 3.0` | Global border stroke width on cards/containers (`radius >= 8`) |
| `shadowStrength` | `number` | `1.0` (`0.0 – 2.0`) | — | Global shadow blur & alpha multiplier (`0` = flat) |

---

## 4. `shape`

| Field | Values / Range | Default | Notes |
| :--- | :--- | :--- | :--- |
| `style` | `"squircle"` \| `"rounded"` \| `"pill"` | `"squircle"` | Legacy `"sharp"` is accepted on load and normalized to `"pill"` in current Sonara (`v1.7.5`). |
| `radiusScale` | `0.0 – 2.0` | `1.0` | Non-avatar square covers on Android are capped at `<= 0.38 × minSide` so they always remain rounded squares. |
| `cardRadius` | `0.0 – 36.0` (optional) | `null` | Explicit card corner radius |
| `buttonRadius` | `0.0 – 32.0` (optional) | `null` | Explicit button corner radius |

---

## 5. `background`

| Field | Type / Range | Default | Notes |
| :--- | :--- | :--- | :--- |
| `darkImage` | `string` | `null` | Archive-relative wallpaper for dark mode (downsampled to screen width on Android) |
| `lightImage` | `string` | `null` | Archive-relative wallpaper for light mode |
| `gradientColors` | `hex[]` (`>= 2`) | `null` | Multi-stop linear gradient (dark / default) |
| `lightGradientColors` | `hex[]` (`>= 2`) | `null` | Optional light-mode linear gradient |
| `gradientAngleDeg` | `0.0 – 360.0` | `135.0` | Gradient direction angle in degrees |
| `blur` | `0.0 – 24.0` | `0.0` | Wallpaper blur sigma (`TileMode.clamp`; auto-disabled in reduced-blur/hidden mode) |
| `dim` | `0.0 – 0.95` | `0.45` | `background` color scrim opacity over wallpaper (`ExtConfig` override `0.0 – 0.90`) |
| `noiseOpacity` | `0.0 – 0.25` | `0.0` | Subtle deterministic analog film grain overlay |

---

## 6. `typography` & `fonts`

```json
"fonts": {
  "ui": {
    "family": "MyUIFont",
    "weights": { "400": "assets/ui-400.ttf", "700": "assets/ui-700.ttf" },
    "cjkFamily": "MyUICjkFont",
    "cjkWeights": { "400": "assets/ui-cjk.ttc" },
    "fallback": ["Noto Sans CJK SC", "Microsoft YaHei UI"]
  },
  "lyrics": {
    "family": "MyLyricsFont",
    "weights": { "600": "assets/lyrics-600.ttf" },
    "cjkFamily": "Noto Serif CJK SC",
    "cjkWeights": {},
    "fallback": ["PingFang SC"]
  }
},
"typography": {
  "fontScale": 1.0,
  "letterSpacingOffset": 0.0,
  "weightOffset": 0
}
```
- Font files accept `.ttf`, `.otf`, and `.ttc` (TrueType Collections).
- `cjkFamily` + `cjkWeights` + `fallback` are merged ahead of platform defaults so Latin and CJK glyphs (including lyric translations) stay consistent.
- `fontScale`: `0.85 – 1.25` · `letterSpacingOffset`: `-0.5 – 2.0` · `weightOffset`: `-1`, `0`, or `1`.

---

## 7. `icons` (60 Overridable Icons + `logo`)

```json
"icons": {
  "tintMode": "tint",
  "scale": 1.0,
  "overrides": {
    "play": "assets/icons/play.svg",
    "pause": "assets/icons/pause.svg",
    "heart-filled": "assets/icons/heart-filled.png",
    "logo": "assets/icons/logo.svg"
  }
}
```
- `tintMode`: `"tint"` (recolor via `srcIn`) | `"original"` (preserve multi-color artwork)
- `scale`: `0.8 – 1.25` · Override key regex: `^[a-zA-Z0-9._-]{1,64}$`

**Built-in icon names**:
`arrow-left`, `arrow-right`, `broadcast`, `check`, `check-circle`, `chevron-down`, `chevron-left`, `chevron-right`, `chevron-up`, `clock`, `close`, `compass`, `coverflow`, `database`, `download`, `edit`, `eye`, `eye-off`, `folder`, `gear`, `globe`, `grid`, `headphones`, `heart`, `heart-filled`, `home`, `info`, `keyboard`, `library`, `link`, `logo`, `mcp`, `moon`, `more`, `music`, `mute`, `next`, `pause`, `play`, `plugin`, `plus`, `plus-circle`, `previous`, `queue`, `refresh`, `repeat`, `repeat-one`, `search`, `settings`, `shuffle`, `sidebar`, `sign-in`, `terminal`, `thumbs-down`, `thumbs-up`, `trash`, `trending`, `user`, `volume`, `warning`.

---

## 8. `motion`

| Field | Values / Range | Default |
| :--- | :--- | :--- |
| `speedScale` | `0.0 – 2.0` (`0` = instant) | `1.0` |
| `curve` | `"spring"` \| `"snappy"` \| `"smooth"` \| `"linear"` | `"spring"` |

---

## 9. `nowPlaying`

| Field | Values / Range | Default |
| :--- | :--- | :--- |
| `layoutStyle` | `"classic"` \| `"centered"` \| `"vinyl"` \| `"immersive"` | `"classic"` |
| `scrubberStyle` | `"bar"` \| `"pill"` \| `"thin"` | `"bar"` |
| `lyricHighlight` | `"standard"` \| `"glow"` \| `"accent"` | `"standard"` |
| `spectrumColor` | hex (optional) | `null` |
| `lyricsAlign` | `"left"` \| `"center"` \| `"right"` | `"left"` |
| `lyricsFontSize` | `18.0 – 56.0` (override `22.0 – 60.0`) | `40.0` |
| `lyricsLineHeight` | `1.1 – 2.4` (override `0.95 – 1.6`) | `1.28` |
| `translationScale` | `0.4 – 1.0` (override `0.3 – 0.7`) | `0.45` |
| `inactiveLyricsBlur` | `0.0 – 4.0` (override `0.0 – 10.0`) | `0.0` (Android default uses `3.5`) |
| `coverRadius` | `0.0 – 48.0` (override `0.0 – 36.0`) | `24.0` |
| `paletteMixStrength` | `0.0 – 1.0` | `0.55` |
| `backgroundColor` | hex (optional) | `null` |
| `backgroundImage` | `string` (optional) | `null` |
| `backgroundGradient` | `hex[]` (`>= 2`, optional) | `null` |
| `backgroundGradientAngleDeg` | `0.0 – 360.0` | `135.0` |
| `backgroundBlur` | `0.0 – 24.0` | `0.0` |
| `backgroundDim` | `0.0 – 0.95` | `0.45` |
| `backgroundNoiseOpacity` | `0.0 – 0.25` | `0.0` |
| `textColor` | hex (optional) | `null` |
| `secondaryTextColor` | hex (optional) | `null` |
| `accentColor` | hex (optional) | `null` |

---

## 10. `desktopLyrics` *(Schema v3)*

Optional theme tokens for the floating desktop lyrics overlay (Windows / macOS). All fields are nullable; omitted values inherit from the active UI / Lyrics theme:

| Field | Values / Range | Default |
| :--- | :--- | :--- |
| `style` | `"classic"` \| `"card"` | `"card"` |
| `backgroundColor` | hex (optional) | `null` |
| `backgroundOpacity` | `0.0 – 1.0` | `null` |
| `borderColor` | hex (optional) | `null` |
| `textColor` | hex (optional) | `null` |
| `secondaryTextColor` | hex (optional) | `null` |
| `accentColor` | hex (optional) | `null` |
| `progressColor` | hex (optional) | `null` |
| `cornerRadius` | `0.0 – 36.0` | `null` |
| `coverRadius` | `0.0 – 28.0` | `null` |
| `fontFamily` | `string` (optional) | `null` |
| `glow` | `bool` (optional) | `null` |

> **Android Floating Lyrics**: On Android (`v1.7.5+`), desktop lyrics run in a native `SYSTEM_ALERT_WINDOW` overlay managed in **Settings → Lyrics & Overlay** with independent portrait & landscape `(x, y, z)` axes, font size, alignment, color (or follow theme accent), transition animation, and click-through lock.

---

## 11. `layout`

| Field | Values / Range | Default |
| :--- | :--- | :--- |
| `trackListDensity` | `"comfortable"` \| `"compact"` | `"comfortable"` |
| `showSidebar` | `bool` | `true` |
| `sidebarStyle` | `"rail"` \| `"floating"` \| `"compact"` \| `"hidden"` | `"rail"` |
| `sidebarWidth` | `56.0 – 108.0` | `72.0` |
| `miniPlayerStyle` | `"floating"` \| `"docked"` \| `"compact"` | `"floating"` |
| `mobileNavStyle` | `"docked"` \| `"floating"` | `"docked"` |
| `contentPaddingScale` | `0.75 – 1.35` | `1.0` |

---

## 12. `dynamicPalette`

| Field | Type / Range | Default |
| :--- | :--- | :--- |
| `enabled` | `bool` | `true` |
| `maxSaturation` | `0.0 – 1.0` | `0.55` |
| `enforceMinContrast` | `1.0 – 12.0` | `4.5` |

---

## 13. Built-in v3 Reference Themes (6 Total)

### Full Themes (`scope: "full"`)
1. **`theme-minimal-glass`** — Dark obsidian glassmorphic, gradient backdrop, `immersive` Now Playing.
2. **`theme-warm-paper`** — Sunlit paper light theme, `rounded` corners, `centered` Now Playing, `docked` mini player, subtle grain.
3. **`theme-vinyl-noir`** — Obsidian & warm amber, `pill` contour, `floating` desktop rail & mobile nav, spinning `vinyl` disc, `glow` lyrics, `pill` scrubber.
4. **`theme-editorial-sharp`** — Dual dark/light Swiss-editorial theme, `1 px` hairline borders, zero shadows, `compact` rail, `docked` mini player, `thin` scrubber.

### Standalone Lyrics Themes (`scope: "lyrics"`)
5. **`theme-lyrics-vinyl-stage`** (**Vinyl Stage**) — Warm stage spotlight gradient, subtle grain, spinning `vinyl` cover, `glow` amber highlight, `pill` scrubber; leaves main UI untouched.
6. **`theme-lyrics-neon-immersive`** (**Neon Immersive**) — Deep violet-indigo `immersive` gradient backdrop, cyan/lilac accent lyrics & spectrum; leaves main UI untouched.
