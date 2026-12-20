// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'theme_schema.dart';

/// Built-in SIL OFL compliant demonstration themes bundled with both apps.
class BuiltinThemes {
  const BuiltinThemes._();

  static const String minimalGlassId = 'theme-minimal-glass';
  static const String warmPaperId = 'theme-warm-paper';

  static YpmThemeManifest minimalGlassManifest({bool includeBundledFonts = true}) =>
      YpmThemeManifest(
        id: minimalGlassId,
        name: 'Minimal Glass',
        version: '1.0.0',
        author: 'Sw1m813',
        description: 'Deep obsidian glassmorphic theme with crisp indigo accent (SIL OFL Archivo fonts).',
        uiFont: includeBundledFonts
            ? const ThemeFontConfig(
                family: 'MinimalGlassUI',
                weights: {
                  400: './assets/Archivo-400.ttf',
                  600: './assets/Archivo-600.ttf',
                  700: './assets/Archivo-700.ttf',
                },
              )
            : null,
        lyricsFont: includeBundledFonts
            ? const ThemeFontConfig(
                family: 'MinimalGlassLyrics',
                weights: {
                  600: './assets/Archivo-600.ttf',
                  700: './assets/Archivo-700.ttf',
                },
              )
            : null,
        darkTokens: const ThemePaletteTokens(
          dark: true,
          background: 0xFF0E1015,
          surface: 0xFF171A22,
          raised: 0xFF212633,
          hover: 0xFF2C3344,
          line: 0x16FFFFFF,
          textPrimary: 0xFFF5F7FA,
          textSecondary: 0xFFA7B0C2,
          textFaint: 0xFF7D8699,
          accent: 0xFF8C7DFF,
          radiusMd: 14,
          glassBlur: 20,
          glassOpacity: 0.65,
        ),
        nowPlaying: const NowPlayingThemeConfig(
          lyricsAlign: ThemeLyricsAlign.left,
          lyricsFontSize: 40,
          lyricsLineHeight: 1.35,
          translationScale: 0.48,
          inactiveLyricsBlur: 1.5,
          coverRadius: 18,
          paletteMixStrength: 0.48,
        ),
        layout: const LayoutThemeConfig(
          trackListDensity: ThemeListDensity.comfortable,
          showSidebar: true,
        ),
        dynamicPalette: const DynamicPaletteConfig(
          enabled: true,
          maxSaturation: 0.58,
          enforceMinContrast: 4.5,
        ),
      );

  static YpmThemeManifest warmPaperManifest({bool includeBundledFonts = true}) =>
      YpmThemeManifest(
        id: warmPaperId,
        name: 'Warm Paper',
        version: '1.0.0',
        author: 'Sw1m813',
        description: 'Warm sunlit paper light theme with terracotta accent and compact track density (SIL OFL Archivo fonts).',
        uiFont: includeBundledFonts
            ? const ThemeFontConfig(
                family: 'WarmPaperUI',
                weights: {
                  400: './assets/Archivo-400.ttf',
                  600: './assets/Archivo-600.ttf',
                  700: './assets/Archivo-700.ttf',
                },
              )
            : null,
        lyricsFont: includeBundledFonts
            ? const ThemeFontConfig(
                family: 'WarmPaperLyrics',
                weights: {
                  600: './assets/Archivo-600.ttf',
                  700: './assets/Archivo-700.ttf',
                },
              )
            : null,
        lightTokens: const ThemePaletteTokens(
          dark: false,
          background: 0xFFF7F3EB,
          surface: 0xFFEFE9DD,
          raised: 0xFFE5DDD0,
          hover: 0xFFD9CFBE,
          line: 0x181F1B16,
          textPrimary: 0xFF1F1B16,
          textSecondary: 0xFF5A5147,
          textFaint: 0xFF7D7265,
          accent: 0xFFC25B3F,
          radiusMd: 10,
          glassBlur: 12,
          glassOpacity: 0.82,
        ),
        nowPlaying: const NowPlayingThemeConfig(
          lyricsAlign: ThemeLyricsAlign.center,
          lyricsFontSize: 38,
          lyricsLineHeight: 1.4,
          translationScale: 0.46,
          inactiveLyricsBlur: 0.8,
          coverRadius: 12,
          paletteMixStrength: 0.35,
        ),
        layout: const LayoutThemeConfig(
          trackListDensity: ThemeListDensity.compact,
          showSidebar: true,
        ),
        dynamicPalette: const DynamicPaletteConfig(
          enabled: true,
          maxSaturation: 0.50,
          enforceMinContrast: 4.5,
        ),
      );
}
