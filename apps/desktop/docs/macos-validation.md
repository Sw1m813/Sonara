# macOS ARM64 validation

Validated with Flutter 3.50.1 / Dart 3.14.0 and Xcode 27.3 on Apple Silicon.

**Current system-slider result:** verified working in the published `a6c3771` build. The later stable-capture test below supersedes the earlier inconclusive slider observations. No rendering-code change was needed.

- `flutter analyze`: passed.
- Native glass and media-session regression tests: passed (9 tests).
- Release ARM64 build: passed; SDK 27.3, deployment target macOS 12.0.
- All bundled Mach-O dependencies contain ARM64.
- Windows binary verification unit tests: passed; actual Windows builds run in CI.
- Full desktop suite: 924 passed, 3 skipped, 9 failed before the final added media test.

The same nine failures reproduce on unmodified upstream commit `c8eac52` with the same SDK. These remain visible in the full-suite CI step after artifact upload; no failing tests are disabled.

- `test/music/local_source_test.dart: unsupported ops say so`
- `test/plugin/manifest_player_test.dart: rejects unknown or wrongly typed player permissions`
- `test/extensions/v1_3_features_test.dart: v1.3.0 desktop features & hardening DesktopLyricsController toggles state gracefully without native host`
- `test/pages/library_song_sort_test.dart: song sort tabs fit next to library tabs in Russian`
- `test/pages/now_playing_test.dart: position ticks within one lyric line do not rebuild lyric rows`
- `test/pages/now_playing_test.dart: first lyric stays unhighlighted in Now Playing and hidden in mini-player before its timestamp`
- `test/pages/now_playing_test.dart: long lyrics build only the visible window and remain scrollable`
- `test/pages/now_playing_test.dart: lyricIndex returns -1 when empty and 0 at t=0 for [00:00.00] lyrics`
- `test/pages/now_playing_test.dart: blank LRC cues clear the highlight without adding rows`

Older macOS releases and Windows runtime behavior require testing on those systems. Developer ID signing and Apple notarization are not configured.

## Native glass and installer follow-up

- `flutter analyze` passed after isolating the Flutter foreground above each native glass view. Native glass and media-session regression tests passed (9 tests).
- Actual macOS UI regression: shuffle, previous, play, next, repeat, volume, queue and favorite icons were missing over native material. Adding a foreground repaint boundary restored the icons in the running release build. Recheck on activation changes and page navigation; widget tests alone cannot validate AppKit composition.
- Accessibility Reduce Transparency on/off: the material became more opaque and returned without restarting; menus and scrolling remained usable. Restored to off.
- Appearance > Liquid Glass slider: exercised 0, approximately 0.5, and 1, then restored 0. The system preview changed. No material failure or missing icons was observed after the fix, but the app's dark, flat background did not show a measurable card-opacity change. This does **not** establish visual parity across the slider; further testing over a contrasting backdrop is still needed. Removing the custom tint did not resolve that observation, so the theme tint was retained, including colored switch states.
- The DMG uses the supplied 720 × 460 artwork with Sonara and Applications on opposite sides of the arrow. Finder displayed the background and both icons. Existing Finder tabs can retain their previous window geometry.
- DMG packaging now checks the final mounted app's strict deep signature as well as the image checksum. Hiding `.app` with Finder metadata was removed because it invalidated strict signature verification.
- Windows ARM64: CI build and all packaged EXE/DLL architecture checks passed in run 51806189346. No Windows ARM hardware UI test was performed.

### 中文说明

播放栏图标缺失问题已在实际 macOS 窗口复现并修复；原生玻璃上方的 Flutter 内容使用独立绘制层。系统“减少透明度”开关验证正常并恢复关闭。外观中的 Liquid Glass 滑块已切换两端和中间并恢复原来的 0，但当前深色纯色场景下未观察到可量化的卡片透明度差异，因此不将这一点标为视觉跟随验证通过。DMG 背景与应用、Applications 图标已核对，安装包完成镜像校验和挂载后的严格签名完整性校验。Windows ARM64 包通过编译和二进制架构验证，尚未在 Windows ARM 真机测试界面。

Final full-suite rerun: 924 passed, 3 skipped, 10 failed. Nine are the baseline failures listed above. The additional `test/app/plugin_ui_host_test.dart: toast is attributed without a permission and dialog completes` failed once with `ui.dialog: plugin is closing`; its entire file passed all 7 tests when rerun independently in both the modified tree and the pristine baseline. This intermittent failure remains unresolved; the complete suite is not green.

