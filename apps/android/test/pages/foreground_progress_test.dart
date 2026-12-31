import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/liquid_glass.dart' show LiquidGlassDebug;
import 'package:sonara/data.dart' show fmtTime;
import 'package:sonara/extensions/theme_controller.dart';
import 'package:sonara/pages/now_playing.dart';
import 'package:sonara/shell.dart';
import 'package:sonara/state.dart';
import 'package:sonara/ui.dart' show GlassHost, Scrubber;
import 'package:sonara/ui/now_playing_glass.dart' show PhoneSliderTrack;

import '../helpers/fakes.dart';
import 'pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);

  testWidgets('only visible progress controls rebuild on a displayed change', (
    t,
  ) async {
    setTestViewport(t, 390, 844);
    final app = createTestApp()
      ..clearQueue()
      ..queue = [fakeTrack('progress', duration: 240000)];
    app.themeEngine.prefs = const ThemeEnginePrefs(glassMode: GlassMode.ultra);
    await t.pumpWidget(
      appFor(
        app,
        child: const GlassHost(mode: GlassMode.ultra, child: Shell()),
      ),
    );
    await pumpFrames(t);
    expect(find.byType(Rail), findsNothing);
    expect(find.byType(MobileNavBar), findsOneWidget);

    Finder control(Type parent, Type child) => find.descendant(
      of: find.byType(parent, skipOffstage: false),
      matching: find.byType(child, skipOffstage: false),
      skipOffstage: false,
    );
    final mini = control(MobileMiniPlayer, PlaybackProgressBuilder);
    final miniContent = find.descendant(
      of: mini,
      matching: find.byType(FractionallySizedBox, skipOffstage: false),
      skipOffstage: false,
    );
    final miniState = t.state(mini);
    final miniBefore = t.widget(miniContent);
    app.position = 0.01;
    await t.pump();
    expect(t.widget(miniContent), same(miniBefore));
    app.position = 10;
    await t.pump();
    expect(t.widget(miniContent), isNot(same(miniBefore)));

    app.openNowPlaying();
    await pumpFrames(t);
    final hiddenMini = t.widget(miniContent);
    final full = control(NowPlayingPage, Scrubber);
    final width = t.getSize(full).width;
    final captures = LiquidGlassDebug.atlasRecorders;
    var updates = 0;
    for (var i = 1; i <= 100; i++) {
      final before = t.widget(full);
      final previous = app.position;
      app.position = 10 + i / 10;
      await t.pump();
      final updated = !identical(t.widget(full), before);
      if (updated) updates++;
      expect(
        updated,
        (width * (previous / 240)).round() != (width * app.progress).round(),
        reason: 'position ${app.position}',
      );
      if (previous.round() != app.position.round()) {
        expect(
          find.descendant(
            of: find.byType(NowPlayingPage),
            matching: find.text(fmtTime(app.position)),
          ),
          findsWidgets,
          reason: 'The clock updates independently of the rail',
        );
      }
      expect(t.widget(miniContent), same(hiddenMini));
    }
    if (const bool.fromEnvironment('REPORT_PROGRESS_BUILDS')) {
      debugPrint('Progress bar at ${width}px: $updates rebuilds / 100 ticks');
    }
    expect(updates, inInclusiveRange(10, 50));
    expect(LiquidGlassDebug.atlasRecorders, captures);
    expect(app.position, 20);
    final track = t.getRect(full);
    await t.tapAt(track.centerLeft + Offset(track.width * 0.6137, 0));
    await t.pump();
    expect(app.progress, closeTo(0.6137, 0.00001));
    app.seekTo(20);
    app.closeNowPlaying();
    await pumpFrames(t);
    expect(t.state(mini), same(miniState));
    expect(
      t.widget<FractionallySizedBox>(miniContent).widthFactor,
      app.progress,
    );
  }, skip: !mobileLayout);

  testWidgets('drag previews seconds and cancel restores the playback clock', (
    t,
  ) async {
    setTestViewport(t, 390, 844);
    final app = createTestApp()
      ..clearQueue()
      ..queue = [fakeTrack('preview', duration: 240000)]
      ..position = 12;
    await t.pumpWidget(appFor(app));
    app.openNowPlaying();
    await pumpFrames(t);
    final page = find.byType(NowPlayingPage);
    final rail = t.getRect(
      find.descendant(of: page, matching: find.byType(Scrubber)),
    );
    final pointer = await t.startGesture(rail.center);
    await t.pump();
    expect(
      find.descendant(of: page, matching: find.text(fmtTime(120))),
      findsOneWidget,
    );
    await pointer.moveTo(rail.centerLeft + Offset(rail.width * .75, 0));
    await t.pump();
    expect(
      find.descendant(of: page, matching: find.text(fmtTime(180))),
      findsOneWidget,
    );
    await pointer.cancel();
    await t.pump();
    expect(app.position, 12);
    expect(
      find.descendant(of: page, matching: find.text(fmtTime(12))),
      findsOneWidget,
    );
  }, skip: !mobileLayout);

  testWidgets(
    'rapid phone drags cancel cleanly and seek once to the latest position',
    (t) async {
      const rounds = bool.fromEnvironment('SONARA_STRESS') ? 240 : 9;
      const frame = Duration(milliseconds: 8);
      const duration = Duration(minutes: 4);
      setTestViewport(t, 390, 844);
      final engine = useFakeEngine(FakePlaybackEngine(duration: duration));
      final track = fakeTrack('scrub', duration: duration.inMilliseconds);
      final app = createTestApp(sources: [StubSource()])
        ..clearQueue()
        ..playTrack(track, play: false, startPosition: 12);
      await t.pumpWidget(appFor(app, child: const NowPlayingPage()));
      await pumpFrames(t);
      expect(engine.current, track.key);
      final rail = find.byType(PhoneSliderTrack);
      final bounds = t.getRect(rail);
      Offset point(double at) =>
          bounds.centerLeft + Offset(bounds.width * at, 0);
      var updates = 0;
      app.uiPos.addListener(() => updates++);
      var commits = 0;
      for (var i = 0; i < rounds; i++) {
        final cancel = i % 3 == 0;
        final reason = 'drag $i (${cancel ? "cancel" : "commit"})';
        final before = app.position;
        final previousUpdates = updates;
        final pointer = await t.startGesture(point(i.isEven ? .08 : .92));
        // Multiple moves in one frame, including two at the same clamped edge.
        await pointer.moveTo(point(i.isEven ? 1.02 : -.02));
        await pointer.moveTo(point(i.isEven ? 1.04 : -.04));
        final preview = i.isEven ? .3 : .7;
        await pointer.moveTo(point(preview));
        engine.onPosition!(const Duration(seconds: 239));
        await t.pump(frame);
        final dragging = t.widget<PhoneSliderTrack>(rail);
        expect(dragging.dragging, isTrue, reason: reason);
        expect(dragging.fraction, closeTo(preview, .00001), reason: reason);
        expect(app.progress, closeTo(preview, .00001), reason: reason);

        // Reverse direction and lift before the next frame is rendered.
        final target = (10 + i * 37 % 81) / 100;
        await pointer.moveTo(point(.94));
        await pointer.moveTo(point(target));
        expect(app.progress, closeTo(target, .00001), reason: reason);
        expect(engine.seeks, hasLength(commits), reason: reason);
        if (cancel) {
          await pointer.cancel();
        } else {
          await pointer.up();
          commits++;
        }
        await t.pump(frame);
        expect(t.takeException(), isNull, reason: reason);
        expect(engine.seeks, hasLength(commits), reason: reason);
        final seconds = cancel ? before : target * duration.inSeconds;
        if (!cancel) {
          expect(
            engine.seeks.last.inMilliseconds,
            (seconds * 1000).round(),
            reason: reason,
          );
        }
        expect(app.position, closeTo(seconds, .00001), reason: reason);
        final released = t.widget<PhoneSliderTrack>(rail);
        expect(released.dragging, isFalse, reason: reason);
        expect(
          released.fraction,
          closeTo(app.progress, .00001),
          reason: reason,
        );
        expect(find.text(fmtTime(seconds)), findsOneWidget, reason: reason);
        // Five distinct positions plus the restoration on cancel, at most.
        expect(
          updates - previousUpdates,
          inInclusiveRange(1, cancel ? 6 : 5),
          reason: reason,
        );
      }
      // Releasing the final drag must also re-enable normal engine updates.
      engine.onPosition!(const Duration(seconds: 237));
      await t.pump(frame);
      expect(app.position, 237);
      expect(find.text('3:57'), findsOneWidget);
      expect(engine.seeks, hasLength(rounds * 2 ~/ 3));
    },
    skip: !mobileLayout,
  );
}
