import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/liquid_glass.dart';
import 'package:sonara/extensions/theme_controller.dart';
import 'package:sonara/ui/liquid_glass.dart';
import 'package:sonara/theme.dart';
import 'package:sonara/ui/frame_clock.dart';

import '../helpers/fakes.dart';
import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);

  tearDown(() {
    appRenderPause
      ..lifecycle(AppLifecycleState.resumed)
      ..setWindowHidden(false);
  });

  test('both visibility sources must recover before rendering resumes', () {
    final pause = RenderPause();
    addTearDown(pause.dispose);
    final changes = <bool>[];
    pause.addListener(() => changes.add(pause.value));
    pause
      ..lifecycle(null)
      ..lifecycle(AppLifecycleState.inactive)
      ..lifecycle(AppLifecycleState.hidden)
      ..lifecycle(AppLifecycleState.paused)
      ..setWindowHidden(true)
      ..lifecycle(AppLifecycleState.resumed);
    expect(changes, [true]);
    pause
      ..setWindowHidden(false)
      ..setWindowHidden(true)
      ..lifecycle(AppLifecycleState.hidden)
      ..setWindowHidden(false);
    expect(changes, [true, false, true]);
    pause.lifecycle(AppLifecycleState.inactive);
    expect(changes, [true, false, true, false]);
  });

  testWidgets('hidden overlay mutes tickers and pauses glass in place', (
    tester,
  ) async {
    final app = createTestApp();
    app.themeEngine.prefs = const ThemeEnginePrefs(glassMode: GlassMode.ultra);
    const key = Key('animated-child');
    var builds = 0;
    await tester.pumpWidget(
      appFor(
        app,
        child: GlassHost(
          mode: GlassMode.ultra,
          child: TweenAnimationBuilder<double>(
            key: key,
            tween: Tween(begin: 0.0, end: 1.0),
            duration: const Duration(seconds: 5),
            builder: (_, value, _) {
              builds++;
              return Opacity(opacity: value, child: const SizedBox.expand());
            },
          ),
        ),
      ),
    );
    final original = tester.state(find.byKey(key));
    final host = find.byType(LiquidGlassHost);
    expect(tester.widget<LiquidGlassHost>(host).paused, isFalse);
    appRenderPause.lifecycle(AppLifecycleState.hidden);
    await tester.pump();
    expect(tester.widget<LiquidGlassHost>(host).paused, isTrue);
    expect(find.byKey(key), findsNothing);
    final hiddenBuilds = builds;
    final captures = LiquidGlassDebug.captures;
    await tester.pump(const Duration(milliseconds: 500));
    expect(builds, hiddenBuilds);
    expect(LiquidGlassDebug.captures, captures);

    appRenderPause.lifecycle(AppLifecycleState.inactive);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<LiquidGlassHost>(host).paused, isFalse);
    expect(tester.state(find.byKey(key)), same(original));
    expect(builds, greaterThan(hiddenBuilds));
    await tester.pumpWidget(const SizedBox());
  });
}
