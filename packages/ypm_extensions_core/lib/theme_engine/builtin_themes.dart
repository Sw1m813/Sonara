// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'theme_schema.dart';

/// Built-in SIL OFL compliant demonstration themes (Schema v3) bundled with both apps.
class BuiltinThemes {
  const BuiltinThemes._();

  static const String minimalGlassId = 'theme-minimal-glass';
  static const String warmPaperId = 'theme-warm-paper';
  static const String vinylNoirId = 'theme-vinyl-noir';
  static const String editorialSharpId = 'theme-editorial-sharp';
  static const String lyricsVinylStageId = 'theme-lyrics-vinyl-stage';
  static const String lyricsNeonImmersiveId = 'theme-lyrics-neon-immersive';

  static const List<String> builtinFullIds = [
    minimalGlassId,
    warmPaperId,
    vinylNoirId,
    editorialSharpId,
  ];

  static const List<String> builtinLyricsIds = [
    lyricsVinylStageId,
    lyricsNeonImmersiveId,
  ];

  static const List<String> allBuiltinIds = [
    ...builtinFullIds,
    ...builtinLyricsIds,
  ];

  static YpmThemeManifest minimalGlassManifest({
    bool includeBundledFonts = true,
  }) => YpmThemeManifest(
    schemaVersion: ypmThemeSchemaVersion,
    id: minimalGlassId,
    name: 'Minimal Glass',
    version: '2.0.0',
    author: 'Sw1m813',
    description: 'Deep obsidian glassmorphic theme with crisp indigo accent and subtle gradient backdrop (SIL OFL Archivo fonts).',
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
      line: 0x1AFFFFFF,
      textPrimary: 0xFFF5F7FA,
      textSecondary: 0xFFA7B0C2,
      textFaint: 0xFF7D8699,
      accent: 0xFF8C7DFF,
      accentSecondary: 0xFF5CE1E6,
      floating: 0xFF151923,
      radiusMd: 14,
      glassBlur: 20,
      glassOpacity: 0.65,
      surfaceOpacity: 0.82,
      borderWidth: 0.5,
      borderColor: 0x24FFFFFF,
      shadowStrength: 1.15,
    ),
    shape: const ShapeThemeConfig(
      style: ThemeShapeStyle.squircle,
      radiusScale: 1.1,
    ),
    background: const BackgroundThemeConfig(
      gradientColors: [0xFF0A0D16, 0xFF15192D, 0xFF0C1220],
      gradientAngleDeg: 135,
      dim: 0.25,
    ),
    nowPlaying: const NowPlayingThemeConfig(
      lyricsAlign: ThemeLyricsAlign.left,
      lyricsFontSize: 40,
      lyricsLineHeight: 1.35,
      translationScale: 0.48,
      inactiveLyricsBlur: 1.5,
      coverRadius: 18,
      paletteMixStrength: 0.48,
      layoutStyle: ThemeNowPlayingLayout.immersive,
      scrubberStyle: ThemeScrubberStyle.bar,
      lyricHighlight: ThemeLyricHighlight.standard,
    ),
    layout: const LayoutThemeConfig(
      trackListDensity: ThemeListDensity.comfortable,
      showSidebar: true,
      sidebarStyle: ThemeSidebarStyle.rail,
      miniPlayerStyle: ThemeMiniPlayerStyle.floating,
      mobileNavStyle: ThemeMobileNavStyle.docked,
    ),
    dynamicPalette: const DynamicPaletteConfig(
      enabled: true,
      maxSaturation: 0.58,
      enforceMinContrast: 4.5,
    ),
    desktopLyrics: const DesktopLyricsThemeConfig(
      style: ThemeDesktopLyricsStyle.card,
      backgroundColor: 0xFF151923,
      backgroundOpacity: 0.84,
      borderColor: 0x2EFFFFFF,
      cornerRadius: 20,
      coverRadius: 14,
      glow: false,
    ),
  );

  static YpmThemeManifest warmPaperManifest({
    bool includeBundledFonts = true,
  }) => YpmThemeManifest(
    schemaVersion: ypmThemeSchemaVersion,
    id: warmPaperId,
    name: 'Warm Paper',
    version: '2.0.0',
    author: 'Sw1m813',
    description: 'Warm sunlit paper light theme with terracotta accent, soft shadows, and compact track density (SIL OFL Archivo fonts).',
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
      line: 0x1A1F1B16,
      textPrimary: 0xFF1F1B16,
      textSecondary: 0xFF5A5147,
      textFaint: 0xFF7D7265,
      accent: 0xFFC25B3F,
      accentSecondary: 0xFF3E7B6A,
      floating: 0xFFFBF8F2,
      thumb: 0xFFFFFFFF,
      buttonPrimaryBg: 0xFF1F1B16,
      buttonPrimaryFg: 0xFFF7F3EB,
      radiusMd: 10,
      glassBlur: 12,
      glassOpacity: 0.85,
      surfaceOpacity: 0.94,
      borderWidth: 0.5,
      borderColor: 0x1C1F1B16,
      shadowStrength: 0.65,
    ),
    shape: const ShapeThemeConfig(
      style: ThemeShapeStyle.rounded,
      radiusScale: 0.9,
    ),
    background: const BackgroundThemeConfig(
      lightGradientColors: [0xFFF8F4EC, 0xFFF1E8DA, 0xFFECE2D0],
      gradientAngleDeg: 155,
      dim: 0.12,
      noiseOpacity: 0.03,
    ),
    nowPlaying: const NowPlayingThemeConfig(
      lyricsAlign: ThemeLyricsAlign.center,
      lyricsFontSize: 38,
      lyricsLineHeight: 1.4,
      translationScale: 0.46,
      inactiveLyricsBlur: 0.8,
      coverRadius: 12,
      paletteMixStrength: 0.35,
      layoutStyle: ThemeNowPlayingLayout.centered,
      scrubberStyle: ThemeScrubberStyle.thin,
      lyricHighlight: ThemeLyricHighlight.accent,
    ),
    layout: const LayoutThemeConfig(
      trackListDensity: ThemeListDensity.compact,
      showSidebar: true,
      sidebarStyle: ThemeSidebarStyle.rail,
      miniPlayerStyle: ThemeMiniPlayerStyle.docked,
      mobileNavStyle: ThemeMobileNavStyle.docked,
    ),
    dynamicPalette: const DynamicPaletteConfig(
      enabled: true,
      maxSaturation: 0.50,
      enforceMinContrast: 4.5,
    ),
    desktopLyrics: const DesktopLyricsThemeConfig(
      style: ThemeDesktopLyricsStyle.card,
      backgroundColor: 0xFFFBF8F2,
      backgroundOpacity: 0.94,
      borderColor: 0x241F1B16,
      textColor: 0xFF1F1B16,
      secondaryTextColor: 0xFF6B6257,
      accentColor: 0xFFB85C38,
      progressColor: 0xFFB85C38,
      cornerRadius: 18,
      coverRadius: 12,
      glow: false,
    ),
  );

  static YpmThemeManifest vinylNoirManifest({
    bool includeBundledFonts = true,
  }) => YpmThemeManifest(
    schemaVersion: ypmThemeSchemaVersion,
    id: vinylNoirId,
    name: 'Vinyl Noir',
    version: '1.0.0',
    author: 'Sw1m813',
    description: 'Studio obsidian vinyl theme with warm amber glow, floating navigation, spinning disc, and subtle analog grain.',
    uiFont: includeBundledFonts
        ? const ThemeFontConfig(
            family: 'VinylNoirUI',
            weights: {
              400: './assets/Archivo-400.ttf',
              600: './assets/Archivo-600.ttf',
              700: './assets/Archivo-700.ttf',
            },
          )
        : null,
    lyricsFont: includeBundledFonts
        ? const ThemeFontConfig(
            family: 'VinylNoirLyrics',
            weights: {
              600: './assets/Archivo-600.ttf',
              700: './assets/Archivo-700.ttf',
            },
          )
        : null,
    darkTokens: const ThemePaletteTokens(
      dark: true,
      background: 0xFF0A0908,
      surface: 0xFF151311,
      raised: 0xFF201D19,
      hover: 0xFF2B2620,
      line: 0x1CF2B84B,
      textPrimary: 0xFFF7F2E8,
      textSecondary: 0xFFB8AD9B,
      textFaint: 0xFF837868,
      accent: 0xFFF2B84B,
      accentSecondary: 0xFFE07A5F,
      floating: 0xFF161310,
      heart: 0xFFE07A5F,
      buttonPrimaryBg: 0xFFF2B84B,
      buttonPrimaryFg: 0xFF14110D,
      radiusMd: 18,
      glassBlur: 18,
      glassOpacity: 0.72,
      surfaceOpacity: 0.84,
      borderWidth: 0.5,
      borderColor: 0x26F2B84B,
      shadowStrength: 1.35,
    ),
    shape: const ShapeThemeConfig(
      style: ThemeShapeStyle.pill,
      radiusScale: 1.15,
    ),
    background: const BackgroundThemeConfig(
      gradientColors: [0xFF080706, 0xFF1B140C, 0xFF0C0A09],
      gradientAngleDeg: 145,
      dim: 0.2,
      noiseOpacity: 0.04,
    ),
    motion: const MotionThemeConfig(
      speedScale: 1.1,
      curve: ThemeMotionCurve.smooth,
    ),
    nowPlaying: const NowPlayingThemeConfig(
      lyricsAlign: ThemeLyricsAlign.left,
      lyricsFontSize: 42,
      lyricsLineHeight: 1.32,
      translationScale: 0.48,
      inactiveLyricsBlur: 2.0,
      coverRadius: 28,
      paletteMixStrength: 0.42,
      layoutStyle: ThemeNowPlayingLayout.vinyl,
      scrubberStyle: ThemeScrubberStyle.pill,
      lyricHighlight: ThemeLyricHighlight.glow,
      spectrumColor: 0xFFF2B84B,
    ),
    layout: const LayoutThemeConfig(
      trackListDensity: ThemeListDensity.comfortable,
      showSidebar: true,
      sidebarStyle: ThemeSidebarStyle.floating,
      sidebarWidth: 72,
      miniPlayerStyle: ThemeMiniPlayerStyle.floating,
      mobileNavStyle: ThemeMobileNavStyle.floating,
    ),
    dynamicPalette: const DynamicPaletteConfig(
      enabled: false,
      maxSaturation: 0.6,
      enforceMinContrast: 4.5,
    ),
    desktopLyrics: const DesktopLyricsThemeConfig(
      style: ThemeDesktopLyricsStyle.card,
      backgroundColor: 0xFF161310,
      backgroundOpacity: 0.90,
      borderColor: 0x33F59E0B,
      textColor: 0xFFFAF5EC,
      secondaryTextColor: 0xFFB8A992,
      accentColor: 0xFFF59E0B,
      progressColor: 0xFFF59E0B,
      cornerRadius: 20,
      coverRadius: 14,
      glow: true,
    ),
  );

  static YpmThemeManifest editorialSharpManifest({
    bool includeBundledFonts = true,
  }) => YpmThemeManifest(
    schemaVersion: ypmThemeSchemaVersion,
    id: editorialSharpId,
    name: 'Editorial Sharp',
    version: '1.0.0',
    author: 'Sw1m813',
    description: 'Crisp Swiss-editorial dual-mode theme with sharp corners, hairline borders, docked player bar, and compact density.',
    uiFont: includeBundledFonts
        ? const ThemeFontConfig(
            family: 'EditorialUI',
            weights: {
              400: './assets/Archivo-400.ttf',
              600: './assets/Archivo-600.ttf',
              700: './assets/Archivo-700.ttf',
            },
          )
        : null,
    lyricsFont: includeBundledFonts
        ? const ThemeFontConfig(
            family: 'EditorialLyrics',
            weights: {
              600: './assets/Archivo-600.ttf',
              700: './assets/Archivo-700.ttf',
            },
          )
        : null,
    darkTokens: const ThemePaletteTokens(
      dark: true,
      background: 0xFF0C0C0E,
      surface: 0xFF141417,
      raised: 0xFF1C1C21,
      hover: 0xFF26262D,
      line: 0x26FFFFFF,
      textPrimary: 0xFFFAFAFA,
      textSecondary: 0xFFA1A1AA,
      textFaint: 0xFF71717A,
      accent: 0xFFFF4D4D,
      accentSecondary: 0xFFFAFAFA,
      floating: 0xFF121215,
      buttonPrimaryBg: 0xFFFAFAFA,
      buttonPrimaryFg: 0xFF0C0C0E,
      radiusMd: 2,
      glassBlur: 0,
      glassOpacity: 0.96,
      surfaceOpacity: 1.0,
      borderWidth: 1.0,
      borderColor: 0x24FFFFFF,
      shadowStrength: 0.0,
    ),
    lightTokens: const ThemePaletteTokens(
      dark: false,
      background: 0xFFFAFAFA,
      surface: 0xFFF1F1F3,
      raised: 0xFFE6E6EA,
      hover: 0xFFD9D9E0,
      line: 0x2409090B,
      textPrimary: 0xFF09090B,
      textSecondary: 0xFF52525B,
      textFaint: 0xFF71717A,
      accent: 0xFFD62828,
      accentSecondary: 0xFF09090B,
      floating: 0xFFFFFFFF,
      buttonPrimaryBg: 0xFF09090B,
      buttonPrimaryFg: 0xFFFAFAFA,
      radiusMd: 2,
      glassBlur: 0,
      glassOpacity: 0.98,
      surfaceOpacity: 1.0,
      borderWidth: 1.0,
      borderColor: 0x2209090B,
      shadowStrength: 0.0,
    ),
    shape: const ShapeThemeConfig(
      style: ThemeShapeStyle.sharp,
      radiusScale: 0.15,
      cardRadius: 2,
      buttonRadius: 2,
    ),
    typography: const TypographyThemeConfig(
      fontScale: 0.98,
      letterSpacingOffset: 0.15,
      weightOffset: 0,
    ),
    motion: const MotionThemeConfig(
      speedScale: 0.75,
      curve: ThemeMotionCurve.snappy,
    ),
    nowPlaying: const NowPlayingThemeConfig(
      lyricsAlign: ThemeLyricsAlign.center,
      lyricsFontSize: 38,
      lyricsLineHeight: 1.38,
      translationScale: 0.45,
      inactiveLyricsBlur: 0.0,
      coverRadius: 2,
      paletteMixStrength: 0.25,
      layoutStyle: ThemeNowPlayingLayout.centered,
      scrubberStyle: ThemeScrubberStyle.thin,
      lyricHighlight: ThemeLyricHighlight.accent,
      spectrumColor: 0xFFFF4D4D,
    ),
    layout: const LayoutThemeConfig(
      trackListDensity: ThemeListDensity.compact,
      showSidebar: true,
      sidebarStyle: ThemeSidebarStyle.compact,
      sidebarWidth: 56,
      miniPlayerStyle: ThemeMiniPlayerStyle.docked,
      mobileNavStyle: ThemeMobileNavStyle.docked,
    ),
    dynamicPalette: const DynamicPaletteConfig(
      enabled: false,
      maxSaturation: 0.45,
      enforceMinContrast: 4.5,
    ),
  );

  static YpmThemeManifest lyricsVinylStageManifest({
    bool includeBundledFonts = true,
  }) => YpmThemeManifest(
    schemaVersion: ypmThemeSchemaVersion,
    scope: ThemeScope.lyrics,
    id: lyricsVinylStageId,
    name: 'Vinyl Stage',
    version: '1.0.0',
    author: 'Sw1m813',
    description: 'Standalone lyrics-only obsidian & warm gold stage theme with spinning vinyl disc and glowing lyrics.',
    lyricsFont: includeBundledFonts
        ? const ThemeFontConfig(
            family: 'VinylStageLyrics',
            weights: {
              600: './assets/Archivo-600.ttf',
              700: './assets/Archivo-700.ttf',
            },
          )
        : null,
    nowPlaying: const NowPlayingThemeConfig(
      lyricsAlign: ThemeLyricsAlign.left,
      lyricsFontSize: 42,
      lyricsLineHeight: 1.32,
      translationScale: 0.48,
      inactiveLyricsBlur: 2.2,
      coverRadius: 28,
      paletteMixStrength: 0.32,
      layoutStyle: ThemeNowPlayingLayout.vinyl,
      scrubberStyle: ThemeScrubberStyle.pill,
      lyricHighlight: ThemeLyricHighlight.glow,
      spectrumColor: 0xFFF2B84B,
      backgroundColor: 0xFF0B0908,
      backgroundGradient: [0xFF0A0806, 0xFF1F160C, 0xFF0B0908],
      backgroundGradientAngleDeg: 145,
      backgroundDim: 0.25,
      backgroundNoiseOpacity: 0.04,
      textColor: 0xFFFFF8EC,
      secondaryTextColor: 0xFFD9C7A6,
      accentColor: 0xFFF2B84B,
    ),
  );

  static YpmThemeManifest lyricsNeonImmersiveManifest({
    bool includeBundledFonts = true,
  }) => YpmThemeManifest(
    schemaVersion: ypmThemeSchemaVersion,
    scope: ThemeScope.lyrics,
    id: lyricsNeonImmersiveId,
    name: 'Neon Immersive',
    version: '1.0.0',
    author: 'Sw1m813',
    description: 'Standalone lyrics-only indigo-cyan immersive stage theme with centered lyrics and hairline scrubber.',
    lyricsFont: includeBundledFonts
        ? const ThemeFontConfig(
            family: 'NeonImmersiveLyrics',
            weights: {
              600: './assets/Archivo-600.ttf',
              700: './assets/Archivo-700.ttf',
            },
          )
        : null,
    nowPlaying: const NowPlayingThemeConfig(
      lyricsAlign: ThemeLyricsAlign.center,
      lyricsFontSize: 40,
      lyricsLineHeight: 1.36,
      translationScale: 0.48,
      inactiveLyricsBlur: 3.0,
      coverRadius: 24,
      paletteMixStrength: 0.62,
      layoutStyle: ThemeNowPlayingLayout.immersive,
      scrubberStyle: ThemeScrubberStyle.thin,
      lyricHighlight: ThemeLyricHighlight.accent,
      spectrumColor: 0xFF67E8F9,
      backgroundColor: 0xFF070815,
      backgroundGradient: [0xFF070815, 0xFF150E2E, 0xFF07131E],
      backgroundGradientAngleDeg: 130,
      backgroundDim: 0.3,
      textColor: 0xFFF5FAFF,
      secondaryTextColor: 0xB8C7E2F0,
      accentColor: 0xFF67E8F9,
    ),
    desktopLyrics: const DesktopLyricsThemeConfig(
      style: ThemeDesktopLyricsStyle.classic,
      backgroundColor: 0xFF070815,
      backgroundOpacity: 0.72,
      borderColor: 0x5567E8F9,
      textColor: 0xFFF5FAFF,
      secondaryTextColor: 0xB8C7E2F0,
      accentColor: 0xFF67E8F9,
      progressColor: 0xFF67E8F9,
      cornerRadius: 20,
      glow: true,
    ),
  );
}
