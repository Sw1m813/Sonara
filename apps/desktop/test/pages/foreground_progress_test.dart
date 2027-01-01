import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart' show fmtTime;
import 'package:sonara/extensions/mini_player_view.dart';
import 'package:sonara/extensions/theme_controller.dart';
import 'package:sonara/pages/now_playing.dart';
import 'package:sonara/shell.dart';
import 'package:sonara/theme.dart' show appRenderPause;
import 'package:sonara/ui.dart' show Ico, Scrubber, Tap;

import '../helpers/fakes.dart';
import 'pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);

  testWidgets(
    'switching bar shapes keeps hit targets, icon centers and progress',
    (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      setTestViewport(t, 1280, 800);
      final app = createTestApp()
        ..clearQueue()
        ..queue = [fakeTrack('shape', duration: 240000)]
        ..position = 60;
      app.themeEngine.prefs = const ThemeEnginePrefs(glassMode: GlassMode.off);
      await t.pumpWidget(appFor(app, child: const MiniPlayer()));
      await pumpFrames(t);

      Finder icon(String name) =>
          find.byWidgetPredicate((w) => w is Ico && w.name == name);
      final shuffle = icon('shuffle');
      final hit = find.ancestor(of: shuffle, matching: find.byType(Tap)).first;
      final lens = find
          .ancestor(of: shuffle, matching: find.byType(AnimatedContainer))
          .first;
      final original = t.getRect(hit);
      expect(original.size, const Size.square(52));
      final controls = ['previous', 'play', 'next'].map(icon).toList();
      final centers = controls.map(t.getCenter).toList();
      expect(controls.map((f) => t.widget<Ico>(f).size), [24, 28, 24]);
      final progress = find.byType(PlaybackProgressBuilder);
      final state = t.state(progress);
      final fill = find.descendant(
        of: progress,
        matching: find.byWidgetPredicate(
          (w) => w is Positioned && w.left == 0 && w.width == 75,
        ),
      );
      for (final shape in [
        ControlShape.capsule,
        ControlShape.roundedRectangle,
        ControlShape.capsule,
      ]) {
        app.update(() {
          app.themeEngine.prefs = app.themeEngine.prefs.copyWith(
            controlShape: shape,
          );
        });
        await pumpFrames(t);
        final capsule = shape == ControlShape.capsule;
        expect(t.getRect(hit), original);
        expect(t.getCenter(lens), original.center);
        expect(t.getSize(lens), const Size.square(52));
        final decoration =
            t.widget<AnimatedContainer>(lens).decoration as ShapeDecoration;
        expect(
          decoration.shape,
          capsule ? isA<StadiumBorder>() : isA<RoundedSuperellipseBorder>(),
        );
        expect(controls.map(t.getCenter), centers);
        expect(t.state(progress), same(state));
        expect(t.getSize(fill), const Size(75, 52));
        expect(t.takeException(), isNull);
      }
    },
  );

  testWidgets('only visible progress controls rebuild on a displayed change', (
    t,
  ) async {
    setTestViewport(t, 1280, 800);
    final app = createTestApp()
      ..clearQueue()
      ..queue = [fakeTrack('progress', duration: 240000)];
    await t.pumpWidget(appFor(app));
    await pumpFrames(t);

    Finder control(Type parent, Type child) => find.descendant(
      of: find.byType(parent, skipOffstage: false),
      matching: find.byType(child, skipOffstage: false),
      skipOffstage: false,
    );
    final mini = control(MiniPlayer, PlaybackProgressBuilder);
    final miniContent = find.descendant(
      of: mini,
      matching: find.byType(Scrubber, skipOffstage: false),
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
    // Keep the same ten seconds of playback and the same pixel budget even
    // when position updates arrive twelve times more often.
    const ticksPerSecond = bool.fromEnvironment('SONARA_STRESS') ? 120 : 10;
    const ticks = ticksPerSecond * 10;
    var updates = 0;
    for (var i = 1; i <= ticks; i++) {
      final before = t.widget(full);
      final previous = app.position;
      app.position = 10 + i / ticksPerSecond;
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
      debugPrint(
        'Progress bar at ${width}px: $updates rebuilds / $ticks ticks',
      );
    }
    expect(updates, inInclusiveRange(10, 50));
    expect(app.position, 20);
    final track = t.getRect(full);
    await t.tapAt(track.centerLeft + Offset(track.width * 0.6137, 0));
    await t.pump();
    expect(app.progress, closeTo(0.6137, 0.00001));
    app.seekTo(20);
    app.closeNowPlaying();
    await pumpFrames(t);
    expect(t.state(mini), same(miniState));
    expect(find.text('0:20'), findsWidgets);
  });

  testWidgets('compact window coalesces ticks and catches up when shown', (
    t,
  ) async {
    setTestViewport(t, 640, 120);
    final app = createTestApp()
      ..clearQueue()
      ..queue = [fakeTrack('compact', duration: 240000)]
      ..miniMode = true;
    addTearDown(() => appRenderPause.setWindowHidden(false));
    await t.pumpWidget(appFor(app));
    await pumpFrames(t);

    final view = find.byType(MiniPlayerWindowView, skipOffstage: false);
    double fillWidth() => t
        .widget<Positioned>(
          find.descendant(
            of: view,
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Positioned &&
                  w.left == 0 &&
                  w.top == 0 &&
                  w.bottom == 0 &&
                  w.width != null,
            ),
          ),
        )
        .width!;

    final initial = t.widget(view);
    app.position = .01;
    await t.pump();
    expect(t.widget(view), same(initial));
    app.position = 60;
    await t.pump();
    expect(fillWidth(), 160);
    appRenderPause.setWindowHidden(true);
    await t.pump();
    final hidden = t.widget(view);
    app.position = 120;
    await t.pump();
    expect(t.widget(view), same(hidden));
    appRenderPause.setWindowHidden(false);
    await t.pump();
    expect(fillWidth(), 320);
  });
}
