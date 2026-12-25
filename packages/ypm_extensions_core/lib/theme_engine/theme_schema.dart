// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'theme_color_math.dart';

/// Current declarative `.ypmtheme` schema version (backward-compatible with v1 and v2).
const int ypmThemeSchemaVersion = 3;

/// Lyrics horizontal alignment supported by `theme_engine`.
enum ThemeLyricsAlign {
  left,
  center,
  right;

  static ThemeLyricsAlign fromWire(String? raw) => switch (raw) {
    'center' => ThemeLyricsAlign.center,
    'right' => ThemeLyricsAlign.right,
    _ => ThemeLyricsAlign.left,
  };
}

/// Track list row density preset.
enum ThemeListDensity {
  compact,
  comfortable;

  static ThemeListDensity fromWire(String? raw) => raw == 'compact'
      ? ThemeListDensity.compact
      : ThemeListDensity.comfortable;
}

/// Global corner contour style applied across cards, buttons, covers, and dialogs.
enum ThemeShapeStyle {
  squircle,
  rounded,
  sharp,
  pill;

  static ThemeShapeStyle fromWire(String? raw) => switch (raw) {
    'rounded' => ThemeShapeStyle.rounded,
    'sharp' => ThemeShapeStyle.sharp,
    'pill' => ThemeShapeStyle.pill,
    _ => ThemeShapeStyle.squircle,
  };
}

/// Whether custom icon overrides inherit dynamic tinting or keep original colors.
enum ThemeIconTintMode {
  tint,
  original;

  static ThemeIconTintMode fromWire(String? raw) =>
      raw == 'original' ? ThemeIconTintMode.original : ThemeIconTintMode.tint;
}

/// Desktop navigation sidebar presentation style.
enum ThemeSidebarStyle {
  rail,
  floating,
  compact,
  hidden;

  static ThemeSidebarStyle fromWire(String? raw) => switch (raw) {
    'floating' => ThemeSidebarStyle.floating,
    'compact' => ThemeSidebarStyle.compact,
    'hidden' => ThemeSidebarStyle.hidden,
    _ => ThemeSidebarStyle.rail,
  };
}

/// Mini player bar presentation style on desktop and mobile.
enum ThemeMiniPlayerStyle {
  floating,
  docked,
  compact;

  static ThemeMiniPlayerStyle fromWire(String? raw) => switch (raw) {
    'docked' => ThemeMiniPlayerStyle.docked,
    'compact' => ThemeMiniPlayerStyle.compact,
    _ => ThemeMiniPlayerStyle.floating,
  };
}

/// Android bottom navigation bar presentation style.
enum ThemeMobileNavStyle {
  docked,
  floating;

  static ThemeMobileNavStyle fromWire(String? raw) => raw == 'floating'
      ? ThemeMobileNavStyle.floating
      : ThemeMobileNavStyle.docked;
}

/// Now Playing page visual layout preset.
enum ThemeNowPlayingLayout {
  classic,
  centered,
  vinyl,
  immersive;

  static ThemeNowPlayingLayout fromWire(String? raw) => switch (raw) {
    'centered' => ThemeNowPlayingLayout.centered,
    'vinyl' => ThemeNowPlayingLayout.vinyl,
    'immersive' => ThemeNowPlayingLayout.immersive,
    _ => ThemeNowPlayingLayout.classic,
  };
}

/// Progress scrubber visual style in Now Playing.
enum ThemeScrubberStyle {
  bar,
  pill,
  thin;

  static ThemeScrubberStyle fromWire(String? raw) => switch (raw) {
    'pill' => ThemeScrubberStyle.pill,
    'thin' => ThemeScrubberStyle.thin,
    _ => ThemeScrubberStyle.bar,
  };
}

/// Active lyric line emphasis style.
enum ThemeLyricHighlight {
  standard,
  glow,
  accent;

  static ThemeLyricHighlight fromWire(String? raw) => switch (raw) {
    'glow' => ThemeLyricHighlight.glow,
    'accent' => ThemeLyricHighlight.accent,
    _ => ThemeLyricHighlight.standard,
  };
}

/// Global animation easing curve preset.
enum ThemeMotionCurve {
  spring,
  snappy,
  smooth,
  linear;

  static ThemeMotionCurve fromWire(String? raw) => switch (raw) {
    'snappy' => ThemeMotionCurve.snappy,
    'smooth' => ThemeMotionCurve.smooth,
    'linear' => ThemeMotionCurve.linear,
    _ => ThemeMotionCurve.spring,
  };
}

/// Target visual domain for a `.ypmtheme` package.
enum ThemeScope {
  full,
  ui,
  lyrics;

  static ThemeScope fromWire(String? raw) => switch (raw) {
    'ui' => ThemeScope.ui,
    'lyrics' => ThemeScope.lyrics,
    _ => ThemeScope.full,
  };
}

/// Multi-weight font declaration inside `theme.json` (primary + optional CJK fallback).
class ThemeFontConfig {
  const ThemeFontConfig({
    required this.family,
    this.weights = const {},
    this.cjkFamily,
    this.cjkWeights = const {},
    this.fallback = const [],
  });

  final String family;

  /// Map of numeric CSS font weight (`400`, `500`, `600`, `700`, ...) to
  /// archive-relative `.ttf` / `.otf` / `.ttc` path.
  final Map<int, String> weights;

  /// Optional dedicated Chinese/CJK family name (overrides system CJK fallback).
  final String? cjkFamily;

  /// Optional bundled `.ttf` / `.otf` / `.ttc` assets for [cjkFamily].
  final Map<int, String> cjkWeights;