最终全量测试为 924 通过、3 跳过、10 失败；除上述 9 项基线失败，插件提示框测试出现一次关闭竞态失败，该文件在修改版和原始基线分别单独重跑均为 7 项通过。此偶发失败尚未解决，不宣称全量测试通过。

## Transparent title bar and remaining icon repair

- The full-size AppKit content view now extends the page/artwork backdrop behind the traffic lights. The native content-layout inset reserves space for ordinary page controls and updates on resize/full-screen transitions. Verified both the settings backdrop and Now Playing artwork reaching the top edge; entered and exited native full screen successfully.
- Reproduced missing app-icon previews and common image icons even after the earlier card-wide foreground fix. Added individual repaint boundaries to `Ico` and the app-icon previews so decoded image layers remain visible above AppKit glass. In the packaged release build, all 12 previews, selection checks, settings navigation icons, plugin search/folder/reload/settings/more controls, local-source icon and player controls rendered correctly, including after page navigation and full-screen transitions.
- `flutter analyze` passed. Album layout, page smoke, native glass and media-session regression tests: 34 passed, 1 skipped.
- Rechecked the system Liquid Glass slider at 0 and 1 over a detailed custom backdrop, then restored 0. Icons remained visible, but the captured card regions were identical. System slider visual following remains unverified; this is not reported as a successful opacity-change test.
- The package script now stages outside synchronized folders and refreshes only an existing ad-hoc outer resource seal after incremental builds. Developer ID identities are not replaced. The rebuilt DMG passed checksum and mounted deep/strict signature verification.

透明标题栏已在设置页和正在播放页实测，背景延伸至系统红绿灯后方；原生全屏进入、退出正常。进一步修复了通用图片图标和全部 12 款应用图标预览，实际发布构建中已核对设置、插件和播放器界面。静态检查通过，相关回归测试 34 项通过、1 项跳过。系统 Liquid Glass 滑块在详细背景上复测后仍未观察到卡片区域变化，已恢复原值 0；不将系统色调滑块视觉跟随列为验证通过。

Latest full-suite rerun after the transparent-title-bar and image-boundary changes: **925 passed, 3 skipped, 9 failed**. The failing test names match the nine verified upstream baseline failures above; the earlier intermittent plugin-dialog failure did not recur. No tests were disabled.

本轮最新全量测试：**925 通过、3 跳过、9 失败**；失败项与前述原始代码的 9 项基线一致，先前偶发的插件弹窗竞态本次未复现。没有禁用测试。


## System Liquid Glass slider: verified published build

The earlier inconclusive captures did not establish a defect. Repeated actual pointer drags in System Settings, with a stationary page, the same inactive-window state and settled frames, confirmed that the existing native material follows the system setting without restarting Sonara.

- Tested 0, approximately 0.479, 1, and return to 0; restored the original value 0. System appearance remained Auto and Reduce Transparency remained off.
- At 1, the sidebar, settings cards and player became visibly more opaque. At the middle position the material was intermediate; returning to 0 restored the more translucent appearance. All 12 icon previews and player controls stayed visible.
- The mean absolute RGB differences between endpoints were approximately 13.2/255 for the app-icon card, 14.5/255 for the appearance card, 27.7/255 for the sidebar, and 23.8/255 for the player progress surface. An uncovered backdrop control region had exactly zero difference. These are screenshot pixel comparisons, not measurements of physical opacity.
- Mounted the published DMG read-only and rechecked its deep/strict signature. The main executable and Dart app framework matched both the tested app and `/Applications/Sonara.app` byte-for-byte.
- DMG SHA-256: `05b9c8ae047a74a1a202dbbe270be7f8478c78e2185eda48f2d3298b18ccf210`.
- No rendering patch, tint workaround, private preference access, or replacement material was introduced for this verification. The existing public `NSGlassEffectView` implementation supplies the response.

For future manual regression checks, use real slider interaction, keep the page, background and window activation state fixed, capture settled frames, and include an unchanged backdrop region as a control. Check at least both endpoints and return to the original setting; an accessibility value readback alone is insufficient visual evidence.

系统 Liquid Glass 滑块复测已通过，覆盖左端、中间、右端及恢复原值。当前发布的 `a6c3771` 构建本身已能跟随系统设置：右端时侧栏、卡片、播放器更加不透明，图标保持完整。对照背景区域像素不变，玻璃区域有明显差异。已核对 DMG、测试程序和 Applications 中安装版本的核心二进制完全一致。本轮更正此前未能确认的验证结论，无需修改渲染代码；Release 正文不增加说明。
