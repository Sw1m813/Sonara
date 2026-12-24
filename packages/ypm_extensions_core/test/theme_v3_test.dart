// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  // Minimal valid 1x1 PNG bytes
  final png1x1 = Uint8List.fromList(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2Z0AAAAASUVORK5CYII=',
    ),
  );
  final safeSvg = Uint8List.fromList(
    utf8.encode(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><circle cx="12" cy="12" r="8"/></svg>',
    ),
  );

  group('Theme Engine Schema v3', () {
    test('Schema v3 full manifest round-trips cleanly via JSON and ZIP', () {
      final manifest = YpmThemeManifest(
        schemaVersion: 3,
        id: 'com.example.full-v3',
        name: 'Full V3',
        version: '1.0.0',
        previewImage: 'assets/preview.png',
        darkTokens: const ThemePaletteTokens(
          dark: true,
          background: 0xFF0A0A0D,
          surface: 0xFF141418,
          raised: 0xFF1E1E24,
          hover: 0xFF282830,
          line: 0x1AFFFFFF,
          textPrimary: 0xFFFAFAFA,
          textSecondary: 0xFFA1A1AA,
          textFaint: 0xFF71717A,
          accent: 0xFF7C9CFF,
          accentSecondary: 0xFF5CE1E6,
          heart: 0xFFFF4D6D,
          danger: 0xFFE5484D,
          buttonPrimaryBg: 0xFF7C9CFF,
          buttonPrimaryFg: 0xFF0A0A0D,
          borderColor: 0x33FFFFFF,
          surfaceOpacity: 0.85,
          borderWidth: 1.0,
          shadowStrength: 1.2,
        ),
        shape: const ShapeThemeConfig(
          style: ThemeShapeStyle.sharp,
          radiusScale: 0.4,
          cardRadius: 4,
          buttonRadius: 2,
        ),
        background: const BackgroundThemeConfig(
          darkImage: 'assets/bg-dark.png',
          gradientColors: [0xFF090A10, 0xFF161926],
          gradientAngleDeg: 120,
          blur: 6,
          dim: 0.35,
          noiseOpacity: 0.05,
        ),
        typography: const TypographyThemeConfig(
          fontScale: 1.1,
          letterSpacingOffset: 0.2,
          weightOffset: 1,
        ),
        icons: const ThemeIconsConfig(
          tintMode: ThemeIconTintMode.original,
          scale: 1.05,
          overrides: {
            'play': 'assets/icons/play.svg',
            'heart-filled': 'assets/icons/heart.png',
          },
        ),
        motion: const MotionThemeConfig(
          speedScale: 0.8,
          curve: ThemeMotionCurve.snappy,
        ),
        nowPlaying: const NowPlayingThemeConfig(
          layoutStyle: ThemeNowPlayingLayout.vinyl,
          scrubberStyle: ThemeScrubberStyle.pill,
          lyricHighlight: ThemeLyricHighlight.glow,
          spectrumColor: 0xFF7C9CFF,
        ),
        layout: const LayoutThemeConfig(
          trackListDensity: ThemeListDensity.compact,
          sidebarStyle: ThemeSidebarStyle.floating,
          sidebarWidth: 68,
          miniPlayerStyle: ThemeMiniPlayerStyle.docked,
          mobileNavStyle: ThemeMobileNavStyle.floating,
        ),
      );

      final zip = YpmThemePackageBuilder.build(
        manifest: manifest,
        assets: {
          'assets/preview.png': png1x1,
          'assets/bg-dark.png': png1x1,
          'assets/icons/play.svg': safeSvg,
          'assets/icons/heart.png': png1x1,
        },
      );

      final loaded = YpmThemePackageLoader.loadFromBytes(zip);
      expect(loaded.manifest.schemaVersion, 3);
      expect(loaded.manifest.shape.style, ThemeShapeStyle.sharp);
      expect(loaded.manifest.typography.fontScale, 1.1);
      expect(loaded.manifest.motion.curve, ThemeMotionCurve.snappy);
      expect(
        loaded.manifest.nowPlaying.layoutStyle,
        ThemeNowPlayingLayout.vinyl,
      );
      expect(loaded.manifest.nowPlaying.scrubberStyle, ThemeScrubberStyle.pill);
      expect(
        loaded.manifest.nowPlaying.lyricHighlight,
        ThemeLyricHighlight.glow,
      );
      expect(loaded.manifest.layout.sidebarStyle, ThemeSidebarStyle.floating);
      expect(
        loaded.manifest.layout.mobileNavStyle,
        ThemeMobileNavStyle.floating,
      );
      expect(loaded.manifest.darkTokens?.heart, 0xFFFF4D6D);
      expect(loaded.imageBytes.length, 2);
      expect(loaded.iconBytes.length, 2);
      expect(loaded.warnings, isEmpty);
    });

    test('Backward-compatible with Schema v1 and v2 manifests', () {
      for (final ver in [1, 2]) {
        final m = YpmThemeManifest.fromJson({
          'schemaVersion': ver,
          'id': 'legacy-v$ver',
          'name': 'Legacy $ver',
          'tokens': {
            'dark': {'background': '#0B0B0D', 'textPrimary': '#F7F7F8'},
          },
        });
        expect(m.schemaVersion, ver);
        expect(m.shape.style, ThemeShapeStyle.squircle);
        expect(m.layout.sidebarStyle, ThemeSidebarStyle.rail);
        expect(m.nowPlaying.layoutStyle, ThemeNowPlayingLayout.classic);
        expect(m.motion.speedScale, 1.0);
      }
    });

    test(
      'Rejects unsafe SVG icon payloads (script, DOCTYPE, ENTITY, onload)',
      () {
        const badSvgs = [
          '<svg><script>alert(1)</script></svg>',
          '<!DOCTYPE svg><svg></svg>',
          '<!ENTITY xxe "evil"><svg></svg>',
          '<svg onload="alert(1)"></svg>',
          '<svg><a href="javascript:alert(1)"/></svg>',
        ];
        for (final bad in badSvgs) {
          final m = const YpmThemeManifest(
            id: 'bad-svg',
            name: 'Bad SVG',
            version: '1.0.0',
            icons: ThemeIconsConfig(overrides: {'play': 'assets/play.svg'}),
          );
          final zip = YpmThemePackageBuilder.build(
            manifest: m,
            assets: {'assets/play.svg': Uint8List.fromList(utf8.encode(bad))},
          );
          expect(
            () => YpmThemePackageLoader.loadFromBytes(zip),
            throwsA(isA<ThemePackageException>()),
            reason: 'Should reject SVG: $bad',
          );
        }
      },
    );

    test('All 6 built-in v3 manifests are valid with high contrast', () {
      final list = [
        BuiltinThemes.minimalGlassManifest(includeBundledFonts: false),
        BuiltinThemes.warmPaperManifest(includeBundledFonts: false),
        BuiltinThemes.vinylNoirManifest(includeBundledFonts: false),
        BuiltinThemes.editorialSharpManifest(includeBundledFonts: false),
        BuiltinThemes.lyricsVinylStageManifest(includeBundledFonts: false),
        BuiltinThemes.lyricsNeonImmersiveManifest(includeBundledFonts: false),
      ];
      expect(list.length, BuiltinThemes.allBuiltinIds.length);
      for (final m in list) {
        final zip = YpmThemePackageBuilder.build(manifest: m);
        final loaded = YpmThemePackageLoader.loadFromBytes(zip);
        expect(loaded.manifest.schemaVersion, 3);
        expect(loaded.warnings, isEmpty, reason: '${m.id} contrast warnings');
      }
      expect(BuiltinThemes.editorialSharpManifest().darkTokens, isNotNull);
      expect(BuiltinThemes.editorialSharpManifest().lightTokens, isNotNull);
      expect(BuiltinThemes.lyricsVinylStageManifest().scope, ThemeScope.lyrics);
      expect(
        BuiltinThemes.lyricsNeonImmersiveManifest().scope,
        ThemeScope.lyrics,
      );
    });

    test('Dual-slot scope, CJK font fallback, .ttc fonts, and independent lyrics domain round-trip', () {
      final fakeTtc = Uint8List.fromList([0x74, 0x74, 0x63, 0x66, 0, 1, 0, 0]);
      final m = YpmThemeManifest(
        schemaVersion: 3,
        scope: ThemeScope.lyrics,
        id: 'com.example.lyrics-cjk',
        name: 'Lyrics CJK Test',
        version: '1.0.0',
        lyricsFont: const ThemeFontConfig(
          family: 'LyricsLatin',
          weights: {},
          cjkFamily: 'LyricsCJK',
          cjkWeights: {400: 'fonts/lyrics-cjk.ttc'},
          fallback: ['Noto Serif CJK SC', 'Microsoft YaHei UI'],
        ),
        nowPlaying: const NowPlayingThemeConfig(
          layoutStyle: ThemeNowPlayingLayout.vinyl,
          backgroundColor: 0xFF14110F,
          backgroundImage: 'assets/lyrics-bg.png',
          backgroundGradient: [0xFF1B1410, 0xFF0C0A09],
          backgroundGradientAngleDeg: 145,
          backgroundBlur: 8,
          backgroundDim: 0.4,
          backgroundNoiseOpacity: 0.04,
          textColor: 0xFFFFF8EE,
          secondaryTextColor: 0xFFD2C0AA,
          accentColor: 0xFFF6C453,
        ),
      );
      final zip = YpmThemePackageBuilder.build(
        manifest: m,
        assets: {
          'fonts/lyrics-cjk.ttc': fakeTtc,
          'assets/lyrics-bg.png': png1x1,
        },
      );
      final loaded = YpmThemePackageLoader.loadFromBytes(zip);
      expect(loaded.manifest.scope, ThemeScope.lyrics);
      expect(loaded.manifest.lyricsFont?.cjkFamily, 'LyricsCJK');
      expect(
        loaded.manifest.lyricsFont?.cjkWeights[400],
        'fonts/lyrics-cjk.ttc',
      );
      expect(loaded.manifest.lyricsFont?.fallback, [
        'Noto Serif CJK SC',
        'Microsoft YaHei UI',
      ]);
      expect(loaded.fontBytes.containsKey('fonts/lyrics-cjk.ttc'), isTrue);
      expect(loaded.imageBytes.containsKey('assets/lyrics-bg.png'), isTrue);
      expect(loaded.manifest.nowPlaying.backgroundColor, 0xFF14110F);
      expect(loaded.manifest.nowPlaying.textColor, 0xFFFFF8EE);
      expect(loaded.manifest.nowPlaying.secondaryTextColor, 0xFFD2C0AA);
      expect(loaded.manifest.nowPlaying.accentColor, 0xFFF6C453);
    });
  });
}
