// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'theme_color_math.dart';

/// Current declarative `.ypmtheme` schema version.
const int ypmThemeSchemaVersion = 2;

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

/// Multi-weight font declaration inside `theme.json`.
class ThemeFontConfig {
  const ThemeFontConfig({required this.family, this.weights = const {}});

  final String family;

  /// Map of numeric CSS font weight (`400`, `500`, `600`, `700`, ...) to
  /// archive-relative `.ttf` / `.otf` path.
  final Map<int, String> weights;

  Map<String, Object?> toJson() => {
    'family': family,
    'weights': {for (final e in weights.entries) e.key.toString(): e.value},
  };

  factory ThemeFontConfig.fromJson(Map<String, Object?> json) {
    final family = ((json['family'] as String?) ?? '').trim();
    final weights = <int, String>{};
    final weightsRaw = json['weights'];
    if (weightsRaw is Map) {
      for (final entry in weightsRaw.entries) {
        final w = int.tryParse(entry.key.toString());
        final src = entry.value?.toString().trim() ?? '';
        if (w != null && w >= 100 && w <= 900 && src.isNotEmpty) {
          weights[w] = src;
        }
      }
    } else if (json['source'] is String &&
        (json['source'] as String).isNotEmpty) {
      weights[400] = (json['source'] as String).trim();
    }
    return ThemeFontConfig(family: family, weights: weights);
  }
}

/// P0 Design Tokens for a dark or light palette.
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
    );
  }
}

/// P1 Now-Playing lyrics and artwork fine-tuning tokens.
class NowPlayingThemeConfig {
  const NowPlayingThemeConfig({
    this.lyricsAlign = ThemeLyricsAlign.left,
    this.lyricsFontSize = 40.0,
    this.lyricsLineHeight = 1.28,
    this.translationScale = 0.45,
    this.inactiveLyricsBlur = 0.0,
    this.coverRadius = 24.0,
    this.paletteMixStrength = 0.55,
  });

  final ThemeLyricsAlign lyricsAlign;
  final double lyricsFontSize;
  final double lyricsLineHeight;
  final double translationScale;
  final double inactiveLyricsBlur;
  final double coverRadius;
  final double paletteMixStrength;

  Map<String, Object?> toJson() => {
    'lyricsAlign': lyricsAlign.name,
    'lyricsFontSize': lyricsFontSize,
    'lyricsLineHeight': lyricsLineHeight,
    'translationScale': translationScale,
    'inactiveLyricsBlur': inactiveLyricsBlur,
    'coverRadius': coverRadius,
    'paletteMixStrength': paletteMixStrength,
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
  );
}

/// P1 layout density and navigation visibility tokens.
class LayoutThemeConfig {
  const LayoutThemeConfig({
    this.trackListDensity = ThemeListDensity.comfortable,
    this.showSidebar = true,
  });

  final ThemeListDensity trackListDensity;
  final bool showSidebar;

  Map<String, Object?> toJson() => {
    'trackListDensity': trackListDensity.name,
    'showSidebar': showSidebar,
  };

  factory LayoutThemeConfig.fromJson(Map<String, Object?> json) =>
      LayoutThemeConfig(
        trackListDensity: ThemeListDensity.fromWire(
          json['trackListDensity'] as String?,
        ),
        showSidebar: (json['showSidebar'] as bool?) ?? true,
      );
}

/// P2 dynamic cover-art palette derivation configuration.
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

/// Complete parsed `theme.json` manifest for a `.ypmtheme` package.
class YpmThemeManifest {
  const YpmThemeManifest({
    required this.id,
    required this.name,
    required this.version,
    this.schemaVersion = ypmThemeSchemaVersion,
    this.author = '',
    this.description = '',
    this.uiFont,
    this.lyricsFont,
    this.darkTokens,
    this.lightTokens,
    this.nowPlaying = const NowPlayingThemeConfig(),
    this.layout = const LayoutThemeConfig(),
    this.dynamicPalette = const DynamicPaletteConfig(),
  });

  final int schemaVersion;
  final String id;
  final String name;
  final String version;
  final String author;
  final String description;
  final ThemeFontConfig? uiFont;
  final ThemeFontConfig? lyricsFont;
  final ThemePaletteTokens? darkTokens;
  final ThemePaletteTokens? lightTokens;
  final NowPlayingThemeConfig nowPlaying;
  final LayoutThemeConfig layout;
  final DynamicPaletteConfig dynamicPalette;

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
    'id': id,
    'name': name,
    'version': version,
    'type': 'theme',
    if (author.isNotEmpty) 'author': author,
    if (description.isNotEmpty) 'description': description,
    if (uiFont != null || lyricsFont != null)
      'fonts': {
        if (uiFont != null) 'ui': uiFont!.toJson(),
        if (lyricsFont != null) 'lyrics': lyricsFont!.toJson(),
      },
    'tokens': {
      if (darkTokens != null) 'dark': darkTokens!.toJson(),
      if (lightTokens != null) 'light': lightTokens!.toJson(),
    },
    'nowPlaying': nowPlaying.toJson(),
    'layout': layout.toJson(),
    'dynamicPalette': dynamicPalette.toJson(),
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
    final npRaw = json['nowPlaying'];
    final layoutRaw = json['layout'];
    final dynRaw = json['dynamicPalette'];

    return YpmThemeManifest(
      schemaVersion: schemaVersion,
      id: id,
      name: name,
      version: version,
      author: ((json['author'] as String?) ?? '').trim(),
      description: ((json['description'] as String?) ?? '').trim(),
      uiFont: uiFont,
      lyricsFont: lyricsFont,
      darkTokens: darkTokens,
      lightTokens: lightTokens,
      nowPlaying: npRaw is Map
          ? NowPlayingThemeConfig.fromJson(npRaw.cast<String, Object?>())
          : const NowPlayingThemeConfig(),
      layout: layoutRaw is Map
          ? LayoutThemeConfig.fromJson(layoutRaw.cast<String, Object?>())
          : const LayoutThemeConfig(),
      dynamicPalette: dynRaw is Map
          ? DynamicPaletteConfig.fromJson(dynRaw.cast<String, Object?>())
          : const DynamicPaletteConfig(),
    );
  }
}
