// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';
import 'package:yesplaymusic/state.dart';
import 'package:yesplaymusic/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('loads both built-in .ypmtheme archives and resets cleanly', (tester) async {
    await tester.runAsync(() async {
      final app = AppState();
      try {
        await app.themeEngine.init();
        expect(activeTheme.isDefault, isTrue);

        final okGlass = await app.themeEngine.applyThemeById(
          BuiltinThemes.minimalGlassId,
        );
        expect(okGlass, isTrue, reason: app.themeEngine.statusMessage);
        expect(activeTheme.isDefault, isFalse);
        expect(activeTheme.isLight, isFalse);
        expect(activeTheme.uiFontFamily, 'MinimalGlassUI');
        expect(activeTheme.lyricsFontFamily, 'MinimalGlassLyrics');
        app.applyTheme();
        expect(P.ground, const Color(0xFF0E1015));

        final okWarm = await app.themeEngine.applyThemeById(
          BuiltinThemes.warmPaperId,
        );
        expect(okWarm, isTrue, reason: app.themeEngine.statusMessage);
        expect(activeTheme.isLight, isTrue);
        expect(activeTheme.compactTrackList, isTrue);
        expect(activeTheme.lyricsAlign, TextAlign.center);
        app.applyTheme();
        expect(P.ground, const Color(0xFFF7F3EB));

        await app.themeEngine.resetToDefault();
        expect(activeTheme.isDefault, isTrue);
        app.applyTheme();
        expect(P.dark, isTrue);
      } finally {
        app.dispose();
      }
    });
    await tester.pump();
  });

  test('safe-mode sentinel automatically rolls back to default theme', () async {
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
  });
}
