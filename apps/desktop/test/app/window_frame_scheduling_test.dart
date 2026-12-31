import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/liquid_glass.dart';
import 'package:sonara/binding.dart';
import 'package:sonara/data.dart' show LyricLine;
import 'package:sonara/extensions/theme_controller.dart';
import 'package:sonara/media_session.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart' show appRenderPause;
import 'package:sonara/ui.dart' show Cover;
import 'package:sonara/ui/frame_clock.dart';

import '../helpers/fakes.dart';
import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

class _WindowBinding extends AutomatedTestWidgetsFlutterBinding
    with WindowFrameScheduling {
  bool firstFrameReady = true;
  int drawnFrames = 0;

  @override
  bool get firstFrameRasterized => firstFrameReady;

  @override
  void handleDrawFrame() {
    drawnFrames++;
    super.handleDrawFrame();
  }
}

class _TrayLyricsApp extends AppState {
  _TrayLyricsApp(this.lyricLines);

  @override
  final List<LyricLine> lyricLines;
}

void main() {
  final binding = _WindowBinding();
  setUpAll(prepareEnv);
  tearDown(() {
    binding.firstFrameReady = true;
    binding.setMainWindowPaused(false);
  });

  testWidgets(
    'a tray launch allows the first frame and native resize requests',
    (tester) async {
      binding.firstFrameReady = false;
      await tester.pumpWidget(const SizedBox());
      binding.setMainWindowPaused(true);
      expect(binding.framesEnabled, isTrue);
      await tester.pump();
      binding.firstFrameReady = true;
      expect(binding.framesEnabled, isFalse);
      expect(binding.sendFramesToEngine, isTrue);
      binding.scheduleForcedFrame();
      expect(binding.hasScheduledFrame, isTrue);
      await tester.pump();
      expect(binding.hasScheduledFrame, isFalse);
      binding.setMainWindowPaused(false);
      expect(binding.framesEnabled, isTrue);
      await tester.pump();
    },
  );

  testWidgets(
    'an inactive tray window coalesces cover updates without muting playback',
    (tester) async {
      final pause = RenderPause();
      final track = ValueNotifier(0);
      addTearDown(pause.dispose);
      addTearDown(track.dispose);
      pause.addListener(() => binding.setMainWindowPaused(pause.value));
      var playbackEvents = 0;
      track.addListener(() => playbackEvents++);
      final builds = <int>[];
      await tester.pumpWidget(
        ValueListenableBuilder<int>(
          valueListenable: track,
          builder: (_, id, _) {
            builds.add(id);
            return AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              child: SizedBox(key: ValueKey(id)),
            );
          },
        ),
      );
      pause.lifecycle(AppLifecycleState.inactive);
      expect(binding.framesEnabled, isTrue);
      pause.setWindowHidden(true);
      await tester.pump();
      final before = builds.length;
      for (var i = 1; i <= 12; i++) {
        track.value = i;
        expect(binding.hasScheduledFrame, isFalse);
        await tester.pump(const Duration(seconds: 1));
      }
      expect(playbackEvents, 12);
      expect(builds, hasLength(before));
      pause.lifecycle(AppLifecycleState.hidden);
      pause.setWindowHidden(false);
      expect(binding.framesEnabled, isFalse);
      pause.lifecycle(AppLifecycleState.resumed);
      expect(binding.hasScheduledFrame, isTrue);
      await tester.pump();
      expect(builds.skip(before), [12]);
      expect(find.byKey(const ValueKey(12)), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey(0)), findsNothing);
    },
  );

  testWidgets('immediate restore cannot lose an already queued update', (
    tester,
  ) async {
    final track = ValueNotifier(0);
    addTearDown(track.dispose);
    await tester.pumpWidget(
      ValueListenableBuilder<int>(
        valueListenable: track,
        builder: (_, id, _) => SizedBox(key: ValueKey(id)),
      ),
    );
    for (var i = 1; i <= 5; i++) {
      binding.setMainWindowPaused(true);
      track.value = i;
      binding.setMainWindowPaused(false);
      await tester.pump();
      expect(find.byKey(ValueKey(i)), findsOneWidget);
    }
  });
  testWidgets(
    'tray track changes leave the main player and glass idle until restore',
    (tester) async {
      setTestViewport(tester, 1280, 800);
      final engine = useFakeEngine(FakePlaybackEngine());
      final app = createTestApp(sources: [StubSource()])
        ..clearQueue()
        ..queue = [
          for (var i = 0; i < 13; i++)
            fakeTrack(
              'cover-$i',
              cover: i == 0 ? 'assets/app_icon.png' : 'assets/app_icons/$i.png',
            ),
        ];
      app.themeEngine.prefs = const ThemeEnginePrefs(
        glassMode: GlassMode.ultra,
      );
      void sync() => binding.setMainWindowPaused(appRenderPause.value);
      appRenderPause.addListener(sync);
      addTearDown(() {
        appRenderPause.removeListener(sync);
        appRenderPause.setWindowHidden(false);
      });
      const media = MethodChannel('test/windows-media');
      const lyrics = MethodChannel('sonara/desktop_lyrics');
      final mediaCalls = mockMethodChannel(tester, media);
      final lyricsCalls = mockMethodChannel(tester, lyrics);
      final session = MediaSession(
        app,
        channel: media,
        isWindows: true,
        isLinux: false,
        isMacOS: false,
      )..attach();
      if (Platform.isWindows) {
        app.desktopLyrics.attach();
        await app.desktopLyrics.setShowCover(false);
        await app.desktopLyrics.setVisible(true);
      }
      Map lastUpdate(List<MethodCall> calls) =>
          calls.lastWhere((call) => call.method == 'update').arguments as Map;

      app.play();
      await tester.pumpWidget(appFor(app));
      await pumpFrames(tester);
      final covers = find.byType(Cover, skipOffstage: false);
      List<String> visibleIds() =>
          tester.widgetList<Cover>(covers).map((item) => item.id).toList();
      expect(visibleIds(), contains(app.track.cover));
      appRenderPause.setWindowHidden(true);
      await tester.pump();
      final original = visibleIds();
      final captures = LiquidGlassDebug.captures;
      for (var i = 1; i <= 12; ++i) {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          media.name,
          media.codec.encodeMethodCall(const MethodCall('next')),
          (_) {},
        );
        await tester.pump(const Duration(milliseconds: 120));
        expect(lastUpdate(mediaCalls)['title'], app.track.title);
        if (Platform.isWindows) {
          expect(lastUpdate(lyricsCalls)['primary'], app.track.title);
        }
        expect(app.index, i);
        expect(engine.current, app.track.key);
        expect(visibleIds(), original);
        expect(LiquidGlassDebug.captures, captures);
        expect(binding.hasScheduledFrame, isFalse);
      }
      expect(app.playing, isTrue);
      expect(engine.opened, hasLength(13));
      appRenderPause.setWindowHidden(false);
      await pumpFrames(tester);
      expect(visibleIds(), contains(app.track.cover));
      expect(visibleIds(), isNot(contains(app.queue.first.cover)));
      session.detach();
      if (Platform.isWindows) await app.desktopLyrics.setVisible(false);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Windows tray cycles keep lyrics live and restore just the latest progress',
    (tester) async {
      const rounds = bool.fromEnvironment('SONARA_STRESS') ? 100 : 4;
      const ticksPerSecond = 120;
      const tickInterval = Duration(
        microseconds: Duration.microsecondsPerSecond ~/ ticksPerSecond,
      );
      const channel = MethodChannel('sonara/desktop_lyrics');
      final calls = mockMethodChannel(tester, channel);
      final app =
          _TrayLyricsApp([
              for (var i = 0; i <= rounds * 2; i++)
                LyricLine('Cue $i', '', i * 1000, i * 1000 + 500),
            ])
            ..clearQueue()
            ..queue = [fakeTrack('tray', duration: 240000)]
            ..simulateKaraokeLrc = false
            ..playing = true;
      addTearDown(app.dispose);
      void sync() => binding.setMainWindowPaused(appRenderPause.value);
      appRenderPause.addListener(sync);
      addTearDown(() {
        appRenderPause.removeListener(sync);
        appRenderPause.setWindowHidden(false);
      });
      final lyrics = app.desktopLyrics..attach();
      await lyrics.setShowProgress(false);
      await lyrics.setVisible(true);
      var playbackTicks = 0;
      var progressUpdates = 0;
      app.pos.addListener(() => playbackTicks++);
      app.uiPos.addListener(() => progressUpdates++);
      await tester.pumpWidget(
        ValueListenableBuilder<double>(
          valueListenable: app.uiPos,
          builder: (_, seconds, _) => SizedBox(key: ValueKey(seconds)),
        ),
      );

      for (var round = 0; round < rounds; round++) {
        appRenderPause.setWindowHidden(true);
        await tester.pump(); // Complete the one offstage transition frame.
        final before = binding.drawnFrames;
        final start = round * 2;
        calls.clear();
        // Two seconds at 120 Hz, with a half-second gap after each lyric.
        for (var tick = 1; tick <= 2 * ticksPerSecond; tick++) {
          app.position = start + tick / ticksPerSecond;
          await tester.pump(tickInterval);
        }
        expect(playbackTicks, (start + 2) * ticksPerSecond);
        expect(progressUpdates, round);
        expect(app.uiPos.value, start);
        expect(binding.drawnFrames, before);
        expect(binding.hasScheduledFrame, isFalse);
        expect(
          calls
              .where((c) => c.method == 'update')
              .map((c) => c.arguments['primary']),
          ['Cue ${start + 1}', 'Cue ${start + 2}'],
        );

        appRenderPause.setWindowHidden(false);
        expect(binding.hasScheduledFrame, isTrue);
        await tester.pump();
        expect(progressUpdates, round + 1);
        expect(find.byKey(ValueKey(app.position)), findsOneWidget);
        expect(binding.drawnFrames, before + 1);
        expect(binding.transientCallbackCount, 0);
        expect(binding.hasScheduledFrame, isFalse);
      }
      await lyrics.setVisible(false);
      await tester.pumpWidget(const SizedBox());
    },
    skip: !Platform.isWindows,
  );
}
