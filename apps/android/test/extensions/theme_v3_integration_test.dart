import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';
import 'package:sonara/ui/icons.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'All 6 built-in v3 themes load and dual-mode respects Android themeMode',
    () async {
      final app = AppState();
      try {
        for (final id in BuiltinThemes.allBuiltinIds) {
          final ok = await app.themeEngine.applyThemeById(id, persist: false);
          expect(ok, isTrue, reason: 'Failed to apply built-in theme $id');
          expect(activeTheme.hasPackage, isTrue);
          if (BuiltinThemes.builtinLyricsIds.contains(id)) {
            expect(activeTheme.hasLyricsPackage, isTrue);
            expect(activeTheme.lyricsThemeId, id);
          } else {
            expect(activeTheme.hasUiPackage, isTrue);
            expect(activeTheme.uiThemeId, id);
            expect(activeTheme.lyricsThemeId, id);
            expect(activeTheme.themeId, id);
          }
        }

        // Editorial Sharp has BOTH dark and light tokens -> follows Android themeMode
        await app.themeEngine.applyThemeById(
          BuiltinThemes.editorialSharpId,
          persist: false,
        );
        expect(activeTheme.hasBothThemeModes, isTrue);
        app.setThemeMode('light');
        expect(app.isDark, isFalse);
        app.applyTheme();
        expect(P.dark, isFalse);
        app.setThemeMode('dark');
        expect(app.isDark, isTrue);
        app.applyTheme();
        expect(P.dark, isTrue);

        final exported = await app.themeEngine.buildCurrentThemeBytes(
          name: 'V3 Mobile Roundtrip',
        );
        final decoded = YpmThemePackageLoader.loadFromBytes(exported);
        expect(decoded.manifest.schemaVersion, 3);
        expect(decoded.manifest.shape.style, ThemeShapeStyle.sharp);

        await app.themeEngine.updatePrefs(
          app.themeEngine.prefs.copyWith(reducedBlurMode: false),
        );
        await app.themeEngine.resetToDefault();
        expect(activeTheme.isDefault, isTrue);
      } finally {
        app.dispose();
      }
    },
  );

  testWidgets('Ico renders SVG & PNG theme icon overrides safely', (
    tester,
  ) async {
    final app = AppState();
    try {
      final pngBytes = File('assets/icons/png/24/play.png').readAsBytesSync();
      final svgBytes = Uint8List.fromList(
        utf8.encode(
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><rect width="24" height="24"/></svg>',
        ),
      );
      final zip = YpmThemePackageBuilder.build(
        manifest: const YpmThemeManifest(
          schemaVersion: 3,
          id: 'com.test.icons-v3',
          name: 'Icon Override Test',
          version: '1.0.0',
          icons: ThemeIconsConfig(
            tintMode: ThemeIconTintMode.original,
            scale: 1.1,
            overrides: {
              'play': 'assets/play.svg',
              'heart-filled': 'assets/heart.png',
            },
          ),
        ),
        assets: {'assets/play.svg': svgBytes, 'assets/heart.png': pngBytes},
      );
      final ok = await tester.runAsync(
        () => app.themeEngine.applyPackageBytes(
          zip,
          saveToLibrary: false,
          persist: false,
        ),
      );
      expect(ok, isTrue);
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: Row(
            children: [Ico('play', size: 20), Ico('heart-filled', size: 20)],
          ),
        ),
      );
      expect(find.byType(Ico), findsNWidgets(2));
      expect(find.byType(Image), findsOneWidget);

      await tester.runAsync(() async {
        await app.themeEngine.updatePrefs(
          app.themeEngine.prefs.copyWith(reducedBlurMode: false),
        );
        await app.themeEngine.resetToDefault();
      });
    } finally {
      app.dispose();
    }
  });

  testWidgets(
    'Android dual-slot isolation: Lyrics theme does not affect isDark/P/accent',
    (tester) async {
      final app = AppState();
      try {
        await tester.runAsync(() async {
          await app.themeEngine.updatePrefs(
            app.themeEngine.prefs.copyWith(reducedBlurMode: false),
          );
          await app.themeEngine.resetToDefault();
          app.setThemeMode('light');
          app.applyTheme();
          expect(app.isDark, isFalse);
          final baseAccent = accent;

          final ok = await app.themeEngine.applyThemeById(
            BuiltinThemes.lyricsNeonImmersiveId,
            persist: true,
          );
          expect(ok, isTrue);
          app.applyTheme();
          expect(activeTheme.hasUiPackage, isFalse);
          expect(activeTheme.hasLyricsPackage, isTrue);
          expect(app.isDark, isFalse);
          expect(accent, baseAccent);

          await app.themeEngine.setCustomFont(
            forLyrics: true,
            forCjk: true,
            family: 'Noto Sans CJK SC',
          );
          expect(
            activeTheme.resolvedLyricsFontFallback.first,
            'Noto Sans CJK SC',
          );

          final lyZip = await app.themeEngine.buildCurrentThemeBytes(
            name: 'Android Lyrics Export',
            scope: ThemeScope.lyrics,
          );
          final lyM = YpmThemePackageLoader.loadFromBytes(lyZip).manifest;
          expect(lyM.scope, ThemeScope.lyrics);
          expect(lyM.darkTokens, isNull);
          expect(lyM.lyricsFont?.cjkFamily, 'Noto Sans CJK SC');

          await app.themeEngine.resetToDefault();
          expect(activeTheme.isDefault, isTrue);
        });
      } finally {
        app.dispose();
      }
    },
  );
}
