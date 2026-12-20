// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  test('builds and loads valid .ypmtheme package with multi-weight fonts', () {
    final manifest = BuiltinThemes.minimalGlassManifest(includeBundledFonts: true);
    final fakeFont = Uint8List.fromList([0x00, 0x01, 0x00, 0x00, 0x41, 0x42]);
    final zip = YpmThemePackageBuilder.build(
      manifest: manifest,
      assets: {
        'assets/Archivo-400.ttf': fakeFont,
        'assets/Archivo-600.ttf': fakeFont,
        'assets/Archivo-700.ttf': fakeFont,
      },
    );

    final loaded = YpmThemePackageLoader.loadFromBytes(zip);
    expect(loaded.manifest.id, BuiltinThemes.minimalGlassId);
    expect(loaded.fontBytes.keys, contains('assets/Archivo-400.ttf'));
    expect(loaded.warnings, isEmpty);
  });

  test('rejects path traversal and unsupported font extensions', () {
    expect(YpmThemePackageLoader.normalizeArchivePath('../evil.ttf'), isNull);
    expect(YpmThemePackageLoader.normalizeArchivePath('/etc/passwd'), isNull);
    expect(YpmThemePackageLoader.normalizeArchivePath('C:\\evil.ttf'), isNull);
    expect(
      YpmThemePackageLoader.normalizeArchivePath('./assets/Archivo-400.ttf'),
      'assets/Archivo-400.ttf',
    );

    final badManifest = YpmThemeManifest(
      id: 'bad',
      name: 'Bad',
      version: '1.0.0',
      uiFont: const ThemeFontConfig(family: 'Bad', weights: {400: 'assets/evil.exe'}),
    );
    final zip = YpmThemePackageBuilder.build(
      manifest: badManifest,
      assets: {'assets/evil.exe': Uint8List.fromList([1, 2, 3])},
    );
    expect(
      () => YpmThemePackageLoader.loadFromBytes(zip),
      throwsA(isA<ThemePackageException>()),
    );
  });

  test('warns on low contrast and clamps out-of-range style values', () {
    final m = YpmThemeManifest.fromJson({
      'schemaVersion': 2,
      'id': 'clamped',
      'name': 'Clamped',
      'version': '1.0.0',
      'tokens': {
        'dark': {
          'background': '#111111',
          'textPrimary': '#222222',
          'glassBlur': 999,
          'glassOpacity': 0.01,
        },
      },
      'nowPlaying': {
        'lyricsFontSize': 500,
        'inactiveLyricsBlur': 42,
      },
    });
    expect(m.primaryTokens.glassBlur, 24.0);
    expect(m.primaryTokens.glassOpacity, 0.15);
    expect(m.nowPlaying.lyricsFontSize, 56.0);
    expect(m.nowPlaying.inactiveLyricsBlur, 4.0);

    final zip = YpmThemePackageBuilder.build(manifest: m);
    final loaded = YpmThemePackageLoader.loadFromBytes(zip);
    expect(loaded.warnings, isNotEmpty);
  });

  test('dynamic palette enforces maxSaturation and min contrast', () {
    const bg = 0xFF0E1015;
    final derived = deriveDynamicAccent(
      0xFFFF0000,
      dark: true,
      backgroundArgb: bg,
      maxSaturation: 0.55,
      enforceMinContrast: 4.5,
    );
    expect(contrastRatio(derived, bg), greaterThanOrEqualTo(4.5));
    expect(HslColor.fromArgb(derived).s, lessThanOrEqualTo(0.56));
  });

  test('both built-in demo themes satisfy WCAG AA contrast', () {
    for (final m in [
      BuiltinThemes.minimalGlassManifest(includeBundledFonts: false),
      BuiltinThemes.warmPaperManifest(includeBundledFonts: false),
    ]) {
      final tokens = m.primaryTokens;
      expect(contrastRatio(tokens.textPrimary, tokens.background), greaterThanOrEqualTo(4.5));
    }
  });
}