  /// Additional ordered font fallback family names.
  final List<String> fallback;

  Map<String, Object?> toJson() => {
    'family': family,
    'weights': {for (final e in weights.entries) e.key.toString(): e.value},
    if (cjkFamily != null && cjkFamily!.isNotEmpty) 'cjkFamily': cjkFamily,
    if (cjkWeights.isNotEmpty)
      'cjkWeights': {
        for (final e in cjkWeights.entries) e.key.toString(): e.value,
      },
    if (fallback.isNotEmpty) 'fallback': fallback,
  };

  static Map<int, String> _parseWeights(Object? raw) {
    final out = <int, String>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        final w = int.tryParse(entry.key.toString());
        final src = entry.value?.toString().trim() ?? '';
        if (w != null && w >= 100 && w <= 900 && src.isNotEmpty) {
          out[w] = src;
        }
      }
    }
    return out;
  }

  factory ThemeFontConfig.fromJson(Map<String, Object?> json) {
    final family = ((json['family'] as String?) ?? '').trim();
    final weights = _parseWeights(json['weights']);
    if (weights.isEmpty &&
        json['source'] is String &&
        (json['source'] as String).isNotEmpty) {
      weights[400] = (json['source'] as String).trim();
    }
    final cjkFam = (json['cjkFamily'] as String?)?.trim();
    final cjkWeights = _parseWeights(json['cjkWeights']);
    final fallback = <String>[];
    final fbRaw = json['fallback'];
    if (fbRaw is List) {
      for (final item in fbRaw) {
        final s = item?.toString().trim() ?? '';
        if (s.isNotEmpty) fallback.add(s);
      }
    }
    return ThemeFontConfig(
      family: family,
      weights: weights,
      cjkFamily: (cjkFam != null && cjkFam.isNotEmpty) ? cjkFam : null,
      cjkWeights: cjkWeights,
      fallback: fallback,
    );
  }
}

/// Design Tokens for a dark or light palette (v1/v2 base + v3 semantic & surface tokens).
class ThemePaletteTokens {
  const ThemePaletteTokens({
    required this.dark,
    required this.background,
    required this.surface,
    required this.raised,
    required this.hover,
    required this.line,
    required this.textPrimary,
    required this.textSecondary,
    required this.textFaint,
    required this.accent,
    this.radiusMd = 12.0,
    this.glassBlur = 16.0,
    this.glassOpacity = 0.72,
    this.accentSecondary,
    this.floating,
    this.thumb,
    this.tip,
    this.heart,
    this.danger,
    this.warning,
    this.success,
    this.buttonPrimaryBg,
    this.buttonPrimaryFg,
    this.borderColor,
    this.shadowColor,
    this.surfaceOpacity = 1.0,
    this.borderWidth = 0.0,
    this.shadowStrength = 1.0,
  });

  final bool dark;
  final int background;
  final int surface;
  final int raised;
  final int hover;
  final int line;
  final int textPrimary;
  final int textSecondary;
  final int textFaint;
  final int accent;
  final double radiusMd;
  final double glassBlur;
  final double glassOpacity;

  // v3 optional semantic, component & surface tokens
  final int? accentSecondary;
  final int? floating;
  final int? thumb;
  final int? tip;
  final int? heart;
  final int? danger;
  final int? warning;
  final int? success;
  final int? buttonPrimaryBg;
  final int? buttonPrimaryFg;
  final int? borderColor;
  final int? shadowColor;
  final double surfaceOpacity;
  final double borderWidth;
  final double shadowStrength;

  Map<String, Object?> toJson() => {
    'background': formatHexArgb(background),
    'surface': formatHexArgb(surface),
    'raised': formatHexArgb(raised),
    'hover': formatHexArgb(hover),
    'line': formatHexArgb(line),
    'textPrimary': formatHexArgb(textPrimary),
    'textSecondary': formatHexArgb(textSecondary),
    'textFaint': formatHexArgb(textFaint),
    'accent': formatHexArgb(accent),
    'radiusMd': radiusMd,
    'glassBlur': glassBlur,
    'glassOpacity': glassOpacity,
    if (accentSecondary != null)
      'accentSecondary': formatHexArgb(accentSecondary!),
    if (floating != null) 'floating': formatHexArgb(floating!),
    if (thumb != null) 'thumb': formatHexArgb(thumb!),
    if (tip != null) 'tip': formatHexArgb(tip!),
    if (heart != null) 'heart': formatHexArgb(heart!),
    if (danger != null) 'danger': formatHexArgb(danger!),
    if (warning != null) 'warning': formatHexArgb(warning!),
    if (success != null) 'success': formatHexArgb(success!),
    if (buttonPrimaryBg != null)
      'buttonPrimaryBg': formatHexArgb(buttonPrimaryBg!),
    if (buttonPrimaryFg != null)
      'buttonPrimaryFg': formatHexArgb(buttonPrimaryFg!),
    if (borderColor != null) 'borderColor': formatHexArgb(borderColor!),
    if (shadowColor != null) 'shadowColor': formatHexArgb(shadowColor!),
    if (surfaceOpacity != 1.0) 'surfaceOpacity': surfaceOpacity,
    if (borderWidth != 0.0) 'borderWidth': borderWidth,
    if (shadowStrength != 1.0) 'shadowStrength': shadowStrength,
  };

