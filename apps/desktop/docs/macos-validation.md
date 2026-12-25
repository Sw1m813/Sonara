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
