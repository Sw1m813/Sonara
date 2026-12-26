import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';
import 'package:sonara/ui/icons.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    activeTheme = const ActiveThemeStyle();
    P = Palette.darkPalette;
  });

  test(
    'resolveRadius applies user shapeStyle and radiusScale overrides over cardRadius/buttonRadius',
    () {
      // Without user overrides, explicit cardRadius/buttonRadius pass through.
      activeTheme = const ActiveThemeStyle(
        isDefault: false,
        cardRadius: 20.0,
        buttonRadius: 10.0,
        shapeStyle: ThemeShapeStyle.squircle,
        radiusScale: 1.0,
        hasShapeStyleOverride: false,
        hasRadiusScaleOverride: false,
      );
      expect(resolveRadius(12, isCard: true), 20.0);
      expect(resolveRadius(12, isButton: true), 10.0);

      // With shapeStyle override -> sharp clamps to <= 4.0.
      activeTheme = const ActiveThemeStyle(
        isDefault: false,
        cardRadius: 20.0,
        buttonRadius: 10.0,
        shapeStyle: ThemeShapeStyle.sharp,
        radiusScale: 1.0,
        hasShapeStyleOverride: true,
        hasRadiusScaleOverride: false,
      );
      expect(resolveRadius(12, isCard: true), closeTo(2.4, 0.01));
      expect(resolveRadius(12, isButton: true), closeTo(1.2, 0.01));

      // With radiusScale override -> scales explicit cardRadius/buttonRadius.
      activeTheme = const ActiveThemeStyle(
        isDefault: false,
        cardRadius: 20.0,
        buttonRadius: 10.0,
        shapeStyle: ThemeShapeStyle.squircle,
        radiusScale: 1.5,
        hasShapeStyleOverride: false,
        hasRadiusScaleOverride: true,
      );
      expect(resolveRadius(12, isCard: true), 30.0);
      expect(resolveRadius(12, isButton: true), 15.0);
    },
  );

  test(
    'squircle renders a visible border when borderWidth > 0 and P.border is null',
    () {
      P = Palette.darkPalette;
      activeTheme = const ActiveThemeStyle(
        isDefault: false,
        borderWidth: 1.5,
      );
      final darkDec = squircle(16, color: P.surface);
      final darkShape = darkDec.shape as OutlinedBorder;
      expect(darkShape.side.width, 1.5);
      expect(darkShape.side.color.a, greaterThanOrEqualTo(0.15));

      P = Palette.lightPalette;
      final lightDec = squircle(16, color: P.surface);
      final lightShape = lightDec.shape as OutlinedBorder;
      expect(lightShape.side.width, 1.5);
      expect(lightShape.side.color.a, greaterThanOrEqualTo(0.15));
    },
  );

  testWidgets('Cover scales border radius when hasCoverRadiusOverride is true', (
    tester,
  ) async {
    activeTheme = const ActiveThemeStyle(
      isDefault: false,
      hasCoverRadiusOverride: true,
      coverRadius: 0.0,
    );
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Cover('', w: 48, h: 48, r: 12),
      ),
    );
    final zeroClip = tester.widget<ClipRSuperellipse>(
      find.byType(ClipRSuperellipse),
    );
    expect(zeroClip.borderRadius.resolve(TextDirection.ltr).topLeft.x, 0.0);

    activeTheme = const ActiveThemeStyle(
      isDefault: false,
      hasCoverRadiusOverride: true,
      coverRadius: 36.0,
    );
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Cover('', w: 48, h: 48, r: 12),
      ),
    );
    final largeClip = tester.widget<ClipRSuperellipse>(
      find.byType(ClipRSuperellipse),
    );
    expect(largeClip.borderRadius.resolve(TextDirection.ltr).topLeft.x, 18.0);
  });

  test(
    'ThemeController backgroundBlur and backgroundDim overrides take precedence over built-in theme',
    () async {
      final app = AppState();
      try {
        final ok = await app.themeEngine.applyThemeById(
          BuiltinThemes.minimalGlassId,
          persist: false,
        );
        expect(ok, isTrue);

        await app.themeEngine.updatePrefs(
          app.themeEngine.prefs.copyWith(
            backgroundBlur: 12.0,
            backgroundDim: 0.25,
          ),
        );
        expect(activeTheme.backgroundBlur, 12.0);
        expect(activeTheme.backgroundDim, 0.25);

        await app.themeEngine.resetToDefault();
      } finally {
        app.dispose();
      }
    },
  );

  test('themeMode toggle switches isDark, P palette, and notifies listeners', () {
    final app = AppState();
    try {
      var notifications = 0;
      app.addListener(() => notifications++);

      app.setThemeMode('light');
      expect(app.isDark, isFalse);
      app.applyTheme();
      expect(P.dark, isFalse);
      expect(notifications, greaterThan(0));

      final prev = notifications;
      app.setThemeMode('dark');
      expect(app.isDark, isTrue);
      app.applyTheme();
      expect(P.dark, isTrue);
      expect(notifications, greaterThan(prev));
    } finally {
      app.dispose();
    }
  });
}
