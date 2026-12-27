// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show AssetManifest, rootBundle;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';

import '../helpers/theme_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'release assets and the initial library contain no theme presets',
    () async {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      expect(
        manifest.listAssets().where((path) => path.endsWith('.ypmtheme')),
        isEmpty,
      );
      final app = AppState();
      try {
        await app.themeEngine.init();
        expect(app.themeEngine.installedIds, isEmpty);
        for (final id in BuiltinThemes.allBuiltinIds) {
          expect(await app.themeEngine.applyThemeById(id), isFalse);
        }
        expect(activeTheme.isDefault, isTrue);
      } finally {
        app.dispose();
      }
    },
  );

  testWidgets('imports, reloads and resets user theme archives', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final app = AppState();
      try {
        await app.themeEngine.init();
        expect(activeTheme.isDefault, isTrue);

        final okGlass = await app.themeEngine.applyPackageBytes(
          themeFixture(BuiltinThemes.minimalGlassId, fonts: true),
        );
        expect(okGlass, isTrue, reason: app.themeEngine.statusMessage);
        expect(activeTheme.isDefault, isFalse);
        expect(activeTheme.isLight, isFalse);
        expect(activeTheme.uiFontFamily, 'MinimalGlassUI');
        expect(activeTheme.lyricsFontFamily, 'MinimalGlassLyrics');
        app.applyTheme();
        expect(P.ground, const Color(0xFF0E1015));

        final okWarm = await app.themeEngine.applyPackageBytes(
          themeFixture(BuiltinThemes.warmPaperId, fonts: true),
        );
        expect(okWarm, isTrue, reason: app.themeEngine.statusMessage);
        expect(activeTheme.isLight, isTrue);
        expect(activeTheme.compactTrackList, isTrue);
        expect(activeTheme.lyricsAlign, TextAlign.center);
        app.applyTheme();
        expect(P.ground, const Color(0xFFF7F3EB));

        expect(
          await app.themeEngine.applyThemeById(BuiltinThemes.minimalGlassId),
          isTrue,
        );
        expect(activeTheme.uiFontFamily, 'MinimalGlassUI');
        await app.themeEngine.resetToDefault();
        expect(activeTheme.isDefault, isTrue);
        app.applyTheme();
        expect(P.dark, isTrue);
      } finally {
        await app.themeEngine.removeInstalledTheme(
          BuiltinThemes.minimalGlassId,
        );
        await app.themeEngine.removeInstalledTheme(BuiltinThemes.warmPaperId);
        app.dispose();
      }
    });
    await tester.pump();
  });

  test(
    'upgrade drops only missing presets and preserves the imported lyrics slot',
    () async {
      final dir = Directory(p.join(AppState.supportDir(), 'themes'));
      await dir.create(recursive: true);
      const lyricsId = 'user-lyrics';
      const oldId = BuiltinThemes.editorialSharpId;
      final archive = File(p.join(dir.path, '$lyricsId.ypmtheme'));
      final bytes = YpmThemePackageBuilder.build(
        manifest: const YpmThemeManifest(
          id: lyricsId,
          name: 'My lyrics',
          version: '1.0.0',
          scope: ThemeScope.lyrics,
        ),
        assets: {},
      );
      await archive.writeAsBytes(bytes);
      final prefs = File(p.join(dir.path, 'prefs.json'));
      await prefs.writeAsString(
        jsonEncode({
          'activeThemeId': oldId,
          'activeUiThemeId': oldId,
          'activeLyricsThemeId': lyricsId,
          'shapeStyleOverride': 'sharp',
          'userAccentColorValue': 0xffc07086,
        }),
      );
      final app = AppState();
      try {
        await app.themeEngine.init();
        expect(activeTheme.shapeStyle, ThemeShapeStyle.pill);
        expect(activeTheme.hasUiPackage, isFalse);
        expect(activeTheme.lyricsThemeId, lyricsId);
        expect(await archive.readAsBytes(), orderedEquals(bytes));
        final saved = jsonDecode(await prefs.readAsString());
        expect(saved['activeThemeId'], lyricsId);
        expect(saved['activeUiThemeId'], isEmpty);
        expect(saved['activeLyricsThemeId'], lyricsId);
        expect(saved['shapeStyleOverride'], 'pill');
        expect(saved['userAccentColorValue'], 0xffc07086);
      } finally {
        await app.themeEngine.removeInstalledTheme(lyricsId);
        await app.themeEngine.resetToDefault();
        app.dispose();
      }
    },
  );

  test(
    'safe-mode sentinel automatically rolls back to default theme',
    () async {
      final lockDir = Directory(p.join(AppState.supportDir(), 'themes'));
      await lockDir.create(recursive: true);
      final lockFile = File(p.join(lockDir.path, 'applying.lock'));
      await lockFile.writeAsString('crash');

      final app = AppState();
      try {
        await app.themeEngine.init();
        expect(app.themeEngine.safeModeTriggered, isTrue);
        expect(activeTheme.isDefault, isTrue);
        expect(await lockFile.exists(), isFalse);
      } finally {
        app.dispose();
      }
    },
  );
}
