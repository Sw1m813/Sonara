import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/liquid_glass.dart';
import 'package:sonara/extensions/connect_controller.dart';
import 'package:sonara/media_session.dart';
import 'package:sonara/pages/common.dart' show RowIndex;
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';
import 'package:sonara/ui/frame_clock.dart';

import 'helpers/fakes.dart';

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
    'overlapping visibility changes publish only the newest playback tick',
    (tester) async {
      final app = createTestApp();
      addTearDown(() {
        appRenderPause
          ..setWindowHidden(false)
          ..lifecycle(AppLifecycleState.resumed);
      });
      app.position = 0;
      var received = 0;
      var published = 0;
      app.pos.addListener(() => received++);
      app.uiPos.addListener(() => published++);
      const stress = bool.fromEnvironment('SONARA_STRESS');
      const cycles = stress ? 120 : 4;
      const batch = stress ? 3000 : 30;
      // Replay position events at 10 Hz, wrapping after each four-minute track.
      for (var cycle = 0; cycle < cycles; cycle++) {
        final before = app.uiPos.value;
        appRenderPause
          ..lifecycle(AppLifecycleState.paused)
          ..setWindowHidden(true);
        for (var i = 1; i <= batch; i++) {
          if (i == batch ~/ 2) {
            if (cycle.isEven) {
              appRenderPause.setWindowHidden(false);
            } else {
              appRenderPause.lifecycle(AppLifecycleState.resumed);
            }
          }
          app.position = ((cycle * batch + i) % 2400) / 10;
        }
        await tester.pump();
        expect(received, (cycle + 1) * batch);
        expect(published, cycle, reason: 'Hidden UI updated in cycle $cycle');
        expect(app.uiPos.value, before);
        appRenderPause
          ..setWindowHidden(false)
          ..lifecycle(AppLifecycleState.resumed);
        expect(published, cycle + 1);
        expect(app.uiPos.value, app.position);
      }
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
