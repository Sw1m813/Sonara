# Liquid Glass

## macOS native material

On macOS 26 and later, glass surfaces embed Apple's `NSGlassEffectView` through Flutter's `AppKitView`. This is the system Liquid Glass material, not the Prism shader. On macOS 12–25 the same views use native `NSVisualEffectView` vibrancy. Build with the macOS 26 SDK or newer; the deployment target remains macOS 12.

New Mac profiles default to Standard. Existing explicit Off, Standard and Ultra choices remain unchanged. The Mac settings show an on/off switch. Both stored enabled modes use the system's regular glass on macOS: shader quality, simulated dispersion and refraction settings apply only to the cross-platform renderer. Reduced blur still takes precedence. AppKit handles the material's reduced-transparency behavior.

`NativeGlass` places a native material below the existing Flutter foreground in the compositor. A repaint boundary keeps the Flutter foreground in its own composited layer so cached and animated player icons remain visible above AppKit. Flutter retains text, controls, accessibility, input handling, clipping, scrolling and transforms. The AppKit material ignores hit testing and is excluded from accessibility, avoiding duplicate focus targets. Theme tint, appearance and corner radius update on the existing view; removing a surface releases its platform view and method channel. Native glass uses neither the backdrop capture atlas nor pixel readback. Menus and dialogs use the same backend.

Platform views carry more composition overhead than ordinary Flutter drawing; check scrolling and dense settings pages on the target Mac. Widget tests cover the platform branch, foreground taps, sizing, theme updates, view reuse/disposal and preference migration. A running macOS build is needed to verify system material rendering, native event delivery and scrolling clips.

## Windows renderer

Windows glass sidebar pages retain the 320 ms horizontal slide and crossfade. Each page samples the live theme independently of its fading sibling. The rail and player sample the composite. Check both directions and interrupted transitions on a populated library.

`LiquidGlassSiblings` marks a transparent grid or row of controls that can read the same background. During navigation, groups of at least three panes with matching scale and blur can use one atlas region. Each pane still maps the region using its current transform. The mini player reads the composite before its row, keeping both pages visible through the controls. Avoid this wrapper for overlapping controls or panels painted inside the row. Sparse groups and oversized regions use individual slots.

Choose Liquid Glass in the theme settings. Off (the default) preserves the existing theme. Reduced blur takes priority over both glass modes. The effect covers the floating player and sidebar, expanded album and playlist cards, search bar and suggestions, home mode and chart cards, profile statistics and settings panels. The docked player, separate mini window, desktop lyrics and OS desktop stay outside this feature.

Now Playing uses glass for its tabs, queue save action, transport controls, volume and local and remote seek bars. Cover artwork and lyrics remain sharp.

During the slide, the library and its theme share one temporary snapshot at display resolution. A platform view can opt out. Now Playing stays live, drawing tinted rims until the slide ends, then restores refraction without replacing the controls. The snapshot is discarded when the animation stops. Test with a populated playlist grid and a custom background. `tool/now_playing_bench.dart` also measures six openings of the real shell with a sample queue, local artwork and synthetic lyrics. Run the release executable from `apps/desktop` for its artwork. `np-results.txt` counts raster completions in each 560 ms opening window; compare frame gaps separately from time to first completion. These engine timings do not measure display presentation.

The playlist detail panel keeps its cover-derived tint and opts into `glassButtons` for the transport row. During navigation the host looks through opacity layers to sample the backdrop. Flutter still applies the page and card fades to the finished surface. The playlist regression test reads the actual atlas at 40, 160 and 400 ms after navigation.

For a card, import `package:sonara/ui.dart` and use `GlassCard(decoration: squircle(24, color: P.surface), padding: const EdgeInsets.all(16), child: child)`. Supply `dark` based on the intended text contrast when the cover palette differs from the page. Only set `interactive: true` for tappable cards. Nested cards use their original fill, and collapsed album spines skip glass. Cards use 2.5 dp frost plus 16% wide haze in Ultra, and 4 dp frost in Standard. Card and global opacity scale the tint together. Popups retain stronger frost for text legibility. The shelf fades only the records via `dstIn`, so empty areas remain transparent. The capture host looks through these edge masks to the actual backdrop.

`AppGlassOverlay` in `lib/shell.dart` places one `GlassHost` above the root `Overlay`, including the page, all visible sidebar styles and the overlay entries. Use `GlassCard(popup: true, ...)` for menus and dialogs. A submenu built with `OverlayPortal` inherits its parent menu's widget ancestry, so popup cards bypass the nested-card fallback and use a separate capture group. Inside the host, use `GlassSurface.enabled(context)` to select glass or the original widget. A standalone example inside that branch:

```dart
GlassSurface(
  tint: P.floating,
  dark: P.dark,
  cornerRadius: 22,
  style: LiquidGlassStyle(
    tint: P.floating.withValues(alpha: .55),
    blur: 0, haze: .58, hazeBlur: 15.6,
    refraction: 60, bevel: 20, dispersion: 1.6,
    saturation: 1.925, brightness: 1, contrast: P.dark ? -.4 : .4,
    rim: .35, rimWidth: 1.3,
  ),
  child: child,
)
```

