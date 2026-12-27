import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/liquid_glass.dart' show LiquidGlassDebug;
import 'package:sonara/data.dart' show fmtTime;
import 'package:sonara/extensions/theme_controller.dart';
import 'package:sonara/pages/now_playing.dart';
import 'package:sonara/shell.dart';
import 'package:sonara/state.dart';
import 'package:sonara/ui.dart' show GlassHost, Scrubber;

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
}
