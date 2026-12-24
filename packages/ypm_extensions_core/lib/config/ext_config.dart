// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

/// Inclusive numeric range metadata with a default value and optional step.
class RangeSpec {
  const RangeSpec({
    required this.min,
    required this.max,
    required this.defaultValue,
    this.step = 1.0,
  });

  final double min;
  final double max;
  final double defaultValue;
  final double step;

  double clamp(double value) => value.clamp(min, max).toDouble();
}

/// Curated system font preset offered in the quick appearance panel.
class SystemFontPreset {
  const SystemFontPreset({
    required this.id,
    required this.family,
    required this.labelZh,
    required this.labelEn,
    this.desktopOnly = false,
  });

  final String id;

  /// Null means follow the app/theme default font family.
  final String? family;
  final String labelZh;
  final String labelEn;
  final bool desktopOnly;

  String label(String languageCode) =>
      languageCode.toLowerCase().startsWith('zh') ? labelZh : labelEn;
}

/// Curated accent color choice offered alongside the 6 native swatches.
class AccentPreset {
  const AccentPreset({
    required this.id,
    required this.darkArgb,
    required this.lightArgb,
    required this.labelZh,
    required this.labelEn,
  });

  final String id;
  final int darkArgb;
  final int lightArgb;
  final String labelZh;
  final String labelEn;

  int argbFor(bool isDark) => isDark ? darkArgb : lightArgb;

  String label(String languageCode) =>
      languageCode.toLowerCase().startsWith('zh') ? labelZh : labelEn;
}

/// Centralized configuration constants for Connect, Theme Engine, and Plugin Safety.
class ExtConfig {
  const ExtConfig._();

  // Connect defaults
  static const int connectDefaultPort = 37421;
  static const int connectMinPort = 1024;
  static const int connectMaxPort = 65535;
  static const int connectPinLength = 6;

  // Player persistence throttling (seconds)
  static const int playerStateSaveIntervalSeconds = 15;

  // Settings layout breakpoints
  static const double settingsTwoColumnBreakpoint = 760.0;
  static const double settingsMaxWidth = 1048.0;

  // Appearance & layout numeric ranges
  static const RangeSpec glassBlur = RangeSpec(
    min: 0.0,
    max: 24.0,
    defaultValue: 0.0,
    step: 1.0,
  );
  static const RangeSpec glassOpacity = RangeSpec(
    min: 0.35,
    max: 1.0,
    defaultValue: 1.0,
    step: 0.05,
  );
  static const RangeSpec radiusMd = RangeSpec(
    min: 0.0,
    max: 28.0,
    defaultValue: 12.0,
    step: 1.0,
  );
  static const RangeSpec coverRadius = RangeSpec(
    min: 0.0,
    max: 36.0,
    defaultValue: 24.0,
    step: 1.0,
  );
  static const RangeSpec lyricsFontSize = RangeSpec(
    min: 22.0,
    max: 60.0,
    defaultValue: 40.0,
    step: 1.0,
  );
  static const RangeSpec lyricsLineHeight = RangeSpec(
    min: 0.95,
    max: 1.6,
    defaultValue: 1.1,
    step: 0.05,
  );
  static const RangeSpec translationScale = RangeSpec(
    min: 0.3,
    max: 0.7,
    defaultValue: 0.45,
    step: 0.05,
  );
  static const RangeSpec inactiveLyricsBlur = RangeSpec(
    min: 0.0,
    max: 10.0,
    defaultValue: 0.0,
    step: 0.5,
  );
  static const RangeSpec backgroundBlur = RangeSpec(
    min: 0.0,
    max: 24.0,
    defaultValue: 0.0,
    step: 1.0,
  );
  static const RangeSpec backgroundDim = RangeSpec(
    min: 0.0,
    max: 0.9,
    defaultValue: 0.55,
    step: 0.05,
  );
  static const RangeSpec paletteMixStrength = RangeSpec(
    min: 0.0,
    max: 1.0,
    defaultValue: 0.55,
    step: 0.05,
  );
  static const RangeSpec surfaceOpacity = RangeSpec(
    min: 0.2,
    max: 1.0,
    defaultValue: 1.0,
    step: 0.05,
  );
  static const RangeSpec radiusScale = RangeSpec(
    min: 0.0,
    max: 2.0,
    defaultValue: 1.0,
    step: 0.1,
  );
  static const RangeSpec borderWidth = RangeSpec(
    min: 0.0,
    max: 3.0,
    defaultValue: 0.0,
    step: 0.5,
  );
  static const RangeSpec fontScale = RangeSpec(
    min: 0.85,
    max: 1.25,
    defaultValue: 1.0,
    step: 0.05,
  );
  static const RangeSpec motionSpeed = RangeSpec(
    min: 0.0,
    max: 2.0,
    defaultValue: 1.0,
    step: 0.25,
  );
  static const RangeSpec noiseOpacity = RangeSpec(
    min: 0.0,
    max: 0.25,
    defaultValue: 0.0,
    step: 0.02,
  );
  static const RangeSpec sidebarWidth = RangeSpec(
    min: 56.0,
    max: 108.0,
    defaultValue: 72.0,
    step: 4.0,
  );