  factory ThemePaletteTokens.fromJson(
    Map<String, Object?> json, {
    required bool dark,
  }) {
    final bg =
        parseHexArgb(json['background'] as String?) ??
        (dark ? 0xFF0B0B0D : 0xFFFFFFFF);
    final surface =
        parseHexArgb(json['surface'] as String?) ??
        (dark ? 0xFF18181B : 0xFFF4F4F5);
    final raised =
        parseHexArgb(json['raised'] as String?) ??
        (dark ? 0xFF242428 : 0xFFE4E4E7);
    final hover =
        parseHexArgb(json['hover'] as String?) ??
        (dark ? 0xFF303036 : 0xFFD9D9DE);
    final line =
        parseHexArgb(json['line'] as String?) ??
        (dark ? 0x0FFFFFFF : 0x120B0B0D);
    final textPrimary =
        parseHexArgb(json['textPrimary'] as String?) ??
        (dark ? 0xFFF7F7F8 : 0xFF0B0B0D);
    final textSecondary =
        parseHexArgb(json['textSecondary'] as String?) ??
        (dark ? 0xFFA1A1AA : 0xFF52525B);
    final textFaint =
        parseHexArgb(json['textFaint'] as String?) ??
        (dark ? 0xFF85858F : 0xFF71717A);
    final accent =
        parseHexArgb(json['accent'] as String?) ??
        (dark ? 0xFFD6B0FA : 0xFF7C4FD6);

    return ThemePaletteTokens(
      dark: dark,
      background: bg,
      surface: surface,
      raised: raised,
      hover: hover,
      line: line,
      textPrimary: textPrimary,
      textSecondary: textSecondary,
      textFaint: textFaint,
      accent: accent,
      radiusMd: ((json['radiusMd'] as num?)?.toDouble() ?? 12.0).clamp(
        0.0,
        32.0,
      ),
      glassBlur: ((json['glassBlur'] as num?)?.toDouble() ?? 16.0).clamp(
        0.0,
        24.0,
      ),
      glassOpacity: ((json['glassOpacity'] as num?)?.toDouble() ?? 0.72).clamp(
        0.15,
        1.0,
      ),
      accentSecondary: parseHexArgb(json['accentSecondary'] as String?),
      floating: parseHexArgb(json['floating'] as String?),
      thumb: parseHexArgb(json['thumb'] as String?),
      tip: parseHexArgb(json['tip'] as String?),
      heart: parseHexArgb(json['heart'] as String?),
      danger: parseHexArgb(json['danger'] as String?),
      warning: parseHexArgb(json['warning'] as String?),
      success: parseHexArgb(json['success'] as String?),
      buttonPrimaryBg: parseHexArgb(json['buttonPrimaryBg'] as String?),
      buttonPrimaryFg: parseHexArgb(json['buttonPrimaryFg'] as String?),
      borderColor: parseHexArgb(json['borderColor'] as String?),
      shadowColor: parseHexArgb(json['shadowColor'] as String?),
      surfaceOpacity: ((json['surfaceOpacity'] as num?)?.toDouble() ?? 1.0)
          .clamp(0.2, 1.0),
      borderWidth: ((json['borderWidth'] as num?)?.toDouble() ?? 0.0).clamp(
        0.0,
        3.0,
      ),
      shadowStrength: ((json['shadowStrength'] as num?)?.toDouble() ?? 1.0)
          .clamp(0.0, 2.0),
    );
  }
}

/// Global corner shape & radius scaling tokens (v3).
class ShapeThemeConfig {
  const ShapeThemeConfig({
    this.style = ThemeShapeStyle.squircle,
    this.radiusScale = 1.0,
    this.cardRadius,
    this.buttonRadius,
  });

  final ThemeShapeStyle style;
  final double radiusScale;
  final double? cardRadius;
  final double? buttonRadius;

  Map<String, Object?> toJson() => {
    'style': style.name,
    'radiusScale': radiusScale,
    if (cardRadius != null) 'cardRadius': cardRadius,
    if (buttonRadius != null) 'buttonRadius': buttonRadius,
  };

  factory ShapeThemeConfig.fromJson(Map<String, Object?> json) =>
      ShapeThemeConfig(
        style: ThemeShapeStyle.fromWire(json['style'] as String?),
        radiusScale: ((json['radiusScale'] as num?)?.toDouble() ?? 1.0).clamp(
          0.0,
          2.0,
        ),
        cardRadius: (json['cardRadius'] as num?)?.toDouble().clamp(0.0, 36.0),
        buttonRadius: (json['buttonRadius'] as num?)?.toDouble().clamp(
          0.0,
          32.0,
        ),
      );
}

/// Bundled wallpaper, gradient, and grain backdrop configuration (v3).
class BackgroundThemeConfig {
  const BackgroundThemeConfig({
    this.darkImage,
    this.lightImage,
    this.gradientColors,
    this.lightGradientColors,
    this.gradientAngleDeg = 135.0,
    this.blur = 0.0,
    this.dim = 0.45,
    this.noiseOpacity = 0.0,
  });

  final String? darkImage;
  final String? lightImage;
  final List<int>? gradientColors;
  final List<int>? lightGradientColors;
  final double gradientAngleDeg;
  final double blur;
  final double dim;
  final double noiseOpacity;

  Map<String, Object?> toJson() => {
    if (darkImage != null && darkImage!.isNotEmpty) 'darkImage': darkImage,
    if (lightImage != null && lightImage!.isNotEmpty) 'lightImage': lightImage,
    if (gradientColors != null && gradientColors!.length >= 2)
      'gradientColors': [for (final c in gradientColors!) formatHexArgb(c)],
    if (lightGradientColors != null && lightGradientColors!.length >= 2)
      'lightGradientColors': [
        for (final c in lightGradientColors!) formatHexArgb(c),
      ],
    'gradientAngleDeg': gradientAngleDeg,
    'blur': blur,
    'dim': dim,
    'noiseOpacity': noiseOpacity,
  };

