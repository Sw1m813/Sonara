# macOS ARM64 validation

Validated with Flutter 3.50.1 / Dart 3.14.0 and Xcode 27.3 on Apple Silicon.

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
