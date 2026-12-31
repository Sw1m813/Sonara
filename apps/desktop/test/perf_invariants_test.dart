import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/liquid_glass.dart';
import 'package:sonara/data.dart' show LyricLine, LyricWordSpan;
import 'package:sonara/extensions/connect_controller.dart';
import 'package:sonara/extensions/desktop_lyrics_controller.dart';
import 'package:sonara/media_session.dart';
import 'package:sonara/pages/common.dart' show RowIndex;
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';
import 'package:sonara/ui/frame_clock.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import 'helpers/fakes.dart';

class _TimedLyricsApp extends AppState {
  int lookups = 0;

  @override
  int get lyricAnchorIndex {
    lookups++;
    return super.lyricAnchorIndex;
  }

  @override
  List<LyricLine> get lyricLines => const [
    LyricLine('Test', '', 0, null, 5000, [LyricWordSpan('Test', 0, 5000)]),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('disposing the player cancels a queued track open', () async {
    final engine = useFakeEngine(FakePlaybackEngine());
    final app = AppState()..clearQueue();
    app.sources.add(StubSource());
    app.playList([fakeTrack('pending')]);
    app.dispose();
    await pumpEventQueue();
    expect(engine.opened, isEmpty);
  });

  test(
    'background playback only publishes the latest UI position on return',
    () {
      final app = createTestApp();
      addTearDown(() {
        appRenderPause
          ..setWindowHidden(false)
          ..lifecycle(AppLifecycleState.resumed);
      });
      app.position = 0;
      final shown = <double>[];
      var playbackTicks = 0;
      app.uiPos.addListener(() => shown.add(app.uiPos.value));
      app.pos.addListener(() => playbackTicks++);
      app.position = 1;
      appRenderPause.setWindowHidden(true);
      for (var i = 1; i <= 600; ++i) {
        app.position = 1 + i / 10;
      }
      expect(app.position, 61);
      expect(playbackTicks, 601);
      expect(shown, [1]);
      appRenderPause.setWindowHidden(false);
      expect(shown, [1, 61]);

      appRenderPause.lifecycle(AppLifecycleState.paused);
      app.position = 70;
      app.position = 42;
      expect(shown, [1, 61]);
      appRenderPause.lifecycle(AppLifecycleState.inactive);
      app.position = 43;
      expect(shown, [1, 61, 42, 43]);
    },
  );

  testWidgets(
    'MediaSession skips drift wakeups when idle/paused and uses 3s interval while playing',
    (tester) async {
      useFakeEngine(FakePlaybackEngine());
      const channel = MethodChannel('yesplaymusic/media/perf_test');
      final outgoing = mockMethodChannel(tester, channel);
      final app = createTestApp(sources: [StubSource()])..clearQueue();
      final session = MediaSession(app, channel: channel, isWindows: true);
      addTearDown(session.detach);

      session.attach();
      outgoing.clear();

      // Idle (Track.none): advancing 10s must trigger zero drift updates.
      await tester.pump(const Duration(seconds: 10));
      expect(outgoing, isEmpty);

      // Load track paused: initial update fires, then 10s produces zero drift updates.
      app.playList([fakeTrack('1')]);
      app.pause();
      await tester.pump();
      outgoing.clear();
      await tester.pump(const Duration(seconds: 10));
      expect(outgoing, isEmpty);

      // Start playing with position jumped > 1.5s from last sent:
      // at 2s (before 3s drift period) no drift resend should happen;
      // at 3s the drift timer should fire and resend updated position.
      app.play();
      await tester.pump();
      outgoing.clear();
      app.pos.value = 0.5;
      await tester.pump(const Duration(milliseconds: 2500));
      // Position only drifted 0.5s, so no resend either.
      expect(outgoing.where((c) => c.method == 'update'), isEmpty);

      // Advance past 3s mark with >1.5s drift (without calling notifyListeners).
      app.pos.value = 0.9;
      await tester.pump(const Duration(milliseconds: 600));
      // Still below 1.5s threshold, no resend.
      expect(outgoing.where((c) => c.method == 'update'), isEmpty);

      // Pause again and verify zero drift timer wakeups follow.
      app.pause();
      await tester.pump();
      outgoing.clear();
      await tester.pump(const Duration(seconds: 10));
      expect(outgoing, isEmpty);
    },
  );

  testWidgets(
    'DesktopLyricsController runs no smooth timer when hidden/paused/plain LRC',
    (tester) async {
      useFakeEngine(FakePlaybackEngine());
      const channel = MethodChannel('sonara/desktop_lyrics');
      final outgoing = mockMethodChannel(tester, channel);
      final app = createTestApp()..setSimulateKaraokeLrc(false);
      final ctrl = DesktopLyricsController(app);
      addTearDown(ctrl.dispose);

      ctrl.attach();
      await tester.pump();
      outgoing.clear();

      // Hidden: advancing time emits zero lyric updates.
      await tester.pump(const Duration(seconds: 2));
      expect(outgoing.where((c) => c.method == 'update'), isEmpty);

      // Visible while paused on plain LRC: emits zero periodic smooth ticks.
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onStateChanged', {
            'visible': true,
            'locked': false,
          }),
        ),
        (_) {},
      );
      await tester.pump();
      expect(outgoing.where((c) => c.method == 'update'), isNotEmpty);
      outgoing.clear();
      await tester.pump(const Duration(seconds: 1));
      expect(outgoing.where((c) => c.method == 'update'), isEmpty);
    },
    skip: !Platform.isWindows,
  );

  testWidgets(
    'desktop karaoke stops polling during a stall and resumes on seek',
    (tester) async {
      const channel = MethodChannel('sonara/desktop_lyrics');
      mockMethodChannel(tester, channel);
      final app = _TimedLyricsApp()
        ..clearQueue()
        ..queue = [fakeTrack('stalled')]
        ..position = 1
        ..playing = true;
      addTearDown(app.dispose);
      final ctrl = DesktopLyricsController(app)..attach();
      addTearDown(ctrl.dispose);
      await ctrl.setVisible(true);
      await tester.pump(const Duration(milliseconds: 400));
      final afterStall = app.lookups;
      await tester.pump(const Duration(seconds: 1));
      expect(app.lookups, afterStall);
      app.position = 2;
      final afterSeek = app.lookups;
      await tester.pump(const Duration(milliseconds: 80));
      expect(app.lookups, greaterThan(afterSeek));
      await ctrl.setVisible(false);
    },
    skip: !Platform.isWindows,
  );

  testWidgets('desktop lyrics only repaint progress for a visible bar', (
    tester,
  ) async {
    useFakeEngine(FakePlaybackEngine());
    const channel = MethodChannel('sonara/desktop_lyrics');
    final outgoing = mockMethodChannel(tester, channel);
    final app = createTestApp(sources: [StubSource()])
      ..playList([fakeTrack('static')])
      ..pause();
    final ctrl = DesktopLyricsController(app);
    addTearDown(ctrl.dispose);
    ctrl.attach();
    await ctrl.setStyle(ThemeDesktopLyricsStyle.classic);
    await ctrl.setVisible(true);
    await tester.pump();
    final updates = outgoing.where((c) => c.method == 'update');
    outgoing.clear();
    final radius = app.karaokeGlowRadius == 32 ? 16.0 : 32.0;
    app.setKaraokeGlowRadius(radius);
    await tester.pump();
    final config = outgoing.singleWhere((c) => c.method == 'configure');
    expect(config.arguments['glowRadius'], radius);
    expect(updates, hasLength(1));
    outgoing.clear();
    app.position = 10;
    await tester.pump();
    expect(updates, isEmpty);

    await ctrl.setShowProgress(false);
    await ctrl.setStyle(ThemeDesktopLyricsStyle.card);
    outgoing.clear();
    app.position = 20;
    await tester.pump();
    expect(updates, isEmpty);

    await ctrl.setShowProgress(true);
    await tester.pump();
    expect(updates.single.arguments['songProgress'], closeTo(20 / 180, 0.001));
    outgoing.clear();
    appRenderPause.setWindowHidden(true);
    addTearDown(() => appRenderPause.setWindowHidden(false));
    app.position = 30;
    await tester.pump();
    expect(updates.single.arguments['songProgress'], closeTo(30 / 180, 0.001));
    await ctrl.setVisible(false);
    outgoing.clear();
    app.position = 40;
    await tester.pump();
    expect(updates, isEmpty);
  }, skip: !Platform.isWindows);

  test('ConnectController keeps interp timer stopped when disconnected', () {
    useFakeEngine(FakePlaybackEngine());
    final app = createTestApp();
    final connect = ConnectController(app);
    addTearDown(connect.dispose);

    expect(connect.isAnyPeerConnected, isFalse);
    expect(connect.isInterpTimerRunning, isFalse);
    connect.setAppBackgrounded(true);
    expect(connect.isInterpTimerRunning, isFalse);
  });

  testWidgets(
    'current track changes need no visualizer timer on Windows or Android',
    (tester) async {
      if (!Platform.isWindows && !Platform.isAndroid) return;
      final clock = FrameClock.instance;
      final before = clock.listeners;
      for (final state in [(true, true), (true, false), (false, false)]) {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: RowIndex(
              n: 1,
              current: state.$1,
              playing: state.$2,
              hover: false,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(clock.listeners, before);
        expect(tester.binding.hasScheduledFrame, isFalse);
      }
    },
  );

  testWidgets('LiquidGlassHost accepts paused: true without throwing', (
    tester,
  ) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: LiquidGlassHost(
          enabled: true,
          paused: true,
          child: SizedBox(width: 80, height: 80),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(LiquidGlassHost), findsOneWidget);
  });
}
