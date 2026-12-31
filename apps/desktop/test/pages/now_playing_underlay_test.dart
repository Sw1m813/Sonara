import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/ext_settings_widgets.dart';
import 'package:sonara/extensions/theme_controller.dart';
import 'package:sonara/pages/now_playing.dart';
import 'package:sonara/shell.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';

import 'pages_smoke_test.dart' show appFor, prepareEnv;
import '../helpers/fakes.dart';

void main() {
  late AppState app;

  setUpAll(prepareEnv);

  setUp(() {
    app = AppState();
    app.clearQueue();
  });
  tearDown(() => app.dispose());

  Future<void> boot(WidgetTester t) async {
    setTestViewport(t, 1280, 800);
    await t.pumpWidget(appFor(app));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Visibility underlayVisibility(WidgetTester t) => t.widget<Visibility>(
    find.byKey(const Key('now-playing-underlay'), skipOffstage: false),
  );

  testWidgets(
    'Mac title bar changes move controls without recropping the wallpaper',
    (t) async {
      t.view.physicalSize = const Size(1280, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      const channel = MethodChannel('yesplaymusic/window');
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async => 0);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final previous = activeTheme;
      addTearDown(() {
        activeTheme = previous;
        app.applyTheme();
      });

      // Alternating bands expose even a small change in BoxFit.cover.
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      for (var y = 0; y < 80; y++) {
        canvas.drawRect(
          Rect.fromLTWH(0, y.toDouble(), 128, 1),
          Paint()
            ..color = Color.fromARGB(
              255,
              y * 3,
              255 - y * 3,
              y.isEven ? 0 : 255,
            ),
        );
      }
      final picture = recorder.endRecording();
      final wallpaper = picture.toImageSync(128, 80);
      final png = await t.runAsync(
        () => wallpaper.toByteData(format: ui.ImageByteFormat.png),
      );
      picture.dispose();
      wallpaper.dispose();
      final bytes = png!.buffer.asUint8List();
      final tempDir = await t.runAsync(
        () => Directory.systemTemp.createTemp('sonara_underlay_'),
      );
      final wallpaperFile = File('${tempDir!.path}/wallpaper.png');
      await t.runAsync(() => wallpaperFile.writeAsBytes(bytes));
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      // Start file I/O in the real async zone. If Shell requests the file
      // first, precacheImage waits on a pending load tied to the fake clock.
      await t.pumpWidget(const SizedBox.shrink());
      final context = t.element(find.byType(SizedBox));
      await t.runAsync(
        () => precacheImage(
          FileImage(wallpaperFile),
          context,
        ).timeout(const Duration(seconds: 15)),
      );
      activeTheme = ActiveThemeStyle(
        isDefault: false,
        backgroundImagePath: wallpaperFile.path,
        backgroundDim: 0,
      );
      app.themeEngine.prefs = const ThemeEnginePrefs(glassMode: GlassMode.off);
      final key = GlobalKey();
      await t.pumpWidget(
        appFor(
          app,
          child: RepaintBoundary(key: key, child: const Shell()),
        ),
      );
      await t.pumpAndSettle();

      Future<List<int>> column() async {
        final root =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = root.toImageSync();
        final data = await t.runAsync(
          () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        image.dispose();
        return [
          for (var y = 0; y < 56; y++) data!.getUint32((1280 * y + 640) * 4),
        ];
      }

      final reference = await column();
      expect(reference.toSet().length, greaterThan(8));
      final rail = find.byType(Rail);
      final top = t.getTopLeft(rail).dy;
      for (final height in [32, 44, 0]) {
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall('titlebarHeight', height)),
          (_) {},
        );
        await t.pumpAndSettle();
        expect(t.getTopLeft(rail).dy, top + height);
        expect(await column(), reference, reason: 'title bar height $height');
        expect(find.byType(ThemeBackdropLayer), findsOneWidget);
      }
    },
    skip: !Platform.isMacOS,
  );

  testWidgets(
    'title bar changes invalidate a covered page without a window resize',
    (t) async {
      const channel = MethodChannel('yesplaymusic/window');
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async => 0);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      app.themeEngine.prefs = const ThemeEnginePrefs(
        glassMode: GlassMode.standard,
      );
      await boot(t);
      final top = t.getTopLeft(find.byType(Rail)).dy;
      final controller = t
          .widget<SnapshotWidget>(find.byType(SnapshotWidget))
          .controller;
      app.openNowPlaying();
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 500));
      expect(controller.allowSnapshotting, isTrue);
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('titlebarHeight', 44)),
        (_) {},
      );
      await t.pump();
      expect(controller.allowSnapshotting, isFalse);
      app.closeNowPlaying();
      await pumpFrames(t);
      expect(t.getTopLeft(find.byType(Rail)).dy, top + 44);
    },
    skip: !Platform.isMacOS,
  );

  testWidgets(
    'stationary player releases the retained background on invalidation',
    (t) async {
      app.themeEngine.prefs = const ThemeEnginePrefs(
        glassMode: GlassMode.ultra,
      );
      app.queue = [fakeTrack('first')];
      addTearDown(() => appRenderPause.setWindowHidden(false));
      await boot(t);
      final controller = t
          .widget<SnapshotWidget>(find.byType(SnapshotWidget))
          .controller;
      Future<void> show() async {
        app.openNowPlaying();
        await t.pump();
        await t.pump(const Duration(milliseconds: 100));
        await t.pump(const Duration(milliseconds: 500));
        expect(controller.allowSnapshotting, isTrue);
      }

      Future<void> close() async {
        app.closeNowPlaying();
        await t.pump();
        await t.pump(const Duration(milliseconds: 500));
        expect(controller.allowSnapshotting, isFalse);
      }

      await show();
      app.update(() => app.queue = [fakeTrack('next')]);
      await t.pump();
      expect(controller.allowSnapshotting, isFalse);
      await close();
      await show();
      appRenderPause.setWindowHidden(true);
      expect(controller.allowSnapshotting, isFalse);
      appRenderPause.setWindowHidden(false);
      await close();
      await show();
      t.binding.handleMemoryPressure();
      expect(controller.allowSnapshotting, isFalse);
      await close();
    },
    skip: !Platform.isWindows,
  );

  testWidgets(
    'the page image excludes live progress and expires on a track change',
    (t) async {
      app.themeEngine.prefs = const ThemeEnginePrefs(
        glassMode: GlassMode.ultra,
      );
      app.queue = [fakeTrack('live')];
      app.playing = true;
      await boot(t);
      final controller = t
          .widget<SnapshotWidget>(find.byType(SnapshotWidget))
          .controller;
      expect(
        find.descendant(
          of: find.byType(SnapshotWidget),
          matching: find.byType(MiniPlayer),
        ),
        findsNothing,
      );
      app.openNowPlaying();
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(controller.allowSnapshotting, isTrue);
      app.position = 45;
      app.closeNowPlaying();
      await t.pump();
      await t.pump(const Duration(milliseconds: 75));
      expect(controller.allowSnapshotting, isTrue);
      expect(underlayVisibility(t).visible, isTrue);
      app.position = 46;
      await t.pump(const Duration(milliseconds: 400));
      expect(controller.allowSnapshotting, isFalse);
      app.update(() => app.playing = false);
      app.openNowPlaying();
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(controller.allowSnapshotting, isTrue);
      app.update(() => app.queue = [fakeTrack('changed')]);
      await t.pump();
      app.closeNowPlaying();
      await t.pump();
      await t.pump(const Duration(milliseconds: 75));
      expect(controller.allowSnapshotting, isFalse);
      await t.pump(const Duration(milliseconds: 400));
      await t.runAsync(app.flushPlayerState);
    },
    skip: !Platform.isWindows,
  );

  testWidgets(
    'underlay stays live during transitions and is culled only when fully open',
    (t) async {
      await boot(t);
      expect(underlayVisibility(t).visible, isTrue);
      final miniPlayerState = t.state(
        find.byType(MiniPlayer, skipOffstage: false),
      );

      app.openNowPlaying();
      await t.pump();
      expect(underlayVisibility(t).visible, isTrue);

      await t.pump(const Duration(milliseconds: 280));
      expect(underlayVisibility(t).visible, isTrue);
      expect(find.byType(NowPlayingPage), findsOneWidget);

      await t.pump(const Duration(milliseconds: 320));
      expect(underlayVisibility(t).visible, isFalse);
      expect(
        identical(
          miniPlayerState,
          t.state(find.byType(MiniPlayer, skipOffstage: false)),
        ),
        isTrue,
      );

      app.closeNowPlaying();
      await t.pump();
      expect(underlayVisibility(t).visible, isTrue);

      await t.pump(const Duration(milliseconds: 210));
      expect(underlayVisibility(t).visible, isTrue);

      await t.pump(const Duration(milliseconds: 260));
      expect(underlayVisibility(t).visible, isTrue);
      expect(find.byType(NowPlayingPage), findsNothing);
      expect(
        identical(
          miniPlayerState,
          t.state(find.byType(MiniPlayer, skipOffstage: false)),
        ),
        isTrue,
      );
      expect(t.takeException(), isNull);
    },
  );
}