  static List<int>? _parseColors(Object? raw) {
    if (raw is! List) return null;
    final out = <int>[];
    for (final item in raw) {
      final parsed = parseHexArgb(item?.toString());
      if (parsed != null) out.add(parsed);
    }
    return out.length >= 2 ? out : null;
  }

  factory BackgroundThemeConfig.fromJson(Map<String, Object?> json) {
    final dk = (json['darkImage'] as String?)?.trim();
    final lt = (json['lightImage'] as String?)?.trim();
    return BackgroundThemeConfig(
      darkImage: (dk != null && dk.isNotEmpty) ? dk : null,
      lightImage: (lt != null && lt.isNotEmpty) ? lt : null,
      gradientColors: _parseColors(json['gradientColors']),
      lightGradientColors: _parseColors(json['lightGradientColors']),
      gradientAngleDeg: ((json['gradientAngleDeg'] as num?)?.toDouble() ?? 135)
          .clamp(0.0, 360.0),
      blur: ((json['blur'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 24.0),
      dim: ((json['dim'] as num?)?.toDouble() ?? 0.45).clamp(0.0, 0.95),
      noiseOpacity: ((json['noiseOpacity'] as num?)?.toDouble() ?? 0.0).clamp(
        0.0,
        0.25,
      ),
    );
  }
}

/// Global typography scaling and weight offset tokens (v3).
class TypographyThemeConfig {
  const TypographyThemeConfig({
    this.fontScale = 1.0,
    this.letterSpacingOffset = 0.0,
    this.weightOffset = 0,
  });

  final double fontScale;
  final double letterSpacingOffset;
  final int weightOffset;

  Map<String, Object?> toJson() => {
    'fontScale': fontScale,
    'letterSpacingOffset': letterSpacingOffset,
    'weightOffset': weightOffset,
  };

  factory TypographyThemeConfig.fromJson(Map<String, Object?> json) =>
      TypographyThemeConfig(
        fontScale: ((json['fontScale'] as num?)?.toDouble() ?? 1.0).clamp(
          0.85,
          1.25,
        ),
        letterSpacingOffset:
            ((json['letterSpacingOffset'] as num?)?.toDouble() ?? 0.0).clamp(
              -0.5,
              2.0,
            ),
        weightOffset: ((json['weightOffset'] as num?)?.toInt() ?? 0).clamp(
          -1,
          1,
        ),
      );
}

/// Custom icon override & scaling configuration (v3).
class ThemeIconsConfig {
  const ThemeIconsConfig({
    this.tintMode = ThemeIconTintMode.tint,
    this.scale = 1.0,
    this.overrides = const {},
  });

  final ThemeIconTintMode tintMode;
  final double scale;

  /// Map of Sonara icon name (e.g. `"play"`, `"heart"`) to archive-relative `.png`/`.svg`.
  final Map<String, String> overrides;

  Map<String, Object?> toJson() => {
    'tintMode': tintMode.name,
    'scale': scale,
    if (overrides.isNotEmpty) 'overrides': overrides,
  };

  factory ThemeIconsConfig.fromJson(Map<String, Object?> json) {
    final overrides = <String, String>{};
    final raw = json['overrides'];
    if (raw is Map) {
      for (final e in raw.entries) {
        final k = e.key.toString().trim();
        final v = e.value?.toString().trim() ?? '';
        if (k.isNotEmpty && v.isNotEmpty) {
          overrides[k] = v;
        }
      }
    }
    return ThemeIconsConfig(
      tintMode: ThemeIconTintMode.fromWire(json['tintMode'] as String?),
      scale: ((json['scale'] as num?)?.toDouble() ?? 1.0).clamp(0.8, 1.25),
      overrides: overrides,
    );
  }
}

/// Global animation timing and curve tokens (v3).
class MotionThemeConfig {
  const MotionThemeConfig({
    this.speedScale = 1.0,
    this.curve = ThemeMotionCurve.spring,
  });

  final double speedScale;
  final ThemeMotionCurve curve;

  Map<String, Object?> toJson() => {
    'speedScale': speedScale,
    'curve': curve.name,
  };

  factory MotionThemeConfig.fromJson(Map<String, Object?> json) =>
      MotionThemeConfig(
        speedScale: ((json['speedScale'] as num?)?.toDouble() ?? 1.0).clamp(
          0.0,
          2.0,
        ),
        curve: ThemeMotionCurve.fromWire(json['curve'] as String?),
      );
}

/// Now-Playing lyrics, layout, scrubber, and artwork fine-tuning tokens.
class NowPlayingThemeConfig {
  const NowPlayingThemeConfig({
    this.lyricsAlign = ThemeLyricsAlign.left,
    this.lyricsFontSize = 40.0,
    this.lyricsLineHeight = 1.28,
    this.translationScale = 0.45,
    this.inactiveLyricsBlur = 0.0,
    this.coverRadius = 24.0,
    this.paletteMixStrength = 0.55,
    this.layoutStyle = ThemeNowPlayingLayout.classic,
    this.scrubberStyle = ThemeScrubberStyle.bar,
    this.lyricHighlight = ThemeLyricHighlight.standard,
    this.spectrumColor,
    // Independent lyrics visual domain fields
    this.backgroundColor,
    this.backgroundImage,
    this.backgroundGradient,
    this.backgroundGradientAngleDeg,
    this.backgroundBlur,
    this.backgroundDim,
    this.backgroundNoiseOpacity,
    this.textColor,
    this.secondaryTextColor,
    this.accentColor,
  });

  final ThemeLyricsAlign lyricsAlign;
  final double lyricsFontSize;
  final double lyricsLineHeight;
  final double translationScale;
  final double inactiveLyricsBlur;
  final double coverRadius;
  final double paletteMixStrength;
  final ThemeNowPlayingLayout layoutStyle;
  final ThemeScrubberStyle scrubberStyle;
  final ThemeLyricHighlight lyricHighlight;
  final int? spectrumColor;
  final int? backgroundColor;
  final String? backgroundImage;
  final List<int>? backgroundGradient;
  final double? backgroundGradientAngleDeg;
  final double? backgroundBlur;
  final double? backgroundDim;
  final double? backgroundNoiseOpacity;
  final int? textColor;
  final int? secondaryTextColor;
  final int? accentColor;

  Map<String, Object?> toJson() => {
    'lyricsAlign': lyricsAlign.name,
    'lyricsFontSize': lyricsFontSize,
    'lyricsLineHeight': lyricsLineHeight,
    'translationScale': translationScale,
    'inactiveLyricsBlur': inactiveLyricsBlur,
    'coverRadius': coverRadius,
    'paletteMixStrength': paletteMixStrength,
    'layoutStyle': layoutStyle.name,
    'scrubberStyle': scrubberStyle.name,
    'lyricHighlight': lyricHighlight.name,
    if (spectrumColor != null) 'spectrumColor': formatHexArgb(spectrumColor!),
    if (backgroundColor != null)
      'backgroundColor': formatHexArgb(backgroundColor!),
    if (backgroundImage != null && backgroundImage!.isNotEmpty)
      'backgroundImage': backgroundImage,
    if (backgroundGradient != null && backgroundGradient!.length >= 2)
      'backgroundGradient': [
        for (final c in backgroundGradient!) formatHexArgb(c),
      ],
    if (backgroundGradientAngleDeg != null)
      'backgroundGradientAngleDeg': backgroundGradientAngleDeg,
    if (backgroundBlur != null) 'backgroundBlur': backgroundBlur,
    if (backgroundDim != null) 'backgroundDim': backgroundDim,
    if (backgroundNoiseOpacity != null)
      'backgroundNoiseOpacity': backgroundNoiseOpacity,
    if (textColor != null) 'textColor': formatHexArgb(textColor!),
    if (secondaryTextColor != null)
      'secondaryTextColor': formatHexArgb(secondaryTextColor!),
    if (accentColor != null) 'accentColor': formatHexArgb(accentColor!),
  };

  factory NowPlayingThemeConfig.fromJson(
    Map<String, Object?> json,
  ) => NowPlayingThemeConfig(
    lyricsAlign: ThemeLyricsAlign.fromWire(json['lyricsAlign'] as String?),
    lyricsFontSize: ((json['lyricsFontSize'] as num?)?.toDouble() ?? 40.0)
        .clamp(18.0, 56.0),
    lyricsLineHeight: ((json['lyricsLineHeight'] as num?)?.toDouble() ?? 1.28)
        .clamp(1.1, 2.4),
    translationScale: ((json['translationScale'] as num?)?.toDouble() ?? 0.45)
        .clamp(0.4, 1.0),
    inactiveLyricsBlur:
        ((json['inactiveLyricsBlur'] as num?)?.toDouble() ?? 0.0).clamp(
          0.0,
          4.0,
        ),
    coverRadius: ((json['coverRadius'] as num?)?.toDouble() ?? 24.0).clamp(
      0.0,
      48.0,
    ),
    paletteMixStrength:
        ((json['paletteMixStrength'] as num?)?.toDouble() ?? 0.55).clamp(
          0.0,
          1.0,
        ),
    layoutStyle: ThemeNowPlayingLayout.fromWire(json['layoutStyle'] as String?),
    scrubberStyle: ThemeScrubberStyle.fromWire(
      json['scrubberStyle'] as String?,
    ),
    lyricHighlight: ThemeLyricHighlight.fromWire(
      json['lyricHighlight'] as String?,
    ),
    spectrumColor: parseHexArgb(json['spectrumColor'] as String?),
    backgroundColor: parseHexArgb(json['backgroundColor'] as String?),
    backgroundImage:
        ((json['backgroundImage'] as String?)?.trim().isNotEmpty == true)
        ? (json['backgroundImage'] as String).trim()
        : null,
    backgroundGradient: BackgroundThemeConfig._parseColors(
      json['backgroundGradient'],
    ),
    backgroundGradientAngleDeg: (json['backgroundGradientAngleDeg'] as num?)
        ?.toDouble()
        .clamp(0.0, 360.0),
    backgroundBlur: (json['backgroundBlur'] as num?)?.toDouble().clamp(
      0.0,
      24.0,
    ),
    backgroundDim: (json['backgroundDim'] as num?)?.toDouble().clamp(0.0, 0.95),
    backgroundNoiseOpacity: (json['backgroundNoiseOpacity'] as num?)
        ?.toDouble()
        .clamp(0.0, 0.25),
    textColor: parseHexArgb(json['textColor'] as String?),
    secondaryTextColor: parseHexArgb(json['secondaryTextColor'] as String?),
    accentColor: parseHexArgb(json['accentColor'] as String?),
  );
}

/// Layout density, navigation chrome, and shell positioning tokens.
class LayoutThemeConfig {
  const LayoutThemeConfig({
    this.trackListDensity = ThemeListDensity.comfortable,
    this.showSidebar = true,
    this.sidebarStyle = ThemeSidebarStyle.rail,
    this.sidebarWidth = 72.0,
    this.miniPlayerStyle = ThemeMiniPlayerStyle.floating,
    this.mobileNavStyle = ThemeMobileNavStyle.docked,
    this.contentPaddingScale = 1.0,
  });

  final ThemeListDensity trackListDensity;
  final bool showSidebar;
  final ThemeSidebarStyle sidebarStyle;
  final double sidebarWidth;
  final ThemeMiniPlayerStyle miniPlayerStyle;
  final ThemeMobileNavStyle mobileNavStyle;
  final double contentPaddingScale;

  Map<String, Object?> toJson() => {
    'trackListDensity': trackListDensity.name,
    'showSidebar': showSidebar,
    'sidebarStyle': sidebarStyle.name,
    'sidebarWidth': sidebarWidth,
    'miniPlayerStyle': miniPlayerStyle.name,
    'mobileNavStyle': mobileNavStyle.name,
    'contentPaddingScale': contentPaddingScale,
  };

  factory LayoutThemeConfig.fromJson(Map<String, Object?> json) =>
      LayoutThemeConfig(
        trackListDensity: ThemeListDensity.fromWire(
          json['trackListDensity'] as String?,
        ),
        showSidebar: (json['showSidebar'] as bool?) ?? true,
        sidebarStyle: ThemeSidebarStyle.fromWire(
          json['sidebarStyle'] as String?,
        ),
        sidebarWidth: ((json['sidebarWidth'] as num?)?.toDouble() ?? 72.0)
            .clamp(56.0, 108.0),
        miniPlayerStyle: ThemeMiniPlayerStyle.fromWire(
          json['miniPlayerStyle'] as String?,
        ),
        mobileNavStyle: ThemeMobileNavStyle.fromWire(
          json['mobileNavStyle'] as String?,
        ),
        contentPaddingScale:
            ((json['contentPaddingScale'] as num?)?.toDouble() ?? 1.0).clamp(
              0.75,
              1.35,
            ),
      );
}

/// Dynamic cover-art palette derivation configuration.
class DynamicPaletteConfig {
  const DynamicPaletteConfig({
    this.enabled = true,
    this.maxSaturation = 0.55,
    this.enforceMinContrast = 4.5,
  });

  final bool enabled;
  final double maxSaturation;
  final double enforceMinContrast;

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'maxSaturation': maxSaturation,
    'enforceMinContrast': enforceMinContrast,
  };

  factory DynamicPaletteConfig.fromJson(Map<String, Object?> json) =>
      DynamicPaletteConfig(
        enabled: (json['enabled'] as bool?) ?? true,
        maxSaturation: ((json['maxSaturation'] as num?)?.toDouble() ?? 0.55)
            .clamp(0.0, 1.0),
        enforceMinContrast:
            ((json['enforceMinContrast'] as num?)?.toDouble() ?? 4.5).clamp(
              1.0,
              12.0,
            ),
      );
}

/// Desktop floating lyrics overlay layout style.
enum ThemeDesktopLyricsStyle {
  classic,
  card;

