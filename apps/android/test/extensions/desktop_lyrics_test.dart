import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/desktop_lyrics_controller.dart';
import 'package:sonara/extensions/desktop_lyrics_ui.dart';
import 'package:sonara/extensions/ext_settings_widgets.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';
import 'package:sonara/ui/icons.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);

  for (final dark in [true, false]) {
    testWidgets(
      'ExtActionChip danger label stays readable in the ${dark ? 'dark' : 'light'} theme',
      (t) async {
        final oldP = P;
        addTearDown(() => P = oldP);
        P = dark ? Palette.darkPalette : Palette.lightPalette;

        await t.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: ExtActionChip(label: '移除背景图', danger: true, onTap: () {}),
            ),
          ),
        );

        final backgrounds = <int>{};
        Future<void> checkContrast(double lightAlpha) async {
          await t.pumpAndSettle();
          final container = t.widget<Container>(find.byType(Container));
          final bg = (container.decoration! as ShapeDecoration).color!;
          final text = t.widget<Text>(find.text('移除背景图'));
          final fg = text.style!.color!;
          expect(fg.a, 1);
          if (dark) {
            expect(bg.a, 1);
            expect(fg, white);
          } else {
            expect(
              bg.toARGB32(),
              P.danger.withValues(alpha: lightAlpha).toARGB32(),
            );
          }
          final fill = Color.alphaBlend(bg, P.surface);
          expect(
            contrastRatio(fg.toARGB32(), fill.toARGB32()),
            greaterThanOrEqualTo(4.5),
          );
          backgrounds.add(bg.toARGB32());
        }

        await checkContrast(0.16);
        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        final center = t.getCenter(find.byType(ExtActionChip));
        await mouse.moveTo(center);
        await checkContrast(0.22);
        await mouse.down(center);
        await t.pump(const Duration(milliseconds: 150));
        await checkContrast(0.28);
        await mouse.up();
        expect(backgrounds, hasLength(3));
      },
    );
  }

  testWidgets(
    'Cover keeps song covers as rounded squares even under pill/high scale',
    (t) async {
      final oldTheme = activeTheme;
      addTearDown(() => activeTheme = oldTheme);
      activeTheme = const ActiveThemeStyle(
        isDefault: false,
        shapeStyle: ThemeShapeStyle.pill,
        hasShapeStyleOverride: true,
        radiusScale: 1.6,
        hasRadiusScaleOverride: true,
        coverRadius: 48.0,
        hasCoverRadiusOverride: true,
      );

      await t.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: [
              Cover('', w: 36, h: 36, r: 9),
              Cover('', w: 40, h: 40, r: 20),
            ],
          ),
        ),
      );

      final clips = t
          .widgetList<ClipRSuperellipse>(find.byType(ClipRSuperellipse))
          .toList();
      final songRadius = clips[0].borderRadius
          .resolve(TextDirection.ltr)
          .topLeft
          .x;
      final avatarRadius = clips[1].borderRadius
          .resolve(TextDirection.ltr)
          .topLeft
          .x;

      // Song cover must stay a rounded square (< half of 36), never a circle.
      expect(songRadius, lessThan(18.0));
      expect(songRadius, closeTo(36.0 * 0.38, 0.01));
      // Explicit circular avatar stays circular.
      expect(avatarRadius, closeTo(20.0, 0.01));
    },
  );

  group('AndroidDesktopLyricsController', () {
    test('landscape defaults to centered X and stores portrait/landscape X/Y/Z independently', () {
      final app = AppState();
      addTearDown(app.dispose);
      final ctrl = app.desktopLyrics;

      expect(ctrl.landscape.x, 0.0);
      expect(ctrl.portrait, DesktopLyricsAxis.portraitDefault);
      expect(ctrl.landscape, DesktopLyricsAxis.landscapeDefault);

      ctrl.setAxis(isLandscape: false, x: -0.4, y: 0.25, z: 0.92);
      ctrl.setAxis(isLandscape: true, x: 0.35, y: 0.72, z: 0.55);
      ctrl.setFontSize(26.0);

      expect(ctrl.portrait.x, closeTo(-0.4, 1e-6));
      expect(ctrl.portrait.y, closeTo(0.25, 1e-6));
      expect(ctrl.portrait.z, closeTo(0.92, 1e-6));
      expect(ctrl.landscape.x, closeTo(0.35, 1e-6));
      expect(ctrl.landscape.y, closeTo(0.72, 1e-6));
      expect(ctrl.landscape.z, closeTo(0.55, 1e-6));
      expect(ctrl.fontSize, 26.0);

      ctrl.centerHorizontally(isLandscape: true);
      expect(ctrl.landscape.x, 0.0);
      expect(ctrl.portrait.x, closeTo(-0.4, 1e-6));

      ctrl.resetAxis(isLandscape: true);
      expect(ctrl.landscape, DesktopLyricsAxis.landscapeDefault);
      expect(ctrl.portrait.y, closeTo(0.25, 1e-6));
    });

    testWidgets('settings UI switches portrait and landscape axes cleanly', (
      t,
    ) async {
      final app = AppState();
      addTearDown(app.dispose);

      await t.pumpWidget(
        appFor(
          app,
          locale: const Locale('zh'),
          child: SingleChildScrollView(
            child: AndroidDesktopLyricsSettingsSection(app: app),
          ),
        ),
      );
      await t.pump();

      expect(find.text('桌面歌词'), findsWidgets);
      expect(find.text('切换动画'), findsOneWidget);
      expect(find.text('桌面歌词字体颜色'), findsOneWidget);
      expect(find.text('歌词对齐方式'), findsOneWidget);
      expect(find.text('暂无歌词'), findsOneWidget);

      final landscapeChip = find.byKey(
        const ValueKey('desktop-lyrics-orient-landscape'),
      );
      await t.ensureVisible(landscapeChip);
      await t.pump();
      await t.tap(landscapeChip);
      await t.pump();
      expect(
        find.byKey(const ValueKey('desktop-lyrics-x-true')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('desktop-lyrics-y-true')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('desktop-lyrics-z-true')),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    });
  });
}
