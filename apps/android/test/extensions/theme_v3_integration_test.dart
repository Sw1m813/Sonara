import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';
import 'package:sonara/ui/icons.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../helpers/theme_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Legacy v3 archives still import with distinct full-app tokens',
    () async {
      final app = AppState();
      try {
        for (final id in BuiltinThemes.allBuiltinIds) {
          final ok = await app.themeEngine.applyPackageBytes(
            themeFixture(id),
            saveToLibrary: false,
            persist: false,
          );
          expect(ok, isTrue, reason: 'Failed to import theme $id');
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
        // Verify Vinyl Noir settings
        await app.themeEngine.applyPackageBytes(
          themeFixture(BuiltinThemes.vinylNoirId),
          saveToLibrary: false,
          persist: false,
        );
        expect(activeTheme.shapeStyle, ThemeShapeStyle.pill);
        expect(activeTheme.sidebarStyle, ThemeSidebarStyle.floating);
        expect(activeTheme.mobileNavStyle, ThemeMobileNavStyle.floating);
        expect(activeTheme.nowPlayingLayout, ThemeNowPlayingLayout.vinyl);
        expect(activeTheme.scrubberStyle, ThemeScrubberStyle.pill);
        expect(activeTheme.lyricHighlightStyle, ThemeLyricHighlight.glow);

        // The retired shape is normalized without losing other tokens.
        await app.themeEngine.applyPackageBytes(
          themeFixture(BuiltinThemes.editorialSharpId),
          saveToLibrary: false,
          persist: false,
        );
        expect(activeTheme.hasBothThemeModes, isTrue);
        expect(activeTheme.shapeStyle, ThemeShapeStyle.pill);
        expect(resolveRadius(20), greaterThan(20));
        expect(activeTheme.miniPlayerStyle, ThemeMiniPlayerStyle.docked);

        // Verify v3 export -> re-import round-trip preserves v3 fields
        final exported = await app.themeEngine.buildCurrentThemeBytes(
          name: 'V3 Roundtrip',
        );
        final decoded = YpmThemePackageLoader.loadFromBytes(exported);
        expect(decoded.manifest.schemaVersion, 3);
        expect(decoded.manifest.shape.style, ThemeShapeStyle.pill);
        expect(
          decoded.manifest.layout.miniPlayerStyle,
          ThemeMiniPlayerStyle.docked,
        );

        // Clean up global activeTheme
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
    'Dual-slot isolation, CJK fallback, and scoped export round-trip',
    (tester) async {
      final app = AppState();
      try {
        await tester.runAsync(() async {
          await app.themeEngine.updatePrefs(
            app.themeEngine.prefs.copyWith(reducedBlurMode: false),
          );
          await app.themeEngine.resetToDefault();
          app.applyTheme();
          final baseGround = P.ground;
          final baseAccent = accent;

          // 1. Apply standalone Lyrics theme -> main UI slot untouched
          final okLy = await app.themeEngine.applyPackageBytes(
            themeFixture(BuiltinThemes.lyricsVinylStageId),
            saveToLibrary: false,
            persist: true,
          );
          expect(okLy, isTrue);
          app.applyTheme();
          expect(activeTheme.hasUiPackage, isFalse);
          expect(activeTheme.hasLyricsPackage, isTrue);
          expect(activeTheme.lyricsThemeId, BuiltinThemes.lyricsVinylStageId);
          expect(P.ground, baseGround);
          expect(accent, baseAccent);

          // 2. Apply UI theme into UI slot -> Lyrics slot untouched
          final okUi = await app.themeEngine.applyPackageBytes(
            themeFixture(BuiltinThemes.editorialSharpId),
            saveToLibrary: false,
            targetScope: ThemeScope.ui,
            persist: true,
          );
          expect(okUi, isTrue);
          expect(activeTheme.hasUiPackage, isTrue);
          expect(activeTheme.uiThemeId, BuiltinThemes.editorialSharpId);
          expect(activeTheme.lyricsThemeId, BuiltinThemes.lyricsVinylStageId);
          expect(activeTheme.nowPlayingLayout, ThemeNowPlayingLayout.vinyl);

          // 3. CJK fallback slots resolve independently ahead of defaults
          await app.themeEngine.setCustomFont(
            forLyrics: false,
            forCjk: true,
            family: 'Microsoft YaHei UI',
          );
          await app.themeEngine.setCustomFont(
            forLyrics: true,
            forCjk: true,
            family: 'Noto Serif CJK SC',
          );
          expect(
            activeTheme.resolvedUiFontFallback.first,
            'Microsoft YaHei UI',
          );
          expect(
            activeTheme.resolvedLyricsFontFallback.first,
            'Noto Serif CJK SC',
          );

          // 4. Scoped exports round-trip cleanly
          final fullZip = await app.themeEngine.buildCurrentThemeBytes(
            name: 'Full Export',
            scope: ThemeScope.full,
          );
          final uiZip = await app.themeEngine.buildCurrentThemeBytes(
            name: 'UI Export',
            scope: ThemeScope.ui,
          );
          final lyZip = await app.themeEngine.buildCurrentThemeBytes(
            name: 'Lyrics Export',
            scope: ThemeScope.lyrics,
          );
          final fullM = YpmThemePackageLoader.loadFromBytes(fullZip).manifest;
          final uiM = YpmThemePackageLoader.loadFromBytes(uiZip).manifest;
          final lyM = YpmThemePackageLoader.loadFromBytes(lyZip).manifest;
          expect(fullM.scope, ThemeScope.full);
          expect(uiM.scope, ThemeScope.ui);
          expect(uiM.darkTokens != null || uiM.lightTokens != null, isTrue);
          expect(uiM.lyricsFont, isNull);
          expect(lyM.scope, ThemeScope.lyrics);
          expect(lyM.darkTokens, isNull);
          expect(lyM.lightTokens, isNull);
          expect(lyM.lyricsFont?.cjkFamily, 'Noto Serif CJK SC');

          // 5. Resetting UI slot leaves Lyrics slot intact
          await app.themeEngine.resetUiTheme();
          expect(activeTheme.hasUiPackage, isFalse);
          expect(activeTheme.hasLyricsPackage, isTrue);
          expect(activeTheme.lyricsThemeId, BuiltinThemes.lyricsVinylStageId);

          // 6. Resetting Lyrics slot clears lyrics slot
          await app.themeEngine.resetLyricsTheme();
          expect(activeTheme.hasLyricsPackage, isFalse);

          await app.themeEngine.resetToDefault();
          expect(activeTheme.isDefault, isTrue);
        });
      } finally {
        app.dispose();
      }
    },
  );
}
