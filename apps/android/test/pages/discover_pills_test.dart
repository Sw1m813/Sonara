import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/theme_controller.dart' show GlassMode;
import 'package:sonara/music/models.dart' show Choice;
import 'package:sonara/pages/home_sections.dart' show CategoryCards;
import 'package:sonara/theme.dart';
import 'package:sonara/ui/liquid_glass.dart';

import '../helpers/fakes.dart';
import 'pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);

  for (final mode in [GlassMode.off, GlassMode.standard]) {
    testWidgets('Discover pills keep semicircular ends in $mode', (t) async {
      setTestViewport(t, 360, 780);
      final app = createTestApp();
      final previous = activeTheme;
      addTearDown(() => activeTheme = previous);
      activeTheme = const ActiveThemeStyle(isDefault: false, cardRadius: 4);
      var tapped = -1;
      await t.pumpWidget(
        appFor(
          app,
          child: GlassHost(
            mode: mode,
            child: Center(
              child: CategoryCards(
                items: const [
                  Choice(title: 'Picks'),
                  Choice(title: 'Charts'),
                  Choice(title: 'Playlists'),
                  Choice(title: 'Rock'),
                  Choice(title: 'Jazz'),
                ],
                selected: 0,
                onTap: (i) => tapped = i,
                expanded: mode == GlassMode.standard,
                onExpand: (_) {},
              ),
            ),
          ),
        ),
      );
      await pumpFrames(t);
      for (final label in ['Picks', 'Charts']) {
        final pill = find.ancestor(
          of: find.text(label),
          matching: find.byType(GlassButton),
        );
        final height = t.getSize(pill).height;
        expect(height, CategoryCards.h);
        if (mode == GlassMode.off) {
          final decoration =
              t.widget<GlassButton>(pill).decoration as ShapeDecoration;
          expect(decoration.shape, isA<StadiumBorder>());
        } else {
          final surface = find.descendant(
            of: pill,
            matching: find.byType(GlassSurface),
          );
          expect(t.widget<GlassSurface>(surface).cornerRadius, height / 2);
        }
      }
      await t.tap(find.text('Charts'));
      expect(tapped, 1);
    });
  }
}