Import `package:prism_ui/liquid_glass.dart`, `package:sonara/ui/liquid_glass.dart` and `package:sonara/theme.dart`. Omit `style` for Sonara's theme-aware preset. An explicit style replaces the entire preset, including tint. Set `interactive: false` on sliders to keep drag coordinates stable. The existing `PressScale` and Prism's touch glow animate buttons. Lengths and Gaussian sigmas are logical pixels. Radii clamp at half the shorter side, producing a pill or circle. Haze is the fraction of the wider blur. Contrast increases tint coverage over a clashing background; negative values protect light text. Saturation and brightness are multipliers.

## Rendering

The local package under `packages/prism_ui` derives from [0.1.3](https://github.com/chen08209/prism_ui/tree/c661c8040033daac613f12e8bedae0f4d061e69f). See its README, LICENSE and NOTICE. Design reference: [FlClash glass notes](https://github.com/chen08209/FlClash/blob/main/.agents/liquid-glass.md).

The Windows x64 release tested with Flutter 3.50.4 reported Impeller (OpenGL ES). The same upstream shader runs as a Flutter paint shader under Skia in the test runner. Upstream gates program loading on Impeller image-filter support. This subset attempts the paint program independently and falls back to captured frost if loading fails. Skia still skips copying old atlas bands to avoid retaining chains of earlier images.

Glass surfaces omit the opaque player's bottom fade and heavy drop shadows to keep the backdrop visible. Off restores both. The default Ultra preset mixes 58% wide haze instead of Prism's 72% pill haze, and adds subtle dispersion from its lens material.

The host replays preceding Flutter picture layers into a shared atlas during composition. Pane and foreground are painted afterwards. Slots include blur and outward displacement margins. Capture resolution follows device pixel ratio, with downsampling based on two texels per sigma, up to 8:1 plus a 2048-pixel side limit. Unchanged pictures, transforms and effects reuse the atlas. No production pixel readback is needed. Native platform views, external textures and the desktop behind the window are outside the replayed scene.

The shader maps fragment coordinates into pane coordinates, converts to atlas texels using each slot's origin and step, clamps to texel centers and divides by atlas size. For inward distance `d` and fitted bevel `b`, `r = 1 - clamp(d/b, 0, 1)`. Positive refraction moves the sample inward along the outline normal by `min(refraction, halfMinor) * (1 - sqrt(1 - r*r))`. Superellipse correction aligns the directional rim with Flutter's clip. Ultra offsets red and blue near the edge and mixes near and wide slots. Standard uses a single 2.5 dp frost with no dispersion in the default preset; explicit styles with haze use Prism's standard reduction to the wide blur.

Both shader entry points include `shaders/glass.glsl`. Ordinary rounded panes whose blur is already in the atlas use `glass_preblurred.frag`. It omits the extra frost kernel and the uniforms for joined shapes and custom rim profiles. It samples the same five points for contrast directly in the fragment shader, skipping a separate image and sampler. Held captures, extra rim blur, joined shapes and custom rim profiles use `liquid_glass.frag` and retain the separate contrast pass. Rebuild both assets when editing the shared source; Flutter's test cache may require touching both `.frag` files.

## Dense layouts and switches

`Toggle`, the compact audio switch, lyric options and `Segmented` each draw a single glass track. The thumb stays in the foreground and keeps its animation. Disabled switches keep the original muted fill. Card content has its own repaint boundary so that unrelated captures can skip it. The atlas packs equal-blur slots into rows and can place a tall sidebar beside those rows. Large frosted panes (at least 24,000 square logical pixels, blur at least 1.5) can sample a lower-resolution backdrop; text, contours and the final optical shader still render at display resolution.

Standard also applies the large-pane sampling target to ordinary rounded controls with at least 3 dp of frost. This lets controls share a blur band with larger panes of the same style. Only the background is downsampled; sharp controls and Ultra retain their existing sampling targets.

For a repeatable Windows stress test, use a separate build directory with Sonara closed. Run `flutter build windows --release -t tool/glass_bench.dart` and start the generated executable from a writable directory. `SONARA_BENCH_MODE` accepts `off`, `standard`, or `ultra` (default). After 60 warm-up frames it measures 360 animated frames and appends Flutter frame throughput, build and raster timings to `glass-bench.txt`. These are engine timings, not a monitor presentation counter. Keep window size, display scaling and other GPU activity comparable. Build the normal app again with `flutter build windows --release -t lib/main.dart` before distributing it.

## Verification

From `apps/desktop` with Flutter 3.50.1+ and Visual Studio Desktop development with C++:

```powershell
flutter analyze
flutter test --dart-define=GLASS_SCREENSHOTS=true test/liquid_glass_test.dart
flutter test
flutter build windows --release
```

Inspect `build/glass-*.png`. The flat and bent controls differ only by refraction. Test-only readback checks the edge, center, foreground and moving backdrop. Check actual GPU frame times and memory on the target driver while scrolling and moving the window between displays.