  static ThemeDesktopLyricsStyle fromWire(String? raw) => raw == 'classic'
      ? ThemeDesktopLyricsStyle.classic
      : ThemeDesktopLyricsStyle.card;
}

/// Optional `.ypmtheme` Schema v3 override for Windows desktop floating lyrics.
/// All fields are nullable so themes can override only the tokens they want while
/// inheriting everything else from the active Sonara UI/lyrics theme.
class DesktopLyricsThemeConfig {
  const DesktopLyricsThemeConfig({
    this.style,
    this.backgroundColor,
    this.backgroundOpacity,
    this.borderColor,
    this.textColor,
    this.secondaryTextColor,
    this.accentColor,
    this.progressColor,
    this.cornerRadius,
    this.coverRadius,
    this.fontFamily,
    this.glow,
  });

  final ThemeDesktopLyricsStyle? style;
  final int? backgroundColor;
  final double? backgroundOpacity;
  final int? borderColor;
  final int? textColor;
  final int? secondaryTextColor;
  final int? accentColor;
  final int? progressColor;
  final double? cornerRadius;
  final double? coverRadius;
  final String? fontFamily;
  final bool? glow;

  bool get isEmpty =>
      style == null &&
      backgroundColor == null &&
      backgroundOpacity == null &&
      borderColor == null &&
      textColor == null &&
      secondaryTextColor == null &&
      accentColor == null &&
      progressColor == null &&
      cornerRadius == null &&
      coverRadius == null &&
      (fontFamily == null || fontFamily!.trim().isEmpty) &&
      glow == null;

