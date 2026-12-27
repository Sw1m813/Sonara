import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/pages/now_playing.dart';
import 'package:sonara/shell.dart';
import 'package:sonara/state.dart';

import 'pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  late AppState app;

  setUpAll(prepareEnv);

  setUp(() {
    app = AppState();
    app.clearQueue();
  });
  tearDown(() => app.dispose());

  Future<void> boot(WidgetTester t) async {
    t.view.physicalSize = mobileLayout
        ? const Size(390, 844)
        : const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(appFor(app));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Visibility underlayVisibility(WidgetTester t) => t.widget<Visibility>(
    find.byKey(
      mobileLayout
          ? const Key('phone-underlay')
          : const Key('now-playing-underlay'),
      skipOffstage: false,
    ),
  );

  testWidgets(
    'underlay stays live during transitions and is culled only when fully open',
    (t) async {
      await boot(t);
      expect(underlayVisibility(t).visible, isTrue);
      // Phones keep the navigation bar mounted even with an empty queue.
      final chrome = find.byType(
        mobileLayout ? MobileNavBar : MiniPlayer,
        skipOffstage: false,
      );
      final originalChrome = t.element(chrome);

      app.openNowPlaying();
      await t.pump();
      expect(underlayVisibility(t).visible, isTrue);

      await t.pump(const Duration(milliseconds: 280));
      expect(underlayVisibility(t).visible, isTrue);
      expect(find.byType(NowPlayingPage), findsOneWidget);

      await t.pump(const Duration(milliseconds: 320));
      expect(underlayVisibility(t).visible, isFalse);
      expect(identical(originalChrome, t.element(chrome)), isTrue);

      app.closeNowPlaying();
      await t.pump();
      expect(underlayVisibility(t).visible, isTrue);

      await t.pump(const Duration(milliseconds: 210));
      expect(underlayVisibility(t).visible, isTrue);

      await t.pump(const Duration(milliseconds: 260));
      expect(underlayVisibility(t).visible, isTrue);
      expect(find.byType(NowPlayingPage), findsNothing);
      expect(identical(originalChrome, t.element(chrome)), isTrue);
      expect(t.takeException(), isNull);
    },
  );
}
