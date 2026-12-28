import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart' show Track;
import 'package:sonara/extensions/desktop_lyrics_controller.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

class _Overlay extends DesktopLyricsController {
  _Overlay(super.app);

  @override
  bool get supported => true;

  @override
  bool get supportsFontOverride => true;

  @override
  bool get supportsTrackBanner => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  test('an explicit lyric choice overrides a floating theme family', () {
    final originalTheme = activeTheme;
    addTearDown(() => activeTheme = originalTheme);
    final app = AppState();
    addTearDown(app.dispose);
    final engine = app.themeEngine;
    activeTheme = const ActiveThemeStyle(
      desktopLyricsTheme: DesktopLyricsThemeConfig(fontFamily: 'Georgia'),
      lyricsFontFamily: 'Arial',
    );
    expect(engine.desktopLyricsFont(cjk: false).family, 'Georgia');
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
