// Sidebar nav icon colors: semi-transparent white/black in the dark theme,
// compositing to the opaque P.ink / P.muted tones over plain P.ground.
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/shell.dart';
import 'package:sonara/state.dart';
import 'package:sonara/ui/icons.dart';

import 'pages_smoke_test.dart' show appFor, prepareEnv;

Future<void> _frames(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Finder navIco(String name) => find.descendant(
  of: find.byType(Rail),
  matching: find.byWidgetPredicate(
    (w) =>
        w is SvgPicture &&
        w.bytesLoader == SvgAssetLoader('assets/icons/$name.svg'),
  ),
);

void main() {
  late AppState app;

  setUpAll(prepareEnv);
  setUp(() {
    app = AppState();
    app.clearQueue();
  });
  tearDown(() => app.dispose());

  testWidgets('built-in icons use size-specific SVGs', (t) async {
    for (final (size, path) in [
      (16.0, 'assets/icons/16/play.svg'),
      (20.0, 'assets/icons/20/play.svg'),
      (24.0, 'assets/icons/play.svg'),
    ]) {
      await t.pumpWidget(Center(child: Ico('play', size: size)));
      final icon = find.byType(SvgPicture);
      expect(t.widget<SvgPicture>(icon).bytesLoader, SvgAssetLoader(path));
      expect(t.getSize(icon), Size.square(size));
    }
  });

  testWidgets('nav icons use translucent tints in the dark theme', (t) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      appFor(app, child: mobileLayout ? const Rail() : const Shell()),
    );
    await _frames(t);

    expect(t.takeException(), isNull);
    expect(find.byType(Rail), findsOneWidget);

    // On the start page the library tab is active, every other tab inactive.
    final active = t.widget<SvgPicture>(navIco('library'));
    expect(
      active.colorFilter,
      const ColorFilter.mode(Color(0xF2FFFFFF), BlendMode.srcIn),
    );
    for (final name in ['search', 'gear']) {
      final inactive = t.widget<SvgPicture>(navIco(name));
      expect(
        inactive.colorFilter,
        const ColorFilter.mode(Color(0xA8FFFFFF), BlendMode.srcIn),
        reason: name,
      );
    }
  });
}