  // Accepted local asset extensions
  static const List<String> backgroundImageExtensions = [
    'png',
    'jpg',
    'jpeg',
    'webp',
  ];
  static const List<String> fontExtensions = ['ttf', 'otf', 'ttc'];
  static const List<String> themePackageExtensions = ['ypmtheme', 'zip'];

  // Plugin declarative extension slot caps (prevents UI spam / memory abuse)
  static const int maxHomeCardsPerPlugin = 4;
  static const int maxMenuActionsPerPlugin = 6;
  static const int maxTitleChars = 48;
  static const int maxSubtitleChars = 96;
  static const int maxBadgeChars = 20;
  static const int maxBannerTextChars = 80;
  static const int maxActionIdChars = 64;
  static const int maxIconNameChars = 32;

  // Curated cross-platform font presets (Latin + Chinese/CJK capable)
  static const List<SystemFontPreset> systemFonts = [
    SystemFontPreset(
      id: 'default',
      family: null,
      labelZh: '默认字体',
      labelEn: 'Default',
    ),
    SystemFontPreset(
      id: 'yahei',
      family: 'Microsoft YaHei UI',
      labelZh: '微软雅黑',
      labelEn: 'Microsoft YaHei',
      desktopOnly: true,
    ),
    SystemFontPreset(
      id: 'dengxian',
      family: 'DengXian',
      labelZh: '等线',
      labelEn: 'DengXian',
      desktopOnly: true,
    ),
    SystemFontPreset(
      id: 'simhei',
      family: 'SimHei',
      labelZh: '黑体',
      labelEn: 'SimHei',
      desktopOnly: true,
    ),
    SystemFontPreset(
      id: 'simsun',
      family: 'SimSun',
      labelZh: '宋体',
      labelEn: 'SimSun',
      desktopOnly: true,
    ),
    SystemFontPreset(
      id: 'kaiti',
      family: 'KaiTi',
      labelZh: '楷体',
      labelEn: 'KaiTi',
      desktopOnly: true,
    ),
    SystemFontPreset(
      id: 'fangsong',
      family: 'FangSong',
      labelZh: '仿宋',
      labelEn: 'FangSong',
      desktopOnly: true,
    ),
    SystemFontPreset(
      id: 'noto_sans',
      family: 'Noto Sans CJK SC',
      labelZh: '思源黑体',
      labelEn: 'Noto Sans CJK',
    ),
    SystemFontPreset(
      id: 'noto_serif',
      family: 'Noto Serif CJK SC',
      labelZh: '思源宋体',
      labelEn: 'Noto Serif CJK',
    ),
    SystemFontPreset(
      id: 'sarasa',
      family: 'Sarasa UI SC',
      labelZh: '更纱黑体',
      labelEn: 'Sarasa UI',
      desktopOnly: true,
    ),
    SystemFontPreset(
      id: 'pingfang',
      family: 'PingFang SC',
      labelZh: '苹方',
      labelEn: 'PingFang SC',
    ),
    SystemFontPreset(
      id: 'segoe_ui',
      family: 'Segoe UI',
      labelZh: 'Segoe UI',
      labelEn: 'Segoe UI',
      desktopOnly: true,
    ),
    SystemFontPreset(
      id: 'roboto',
      family: 'Roboto',
      labelZh: 'Roboto',
      labelEn: 'Roboto',
    ),
    SystemFontPreset(
      id: 'georgia',
      family: 'Georgia',
      labelZh: 'Georgia 衬线',
      labelEn: 'Georgia Serif',
    ),
    SystemFontPreset(
      id: 'consolas',
      family: 'Consolas',
      labelZh: 'Consolas 等宽',
      labelEn: 'Consolas Mono',
      desktopOnly: true,
    ),
  ];