  DesktopLyricsThemeConfig copyWith({
    ThemeDesktopLyricsStyle? style,
    int? backgroundColor,
    double? backgroundOpacity,
    int? borderColor,
    int? textColor,
    int? secondaryTextColor,
    int? accentColor,
    int? progressColor,
    double? cornerRadius,
    double? coverRadius,
    String? fontFamily,
    bool? glow,
  }) => DesktopLyricsThemeConfig(
    style: style ?? this.style,
    backgroundColor: backgroundColor ?? this.backgroundColor,
    backgroundOpacity: backgroundOpacity ?? this.backgroundOpacity,
    borderColor: borderColor ?? this.borderColor,
    textColor: textColor ?? this.textColor,
    secondaryTextColor: secondaryTextColor ?? this.secondaryTextColor,
    accentColor: accentColor ?? this.accentColor,
    progressColor: progressColor ?? this.progressColor,
    cornerRadius: cornerRadius ?? this.cornerRadius,
    coverRadius: coverRadius ?? this.coverRadius,
    fontFamily: fontFamily ?? this.fontFamily,
    glow: glow ?? this.glow,
  );

  Map<String, Object?> toJson() => {
    if (style != null) 'style': style!.name,
    if (backgroundColor != null)
      'backgroundColor': formatHexArgb(backgroundColor!),
    if (backgroundOpacity != null) 'backgroundOpacity': backgroundOpacity,
    if (borderColor != null) 'borderColor': formatHexArgb(borderColor!),
    if (textColor != null) 'textColor': formatHexArgb(textColor!),
    if (secondaryTextColor != null)
      'secondaryTextColor': formatHexArgb(secondaryTextColor!),
    if (accentColor != null) 'accentColor': formatHexArgb(accentColor!),
    if (progressColor != null) 'progressColor': formatHexArgb(progressColor!),
    if (cornerRadius != null) 'cornerRadius': cornerRadius,
    if (coverRadius != null) 'coverRadius': coverRadius,
    if (fontFamily != null && fontFamily!.trim().isNotEmpty)
      'fontFamily': fontFamily!.trim(),
    if (glow != null) 'glow': glow,
  };

