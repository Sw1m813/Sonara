import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart' show LyricLine, LyricWordSpan, Track;
import 'package:sonara/extensions/desktop_lyrics_controller.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';

class _Overlay extends DesktopLyricsController {
  _Overlay(super.app);

  @override
  bool get supported => true;

  @override
  bool get supportsFontOverride => true;

  @override
  bool get supportsTrackBanner => true;
}

class _LyricsApp extends AppState {
  List<LyricLine> lines = const [];

  @override
  List<LyricLine> get lyricLines => lines;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'pause hides only the overlay and resumes with the latest line',
    () async {
      const channel = MethodChannel('sonara/desktop_lyrics');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final saved = AppState.readExtPref('desktopLyrics');
      AppState.saveExtPref('desktopLyrics', null);
      addTearDown(() => AppState.saveExtPref('desktopLyrics', saved));
      final app = _LyricsApp()
        ..clearQueue()
        ..lines = const [LyricLine('First', '', 0), LyricLine('Next', '', 3000)]
        ..position = 0
        ..playing = true;
      addTearDown(app.dispose);
      final lyrics = _Overlay(app)..attach();
      await lyrics.setVisible(true);
      expect(lyrics.hideOnPause, isFalse);
      await lyrics.setHideOnPause(true);
      calls.clear();
      app.update(() => app.playing = false);
      expect(lyrics.visible, isTrue);
      expect(calls.single.method, 'setHiddenForPause');
      expect(calls.single.arguments, isTrue);
      app.position = 4;
      app.update(() {});
      expect(calls, hasLength(1));
      await lyrics.setLocked(true);
      calls.clear();
      app.update(() => app.playing = true);
      final update = calls.firstWhere((c) => c.method == 'update');
      expect(update.arguments['primary'], 'Next');
      expect(calls.last.method, 'setHiddenForPause');
      expect(calls.last.arguments, isFalse);
      expect(lyrics.locked, isTrue);

      app.update(() => app.playing = false);
      await lyrics.setHideOnPause(false);
      expect(calls.last.arguments, isFalse);
      await lyrics.setHideOnPause(true);
      expect(calls.last.arguments, isTrue);
      await lyrics.toggleVisible();
      expect(lyrics.visible, isFalse);
      expect(calls.last.method, 'hide');
      calls.clear();
      app.update(() => app.playing = true);
      expect(
        calls.where((c) => c.method == 'show' || c.method == 'update'),
        isEmpty,
      );
      lyrics.dispose();

      app.update(() => app.playing = false);
      calls.clear();
      final restored = _Overlay(app)..attach();
      addTearDown(restored.dispose);
      expect(restored.hideOnPause, isTrue);
      expect(calls.first.method, 'setHiddenForPause');
      expect(calls.first.arguments, isTrue);
      await restored.setVisible(true);
      expect(calls.where((c) => c.method == 'update'), isEmpty);
      await restored.setHideOnPause(false);
      expect(calls.last.method, 'setHiddenForPause');
      expect(calls.last.arguments, isFalse);
    },
  );

  test('banner has its own position lock, direction and transition', () async {
    const channel = MethodChannel('sonara/desktop_lyrics');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final saved = AppState.readExtPref('desktopLyrics');
    AppState.saveExtPref('desktopLyrics', {
      'trackBannerDirection': 'invalid',
      'trackBannerAnimation': 8,
    });
    addTearDown(() => AppState.saveExtPref('desktopLyrics', saved));
    final app = AppState()..clearQueue();
    addTearDown(app.dispose);
    final lyrics = _Overlay(app)..attach();
    Map config() =>
        calls.lastWhere((c) => c.method == 'configureBanner').arguments as Map;
    expect(config()['positionLocked'], isTrue);
    expect(config()['animation'], 'pop');
    expect(config()['direction'], 'right');
    await lyrics.setLocked(true);
    await lyrics.setTrackBannerPositionLocked(false);
    expect(lyrics.locked, isTrue);
    expect(config()['positionLocked'], isFalse);
    expect(config().containsKey('locked'), isFalse);
    expect(
      calls.lastWhere((c) => c.method == 'triggerBanner').arguments['preview'],
      isTrue,
    );
    for (final direction in TrackBannerDirection.values.reversed) {
      await lyrics.setTrackBannerMotion(direction: direction);
      expect(config()['direction'], direction.name);
    }
    await lyrics.setTrackBannerMotion(animation: TrackBannerAnimation.fade);
    expect(config()['animation'], 'fade');
    await lyrics.resetTrackBannerPosition();
    expect(calls.map((c) => c.method), contains('resetBannerPosition'));
    expect(lyrics.trackBannerEnabled, isFalse);
    lyrics.dispose();
    final restored = _Overlay(app)..attach();
    addTearDown(restored.dispose);
    expect(restored.trackBannerPositionLocked, isFalse);
    expect(restored.trackBannerAnimation, TrackBannerAnimation.fade);
    expect(restored.trackBannerDirection, TrackBannerDirection.top);
    await restored.setTrackBannerPositionLocked(true);
    expect(config()['positionLocked'], isTrue);
    expect(restored.locked, isFalse);
  });

  test(
    'overlay holds the last sung line across gaps, seeks and track changes',
    () async {
      const channel = MethodChannel('sonara/desktop_lyrics');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final frame = <Object?, Object?>{};
      var sends = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'update') {
          frame.addAll(call.arguments as Map<Object?, Object?>);
          sends++;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final saved = AppState.readExtPref('desktopLyrics');
      AppState.saveExtPref('desktopLyrics', null);
      addTearDown(() => AppState.saveExtPref('desktopLyrics', saved));
      final app = _LyricsApp()
        ..clearQueue()
        ..queue = [
          for (final name in ['First', 'Instrumental'])
            Track.of(
              m.Track(id: name, source: 'local', name: name, duration: 60000),
            ),
        ]
        ..index = 0
        ..playing = false
        ..lines = const [
          LyricLine('AB', 'Translation', 1000, 2000, 2000, [
            LyricWordSpan('A', 1000, 1500),
            LyricWordSpan('B', 1500, 2000),
          ]),
          LyricLine('Next', '', 8000, 9000, 9000),
        ]
        ..position = 0;
      addTearDown(app.dispose);
      final overlay = _Overlay(app)..attach();
      addTearDown(overlay.dispose);
      overlay.showProgress = false;
      await overlay.setVisible(true);
      expect(frame['primary'], 'First');
      app.position = 1.25;
      expect(frame['primary'], 'AB');
      app.position = 2;
      expect(app.lyricIndex, -1);
      expect(frame['primary'], 'AB');
      expect(frame['translation'], 'Translation');
      if (!Platform.isMacOS) {
        expect(frame['wordFracs'], [1.0, 1.0]);
        expect(frame['karaokeProgress'], 1.0);
      }
      app.position = 5;
      final settled = sends;
      app.position = 7.99;
      if (!Platform.isMacOS) expect(sends, settled);
      app.position = 8;
      expect(frame['primary'], 'Next');
      expect(frame['translation'], isEmpty);
      app.position = 12;
      expect(frame['primary'], 'Next');
      app.position = 5;
      expect(frame['primary'], 'AB');
      expect(frame['translation'], 'Translation');
      app.position = 0;
      expect(frame['primary'], 'First');
      app.position = 5;
      app.update(() {
        app.index = 1;
        app.lines = const [];
      });
      expect(frame['primary'], 'Instrumental');
      expect(frame['translation'], isEmpty);
    },
  );

  test(
    'Windows karaoke refreshes identical refrains on track or timing changes',
    () async {
      const channel = MethodChannel('sonara/desktop_lyrics');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final sent = <Map<Object?, Object?>>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'update') {
          sent.add(call.arguments as Map<Object?, Object?>);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final saved = AppState.readExtPref('desktopLyrics');
      AppState.saveExtPref('desktopLyrics', null);
      addTearDown(() => AppState.saveExtPref('desktopLyrics', saved));

      Track track(String id) => Track.of(
        m.Track(id: id, source: 'local', name: 'Same title', duration: 120000),
      );
      LyricLine refrain(int split) => LyricLine('AB', '', 0, null, 1000, [
        LyricWordSpan('A', 0, split),
        LyricWordSpan('B', split, 1000),
      ]);
      final app = _LyricsApp()
        ..clearQueue()
        ..queue = [track('one'), track('two')]
        ..index = 0
        ..playing = false
        ..simulateKaraokeLrc = false
        ..karaokeWordFloat = true
        ..karaokeGlowEnabled = true
        ..lines = [refrain(500)]
        ..position = 0.25;
      addTearDown(app.dispose);
      final overlay = _Overlay(app)..attach();
      addTearDown(overlay.dispose);
      await overlay.setVisible(true);
      expect(sent.last['wordTexts'], ['A', 'B']);
      expect(sent.last['wordFracs'], [0.5, 0.0]);
      expect(sent.last['karaokeProgress'], 0.25);
      expect((sent.last['wordLifts'] as List).first, lessThan(0));
      expect((sent.last['wordGlows'] as List).first, greaterThan(0));
      sent.clear();
      app.update(() {});
      expect(sent, isEmpty);

      app.update(() {
        app.index = 1;
        app.lines = [refrain(250)];
      });
      expect(sent.single['wordFracs'], [1.0, 0.0]);
      app.update(() => app.lines = [refrain(750)]);
      expect(sent.last['wordFracs'], [1 / 3, 0.0]);
      app.update(() {
        app.lines.single.words[0] = const LyricWordSpan('A', 0, 1000);
      });
      expect(sent.last['wordFracs'], [0.25, 0.0]);

      app.position = 0.875;
      expect(sent.last['wordFracs'], [0.875, 0.5]);
      app.position = 0.25;
      expect(sent.last['wordFracs'], [0.25, 0.0]);
      app.update(() => app.lines = const [LyricLine('AB', '', 0, null, 1000)]);
      expect(sent.last.containsKey('wordTexts'), isFalse);
      expect(sent.last['karaokeProgress'], -1.0);
      app.update(() => app.simulateKaraokeLrc = true);
      expect(sent.last['wordTexts'], ['AB']);
      expect(sent.last['karaokeProgress'], 0.25);
    },
    skip: Platform.isMacOS,
  );

  test(
    'desktop lyrics follows UI, lyric and CJK choices while open or hidden',
    () async {
      const channel = MethodChannel('sonara/desktop_lyrics');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final configurations = <Map<Object?, Object?>>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'configure') {
          configurations.add(call.arguments as Map<Object?, Object?>);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final originalTheme = activeTheme;
      addTearDown(() => activeTheme = originalTheme);
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      final engine = app.themeEngine;
      final overlay = _Overlay(app)..attach();
      addTearDown(overlay.dispose);
      await overlay.setVisible(true);

      await engine.setCustomFont(forLyrics: false, family: 'Georgia');
      await engine.setCustomFont(
        forLyrics: false,
        forCjk: true,
        family: 'SimSun',
      );
      expect(configurations.last['fontFamily'], 'Georgia');
      expect(configurations.last['cjkFontFamily'], 'SimSun');
      expect(configurations.last['fontPath'], isEmpty);
      await engine.setCustomFont(forLyrics: true, family: 'Arial');
      await engine.setCustomFont(
        forLyrics: true,
        forCjk: true,
        family: 'KaiTi',
      );
      expect(configurations.last['fontFamily'], 'Arial');
      expect(configurations.last['cjkFontFamily'], 'KaiTi');

      await overlay.setVisible(false);
      final count = configurations.length;
      await engine.setCustomFont(forLyrics: true, forCjk: true);
      await engine.setCustomFont(forLyrics: true);
      expect(configurations, hasLength(count));
      await overlay.setVisible(true);
      expect(configurations.last['fontFamily'], 'Georgia');
      expect(configurations.last['cjkFontFamily'], 'SimSun');
      await engine.resetToDefault();
      for (final field in [
        'fontFamily',
        'fontPath',
        'cjkFontFamily',
        'cjkFontPath',
      ]) {
        expect(configurations.last[field], isEmpty);
      }
    },
  );

  test(
    'imported files follow their own slot, and reset clears native paths',
    () async {
      final originalTheme = activeTheme;
      addTearDown(() => activeTheme = originalTheme);
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      final engine = app.themeEngine;
      final source = File('assets/fonts/Archivo-400.ttf');
      expect(
        await engine.setCustomFont(forLyrics: false, filePath: source.path),
        isTrue,
      );
      final ui = engine.desktopLyricsFont(cjk: false);
      expect(ui.path, isNot(source.path));
      expect(File(ui.path).existsSync(), isTrue);
      expect(ui.family, activeTheme.uiFontFamily);
      expect(engine.desktopLyricsFont(cjk: true).path, isEmpty);
      expect(
        await engine.setCustomFont(
          forLyrics: true,
          forCjk: true,
          filePath: source.path,
        ),
        isTrue,
      );
      final cjk = engine.desktopLyricsFont(cjk: true);
      expect(cjk.path, isNot(ui.path));
      expect(File(cjk.path).existsSync(), isTrue);
      expect(cjk.family, activeTheme.lyricsCjkFontFamily);
      await engine.setCustomFont(
        forLyrics: true,
        filePath: 'assets/fonts/Archivo-700.ttf',
      );
      final lyrics = engine.desktopLyricsFont(cjk: false);
      expect(lyrics.family, activeTheme.lyricsFontFamily);
      expect(lyrics.path, isNot(ui.path));
      expect(File(lyrics.path).existsSync(), isTrue);
      await engine.setCustomFont(forLyrics: true);
      expect(engine.desktopLyricsFont(cjk: false), ui);
      await engine.setCustomFont(
        forLyrics: true,
        forCjk: true,
        family: 'KaiTi',
      );
      expect(engine.desktopLyricsFont(cjk: true), (family: 'KaiTi', path: ''));
      await engine.resetToDefault();
      expect(engine.desktopLyricsFont(cjk: false).path, isEmpty);
    },
  );

  test('a locked window accepts an independent face, including CJK, and restores it', () async {
    const channel = MethodChannel('sonara/desktop_lyrics');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final sent = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'configure') {
        sent.add(call.arguments as Map<Object?, Object?>);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final saved = AppState.readExtPref('desktopLyrics');
    AppState.saveExtPref('desktopLyrics', null);
    addTearDown(() => AppState.saveExtPref('desktopLyrics', saved));
    final theme = activeTheme;
    addTearDown(() => activeTheme = theme);
    final app = AppState()..clearQueue();
    addTearDown(app.dispose);
    final engine = app.themeEngine;
    await engine.setCustomFont(forLyrics: true, family: 'Georgia');
    await engine.setCustomFont(forLyrics: true, forCjk: true, family: 'KaiTi');
    final overlay = _Overlay(app)..attach();
    await overlay.setVisible(true);
    await overlay.setLocked(true);
    await overlay.setOverlayFont(family: 'SimSun');
    expect(overlay.locked, isTrue);
    expect(sent.last['fontFamily'], 'SimSun');
    expect(sent.last['cjkFontFamily'], 'SimSun');
    expect(sent.last['fontPath'], isEmpty);
    expect(sent.last['cjkFontPath'], isEmpty);
    expect(engine.prefs.customLyricsFontFamily, 'Georgia');
    expect(engine.prefs.customLyricsCjkFontFamily, 'KaiTi');
    await engine.setCustomFont(forLyrics: true, forCjk: true, family: 'SimHei');
    expect(sent.last['cjkFontFamily'], 'SimSun');
    overlay.dispose();
    final again = _Overlay(app)..attach();
    addTearDown(again.dispose);
    await again.setVisible(true);
    expect(again.overlayFontFamily, 'SimSun');
    expect(sent.last['cjkFontFamily'], 'SimSun');
    await again.setOverlayFont();
    expect(sent.last['fontFamily'], 'Georgia');
    expect(sent.last['cjkFontFamily'], 'SimHei');
    expect(
      (AppState.readExtPref('desktopLyrics') as Map).containsKey(
        'fontOverride',
      ),
      isFalse,
    );
  });

  test(
    'overlay imports keep a private copy and a failed import preserves it',
    () async {
      final saved = AppState.readExtPref('desktopLyrics');
      AppState.saveExtPref('desktopLyrics', null);
      addTearDown(() => AppState.saveExtPref('desktopLyrics', saved));
      const channel = MethodChannel('sonara/desktop_lyrics');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final sent = <Map<Object?, Object?>>[];
      var accepted = true;
      final probes = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'canLoadFontFile') {
          probes.add(call.arguments as String);
          return accepted;
        }
        if (call.method == 'configure') {
          sent.add(call.arguments as Map<Object?, Object?>);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      final overlay = _Overlay(app)..attach();
      final original = File('assets/fonts/Archivo-400.ttf');
      expect(await overlay.setOverlayFont(filePath: original.path), isTrue);
      final file = File(sent.last['fontPath'] as String);
      expect(file.path, isNot(original.path));
      expect(app.themeEngine.ownsOverlayFont(file.path), isTrue);
      expect(file.existsSync(), isTrue);
      expect(sent.last['cjkFontPath'], file.path);
      expect(overlay.overlayFontName, 'Archivo-400.ttf');
      final alias = overlay.overlayFontFamily;
      expect(probes.single, file.path);
      accepted = false;
      expect(
        await overlay.setOverlayFont(filePath: 'assets/fonts/Archivo-700.ttf'),
        isFalse,
      );
      expect(probes, hasLength(2));
      expect(File(probes.last).existsSync(), isFalse);
      expect(file.existsSync(), isTrue);
      expect(sent.last['fontPath'], file.path);
      expect(await overlay.setOverlayFont(filePath: 'missing.otf'), isFalse);
      expect(probes, hasLength(2));
      expect(overlay.overlayFontFamily, alias);
      accepted = true;
      overlay.dispose();
      final restored = _Overlay(app)..attach();
      addTearDown(restored.dispose);
      await restored.setVisible(true);
      expect(sent.last['fontPath'], file.path);
      expect(sent.last['cjkFontPath'], file.path);
      expect(restored.overlayFontName, 'Archivo-400.ttf');
      await restored.resetThemeOverrides();
      expect(restored.overlayFontFamily, isNull);
      expect(file.existsSync(), isFalse);
      expect(original.existsSync(), isTrue);
      expect(app.themeEngine.ownsOverlayFont(original.path), isFalse);
    },
  );

  test(
    'a delayed file import cannot replace a newer system selection',
    () async {
      final saved = AppState.readExtPref('desktopLyrics');
      AppState.saveExtPref('desktopLyrics', null);
      addTearDown(() => AppState.saveExtPref('desktopLyrics', saved));
      const channel = MethodChannel('sonara/desktop_lyrics');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final started = Completer<String>();
      final decision = Completer<bool>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'canLoadFontFile') {
          started.complete(call.arguments as String);
          return decision.future;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      final overlay = _Overlay(app)..attach();
      addTearDown(overlay.dispose);
      final pending = overlay.setOverlayFont(
        filePath: 'assets/fonts/Archivo-400.ttf',
      );
      final copy = File(await started.future);
      expect(copy.existsSync(), isTrue);
      expect(await overlay.setOverlayFont(family: 'SimSun'), isTrue);
      decision.complete(true);
      expect(await pending, isFalse);
      expect(overlay.overlayFontFamily, 'SimSun');
      expect(copy.existsSync(), isFalse);
    },
  );

  test('a removed Windows font returns to the lyric font on restore', () async {
    final saved = AppState.readExtPref('desktopLyrics');
    AppState.saveExtPref('desktopLyrics', {
      'fontOverride': {
        'family': 'RemovedFont',
        'path': '',
        'name': 'RemovedFont',
      },
    });
    addTearDown(() => AppState.saveExtPref('desktopLyrics', saved));
    const channel = MethodChannel('sonara/desktop_lyrics');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final applied = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'availableFontFamilies') {
        expect(call.arguments, ['RemovedFont']);
        return <String>[];
      }
      if (call.method == 'configure') {
        applied.add(call.arguments as Map<Object?, Object?>);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final app = AppState()..clearQueue();
    addTearDown(app.dispose);
    final overlay = _Overlay(app);
    addTearDown(overlay.dispose);
    final restored = Completer<void>();
    overlay.addListener(() {
      if (overlay.overlayFontFamily == null && !restored.isCompleted) {
        restored.complete();
      }
    });
    overlay.attach();
    await restored.future.timeout(const Duration(seconds: 3));
    expect(applied.last['fontFamily'], isNot('RemovedFont'));
    expect(applied.last['cjkFontFamily'], isNot('RemovedFont'));
    expect(
      (AppState.readExtPref('desktopLyrics') as Map).containsKey(
        'fontOverride',
      ),
      isFalse,
    );
  });

  test(
    'a rejected native update preserves the working overlay file and selection',
    () async {
      final saved = AppState.readExtPref('desktopLyrics');
      AppState.saveExtPref('desktopLyrics', null);
      addTearDown(() => AppState.saveExtPref('desktopLyrics', saved));
      const channel = MethodChannel('sonara/desktop_lyrics');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var fail = false;
      final copies = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'canLoadFontFile') {
          copies.add(call.arguments as String);
          return true;
        }
        if (call.method == 'configure' && fail) {
          throw PlatformException(code: 'not_ready');
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      final overlay = _Overlay(app)..attach();
      addTearDown(overlay.dispose);
      expect(
        await overlay.setOverlayFont(filePath: 'assets/fonts/Archivo-400.ttf'),
        isTrue,
      );
      final alias = overlay.overlayFontFamily;
      fail = true;
      expect(
        await overlay.setOverlayFont(filePath: 'assets/fonts/Archivo-700.ttf'),
        isFalse,
      );
      expect(await overlay.setOverlayFont(family: 'KaiTi'), isFalse);
      expect(overlay.overlayFontFamily, alias);
      final stored =
          (AppState.readExtPref('desktopLyrics') as Map)['fontOverride'] as Map;
      expect(stored['family'], alias);
      expect(stored['path'], copies.first);
      expect(File(copies.first).existsSync(), isTrue);
      expect(File(copies.last).existsSync(), isFalse);
      fail = false;
      expect(await overlay.setOverlayFont(), isTrue);
      expect(File(copies.first).existsSync(), isFalse);
    },
  );

  test(
    'late native replies cannot undo the last selection or style change',
    () async {
      final saved = AppState.readExtPref('desktopLyrics');
      AppState.saveExtPref('desktopLyrics', null);
      addTearDown(() => AppState.saveExtPref('desktopLyrics', saved));
      const channel = MethodChannel('sonara/desktop_lyrics');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final configs = <Map<Object?, Object?>>[];
      final first = Completer<void>();
      final second = Completer<void>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'configure') return null;
        final payload = call.arguments as Map<Object?, Object?>;
        configs.add(payload);
        if (payload['fontFamily'] == 'KaiTi') await first.future;
        if (payload['fontFamily'] == 'SimSun') await second.future;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      final overlay = _Overlay(app)..attach();
      addTearDown(overlay.dispose);
      final a = overlay.setOverlayFont(family: 'KaiTi');
      final b = overlay.setOverlayFont(family: 'SimSun');
      first.complete();
      expect(await a, isFalse);
      expect(configs.last['fontFamily'], 'SimSun');
      await overlay.setFontSize(32);
      second.complete();
      expect(await b, isTrue);
      expect(overlay.overlayFontFamily, 'SimSun');
      expect(configs.last['fontSize'], 32);
      expect(configs.last['fontFamily'], 'SimSun');
      expect(configs.last['cjkFontFamily'], 'SimSun');
    },
  );

  test('an explicit lyric choice overrides a fallback lyric family', () {
    final originalTheme = activeTheme;
    addTearDown(() => activeTheme = originalTheme);
    final app = AppState();
    addTearDown(app.dispose);
    final engine = app.themeEngine;
    activeTheme = const ActiveThemeStyle(lyricsFontFamily: 'Arial');
    expect(engine.desktopLyricsFont(cjk: false).family, 'Arial');
    engine.prefs = engine.prefs.copyWith(customLyricsFontFamily: 'SimSun');
    expect(engine.desktopLyricsFont(cjk: false).family, 'SimSun');
  });

  test('classic text alignment persists, syncs, and resets cleanly', () async {
    const channel = MethodChannel('sonara/desktop_lyrics');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final sent = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'configure') {
        sent.add(call.arguments as Map<Object?, Object?>);
      } else if (call.method == 'installedFontFamilies') {
        return <String>['Microsoft YaHei', 'Noto Sans SC'];
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final saved = AppState.readExtPref('desktopLyrics');
    AppState.saveExtPref('desktopLyrics', null);
    addTearDown(() => AppState.saveExtPref('desktopLyrics', saved));

    final app = AppState()..clearQueue();
    addTearDown(app.dispose);
    final overlay = _Overlay(app)..attach();
    expect(overlay.textAlign, 'center');
    expect(await overlay.installedOverlayFonts(), [
      'Microsoft YaHei',
      'Noto Sans SC',
    ]);

    await overlay.setTextAlign('left');
    expect(overlay.textAlign, 'left');
    expect(sent.last['textAlign'], 'left');

    await overlay.setTextAlign('right');
    expect(overlay.textAlign, 'right');
    expect(sent.last['textAlign'], 'right');

    overlay.dispose();
    final restored = _Overlay(app)..attach();
    addTearDown(restored.dispose);
    expect(restored.textAlign, 'right');

    await restored.resetThemeOverrides();
    expect(restored.textAlign, 'center');
    expect(sent.last['textAlign'], 'center');
  });

  test('banner opens before artwork and follows rapid skips with the main view paused', () async {
    const channel = MethodChannel('sonara/desktop_lyrics');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final events = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'triggerBanner') {
        final args = call.arguments as Map;
        events.add('${args['title']} clear=${args['clearCover']}');
      } else if (call.method == 'setBannerCover') {
        events.add('artwork');
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final saved = AppState.readExtPref('desktopLyrics');
    AppState.saveExtPref('desktopLyrics', null);
    addTearDown(() => AppState.saveExtPref('desktopLyrics', saved));

    Track track(String name, String image) =>
        Track.of(m.Track(id: name, source: 'local', name: name))
            .copy(cover: image);
    final cover = File('assets/app_icon.png').absolute.uri.toString();
    final app = AppState()
      ..clearQueue()
      ..queue = [
        track('Preview', cover),
        track('Same album', cover),
        track('Skipped', 'assets/app_icons/1.png'),
        track('No cover', ''),
      ]
      ..index = 0;
    addTearDown(app.dispose);
    final overlay = _Overlay(app)..attach();
    addTearDown(overlay.dispose);
    await overlay.previewTrackBanner();
    expect(events, ['Preview clear=true', 'artwork']);

    await overlay.setTrackBannerEnabled(true);
    appRenderPause.setWindowHidden(true);
    addTearDown(() => appRenderPause.setWindowHidden(false));
    events.clear();
    for (var i = 1; i < app.queue.length; ++i) {
      app.update(() => app.index = i);
    }
    await pumpEventQueue();
    expect(events, [
      'Same album clear=false',
      'Skipped clear=true',
      'No cover clear=true',
    ]);
  });

  test(
    'banner appearance updates previews in place, persists and resets',
    () async {
      const channel = MethodChannel('sonara/desktop_lyrics');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final configs = <Map<Object?, Object?>>[];
      var triggers = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'configureBanner') {
          configs.add(call.arguments as Map<Object?, Object?>);
        } else if (call.method == 'triggerBanner') {
          triggers++;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final saved = AppState.readExtPref('desktopLyrics');
      AppState.saveExtPref('desktopLyrics', {'trackBannerDurationSec': 6});
      addTearDown(() => AppState.saveExtPref('desktopLyrics', saved));
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);

      Object appearance() => (
        configs.last['coverRadius'],
        configs.last['panelRadius'],
        configs.last['panelOpacity'],
        configs.last['shadowOpacity'],
      );
      const defaults = (0.0, 7.0, 0.2, 1.0);
      final overlay = _Overlay(app)..attach();
      await overlay.previewTrackBanner();
      expect(appearance(), defaults);
      await overlay.setTrackBannerAppearance(
        coverRadius: 15,
        panelRadius: 12,
        panelOpacity: 0.65,
        shadowOpacity: 0.4,
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final savedStyle = AppState.readExtPref('desktopLyrics') as Map;
      expect(savedStyle['trackBannerPanelOpacity'], 0.65);
      // Disposing during a drag must still flush the last value.
      await overlay.setTrackBannerAppearance(panelOpacity: 0);
      expect(appearance(), (15.0, 12.0, 0.0, 0.4));
      expect(triggers, 1);
      expect(configs.last['enabled'], isFalse);
      overlay.dispose();

      final restored = _Overlay(app)..attach();
      addTearDown(restored.dispose);
      await restored.previewTrackBanner();
      expect(appearance(), (15.0, 12.0, 0.0, 0.4));
      await restored.setTrackBannerAppearance(
        coverRadius: 70,
        panelRadius: 100,
        panelOpacity: 1.5,
        shadowOpacity: -1,
      );
      expect(appearance(), (47.0, 42.0, 1.0, 0.0));
      final count = configs.length;
      await restored.setTrackBannerAppearance(
        coverRadius: double.nan,
        panelOpacity: double.infinity,
        shadowOpacity: 0,
      );
      expect(configs, hasLength(count));
      await restored.resetTrackBannerAppearance();
      expect(appearance(), defaults);
      expect(configs.last['durationSec'], 6.0);
      expect(triggers, 2);
      final prefs = AppState.readExtPref('desktopLyrics') as Map;
      expect(prefs['trackBannerCoverRadius'], 0.0);
      expect(prefs['trackBannerPanelRadius'], 7.0);
      expect(prefs['trackBannerPanelOpacity'], 0.2);
      expect(prefs['trackBannerShadowOpacity'], 1.0);
    },
  );

  test('invalid stored banner values fall back or clamp independently', () {
    final saved = AppState.readExtPref('desktopLyrics');
    AppState.saveExtPref('desktopLyrics', {
      'trackBannerCoverRadius': -10,
      'trackBannerPanelRadius': 'oops',
      'trackBannerPanelOpacity': 2,
      'trackBannerShadowOpacity': 0.5,
    });
    addTearDown(() => AppState.saveExtPref('desktopLyrics', saved));
    final app = AppState()..clearQueue();
    addTearDown(app.dispose);
    final overlay = _Overlay(app)..attach();
    addTearDown(overlay.dispose);
    expect(overlay.trackBannerCoverRadius, 0);
    expect(overlay.trackBannerPanelRadius, 7);
    expect(overlay.trackBannerPanelOpacity, 1);
    expect(overlay.trackBannerShadowOpacity, 0.5);
  });

  test(
    'track change banner triggers on track change, previews, and persists',
    () async {
      const channel = MethodChannel('sonara/desktop_lyrics');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final bannerConfigs = <Map<Object?, Object?>>[];
      final triggers = <Map<Object?, Object?>>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'configureBanner') {
          bannerConfigs.add(call.arguments as Map<Object?, Object?>);
        } else if (call.method == 'triggerBanner') {
          triggers.add(call.arguments as Map<Object?, Object?>);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final saved = AppState.readExtPref('desktopLyrics');
      AppState.saveExtPref('desktopLyrics', null);
      addTearDown(() => AppState.saveExtPref('desktopLyrics', saved));

      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      final overlay = _Overlay(app)..attach();

      // Preview works even with an empty queue and banner disabled.
      await overlay.previewTrackBanner();
      expect(triggers.last['preview'], isTrue);
      expect(triggers.last['title'], 'Horizon Pulse');
      expect(triggers.last['artist'], 'Sonara Radio');

      await overlay.setTrackBannerEnabled(true);
      await overlay.setTrackBannerDurationSec(6.5);
      await overlay.setTrackBannerAlwaysShow(true);
      await overlay.setTrackBannerShowTitle(true);
      await overlay.setTrackBannerShowArtist(false);
      expect(bannerConfigs.last['enabled'], isTrue);
      expect(bannerConfigs.last['durationSec'], 6.5);
      expect(bannerConfigs.last['alwaysShow'], isTrue);
      expect(bannerConfigs.last['showTitle'], isTrue);
      expect(bannerConfigs.last['showArtist'], isFalse);

      // Changing track triggers banner even when lyrics overlay is hidden.
      expect(overlay.visible, isFalse);
      app.update(() {
        app.queue = [
          Track.of(
            const m.Track(
              id: 'sunset-1',
              source: 'local',
              name: 'Sunset Drive',
              artists: [m.Artist(id: 'a1', name: 'Horizon FM')],
              duration: 210000,
            ),
          ),
        ];
        app.index = 0;
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(triggers.last['title'], 'Sunset Drive');
      expect(triggers.last['artist'], 'Horizon FM');
      expect(triggers.last['preview'], isFalse);

      overlay.dispose();
      final restored = _Overlay(app)..attach();
      addTearDown(restored.dispose);
      expect(restored.trackBannerEnabled, isTrue);
      expect(restored.trackBannerDurationSec, 6.5);
      expect(restored.trackBannerAlwaysShow, isTrue);
      expect(restored.trackBannerShowArtist, isFalse);
    },
  );
}