  // Curated Chinese/CJK fallback font presets
  static const List<SystemFontPreset> cjkSystemFonts = [
    SystemFontPreset(
      id: 'default',
      family: null,
      labelZh: '默认中文',
      labelEn: 'Default CJK',
    ),
    SystemFontPreset(
      id: 'yahei',
      family: 'Microsoft YaHei UI',
      labelZh: '微软雅黑',
      labelEn: 'Microsoft YaHei',
      desktopOnly: true,
    ),
    SystemFontPreset(
      id: 'dengxian',
      family: 'DengXian',
      labelZh: '等线',
      labelEn: 'DengXian',
      desktopOnly: true,
    ),
    SystemFontPreset(
      id: 'simhei',
      family: 'SimHei',
      labelZh: '黑体',
      labelEn: 'SimHei',
      desktopOnly: true,
    ),
    SystemFontPreset(
      id: 'simsun',
      family: 'SimSun',
      labelZh: '宋体',
      labelEn: 'SimSun',
      desktopOnly: true,
    ),
    SystemFontPreset(
      id: 'kaiti',
      family: 'KaiTi',
      labelZh: '楷体',
      labelEn: 'KaiTi',
      desktopOnly: true,
    ),
    SystemFontPreset(
      id: 'fangsong',
      family: 'FangSong',
      labelZh: '仿宋',
      labelEn: 'FangSong',
      desktopOnly: true,
    ),
    SystemFontPreset(
      id: 'noto_sans',
      family: 'Noto Sans CJK SC',
      labelZh: '思源黑体',
      labelEn: 'Noto Sans CJK',
    ),
    SystemFontPreset(
      id: 'noto_serif',
      family: 'Noto Serif CJK SC',
      labelZh: '思源宋体',
      labelEn: 'Noto Serif CJK',
    ),
    SystemFontPreset(
      id: 'sarasa',
      family: 'Sarasa UI SC',
      labelZh: '更纱黑体',
      labelEn: 'Sarasa UI',
      desktopOnly: true,
    ),
    SystemFontPreset(
      id: 'pingfang',
      family: 'PingFang SC',
      labelZh: '苹方',
      labelEn: 'PingFang SC',
    ),
  ];

  // Curated custom accent presets beyond the 6 built-in swatches
  static const List<AccentPreset> accentPresets = [
    AccentPreset(
      id: 'ice_cyan',
      darkArgb: 0xFF67E8F9,
      lightArgb: 0xFF0891B2,
      labelZh: '冰青',
      labelEn: 'Ice Cyan',
    ),
    AccentPreset(
      id: 'indigo_glow',
      darkArgb: 0xFF93A8FF,
      lightArgb: 0xFF4338CA,
      labelZh: '靛蓝',
      labelEn: 'Indigo',
    ),
    AccentPreset(
      id: 'emerald',
      darkArgb: 0xFF6EE7B7,
      lightArgb: 0xFF059669,
      labelZh: '翡翠',
      labelEn: 'Emerald',
    ),
    AccentPreset(
      id: 'amber',
      darkArgb: 0xFFFCD34D,
      lightArgb: 0xFFD97706,
      labelZh: '琥珀',
      labelEn: 'Amber',
    ),
    AccentPreset(
      id: 'coral',
      darkArgb: 0xFFFDA4AF,
      lightArgb: 0xFFE11D48,
      labelZh: '珊瑚',
      labelEn: 'Coral',
    ),
    AccentPreset(
      id: 'slate',
      darkArgb: 0xFFCBD5E1,
      lightArgb: 0xFF475569,
      labelZh: '石墨',
      labelEn: 'Slate',
    ),
  ];
}