  factory DesktopLyricsThemeConfig.fromJson(Map<String, Object?> json) {
    final opRaw = (json['backgroundOpacity'] as num?)?.toDouble();
    final crRaw = (json['cornerRadius'] as num?)?.toDouble();
    final covRaw = (json['coverRadius'] as num?)?.toDouble();
    final ffRaw = (json['fontFamily'] as String?)?.trim();
    return DesktopLyricsThemeConfig(
      style: json['style'] is String
          ? ThemeDesktopLyricsStyle.fromWire(json['style'] as String)
          : null,
      backgroundColor: parseHexArgb(json['backgroundColor'] as String?),
      backgroundOpacity: opRaw?.clamp(0.0, 1.0),
      borderColor: parseHexArgb(json['borderColor'] as String?),
      textColor: parseHexArgb(json['textColor'] as String?),
      secondaryTextColor: parseHexArgb(json['secondaryTextColor'] as String?),
      accentColor: parseHexArgb(json['accentColor'] as String?),
      progressColor: parseHexArgb(json['progressColor'] as String?),
      cornerRadius: crRaw?.clamp(0.0, 36.0),
      coverRadius: covRaw?.clamp(0.0, 28.0),
      fontFamily: (ffRaw != null && ffRaw.isNotEmpty) ? ffRaw : null,
      glow: json['glow'] is bool ? json['glow'] as bool : null,
    );
  }
}

/// Complete parsed `theme.json` manifest for a `.ypmtheme` package (v1–v3).
class YpmThemeManifest {
  const YpmThemeManifest({
    required this.id,
    required this.name,
    required this.version,
    this.schemaVersion = ypmThemeSchemaVersion,
    this.scope = ThemeScope.full,
    this.author = '',
    this.description = '',
    this.previewImage,
    this.uiFont,
    this.lyricsFont,
    this.darkTokens,
    this.lightTokens,
    this.shape = const ShapeThemeConfig(),
    this.background = const BackgroundThemeConfig(),
    this.typography = const TypographyThemeConfig(),
    this.icons = const ThemeIconsConfig(),
    this.motion = const MotionThemeConfig(),
    this.nowPlaying = const NowPlayingThemeConfig(),
    this.layout = const LayoutThemeConfig(),
    this.dynamicPalette = const DynamicPaletteConfig(),
    this.desktopLyrics,
  });

  final int schemaVersion;
  final ThemeScope scope;
  final String id;
  final String name;
  final String version;
  final String author;
  final String description;
  final String? previewImage;
  final ThemeFontConfig? uiFont;
  final ThemeFontConfig? lyricsFont;
  final ThemePaletteTokens? darkTokens;
  final ThemePaletteTokens? lightTokens;
  final ShapeThemeConfig shape;
  final BackgroundThemeConfig background;
  final TypographyThemeConfig typography;
  final ThemeIconsConfig icons;
  final MotionThemeConfig motion;
  final NowPlayingThemeConfig nowPlaying;
  final LayoutThemeConfig layout;
  final DynamicPaletteConfig dynamicPalette;
  final DesktopLyricsThemeConfig? desktopLyrics;

  /// Primary resolved palette (prefers dark when both are present).
  ThemePaletteTokens get primaryTokens =>
      darkTokens ??
      lightTokens ??
      const ThemePaletteTokens(
        dark: true,
        background: 0xFF0B0B0D,
        surface: 0xFF18181B,
        raised: 0xFF242428,
        hover: 0xFF303036,
        line: 0x0FFFFFFF,
        textPrimary: 0xFFF7F7F8,
        textSecondary: 0xFFA1A1AA,
        textFaint: 0xFF85858F,
        accent: 0xFFD6B0FA,
      );

  bool get prefersLight => darkTokens == null && lightTokens != null;

  Map<String, Object?> toJson() => {
    'schemaVersion': schemaVersion,
    'scope': scope.name,
    'id': id,
    'name': name,
    'version': version,
    'type': 'theme',
    if (author.isNotEmpty) 'author': author,
    if (description.isNotEmpty) 'description': description,
    if (previewImage != null && previewImage!.isNotEmpty)
      'previewImage': previewImage,
    if (uiFont != null || lyricsFont != null)
      'fonts': {
        if (uiFont != null) 'ui': uiFont!.toJson(),
        if (lyricsFont != null) 'lyrics': lyricsFont!.toJson(),
      },
    'tokens': {
      if (darkTokens != null) 'dark': darkTokens!.toJson(),
      if (lightTokens != null) 'light': lightTokens!.toJson(),
    },
    'shape': shape.toJson(),
    'background': background.toJson(),
    'typography': typography.toJson(),
    'icons': icons.toJson(),
    'motion': motion.toJson(),
    'nowPlaying': nowPlaying.toJson(),
    'layout': layout.toJson(),
    'dynamicPalette': dynamicPalette.toJson(),
    if (desktopLyrics != null && !desktopLyrics!.isEmpty)
      'desktopLyrics': desktopLyrics!.toJson(),
  };

  factory YpmThemeManifest.fromJson(Map<String, Object?> json) {
    final schemaVersion = (json['schemaVersion'] as num?)?.toInt() ?? 1;
    if (schemaVersion > ypmThemeSchemaVersion || schemaVersion < 1) {
      throw FormatException(
        'Unsupported theme schemaVersion: $schemaVersion (max $ypmThemeSchemaVersion)',
      );
    }
    final id = ((json['id'] as String?) ?? '').trim();
    final name = ((json['name'] as String?) ?? '').trim();
    final version = ((json['version'] as String?) ?? '1.0.0').trim();
    if (id.isEmpty || name.isEmpty) {
      throw const FormatException(
        'Theme manifest requires non-empty id and name',
      );
    }
    if (id.contains('..') ||
        !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$').hasMatch(id)) {
      throw FormatException('Invalid theme id: $id');
    }
    final fontsRaw = json['fonts'];
    ThemeFontConfig? uiFont;
    ThemeFontConfig? lyricsFont;
    if (fontsRaw is Map) {
      if (fontsRaw['ui'] is Map) {
        uiFont = ThemeFontConfig.fromJson(
          (fontsRaw['ui'] as Map).cast<String, Object?>(),
        );
      }
      if (fontsRaw['lyrics'] is Map) {
        lyricsFont = ThemeFontConfig.fromJson(
          (fontsRaw['lyrics'] as Map).cast<String, Object?>(),
        );
      }
    }
    final tokensRaw = json['tokens'];
    ThemePaletteTokens? darkTokens;
    ThemePaletteTokens? lightTokens;
    if (tokensRaw is Map) {
      if (tokensRaw['dark'] is Map) {
        darkTokens = ThemePaletteTokens.fromJson(
          (tokensRaw['dark'] as Map).cast<String, Object?>(),
          dark: true,
        );
      }
      if (tokensRaw['light'] is Map) {
        lightTokens = ThemePaletteTokens.fromJson(
          (tokensRaw['light'] as Map).cast<String, Object?>(),
          dark: false,
        );
      }
    }
    final previewRaw = (json['previewImage'] as String?)?.trim();
    final shapeRaw = json['shape'];
    final bgRaw = json['background'];
    final typoRaw = json['typography'];
    final iconsRaw = json['icons'];
    final motionRaw = json['motion'];
    final npRaw = json['nowPlaying'];
    final layoutRaw = json['layout'];
    final dynRaw = json['dynamicPalette'];
    final dlRaw = json['desktopLyrics'];

    return YpmThemeManifest(
      schemaVersion: schemaVersion,
      scope: ThemeScope.fromWire(json['scope'] as String?),
      id: id,
      name: name,
      version: version,
      author: ((json['author'] as String?) ?? '').trim(),
      description: ((json['description'] as String?) ?? '').trim(),
      previewImage: (previewRaw != null && previewRaw.isNotEmpty)
          ? previewRaw
          : null,
      uiFont: uiFont,
      lyricsFont: lyricsFont,
      darkTokens: darkTokens,
      lightTokens: lightTokens,
      shape: shapeRaw is Map
          ? ShapeThemeConfig.fromJson(shapeRaw.cast<String, Object?>())
          : const ShapeThemeConfig(),
      background: bgRaw is Map
          ? BackgroundThemeConfig.fromJson(bgRaw.cast<String, Object?>())
          : const BackgroundThemeConfig(),
      typography: typoRaw is Map
          ? TypographyThemeConfig.fromJson(typoRaw.cast<String, Object?>())
          : const TypographyThemeConfig(),
      icons: iconsRaw is Map
          ? ThemeIconsConfig.fromJson(iconsRaw.cast<String, Object?>())
          : const ThemeIconsConfig(),
      motion: motionRaw is Map
          ? MotionThemeConfig.fromJson(motionRaw.cast<String, Object?>())
          : const MotionThemeConfig(),
      nowPlaying: npRaw is Map
          ? NowPlayingThemeConfig.fromJson(npRaw.cast<String, Object?>())
          : const NowPlayingThemeConfig(),
      layout: layoutRaw is Map
          ? LayoutThemeConfig.fromJson(layoutRaw.cast<String, Object?>())
          : const LayoutThemeConfig(),
      dynamicPalette: dynRaw is Map
          ? DynamicPaletteConfig.fromJson(dynRaw.cast<String, Object?>())
          : const DynamicPaletteConfig(),
      desktopLyrics: dlRaw is Map
          ? DesktopLyricsThemeConfig.fromJson(dlRaw.cast<String, Object?>())
          : null,
    );
  }
}
