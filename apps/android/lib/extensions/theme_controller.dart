// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../state.dart';
import '../theme.dart';

enum GlassMode { off, standard, ultra }

/// Persisted Theme Engine preferences stored under `<supportDir>/themes/prefs.json`.
class ThemeEnginePrefs {
  const ThemeEnginePrefs({
    this.activeThemeId = '',
    this.activeUiThemeId = '',
    this.activeLyricsThemeId = '',
    this.reducedBlurMode = false,
    this.glassMode = GlassMode.off,
    this.dynamicPaletteOverride,
    this.preferUserSwatch = false,
    this.userAccentColorValue,
    this.backgroundImagePath,
    this.lyricsBackgroundImagePath,
    this.backgroundBlur = 0.0,
    this.backgroundDim = 0.55,
    this.glassBlurOverride,
    this.glassOpacityOverride,
    this.radiusMdOverride,
    this.customUiFontFamily,
    this.customUiFontPath,
    this.customUiCjkFontFamily,
    this.customUiCjkFontPath,
    this.customLyricsFontFamily,
    this.customLyricsFontPath,
    this.customLyricsCjkFontFamily,
    this.customLyricsCjkFontPath,
    this.lyricsAlignOverride,
    this.lyricsFontSizeOverride,
    this.lyricsLineHeightOverride,
    this.inactiveLyricsBlurOverride,
    this.coverRadiusOverride,
    this.compactTrackListOverride,
    this.showSidebarOverride,
    // v3 quick overrides
    this.shapeStyleOverride,
    this.radiusScaleOverride,
    this.surfaceOpacityOverride,
    this.borderWidthOverride,
    this.fontScaleOverride,
    this.sidebarStyleOverride,
    this.miniPlayerStyleOverride,
    this.mobileNavStyleOverride,
    this.nowPlayingLayoutOverride,
    this.scrubberStyleOverride,
    this.lyricHighlightOverride,
    this.motionSpeedOverride,
  });

  final String activeThemeId;
  final String activeUiThemeId;
  final String activeLyricsThemeId;
  final bool reducedBlurMode;
  final GlassMode glassMode;
  GlassMode get effectiveGlassMode =>
      reducedBlurMode ? GlassMode.off : glassMode;
  final bool? dynamicPaletteOverride;
  final bool preferUserSwatch;
  final int? userAccentColorValue;
  final String? backgroundImagePath;
  final String? lyricsBackgroundImagePath;
  final double backgroundBlur;
  final double backgroundDim;
  final double? glassBlurOverride;
  final double? glassOpacityOverride;
  final double? radiusMdOverride;
  final String? customUiFontFamily;
  final String? customUiFontPath;
  final String? customUiCjkFontFamily;
  final String? customUiCjkFontPath;
  final String? customLyricsFontFamily;
  final String? customLyricsFontPath;
  final String? customLyricsCjkFontFamily;
  final String? customLyricsCjkFontPath;
  final ThemeLyricsAlign? lyricsAlignOverride;
  final double? lyricsFontSizeOverride;
  final double? lyricsLineHeightOverride;
  final double? inactiveLyricsBlurOverride;
  final double? coverRadiusOverride;
  final bool? compactTrackListOverride;
  final bool? showSidebarOverride;
  final ThemeShapeStyle? shapeStyleOverride;
  final double? radiusScaleOverride;
  final double? surfaceOpacityOverride;
  final double? borderWidthOverride;
  final double? fontScaleOverride;
  final ThemeSidebarStyle? sidebarStyleOverride;
  final ThemeMiniPlayerStyle? miniPlayerStyleOverride;
  final ThemeMobileNavStyle? mobileNavStyleOverride;
  final ThemeNowPlayingLayout? nowPlayingLayoutOverride;
  final ThemeScrubberStyle? scrubberStyleOverride;
  final ThemeLyricHighlight? lyricHighlightOverride;
  final double? motionSpeedOverride;

  bool get hasAnyEasyOverride =>
      preferUserSwatch ||
      userAccentColorValue != null ||
      (backgroundImagePath != null && backgroundImagePath!.isNotEmpty) ||
      (lyricsBackgroundImagePath != null &&
          lyricsBackgroundImagePath!.isNotEmpty) ||
      (backgroundBlur - ExtConfig.backgroundBlur.defaultValue).abs() > 0.01 ||
      (backgroundDim - ExtConfig.backgroundDim.defaultValue).abs() > 0.01 ||
      glassBlurOverride != null ||
      glassOpacityOverride != null ||
      radiusMdOverride != null ||
      (customUiFontFamily != null && customUiFontFamily!.isNotEmpty) ||
      (customUiFontPath != null && customUiFontPath!.isNotEmpty) ||
      (customUiCjkFontFamily != null && customUiCjkFontFamily!.isNotEmpty) ||
      (customUiCjkFontPath != null && customUiCjkFontPath!.isNotEmpty) ||
      (customLyricsFontFamily != null && customLyricsFontFamily!.isNotEmpty) ||
      (customLyricsFontPath != null && customLyricsFontPath!.isNotEmpty) ||
      (customLyricsCjkFontFamily != null &&
          customLyricsCjkFontFamily!.isNotEmpty) ||
      (customLyricsCjkFontPath != null &&
          customLyricsCjkFontPath!.isNotEmpty) ||
      lyricsAlignOverride != null ||
      lyricsFontSizeOverride != null ||
      lyricsLineHeightOverride != null ||
      inactiveLyricsBlurOverride != null ||
      coverRadiusOverride != null ||
      compactTrackListOverride != null ||
      showSidebarOverride != null ||
      shapeStyleOverride != null ||
      radiusScaleOverride != null ||
      surfaceOpacityOverride != null ||
      borderWidthOverride != null ||
      fontScaleOverride != null ||
      sidebarStyleOverride != null ||
      miniPlayerStyleOverride != null ||
      mobileNavStyleOverride != null ||
      nowPlayingLayoutOverride != null ||
      scrubberStyleOverride != null ||
      lyricHighlightOverride != null ||
      motionSpeedOverride != null ||
      reducedBlurMode ||
      dynamicPaletteOverride != null;

  ThemeEnginePrefs copyWith({
    String? activeThemeId,
    String? activeUiThemeId,
    String? activeLyricsThemeId,
    bool? reducedBlurMode,
    GlassMode? glassMode,
    bool? dynamicPaletteOverride,
    bool clearDynamicPalette = false,
    bool? preferUserSwatch,
    int? userAccentColorValue,
    bool clearUserAccent = false,
    String? backgroundImagePath,
    bool clearBackgroundImage = false,
    String? lyricsBackgroundImagePath,
    bool clearLyricsBackgroundImage = false,
    double? backgroundBlur,
    double? backgroundDim,
    double? glassBlurOverride,
    bool clearGlassBlur = false,
    double? glassOpacityOverride,
    bool clearGlassOpacity = false,
    double? radiusMdOverride,
    bool clearRadiusMd = false,
    String? customUiFontFamily,
    bool clearCustomUiFontFamily = false,
    String? customUiFontPath,
    bool clearCustomUiFontPath = false,
    String? customUiCjkFontFamily,
    bool clearCustomUiCjkFontFamily = false,
    String? customUiCjkFontPath,
    bool clearCustomUiCjkFontPath = false,
    String? customLyricsFontFamily,
    bool clearCustomLyricsFontFamily = false,
    String? customLyricsFontPath,
    bool clearCustomLyricsFontPath = false,
    String? customLyricsCjkFontFamily,
    bool clearCustomLyricsCjkFontFamily = false,
    String? customLyricsCjkFontPath,
    bool clearCustomLyricsCjkFontPath = false,
    ThemeLyricsAlign? lyricsAlignOverride,
    bool clearLyricsAlign = false,
    double? lyricsFontSizeOverride,
    bool clearLyricsFontSize = false,
    double? lyricsLineHeightOverride,
    bool clearLyricsLineHeight = false,
    double? inactiveLyricsBlurOverride,
    bool clearInactiveLyricsBlur = false,
    double? coverRadiusOverride,
    bool clearCoverRadius = false,
    bool? compactTrackListOverride,
    bool clearCompactTrackList = false,
    bool? showSidebarOverride,
    bool clearShowSidebar = false,
    ThemeShapeStyle? shapeStyleOverride,
    bool clearShapeStyle = false,
    double? radiusScaleOverride,
    bool clearRadiusScale = false,
    double? surfaceOpacityOverride,
    bool clearSurfaceOpacity = false,
    double? borderWidthOverride,
    bool clearBorderWidth = false,
    double? fontScaleOverride,
    bool clearFontScale = false,
    ThemeSidebarStyle? sidebarStyleOverride,
    bool clearSidebarStyle = false,
    ThemeMiniPlayerStyle? miniPlayerStyleOverride,
    bool clearMiniPlayerStyle = false,
    ThemeMobileNavStyle? mobileNavStyleOverride,
    bool clearMobileNavStyle = false,
    ThemeNowPlayingLayout? nowPlayingLayoutOverride,
    bool clearNowPlayingLayout = false,
    ThemeScrubberStyle? scrubberStyleOverride,
    bool clearScrubberStyle = false,
    ThemeLyricHighlight? lyricHighlightOverride,
    bool clearLyricHighlight = false,
    double? motionSpeedOverride,
    bool clearMotionSpeed = false,
  }) => ThemeEnginePrefs(
    activeThemeId: activeThemeId ?? this.activeThemeId,
    activeUiThemeId: activeUiThemeId ?? this.activeUiThemeId,
    activeLyricsThemeId: activeLyricsThemeId ?? this.activeLyricsThemeId,
    reducedBlurMode: reducedBlurMode ?? this.reducedBlurMode,
    glassMode: glassMode ?? this.glassMode,
    dynamicPaletteOverride: clearDynamicPalette
        ? null
        : (dynamicPaletteOverride ?? this.dynamicPaletteOverride),
    preferUserSwatch: preferUserSwatch ?? this.preferUserSwatch,
    userAccentColorValue: clearUserAccent
        ? null
        : (userAccentColorValue ?? this.userAccentColorValue),
    backgroundImagePath: clearBackgroundImage
        ? null
        : (backgroundImagePath ?? this.backgroundImagePath),
    lyricsBackgroundImagePath: clearLyricsBackgroundImage
        ? null
        : (lyricsBackgroundImagePath ?? this.lyricsBackgroundImagePath),
    backgroundBlur: ExtConfig.backgroundBlur.clamp(
      backgroundBlur ?? this.backgroundBlur,
    ),
    backgroundDim: ExtConfig.backgroundDim.clamp(
      backgroundDim ?? this.backgroundDim,
    ),
    glassBlurOverride: clearGlassBlur
        ? null
        : (glassBlurOverride == null
              ? this.glassBlurOverride
              : ExtConfig.glassBlur.clamp(glassBlurOverride)),
    glassOpacityOverride: clearGlassOpacity
        ? null
        : (glassOpacityOverride == null
              ? this.glassOpacityOverride
              : ExtConfig.glassOpacity.clamp(glassOpacityOverride)),
    radiusMdOverride: clearRadiusMd
        ? null
        : (radiusMdOverride == null
              ? this.radiusMdOverride
              : ExtConfig.radiusMd.clamp(radiusMdOverride)),
    customUiFontFamily: clearCustomUiFontFamily
        ? null
        : (customUiFontFamily ?? this.customUiFontFamily),
    customUiFontPath: clearCustomUiFontPath
        ? null
        : (customUiFontPath ?? this.customUiFontPath),
    customUiCjkFontFamily: clearCustomUiCjkFontFamily
        ? null
        : (customUiCjkFontFamily ?? this.customUiCjkFontFamily),
    customUiCjkFontPath: clearCustomUiCjkFontPath
        ? null
        : (customUiCjkFontPath ?? this.customUiCjkFontPath),
    customLyricsFontFamily: clearCustomLyricsFontFamily
        ? null
        : (customLyricsFontFamily ?? this.customLyricsFontFamily),
    customLyricsFontPath: clearCustomLyricsFontPath
        ? null
        : (customLyricsFontPath ?? this.customLyricsFontPath),
    customLyricsCjkFontFamily: clearCustomLyricsCjkFontFamily
        ? null
        : (customLyricsCjkFontFamily ?? this.customLyricsCjkFontFamily),
    customLyricsCjkFontPath: clearCustomLyricsCjkFontPath
        ? null
        : (customLyricsCjkFontPath ?? this.customLyricsCjkFontPath),
    lyricsAlignOverride: clearLyricsAlign
        ? null
        : (lyricsAlignOverride ?? this.lyricsAlignOverride),
    lyricsFontSizeOverride: clearLyricsFontSize
        ? null
        : (lyricsFontSizeOverride == null
              ? this.lyricsFontSizeOverride
              : ExtConfig.lyricsFontSize.clamp(lyricsFontSizeOverride)),
    lyricsLineHeightOverride: clearLyricsLineHeight
        ? null
        : (lyricsLineHeightOverride == null
              ? this.lyricsLineHeightOverride
              : ExtConfig.lyricsLineHeight.clamp(lyricsLineHeightOverride)),
    inactiveLyricsBlurOverride: clearInactiveLyricsBlur
        ? null
        : (inactiveLyricsBlurOverride == null
              ? this.inactiveLyricsBlurOverride
              : ExtConfig.inactiveLyricsBlur.clamp(inactiveLyricsBlurOverride)),
    coverRadiusOverride: clearCoverRadius
        ? null
        : (coverRadiusOverride == null
              ? this.coverRadiusOverride
              : ExtConfig.coverRadius.clamp(coverRadiusOverride)),
    compactTrackListOverride: clearCompactTrackList
        ? null
        : (compactTrackListOverride ?? this.compactTrackListOverride),
    showSidebarOverride: clearShowSidebar
        ? null
        : (showSidebarOverride ?? this.showSidebarOverride),
    shapeStyleOverride: clearShapeStyle
        ? null
        : (shapeStyleOverride ?? this.shapeStyleOverride),
    radiusScaleOverride: clearRadiusScale
        ? null
        : (radiusScaleOverride == null
              ? this.radiusScaleOverride
              : ExtConfig.radiusScale.clamp(radiusScaleOverride)),
    surfaceOpacityOverride: clearSurfaceOpacity
        ? null
        : (surfaceOpacityOverride == null
              ? this.surfaceOpacityOverride
              : ExtConfig.surfaceOpacity.clamp(surfaceOpacityOverride)),
    borderWidthOverride: clearBorderWidth
        ? null
        : (borderWidthOverride == null
              ? this.borderWidthOverride
              : ExtConfig.borderWidth.clamp(borderWidthOverride)),
    fontScaleOverride: clearFontScale
        ? null
        : (fontScaleOverride == null
              ? this.fontScaleOverride
              : ExtConfig.fontScale.clamp(fontScaleOverride)),
    sidebarStyleOverride: clearSidebarStyle
        ? null
        : (sidebarStyleOverride ?? this.sidebarStyleOverride),
    miniPlayerStyleOverride: clearMiniPlayerStyle
        ? null
        : (miniPlayerStyleOverride ?? this.miniPlayerStyleOverride),
    mobileNavStyleOverride: clearMobileNavStyle
        ? null
        : (mobileNavStyleOverride ?? this.mobileNavStyleOverride),
    nowPlayingLayoutOverride: clearNowPlayingLayout
        ? null
        : (nowPlayingLayoutOverride ?? this.nowPlayingLayoutOverride),
    scrubberStyleOverride: clearScrubberStyle
        ? null
        : (scrubberStyleOverride ?? this.scrubberStyleOverride),
    lyricHighlightOverride: clearLyricHighlight
        ? null
        : (lyricHighlightOverride ?? this.lyricHighlightOverride),
    motionSpeedOverride: clearMotionSpeed
        ? null
        : (motionSpeedOverride == null
              ? this.motionSpeedOverride
              : ExtConfig.motionSpeed.clamp(motionSpeedOverride)),
  );

  Map<String, Object?> toJson() => {
    'activeThemeId': activeThemeId,
    'activeUiThemeId': activeUiThemeId,
    'activeLyricsThemeId': activeLyricsThemeId,
    'reducedBlurMode': reducedBlurMode,
    'glassMode': glassMode.name,
    if (dynamicPaletteOverride != null)
      'dynamicPaletteOverride': dynamicPaletteOverride,
    'preferUserSwatch': preferUserSwatch,
    if (userAccentColorValue != null)
      'userAccentColorValue': userAccentColorValue,
    if (backgroundImagePath != null) 'backgroundImagePath': backgroundImagePath,
    if (lyricsBackgroundImagePath != null)
      'lyricsBackgroundImagePath': lyricsBackgroundImagePath,
    'backgroundBlur': backgroundBlur,
    'backgroundDim': backgroundDim,
    if (glassBlurOverride != null) 'glassBlurOverride': glassBlurOverride,
    if (glassOpacityOverride != null)
      'glassOpacityOverride': glassOpacityOverride,
    if (radiusMdOverride != null) 'radiusMdOverride': radiusMdOverride,
    if (customUiFontFamily != null) 'customUiFontFamily': customUiFontFamily,
    if (customUiFontPath != null) 'customUiFontPath': customUiFontPath,
    if (customUiCjkFontFamily != null)
      'customUiCjkFontFamily': customUiCjkFontFamily,
    if (customUiCjkFontPath != null) 'customUiCjkFontPath': customUiCjkFontPath,
    if (customLyricsFontFamily != null)
      'customLyricsFontFamily': customLyricsFontFamily,
    if (customLyricsFontPath != null)
      'customLyricsFontPath': customLyricsFontPath,
    if (customLyricsCjkFontFamily != null)
      'customLyricsCjkFontFamily': customLyricsCjkFontFamily,
    if (customLyricsCjkFontPath != null)
      'customLyricsCjkFontPath': customLyricsCjkFontPath,
    if (lyricsAlignOverride != null)
      'lyricsAlignOverride': lyricsAlignOverride!.name,
    if (lyricsFontSizeOverride != null)
      'lyricsFontSizeOverride': lyricsFontSizeOverride,
    if (lyricsLineHeightOverride != null)
      'lyricsLineHeightOverride': lyricsLineHeightOverride,
    if (inactiveLyricsBlurOverride != null)
      'inactiveLyricsBlurOverride': inactiveLyricsBlurOverride,
    if (coverRadiusOverride != null) 'coverRadiusOverride': coverRadiusOverride,
    if (compactTrackListOverride != null)
      'compactTrackListOverride': compactTrackListOverride,
    if (showSidebarOverride != null) 'showSidebarOverride': showSidebarOverride,
    if (shapeStyleOverride != null)
      'shapeStyleOverride': shapeStyleOverride!.name,
    if (radiusScaleOverride != null) 'radiusScaleOverride': radiusScaleOverride,
    if (surfaceOpacityOverride != null)
      'surfaceOpacityOverride': surfaceOpacityOverride,
    if (borderWidthOverride != null) 'borderWidthOverride': borderWidthOverride,
    if (fontScaleOverride != null) 'fontScaleOverride': fontScaleOverride,
    if (sidebarStyleOverride != null)
      'sidebarStyleOverride': sidebarStyleOverride!.name,
    if (miniPlayerStyleOverride != null)
      'miniPlayerStyleOverride': miniPlayerStyleOverride!.name,
    if (mobileNavStyleOverride != null)
      'mobileNavStyleOverride': mobileNavStyleOverride!.name,
    if (nowPlayingLayoutOverride != null)
      'nowPlayingLayoutOverride': nowPlayingLayoutOverride!.name,
    if (scrubberStyleOverride != null)
      'scrubberStyleOverride': scrubberStyleOverride!.name,
    if (lyricHighlightOverride != null)
      'lyricHighlightOverride': lyricHighlightOverride!.name,
    if (motionSpeedOverride != null) 'motionSpeedOverride': motionSpeedOverride,
  };

  factory ThemeEnginePrefs.fromJson(Map<String, Object?> json) {
    final legacyId = (json['activeThemeId'] as String?) ?? '';
    final uiId = json.containsKey('activeUiThemeId')
        ? ((json['activeUiThemeId'] as String?) ?? '')
        : legacyId;
    final lyricsId = json.containsKey('activeLyricsThemeId')
        ? ((json['activeLyricsThemeId'] as String?) ?? '')
        : legacyId;
    return ThemeEnginePrefs(
      activeThemeId: legacyId,
      activeUiThemeId: uiId,
      activeLyricsThemeId: lyricsId,
      reducedBlurMode: (json['reducedBlurMode'] as bool?) ?? false,
      glassMode:
          GlassMode.values.asNameMap()[json['glassMode']] ?? GlassMode.off,
      dynamicPaletteOverride: json['dynamicPaletteOverride'] as bool?,
      preferUserSwatch: (json['preferUserSwatch'] as bool?) ?? false,
      userAccentColorValue: (json['userAccentColorValue'] as num?)?.toInt(),
      backgroundImagePath: json['backgroundImagePath'] as String?,
      lyricsBackgroundImagePath: json['lyricsBackgroundImagePath'] as String?,
      backgroundBlur: ExtConfig.backgroundBlur.clamp(
        (json['backgroundBlur'] as num?)?.toDouble() ??
            ExtConfig.backgroundBlur.defaultValue,
      ),
      backgroundDim: ExtConfig.backgroundDim.clamp(
        (json['backgroundDim'] as num?)?.toDouble() ??
            ExtConfig.backgroundDim.defaultValue,
      ),
      glassBlurOverride: (json['glassBlurOverride'] as num?) == null
          ? null
          : ExtConfig.glassBlur.clamp(
              (json['glassBlurOverride'] as num).toDouble(),
            ),
      glassOpacityOverride: (json['glassOpacityOverride'] as num?) == null
          ? null
          : ExtConfig.glassOpacity.clamp(
              (json['glassOpacityOverride'] as num).toDouble(),
            ),
      radiusMdOverride: (json['radiusMdOverride'] as num?) == null
          ? null
          : ExtConfig.radiusMd.clamp(
              (json['radiusMdOverride'] as num).toDouble(),
            ),
      customUiFontFamily: json['customUiFontFamily'] as String?,
      customUiFontPath: json['customUiFontPath'] as String?,
      customUiCjkFontFamily: json['customUiCjkFontFamily'] as String?,
      customUiCjkFontPath: json['customUiCjkFontPath'] as String?,
      customLyricsFontFamily: json['customLyricsFontFamily'] as String?,
      customLyricsFontPath: json['customLyricsFontPath'] as String?,
      customLyricsCjkFontFamily: json['customLyricsCjkFontFamily'] as String?,
      customLyricsCjkFontPath: json['customLyricsCjkFontPath'] as String?,
      lyricsAlignOverride: json['lyricsAlignOverride'] is String
          ? ThemeLyricsAlign.fromWire(json['lyricsAlignOverride'] as String)
          : null,
      lyricsFontSizeOverride: (json['lyricsFontSizeOverride'] as num?) == null
          ? null
          : ExtConfig.lyricsFontSize.clamp(
              (json['lyricsFontSizeOverride'] as num).toDouble(),
            ),
      lyricsLineHeightOverride:
          (json['lyricsLineHeightOverride'] as num?) == null
          ? null
          : ExtConfig.lyricsLineHeight.clamp(
              (json['lyricsLineHeightOverride'] as num).toDouble(),
            ),
      inactiveLyricsBlurOverride:
          (json['inactiveLyricsBlurOverride'] as num?) == null
          ? null
          : ExtConfig.inactiveLyricsBlur.clamp(
              (json['inactiveLyricsBlurOverride'] as num).toDouble(),
            ),
      coverRadiusOverride: (json['coverRadiusOverride'] as num?) == null
          ? null
          : ExtConfig.coverRadius.clamp(
              (json['coverRadiusOverride'] as num).toDouble(),
            ),
      compactTrackListOverride: json['compactTrackListOverride'] as bool?,
      showSidebarOverride: json['showSidebarOverride'] as bool?,
      shapeStyleOverride: json['shapeStyleOverride'] is String
          ? ThemeShapeStyle.fromWire(json['shapeStyleOverride'] as String)
          : null,
      radiusScaleOverride: (json['radiusScaleOverride'] as num?) == null
          ? null
          : ExtConfig.radiusScale.clamp(
              (json['radiusScaleOverride'] as num).toDouble(),
            ),
      surfaceOpacityOverride: (json['surfaceOpacityOverride'] as num?) == null
          ? null
          : ExtConfig.surfaceOpacity.clamp(
              (json['surfaceOpacityOverride'] as num).toDouble(),
            ),
      borderWidthOverride: (json['borderWidthOverride'] as num?) == null
          ? null
          : ExtConfig.borderWidth.clamp(
              (json['borderWidthOverride'] as num).toDouble(),
            ),
      fontScaleOverride: (json['fontScaleOverride'] as num?) == null
          ? null
          : ExtConfig.fontScale.clamp(
              (json['fontScaleOverride'] as num).toDouble(),
            ),
      sidebarStyleOverride: json['sidebarStyleOverride'] is String
          ? ThemeSidebarStyle.fromWire(json['sidebarStyleOverride'] as String)
          : null,
      miniPlayerStyleOverride: json['miniPlayerStyleOverride'] is String
          ? ThemeMiniPlayerStyle.fromWire(
              json['miniPlayerStyleOverride'] as String,
            )
          : null,
      mobileNavStyleOverride: json['mobileNavStyleOverride'] is String
          ? ThemeMobileNavStyle.fromWire(
              json['mobileNavStyleOverride'] as String,
            )
          : null,
      nowPlayingLayoutOverride: json['nowPlayingLayoutOverride'] is String
          ? ThemeNowPlayingLayout.fromWire(
              json['nowPlayingLayoutOverride'] as String,
            )
          : null,
      scrubberStyleOverride: json['scrubberStyleOverride'] is String
          ? ThemeScrubberStyle.fromWire(json['scrubberStyleOverride'] as String)
          : null,
      lyricHighlightOverride: json['lyricHighlightOverride'] is String
          ? ThemeLyricHighlight.fromWire(
              json['lyricHighlightOverride'] as String,
            )
          : null,
      motionSpeedOverride: (json['motionSpeedOverride'] as num?) == null
          ? null
          : ExtConfig.motionSpeed.clamp(
              (json['motionSpeedOverride'] as num).toDouble(),
            ),
    );
  }
}

/// Manages `.ypmtheme` package loading (in background Isolate), multi-weight
/// font registration via `FontLoader`, easy background/font/accent customization,
/// one-click `.ypmtheme` export, safe mode crash recovery, and dynamic cover-art
/// palette caching.
class ThemeController extends ChangeNotifier {
  ThemeController(this.app);

  static const String builtinMinimalGlassAsset =
      'assets/themes/minimal_glass.ypmtheme';
  static const String builtinWarmPaperAsset =
      'assets/themes/warm_paper.ypmtheme';
  static const String builtinVinylNoirAsset =
      'assets/themes/vinyl_noir.ypmtheme';
  static const String builtinEditorialSharpAsset =
      'assets/themes/editorial_sharp.ypmtheme';
  static const String builtinLyricsVinylStageAsset =
      'assets/themes/lyrics_vinyl_stage.ypmtheme';
  static const String builtinLyricsNeonImmersiveAsset =
      'assets/themes/lyrics_neon_immersive.ypmtheme';

  static String? builtinAssetFor(String id) => switch (id) {
    BuiltinThemes.minimalGlassId => builtinMinimalGlassAsset,
    BuiltinThemes.warmPaperId => builtinWarmPaperAsset,
    BuiltinThemes.vinylNoirId => builtinVinylNoirAsset,
    BuiltinThemes.editorialSharpId => builtinEditorialSharpAsset,
    BuiltinThemes.lyricsVinylStageId => builtinLyricsVinylStageAsset,
    BuiltinThemes.lyricsNeonImmersiveId => builtinLyricsNeonImmersiveAsset,
    _ => null,
  };

  final AppState app;

  ThemeEnginePrefs prefs = const ThemeEnginePrefs();
  YpmThemeManifest? activeUiManifest;
  YpmThemeManifest? activeLyricsManifest;
  YpmThemeManifest? get activeManifest =>
      activeUiManifest ?? activeLyricsManifest;
  set activeManifest(YpmThemeManifest? value) {
    activeUiManifest = value;
    activeLyricsManifest = value;
  }

  List<String> activeWarnings = const [];
  List<String> installedIds = const [];
  String statusMessage = '';
  bool safeModeTriggered = false;
  int revision = 0;

  final Set<String> _loadedFontFamilies = {};
  Map<String, Uint8List> _uiFontBytes = const {};
  Map<String, Uint8List> _uiImageBytes = const {};
  Map<String, Uint8List> _uiIconBytes = const {};
  Map<String, Uint8List> _lyricsFontBytes = const {};
  Map<String, Uint8List> _lyricsImageBytes = const {};
  final Map<String, Uint8List> previewCache = {};
  String? _loadedUserUiFontFamily;
  String? _loadedUserUiCjkFontFamily;
  String? _loadedUserLyricsFontFamily;
  String? _loadedUserLyricsCjkFontFamily;
  final Map<String, int> _dynamicAccentCache = {};
  int _applySerial = 0;
  bool _initialized = false;
  bool _disposed = false;

  Directory get _themesDir =>
      Directory(p.join(AppState.supportDir(), 'themes'));
  File get _prefsFile => File(p.join(_themesDir.path, 'prefs.json'));
  File get _lockFile => File(p.join(_themesDir.path, 'applying.lock'));
  File _themeFile(String id) => File(p.join(_themesDir.path, '$id.ypmtheme'));

  bool get isSafeModeEnv =>
      const bool.fromEnvironment('SAFE_THEME') ||
      Platform.environment['YPM_SAFE_THEME'] == '1';

  Future<void> init() async {
    if (_initialized || _disposed) return;
    _initialized = true;
    try {
      await _themesDir.create(recursive: true);
      if (isSafeModeEnv || await _lockFile.exists()) {
        safeModeTriggered = true;
        statusMessage = '';
        await _clearLock();
        prefs = (await _loadPrefs()).copyWith(
          activeThemeId: '',
          activeUiThemeId: '',
          activeLyricsThemeId: '',
        );
        await _savePrefs();
        _applyActiveStyle();
        _bump();
        return;
      }

      prefs = await _loadPrefs();
      // Older versions stored the picker's temporary cache paths.
      for (final lyrics in [false, true]) {
        final path = lyrics
            ? prefs.lyricsBackgroundImagePath
            : prefs.backgroundImagePath;
        if (path == null || path.isEmpty || _managed(path)) continue;
        try {
          if (await File(path).exists()) await _storeBackground(path, lyrics);
        } on FileSystemException catch (e) {
          statusMessage = '$e';
        }
      }
      await _refreshInstalled();
      await _restoreCustomUserFonts();

      final uiId = prefs.activeUiThemeId;
      final lyricsId = prefs.activeLyricsThemeId;
      var appliedAny = false;
      if (uiId.isNotEmpty && uiId == lyricsId) {
        appliedAny = await applyThemeById(
          uiId,
          targetScope: ThemeScope.full,
          persist: false,
          keepAccentChoice: true,
        );
      } else {
        if (uiId.isNotEmpty) {
          appliedAny =
              await applyThemeById(
                uiId,
                targetScope: ThemeScope.ui,
                persist: false,
                keepAccentChoice: true,
              ) ||
              appliedAny;
        }
        if (lyricsId.isNotEmpty) {
          appliedAny =
              await applyThemeById(
                lyricsId,
                targetScope: ThemeScope.lyrics,
                persist: false,
                keepAccentChoice: true,
              ) ||
              appliedAny;
        }
      }
      if (!appliedAny) {
        _applyActiveStyle();
        _bump();
      }
    } catch (e) {
      statusMessage = '$e';
      activeUiManifest = null;
      activeLyricsManifest = null;
      _applyActiveStyle();
      _bump();
    }
  }

  Future<void> _restoreCustomUserFonts() async {
    if (prefs.customUiFontPath != null && prefs.customUiFontPath!.isNotEmpty) {
      _loadedUserUiFontFamily = await _loadLocalFontFile(
        prefs.customUiFontPath!,
        prefix: 'ypm_user_ui',
      );
    }
    if (prefs.customUiCjkFontPath != null &&
        prefs.customUiCjkFontPath!.isNotEmpty) {
      _loadedUserUiCjkFontFamily = await _loadLocalFontFile(
        prefs.customUiCjkFontPath!,
        prefix: 'ypm_user_ui_cjk',
      );
    }
    if (prefs.customLyricsFontPath != null &&
        prefs.customLyricsFontPath!.isNotEmpty) {
      _loadedUserLyricsFontFamily = await _loadLocalFontFile(
        prefs.customLyricsFontPath!,
        prefix: 'ypm_user_lyrics',
      );
    }
    if (prefs.customLyricsCjkFontPath != null &&
        prefs.customLyricsCjkFontPath!.isNotEmpty) {
      _loadedUserLyricsCjkFontFamily = await _loadLocalFontFile(
        prefs.customLyricsCjkFontPath!,
        prefix: 'ypm_user_lyrics_cjk',
      );
    }
  }

  Future<String?> _loadLocalFontFile(
    String filePath, {
    required String prefix,
  }) async {
    try {
      final f = File(filePath);
      if (!await f.exists()) return null;
      final bytes = await f.readAsBytes();
      if (bytes.isEmpty ||
          bytes.length > YpmThemePackageLoader.maxSingleFileBytes) {
        return null;
      }
      final hash = sha256.convert(bytes).toString().substring(0, 10);
      final family = '${prefix}_$hash';
      if (!_loadedFontFamilies.contains(family)) {
        final loader = FontLoader(family);
        loader.addFont(Future.value(ByteData.sublistView(bytes)));
        await loader.load();
        _loadedFontFamilies.add(family);
      }
      return family;
    } catch (_) {
      return null;
    }
  }

  Future<ThemeEnginePrefs> _loadPrefs() async {
    try {
      if (await _prefsFile.exists()) {
        final raw = await _prefsFile.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return ThemeEnginePrefs.fromJson(decoded.cast<String, Object?>());
        }
      }
    } catch (_) {}
    return const ThemeEnginePrefs();
  }

  Future<void>? _pendingSave;

  Future<void> _savePrefs({bool requiredWrite = false}) {
    final snapshot = prefs;
    final write = (_pendingSave ?? Future<void>.value()).then((_) async {
      await _themesDir.create(recursive: true);
      final tmp = File('${_prefsFile.path}.tmp');
      await tmp.writeAsString(
        const JsonEncoder.withIndent('  ').convert(snapshot.toJson()),
        flush: true,
      );
      await tmp.rename(_prefsFile.path);
    });
    _pendingSave = write.catchError((Object _) {});
    return requiredWrite ? write : _pendingSave!;
  }

  Future<void> _refreshInstalled() async {
    try {
      if (!await _themesDir.exists()) return;
      final ids = <String>[];
      await for (final entity in _themesDir.list()) {
        if (entity is File && entity.path.endsWith('.ypmtheme')) {
          ids.add(p.basenameWithoutExtension(entity.path));
        }
      }
      ids.sort();
      installedIds = ids;
    } catch (_) {}
  }

  Future<void> _writeLock() async {
    try {
      await _themesDir.create(recursive: true);
      await _lockFile.writeAsString('${DateTime.now().millisecondsSinceEpoch}');
    } catch (_) {}
  }

  Future<void> _clearLock() async {
    try {
      if (await _lockFile.exists()) await _lockFile.delete();
    } catch (_) {}
  }

  static Future<LoadedThemePackage> _decodeInIsolate(Uint8List bytes) =>
      Isolate.run(() => YpmThemePackageLoader.loadFromBytes(bytes));

  /// Loads, validates (in background Isolate), registers fonts, and applies raw `.ypmtheme` bytes
  /// into the requested slot(s) (`targetScope` overrides `manifest.scope` when specified).
  Future<bool> applyPackageBytes(
    Uint8List zipBytes, {
    ThemeScope? targetScope,
    bool saveToLibrary = true,
    bool persist = true,
    bool keepAccentChoice = false,
  }) async {
    final serial = ++_applySerial;
    final useLock = saveToLibrary || persist;
    if (useLock) await _writeLock();
    try {
      final loaded = await _decodeInIsolate(zipBytes);
      if (_disposed || serial != _applySerial) {
        if (useLock && serial == _applySerial) await _clearLock();
        return false;
      }
      final isBuiltinId = BuiltinThemes.allBuiltinIds.contains(
        loaded.manifest.id,
      );
      if (saveToLibrary && isBuiltinId) {
        throw const ThemePackageException(
          'Cannot overwrite a built-in theme ID',
        );
      }
      final effScope = targetScope ?? loaded.manifest.scope;
      await _registerFonts(loaded, scope: effScope);
      if (_disposed || serial != _applySerial) {
        if (useLock && serial == _applySerial) await _clearLock();
        return false;
      }
      final applyUi = effScope == ThemeScope.full || effScope == ThemeScope.ui;
      final applyLyrics =
          effScope == ThemeScope.full || effScope == ThemeScope.lyrics;
      if (applyUi) {
        activeUiManifest = loaded.manifest;
        _uiFontBytes = Map<String, Uint8List>.unmodifiable(loaded.fontBytes);
        _uiImageBytes = Map<String, Uint8List>.unmodifiable(loaded.imageBytes);
        _uiIconBytes = Map<String, Uint8List>.unmodifiable(loaded.iconBytes);
        _dynamicAccentCache.clear();
      }
      if (applyLyrics) {
        activeLyricsManifest = loaded.manifest;
        _lyricsFontBytes = Map<String, Uint8List>.unmodifiable(
          loaded.fontBytes,
        );
        _lyricsImageBytes = Map<String, Uint8List>.unmodifiable(
          loaded.imageBytes,
        );
      }
      final prevPath = loaded.manifest.previewImage == null
          ? null
          : YpmThemePackageLoader.normalizeArchivePath(
              loaded.manifest.previewImage!,
            );
      if (prevPath != null && loaded.imageBytes[prevPath] != null) {
        previewCache[loaded.manifest.id] = loaded.imageBytes[prevPath]!;
      }
      activeWarnings = loaded.warnings;
      safeModeTriggered = false;

      if (saveToLibrary) {
        await _themesDir.create(recursive: true);
        await _themeFile(loaded.manifest.id).writeAsBytes(zipBytes);
        await _refreshInstalled();
      }
      if (persist) {
        final nextUiId = applyUi ? loaded.manifest.id : prefs.activeUiThemeId;
        final nextLyricsId = applyLyrics
            ? loaded.manifest.id
            : prefs.activeLyricsThemeId;
        prefs = prefs.copyWith(
          activeUiThemeId: nextUiId,
          activeLyricsThemeId: nextLyricsId,
          activeThemeId: nextUiId.isNotEmpty ? nextUiId : nextLyricsId,
          preferUserSwatch: !applyUi || keepAccentChoice
              ? prefs.preferUserSwatch
              : false,
          clearUserAccent: applyUi && !keepAccentChoice,
        );
        await _savePrefs();
      }
      _applyActiveStyle();
      statusMessage = loaded.manifest.name;
      _bump();

      if (useLock) {
        // SwiftUI owns the iOS scene. The headless engine never draws a frame.
        if (appRenderPaused || Platform.isIOS) {
          await _clearLock();
        } else {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (serial == _applySerial) _clearLock();
          });
        }
      }
      return true;
    } catch (e) {
      if (useLock && serial == _applySerial) await _clearLock();
      statusMessage = '$e';
      _notify();
      return false;
    }
  }

  /// Applies a built-in or installed preset (`''` resets the targeted slot).
  Future<bool> applyThemeById(
    String id, {
    ThemeScope? targetScope,
    bool persist = true,
    bool keepAccentChoice = false,
  }) async {
    if (id.isEmpty) {
      if (targetScope == ThemeScope.ui) {
        await resetUiTheme();
      } else if (targetScope == ThemeScope.lyrics) {
        await resetLyricsTheme();
      } else {
        await resetToDefault();
      }
      return true;
    }
    try {
      Uint8List? bytes;
      final builtinAsset = builtinAssetFor(id);
      if (builtinAsset != null) {
        final bd = await rootBundle.load(builtinAsset);
        bytes = bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
      } else {
        final f = _themeFile(id);
        if (await f.exists()) {
          bytes = await f.readAsBytes();
        }
      }
      if (bytes == null) {
        statusMessage = id;
        _notify();
        return false;
      }
      final isBuiltin = builtinAsset != null;
      return await applyPackageBytes(
        bytes,
        targetScope: targetScope,
        saveToLibrary: !isBuiltin,
        persist: persist,
        keepAccentChoice: keepAccentChoice,
      );
    } catch (e) {
      statusMessage = '$e';
      _notify();
      return false;
    }
  }

  /// Marks the user's selected swatch as overriding any active `.ypmtheme` accent.
  Future<void> selectUserSwatch() async {
    if (prefs.preferUserSwatch && prefs.userAccentColorValue == null) return;
    prefs = prefs.copyWith(preferUserSwatch: true, clearUserAccent: true);
    _applyActiveStyle();
    _bump();
    await _savePrefs();
  }

  /// Applies an explicit ARGB custom accent color overriding swatch & `.ypmtheme`.
  Future<void> setCustomAccent(int? argb) async {
    if (argb == null) {
      await followThemeAccent();
      return;
    }
    prefs = prefs.copyWith(userAccentColorValue: argb, preferUserSwatch: true);
    await _savePrefs();
    _applyActiveStyle();
    _bump();
  }

  /// Clears explicit accent overrides so the active `.ypmtheme` default accent applies.
  Future<void> followThemeAccent() async {
    prefs = prefs.copyWith(preferUserSwatch: false, clearUserAccent: true);
    await _savePrefs();
    _applyActiveStyle();
    _bump();
  }

  /// Picks a local image file (PNG/JPG/WebP) as the app/homepage background.
  Future<bool> pickBackgroundImage() async {
    try {
      const group = XTypeGroup(
        label: 'Images',
        extensions: ExtConfig.backgroundImageExtensions,
      );
      final file = await openFile(acceptedTypeGroups: const [group]);
      if (file == null) return false;
      await setBackgroundImage(file.path);
      return true;
    } catch (e) {
      statusMessage = '$e';
      _notify();
      return false;
    }
  }

  Directory get _backgrounds =>
      Directory(p.join(_themesDir.path, 'backgrounds'));

  bool _managed(String path) =>
      p.equals(p.dirname(path), _backgrounds.path) &&
      RegExp(r'^(home|lyrics)-\d+\.[a-zA-Z0-9]+$').hasMatch(p.basename(path));

  Future<void> _removeUnused(String? path) async {
    if (path == null ||
        !_managed(path) ||
        path == prefs.backgroundImagePath ||
        path == prefs.lyricsBackgroundImagePath) {
      return;
    }
    try {
      await File(path).delete();
    } on FileSystemException {
      /* Already removed or in use. */
    }
  }

  Future<void> _storeBackground(String? path, bool lyrics) async {
    String? saved;
    if (path != null && path.trim().isNotEmpty) {
      await _backgrounds.create(recursive: true);
      final ext = p.extension(path);
      final suffix = RegExp(r'^\.[a-zA-Z0-9]+$').hasMatch(ext) ? ext : '.img';
      // Unique names also prevent Flutter from reusing the previous FileImage.
      saved = p.join(
        _backgrounds.path,
        '${lyrics ? 'lyrics' : 'home'}-${DateTime.now().microsecondsSinceEpoch}$suffix',
      );
      await File(path).copy(saved);
    }
    final previous = prefs;
    prefs = lyrics
        ? prefs.copyWith(
            lyricsBackgroundImagePath: saved,
            clearLyricsBackgroundImage: saved == null,
          )
        : prefs.copyWith(
            backgroundImagePath: saved,
            clearBackgroundImage: saved == null,
          );
    try {
      await _savePrefs(requiredWrite: true);
    } catch (_) {
      prefs = previous;
      await _removeUnused(saved);
      rethrow;
    }
    await _removeUnused(
      lyrics
          ? previous.lyricsBackgroundImagePath
          : previous.backgroundImagePath,
    );
  }

  Future<void> setBackgroundImage(String? path) async {
    await _storeBackground(path, false);
    _applyActiveStyle();
    _bump();
  }

  /// Picks a local image file (PNG/JPG/WebP) as the independent Lyrics / Now Playing background.
  Future<bool> pickLyricsBackgroundImage() async {
    try {
      const group = XTypeGroup(
        label: 'Images',
        extensions: ExtConfig.backgroundImageExtensions,
      );
      final file = await openFile(acceptedTypeGroups: const [group]);
      if (file == null) return false;
      await setLyricsBackgroundImage(file.path);
      return true;
    } catch (e) {
      statusMessage = '$e';
      _notify();
      return false;
    }
  }

  Future<void> setLyricsBackgroundImage(String? path) async {
    await _storeBackground(path, true);
    _applyActiveStyle();
    _bump();
  }

  /// Picks a local `.ttf`/`.otf`/`.ttc` font file and registers it immediately.
  Future<String?> pickCustomFont({
    required bool forLyrics,
    bool forCjk = false,
  }) async {
    try {
      const group = XTypeGroup(
        label: 'Font',
        extensions: ExtConfig.fontExtensions,
      );
      final file = await openFile(acceptedTypeGroups: const [group]);
      if (file == null) return null;
      final ok = await setCustomFont(
        forLyrics: forLyrics,
        forCjk: forCjk,
        filePath: file.path,
      );
      return ok ? p.basename(file.path) : null;
    } catch (e) {
      statusMessage = '$e';
      _notify();
      return null;
    }
  }

  Directory get _fontsDir => Directory(p.join(_themesDir.path, 'fonts'));

  bool _managedFont(String path) =>
      p.equals(p.dirname(path), _fontsDir.path) &&
      RegExp(r'^(ui|ui-cjk|lyrics|lyrics-cjk)-\d+\.[a-zA-Z0-9]+$')
          .hasMatch(p.basename(path));

  Future<void> _removeUnusedFont(String? path) async {
    if (path == null ||
        !_managedFont(path) ||
        path == prefs.customUiFontPath ||
        path == prefs.customUiCjkFontPath ||
        path == prefs.customLyricsFontPath ||
        path == prefs.customLyricsCjkFontPath) {
      return;
    }
    try {
      await File(path).delete();
    } on FileSystemException {
      /* Already removed or in use. */
    }
  }

  Future<String> _persistCustomFont(
    String sourcePath, {
    required bool forLyrics,
    required bool forCjk,
  }) async {
    if (_managedFont(sourcePath)) return sourcePath;
    await _fontsDir.create(recursive: true);
    final ext = p.extension(sourcePath).toLowerCase();
    final suffix = RegExp(r'^\.[a-zA-Z0-9]+$').hasMatch(ext) ? ext : '.ttf';
    final slot = forLyrics
        ? (forCjk ? 'lyrics-cjk' : 'lyrics')
        : (forCjk ? 'ui-cjk' : 'ui');
    final saved = p.join(
      _fontsDir.path,
      '$slot-${DateTime.now().microsecondsSinceEpoch}$suffix',
    );
    await File(sourcePath).copy(saved);
    return saved;
  }

  Future<bool> setCustomFont({
    required bool forLyrics,
    bool forCjk = false,
    String? family,
    String? filePath,
  }) async {
    final prefix = forLyrics
        ? (forCjk ? 'ypm_user_lyrics_cjk' : 'ypm_user_lyrics')
        : (forCjk ? 'ypm_user_ui_cjk' : 'ypm_user_ui');
    final oldPath = forLyrics
        ? (forCjk ? prefs.customLyricsCjkFontPath : prefs.customLyricsFontPath)
        : (forCjk ? prefs.customUiCjkFontPath : prefs.customUiFontPath);
    if (filePath != null && filePath.isNotEmpty) {
      final loadedFamily = await _loadLocalFontFile(filePath, prefix: prefix);
      if (loadedFamily == null) return false;
      final savedFontPath = await _persistCustomFont(
        filePath,
        forLyrics: forLyrics,
        forCjk: forCjk,
      );
      if (forLyrics && forCjk) {
        _loadedUserLyricsCjkFontFamily = loadedFamily;
        prefs = prefs.copyWith(
          customLyricsCjkFontPath: savedFontPath,
          clearCustomLyricsCjkFontFamily: true,
        );
      } else if (forLyrics) {
        _loadedUserLyricsFontFamily = loadedFamily;
        prefs = prefs.copyWith(
          customLyricsFontPath: savedFontPath,
          clearCustomLyricsFontFamily: true,
        );
      } else if (forCjk) {
        _loadedUserUiCjkFontFamily = loadedFamily;
        prefs = prefs.copyWith(
          customUiCjkFontPath: savedFontPath,
          clearCustomUiCjkFontFamily: true,
        );
      } else {
        _loadedUserUiFontFamily = loadedFamily;
        prefs = prefs.copyWith(
          customUiFontPath: savedFontPath,
          clearCustomUiFontFamily: true,
        );
      }
    } else if (family != null && family.isNotEmpty) {
      if (forLyrics && forCjk) {
        _loadedUserLyricsCjkFontFamily = null;
        prefs = prefs.copyWith(
          customLyricsCjkFontFamily: family,
          clearCustomLyricsCjkFontPath: true,
        );
      } else if (forLyrics) {
        _loadedUserLyricsFontFamily = null;
        prefs = prefs.copyWith(
          customLyricsFontFamily: family,
          clearCustomLyricsFontPath: true,
        );
      } else if (forCjk) {
        _loadedUserUiCjkFontFamily = null;
        prefs = prefs.copyWith(
          customUiCjkFontFamily: family,
          clearCustomUiCjkFontPath: true,
        );
      } else {
        _loadedUserUiFontFamily = null;
        prefs = prefs.copyWith(
          customUiFontFamily: family,
          clearCustomUiFontPath: true,
        );
      }
    } else {
      if (forLyrics && forCjk) {
        _loadedUserLyricsCjkFontFamily = null;
        prefs = prefs.copyWith(
          clearCustomLyricsCjkFontFamily: true,
          clearCustomLyricsCjkFontPath: true,
        );
      } else if (forLyrics) {
        _loadedUserLyricsFontFamily = null;
        prefs = prefs.copyWith(
          clearCustomLyricsFontFamily: true,
          clearCustomLyricsFontPath: true,
        );
      } else if (forCjk) {
        _loadedUserUiCjkFontFamily = null;
        prefs = prefs.copyWith(
          clearCustomUiCjkFontFamily: true,
          clearCustomUiCjkFontPath: true,
        );
      } else {
        _loadedUserUiFontFamily = null;
        prefs = prefs.copyWith(
          clearCustomUiFontFamily: true,
          clearCustomUiFontPath: true,
        );
      }
    }
    await _savePrefs();
    await _removeUnusedFont(oldPath);
    _applyActiveStyle();
    _bump();
    return true;
  }

  /// Opens a system file picker to import an external `.ypmtheme` ZIP package.
  Future<bool> importFromPicker() async {
    try {
      const group = XTypeGroup(
        label: 'YPM Theme Package',
        extensions: ExtConfig.themePackageExtensions,
      );
      final file = await openFile(acceptedTypeGroups: const [group]);
      if (file == null) return false;
      final bytes = await file.readAsBytes();
      return await applyPackageBytes(bytes, saveToLibrary: true, persist: true);
    } catch (e) {
      statusMessage = '$e';
      _notify();
      return false;
    }
  }

  /// Builds a `.ypmtheme` ZIP reflecting the user's current look for the requested [scope]
  /// (`full`, `ui`, or `lyrics`), including custom primary & CJK fonts if loaded from disk.
  Future<Uint8List> buildCurrentThemeBytes({
    required String name,
    String author = 'Sonara User',
    ThemeScope scope = ThemeScope.full,
  }) async {
    final includeUi = scope == ThemeScope.full || scope == ThemeScope.ui;
    final includeLyrics =
        scope == ThemeScope.full || scope == ThemeScope.lyrics;
    final assets = <String, Uint8List>{};

    Future<ThemeFontConfig?> buildFontConfig({
      required ThemeFontConfig? inherited,
      required Map<String, Uint8List> sourceFontBytes,
      required String? customPath,
      required String? loadedFamily,
      required String? customFamily,
      required String? customCjkPath,
      required String? loadedCjkFamily,
      required String? customCjkFamily,
      required String baseAssetName,
    }) async {
      final keptWeights = <int, String>{};
      final keptCjkWeights = <int, String>{};
      String family = inherited?.family ?? '';
      String? cjkFamily = inherited?.cjkFamily;
      final fallback = inherited?.fallback ?? const <String>[];

      if (customPath != null &&
          customPath.isNotEmpty &&
          await File(customPath).exists()) {
        final bytes = await File(customPath).readAsBytes();
        final ext = p.extension(customPath).toLowerCase();
        final assetName = 'fonts/$baseAssetName$ext';
        assets[assetName] = bytes;
        family = loadedFamily ?? p.basenameWithoutExtension(customPath);
        keptWeights[400] = assetName;
      } else if (customFamily != null && customFamily.isNotEmpty) {
        family = customFamily;
      } else if (inherited != null) {
        for (final entry in inherited.weights.entries) {
          final norm = YpmThemePackageLoader.normalizeArchivePath(entry.value);
          if (norm == null) continue;
          final bytes = sourceFontBytes[norm];
          if (bytes == null) continue;
          assets[norm] = bytes;
          keptWeights[entry.key] = norm;
        }
      }

      if (customCjkPath != null &&
          customCjkPath.isNotEmpty &&
          await File(customCjkPath).exists()) {
        final bytes = await File(customCjkPath).readAsBytes();
        final ext = p.extension(customCjkPath).toLowerCase();
        final assetName = 'fonts/${baseAssetName}_cjk$ext';
        assets[assetName] = bytes;
        cjkFamily =
            loadedCjkFamily ?? p.basenameWithoutExtension(customCjkPath);
        keptCjkWeights[400] = assetName;
      } else if (customCjkFamily != null && customCjkFamily.isNotEmpty) {
        cjkFamily = customCjkFamily;
      } else if (inherited != null) {
        for (final entry in inherited.cjkWeights.entries) {
          final norm = YpmThemePackageLoader.normalizeArchivePath(entry.value);
          if (norm == null) continue;
          final bytes = sourceFontBytes[norm];
          if (bytes == null) continue;
          assets[norm] = bytes;
          keptCjkWeights[entry.key] = norm;
        }
      }

      final hasPrimary = family.isNotEmpty || keptWeights.isNotEmpty;
      final hasCjk =
          (cjkFamily != null && cjkFamily.isNotEmpty) ||
          keptCjkWeights.isNotEmpty;
      if (!hasPrimary && !hasCjk && fallback.isEmpty) return null;
      return ThemeFontConfig(
        family: family,
        weights: keptWeights,
        cjkFamily: cjkFamily,
        cjkWeights: keptCjkWeights,
        fallback: fallback,
      );
    }

    final uiFontCfg = includeUi
        ? await buildFontConfig(
            inherited: activeUiManifest?.uiFont,
            sourceFontBytes: _uiFontBytes,
            customPath: prefs.customUiFontPath,
            loadedFamily: _loadedUserUiFontFamily,
            customFamily: prefs.customUiFontFamily,
            customCjkPath: prefs.customUiCjkFontPath,
            loadedCjkFamily: _loadedUserUiCjkFontFamily,
            customCjkFamily: prefs.customUiCjkFontFamily,
            baseAssetName: 'ui',
          )
        : null;

    final lyricsFontCfg = includeLyrics
        ? await buildFontConfig(
            inherited: activeLyricsManifest?.lyricsFont,
            sourceFontBytes: _lyricsFontBytes,
            customPath: prefs.customLyricsFontPath,
            loadedFamily: _loadedUserLyricsFontFamily,
            customFamily: prefs.customLyricsFontFamily,
            customCjkPath: prefs.customLyricsCjkFontPath,
            loadedCjkFamily: _loadedUserLyricsCjkFontFamily,
            customCjkFamily: prefs.customLyricsCjkFontFamily,
            baseAssetName: 'lyrics',
          )
        : null;

    String? darkBgAsset = includeUi
        ? activeUiManifest?.background.darkImage
        : null;
    String? lightBgAsset = includeUi
        ? activeUiManifest?.background.lightImage
        : null;
    String? lyricsBgAsset = includeLyrics
        ? activeLyricsManifest?.nowPlaying.backgroundImage
        : null;
    final previewAsset = includeUi
        ? activeUiManifest?.previewImage
        : activeLyricsManifest?.previewImage;

    final iconOverrides = <String, String>{};
    if (includeUi) {
      for (final e in _uiImageBytes.entries) {
        assets[e.key] = e.value;
      }
      final userBgPath = prefs.backgroundImagePath;
      if (userBgPath != null &&
          userBgPath.isNotEmpty &&
          await File(userBgPath).exists()) {
        final bgBytes = await File(userBgPath).readAsBytes();
        final ext = p.extension(userBgPath).toLowerCase();
        final safeExt = (ext == '.jpg' || ext == '.jpeg' || ext == '.webp')
            ? ext
            : '.png';
        final bgKey = 'assets/wallpaper$safeExt';
        assets[bgKey] = bgBytes;
        if (P.dark) {
          darkBgAsset = bgKey;
        } else {
          lightBgAsset = bgKey;
        }
      }
      if (activeUiManifest != null) {
        for (final e in activeUiManifest!.icons.overrides.entries) {
          final norm = YpmThemePackageLoader.normalizeArchivePath(e.value);
          if (norm == null) continue;
          final b = _uiIconBytes[norm];
          if (b == null) continue;
          assets[norm] = b;
          iconOverrides[e.key] = norm;
        }
      }
    }

    if (includeLyrics) {
      for (final e in _lyricsImageBytes.entries) {
        assets[e.key] = e.value;
      }
      final userLyBgPath = prefs.lyricsBackgroundImagePath;
      if (userLyBgPath != null &&
          userLyBgPath.isNotEmpty &&
          await File(userLyBgPath).exists()) {
        final bgBytes = await File(userLyBgPath).readAsBytes();
        final ext = p.extension(userLyBgPath).toLowerCase();
        final safeExt = (ext == '.jpg' || ext == '.jpeg' || ext == '.webp')
            ? ext
            : '.png';
        final bgKey = 'assets/lyrics_bg$safeExt';
        assets[bgKey] = bgBytes;
        lyricsBgAsset = bgKey;
      }
    }

    final tokens = includeUi
        ? ThemePaletteTokens(
            dark: P.dark,
            accent: accent.toARGB32(),
            background: P.ground.toARGB32(),
            surface: P.surface.toARGB32(),
            raised: P.raised.toARGB32(),
            hover: P.hover.toARGB32(),
            line: P.line.toARGB32(),
            textPrimary: P.ink.toARGB32(),
            textSecondary: P.muted.toARGB32(),
            textFaint: P.faint.toARGB32(),
            radiusMd: activeTheme.radiusMd,
            glassBlur: activeTheme.glassBlur,
            glassOpacity: activeTheme.glassOpacity,
            accentSecondary: P.accentSecondary?.toARGB32(),
            floating: P.floating.toARGB32(),
            thumb: P.thumb.toARGB32(),
            tip: P.tip.toARGB32(),
            heart: P.heart.toARGB32(),
            danger: P.danger.toARGB32(),
            warning: P.warning.toARGB32(),
            success: P.success.toARGB32(),
            buttonPrimaryBg: P.buttonPrimaryBg?.toARGB32(),
            buttonPrimaryFg: P.buttonPrimaryFg?.toARGB32(),
            borderColor: P.border?.toARGB32(),
            shadowColor: P.shadow?.toARGB32(),
            surfaceOpacity: activeTheme.surfaceOpacity,
            borderWidth: activeTheme.borderWidth,
            shadowStrength: activeTheme.shadowStrength,
          )
        : null;

    final idPrefix = switch (scope) {
      ThemeScope.ui => 'custom_ui',
      ThemeScope.lyrics => 'custom_lyrics',
      ThemeScope.full => 'custom',
    };
    final idSlug =
        '${idPrefix}_${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';
    final manifest = YpmThemeManifest(
      schemaVersion: ypmThemeSchemaVersion,
      scope: scope,
      id: idSlug,
      name: name.trim().isEmpty ? 'Custom Theme' : name.trim(),
      author: author,
      version: '1.0.0',
      description: 'Exported from Sonara',
      previewImage: previewAsset,
      darkTokens: includeUi
          ? (P.dark ? tokens : activeUiManifest?.darkTokens)
          : null,
      lightTokens: includeUi
          ? (P.dark ? activeUiManifest?.lightTokens : tokens)
          : null,
      uiFont: uiFontCfg,
      lyricsFont: lyricsFontCfg,
      shape: includeUi
          ? ShapeThemeConfig(
              style: activeTheme.shapeStyle,
              radiusScale: activeTheme.radiusScale,
              cardRadius: activeTheme.cardRadius,
              buttonRadius: activeTheme.buttonRadius,
            )
          : const ShapeThemeConfig(),
      background: includeUi
          ? BackgroundThemeConfig(
              darkImage: darkBgAsset,
              lightImage: lightBgAsset,
              gradientColors: activeTheme.backgroundGradient
                  ?.map((c) => c.toARGB32())
                  .toList(),
              lightGradientColors: activeTheme.lightBackgroundGradient
                  ?.map((c) => c.toARGB32())
                  .toList(),
              gradientAngleDeg: activeTheme.gradientAngleDeg,
              blur: activeTheme.backgroundBlur,
              dim: activeTheme.backgroundDim,
              noiseOpacity: activeTheme.noiseOpacity,
            )
          : const BackgroundThemeConfig(),
      typography: includeUi
          ? TypographyThemeConfig(
              fontScale: activeTheme.fontScale,
              letterSpacingOffset: activeTheme.letterSpacingOffset,
              weightOffset: activeTheme.weightOffset,
            )
          : const TypographyThemeConfig(),
      icons: includeUi
          ? ThemeIconsConfig(
              tintMode: activeTheme.iconTintMode,
              scale: activeTheme.iconScale,
              overrides: iconOverrides,
            )
          : const ThemeIconsConfig(),
      motion: includeUi
          ? MotionThemeConfig(
              speedScale: activeTheme.motionSpeed,
              curve: activeTheme.motionCurve,
            )
          : const MotionThemeConfig(),
      nowPlaying: includeLyrics
          ? NowPlayingThemeConfig(
              lyricsAlign:
                  prefs.lyricsAlignOverride ??
                  activeLyricsManifest?.nowPlaying.lyricsAlign ??
                  ThemeLyricsAlign.left,
              lyricsFontSize: activeTheme.lyricsFontSize,
              lyricsLineHeight: activeTheme.lyricsLineHeight,
              translationScale: activeTheme.translationScale,
              inactiveLyricsBlur: activeTheme.inactiveLyricsBlur,
              coverRadius: activeTheme.coverRadius,
              paletteMixStrength: activeTheme.paletteMixStrength,
              layoutStyle: activeTheme.nowPlayingLayout,
              scrubberStyle: activeTheme.scrubberStyle,
              lyricHighlight: activeTheme.lyricHighlightStyle,
              spectrumColor: activeTheme.spectrumColor?.toARGB32(),
              backgroundColor: activeTheme.lyricsBackgroundColor?.toARGB32(),
              backgroundImage: lyricsBgAsset,
              backgroundGradient: activeTheme.lyricsBackgroundGradient
                  ?.map((c) => c.toARGB32())
                  .toList(),
              backgroundGradientAngleDeg:
                  activeTheme.lyricsBackgroundGradientAngleDeg,
              backgroundBlur: activeTheme.lyricsBackgroundBlur,
              backgroundDim: activeTheme.lyricsBackgroundDim,
              backgroundNoiseOpacity: activeTheme.lyricsBackgroundNoiseOpacity,
              textColor: activeTheme.lyricsTextColor?.toARGB32(),
              secondaryTextColor: activeTheme.lyricsSecondaryTextColor
                  ?.toARGB32(),
              accentColor: activeTheme.lyricsAccentColor?.toARGB32(),
            )
          : const NowPlayingThemeConfig(),
      layout: includeUi
          ? LayoutThemeConfig(
              trackListDensity: activeTheme.compactTrackList
                  ? ThemeListDensity.compact
                  : ThemeListDensity.comfortable,
              showSidebar: activeTheme.showSidebar,
              sidebarStyle: activeTheme.sidebarStyle,
              sidebarWidth: activeTheme.sidebarWidth,
              miniPlayerStyle: activeTheme.miniPlayerStyle,
              mobileNavStyle: activeTheme.mobileNavStyle,
              contentPaddingScale: activeTheme.contentPaddingScale,
            )
          : const LayoutThemeConfig(),
      dynamicPalette: includeUi
          ? DynamicPaletteConfig(
              enabled: activeTheme.dynamicPaletteEnabled,
              maxSaturation:
                  activeUiManifest?.dynamicPalette.maxSaturation ?? 0.55,
              enforceMinContrast:
                  activeUiManifest?.dynamicPalette.enforceMinContrast ?? 4.5,
            )
          : const DynamicPaletteConfig(),
    );

    return YpmThemePackageBuilder.build(manifest: manifest, assets: assets);
  }

  /// Exports the active look to a `.ypmtheme` file chosen by the user (desktop)
  /// or inside `<supportDir>/themes/exports/` (fallback on mobile).
  Future<String?> exportCurrentTheme({
    required String name,
    ThemeScope scope = ThemeScope.full,
    String? suggestedFileName,
  }) async {
    final fileName =
        suggestedFileName ??
        switch (scope) {
          ThemeScope.ui => 'custom-ui-theme.ypmtheme',
          ThemeScope.lyrics => 'custom-lyrics-theme.ypmtheme',
          ThemeScope.full => 'custom-theme.ypmtheme',
        };
    final bytes = await buildCurrentThemeBytes(name: name, scope: scope);
    try {
      final location = await getSaveLocation(
        suggestedName: fileName,
        acceptedTypeGroups: const [
          XTypeGroup(label: 'YPM Theme', extensions: ['ypmtheme']),
        ],
      );
      if (location != null && location.path.isNotEmpty) {
        final out = File(location.path);
        await out.writeAsBytes(bytes);
        return out.path;
      }
      return null;
    } catch (_) {
      final exportDir = Directory(p.join(_themesDir.path, 'exports'));
      await exportDir.create(recursive: true);
      final out = File(p.join(exportDir.path, fileName));
      await out.writeAsBytes(bytes);
      return out.path;
    }
  }

  /// Applies bounded declarative theme overrides submitted by an authorized plugin.
  Future<void> applyPluginOverrides(Map<String, Object?> tokens) async {
    var next = prefs;
    final accentVal = tokens['accentArgb'];
    if (accentVal is num) {
      next = next.copyWith(
        userAccentColorValue: accentVal.toInt(),
        preferUserSwatch: true,
      );
    }
    final radiusVal = tokens['radiusMd'];
    if (radiusVal is num) {
      next = next.copyWith(radiusMdOverride: radiusVal.toDouble());
    }
    final blurVal = tokens['glassBlur'];
    if (blurVal is num) {
      next = next.copyWith(glassBlurOverride: blurVal.toDouble());
    }
    final opacityVal = tokens['glassOpacity'];
    if (opacityVal is num) {
      next = next.copyWith(glassOpacityOverride: opacityVal.toDouble());
    }
    await updatePrefs(next);
  }

  /// Removes a user-imported theme from `<supportDir>/themes/`.
  Future<void> removeInstalledTheme(String id) async {
    final f = _themeFile(id);
    if (await f.exists()) await f.delete();
    await _refreshInstalled();
    final uiActive = prefs.activeUiThemeId == id;
    final lyricsActive = prefs.activeLyricsThemeId == id;
    if (uiActive && lyricsActive) {
      await resetToDefault();
    } else if (uiActive) {
      await resetUiTheme();
    } else if (lyricsActive) {
      await resetLyricsTheme();
    } else {
      _notify();
    }
  }

  /// Resets only the UI theme slot while leaving the Lyrics theme slot untouched.
  Future<void> resetUiTheme() async {
    _applySerial++;
    await _clearLock();
    activeUiManifest = null;
    _uiFontBytes = const {};
    _uiImageBytes = const {};
    _uiIconBytes = const {};
    _dynamicAccentCache.clear();
    prefs = prefs.copyWith(
      activeUiThemeId: '',
      activeThemeId: prefs.activeLyricsThemeId,
      preferUserSwatch: false,
      clearUserAccent: true,
    );
    await _savePrefs();
    _applyActiveStyle();
    _bump();
  }

  /// Resets only the Lyrics screen theme slot while leaving the UI theme slot untouched.
  Future<void> resetLyricsTheme() async {
    _applySerial++;
    await _clearLock();
    activeLyricsManifest = null;
    _lyricsFontBytes = const {};
    _lyricsImageBytes = const {};
    prefs = prefs.copyWith(
      activeLyricsThemeId: '',
      activeThemeId: prefs.activeUiThemeId,
    );
    await _savePrefs();
    _applyActiveStyle();
    _bump();
  }

  /// Safe one-click rollback to upstream default appearance and clear overrides.
  Future<void> resetToDefault() async {
    _applySerial++;
    await _clearLock();
    activeUiManifest = null;
    activeLyricsManifest = null;
    _uiFontBytes = const {};
    _uiImageBytes = const {};
    _uiIconBytes = const {};
    _lyricsFontBytes = const {};
    _lyricsImageBytes = const {};
    activeWarnings = const [];
    safeModeTriggered = false;
    _loadedUserUiFontFamily = null;
    _loadedUserUiCjkFontFamily = null;
    _loadedUserLyricsFontFamily = null;
    _loadedUserLyricsCjkFontFamily = null;
    _dynamicAccentCache.clear();
    final old = prefs;
    prefs = ThemeEnginePrefs(reducedBlurMode: prefs.reducedBlurMode);
    await _savePrefs(requiredWrite: true);
    await _removeUnused(old.backgroundImagePath);
    await _removeUnused(old.lyricsBackgroundImagePath);
    await _removeUnusedFont(old.customUiFontPath);
    await _removeUnusedFont(old.customUiCjkFontPath);
    await _removeUnusedFont(old.customLyricsFontPath);
    await _removeUnusedFont(old.customLyricsCjkFontPath);
    _applyActiveStyle();
    statusMessage = '';
    _bump();
  }

  Future<void> updatePrefs(ThemeEnginePrefs next) async {
    prefs = next;
    await _savePrefs();
    _applyActiveStyle();
    _bump();
  }

  Future<void> _registerFonts(
    LoadedThemePackage loaded, {
    ThemeScope scope = ThemeScope.full,
  }) async {
    Future<void> registerWeightMap(
      String? family,
      Map<int, String> weights,
    ) async {
      if (family == null || family.isEmpty || weights.isEmpty) return;
      if (_loadedFontFamilies.contains(family)) return;
      final loader = FontLoader(family);
      var added = 0;
      for (final rel in weights.values) {
        final norm = YpmThemePackageLoader.normalizeArchivePath(rel);
        if (norm == null) continue;
        final bytes = loaded.fontBytes[norm];
        if (bytes == null) continue;
        loader.addFont(Future.value(ByteData.sublistView(bytes)));
        added++;
      }
      if (added > 0) {
        await loader.load();
        _loadedFontFamilies.add(family);
      }
    }

    Future<void> registerOne(ThemeFontConfig? cfg) async {
      if (cfg == null) return;
      await registerWeightMap(cfg.family, cfg.weights);
      await registerWeightMap(cfg.cjkFamily, cfg.cjkWeights);
    }

    if (scope == ThemeScope.full || scope == ThemeScope.ui) {
      await registerOne(loaded.manifest.uiFont);
    }
    if (scope == ThemeScope.full || scope == ThemeScope.lyrics) {
      await registerOne(loaded.manifest.lyricsFont);
    }
  }

  /// Computes a cached dynamic accent color when dynamic palette is enabled.
  Color? resolveDynamicAccent(
    Color? coverSeed, {
    required bool dark,
    required Color bg,
  }) {
    final enabled =
        prefs.dynamicPaletteOverride ??
        activeUiManifest?.dynamicPalette.enabled ??
        false;
    if (!enabled || coverSeed == null) return null;
    final rule =
        activeUiManifest?.dynamicPalette ?? const DynamicPaletteConfig();
    final cacheKey =
        '${activeUiManifest?.id ?? 'default'}|$dark|${coverSeed.toARGB32()}|${bg.toARGB32()}|${rule.maxSaturation}|${rule.enforceMinContrast}';
    final cached = _dynamicAccentCache[cacheKey];
    if (cached != null) return Color(cached);
    final argb = deriveDynamicAccent(
      coverSeed.toARGB32(),
      dark: dark,
      backgroundArgb: bg.toARGB32(),
      maxSaturation: rule.maxSaturation,
      enforceMinContrast: rule.enforceMinContrast,
    );
    if (_dynamicAccentCache.length > 64) _dynamicAccentCache.clear();
    _dynamicAccentCache[cacheKey] = argb;
    return Color(argb);
  }

  Palette _paletteFromTokens(ThemePaletteTokens tokens) => Palette(
    dark: tokens.dark,
    ground: Color(tokens.background),
    surface: Color(tokens.surface),
    raised: Color(tokens.raised),
    hover: Color(tokens.hover),
    line: Color(tokens.line),
    ink: Color(tokens.textPrimary),
    muted: Color(tokens.textSecondary),
    faint: Color(tokens.textFaint),
    thumb: tokens.thumb != null
        ? Color(tokens.thumb!)
        : (tokens.dark ? const Color(0xFFF7F7F8) : const Color(0xFFFFFFFF)),
    floating: tokens.floating != null
        ? Color(tokens.floating!)
        : Color(tokens.surface),
    tip: tokens.tip != null
        ? Color(tokens.tip!)
        : (tokens.dark ? const Color(0xFF2E2E33) : const Color(0xFF1F1B16)),
    accentSecondary: tokens.accentSecondary != null
        ? Color(tokens.accentSecondary!)
        : null,
    heart: tokens.heart != null
        ? Color(tokens.heart!)
        : const Color(0xFFFF5C7A),
    danger: tokens.danger != null
        ? Color(tokens.danger!)
        : const Color(0xFFE5484D),
    warning: tokens.warning != null
        ? Color(tokens.warning!)
        : const Color(0xFFF6C453),
    success: tokens.success != null
        ? Color(tokens.success!)
        : const Color(0xFF22C55E),
    buttonPrimaryBg: tokens.buttonPrimaryBg != null
        ? Color(tokens.buttonPrimaryBg!)
        : null,
    buttonPrimaryFg: tokens.buttonPrimaryFg != null
        ? Color(tokens.buttonPrimaryFg!)
        : null,
    border: tokens.borderColor != null ? Color(tokens.borderColor!) : null,
    shadow: tokens.shadowColor != null ? Color(tokens.shadowColor!) : null,
  );

  void _applyActiveStyle() {
    if (_disposed) return;
    final uiM = activeUiManifest;
    final lyM = activeLyricsManifest;
    final hasAnyOverride = prefs.hasAnyEasyOverride;

    if (uiM == null && lyM == null && !hasAnyOverride) {
      activeTheme = const ActiveThemeStyle();
      return;
    }

    final tokens = uiM?.primaryTokens;
    final darkTokens = uiM?.darkTokens;
    final lightTokens = uiM?.lightTokens;
    final np = lyM?.nowPlaying ?? const NowPlayingThemeConfig();
    final layout = uiM?.layout ?? const LayoutThemeConfig();

    final customPalette = tokens == null ? null : _paletteFromTokens(tokens);
    final customDarkPalette = darkTokens == null
        ? null
        : _paletteFromTokens(darkTokens);
    final customLightPalette = lightTokens == null
        ? null
        : _paletteFromTokens(lightTokens);

    final align = prefs.lyricsAlignOverride ?? np.lyricsAlign;
    final resolvedUiFont =
        _loadedUserUiFontFamily ??
        (prefs.customUiFontFamily?.isNotEmpty == true
            ? prefs.customUiFontFamily
            : (uiM?.uiFont?.family.isNotEmpty == true
                  ? uiM!.uiFont!.family
                  : null));
    final resolvedUiCjkFont =
        _loadedUserUiCjkFontFamily ??
        (prefs.customUiCjkFontFamily?.isNotEmpty == true
            ? prefs.customUiCjkFontFamily
            : uiM?.uiFont?.cjkFamily);
    final resolvedLyricsFont =
        _loadedUserLyricsFontFamily ??
        (prefs.customLyricsFontFamily?.isNotEmpty == true
            ? prefs.customLyricsFontFamily
            : (lyM?.lyricsFont?.family.isNotEmpty == true
                  ? lyM!.lyricsFont!.family
                  : null));
    final resolvedLyricsCjkFont =
        _loadedUserLyricsCjkFontFamily ??
        (prefs.customLyricsCjkFontFamily?.isNotEmpty == true
            ? prefs.customLyricsCjkFontFamily
            : lyM?.lyricsFont?.cjkFamily);

    final lyricsBgBytes = np.backgroundImage == null
        ? null
        : _lyricsImageBytes[YpmThemePackageLoader.normalizeArchivePath(
            np.backgroundImage!,
          )];

    activeTheme = ActiveThemeStyle(
      isDefault: uiM == null && lyM == null && !hasAnyOverride,
      hasPackage: uiM != null || lyM != null,
      hasUiPackage: uiM != null,
      hasLyricsPackage: lyM != null,
      hasBothThemeModes: darkTokens != null && lightTokens != null,
      isLight: uiM?.prefersLight ?? false,
      themeId: uiM?.id ?? lyM?.id ?? '',
      uiThemeId: uiM?.id ?? '',
      lyricsThemeId: lyM?.id ?? '',
      customPalette: customPalette,
      customDarkPalette: customDarkPalette,
      customLightPalette: customLightPalette,
      customAccent: tokens == null ? null : Color(tokens.accent),
      customDarkAccent: darkTokens == null ? null : Color(darkTokens.accent),
      customLightAccent: lightTokens == null ? null : Color(lightTokens.accent),
      userAccentColor: prefs.userAccentColorValue == null
          ? null
          : Color(prefs.userAccentColorValue!),
      preferUserSwatch: prefs.preferUserSwatch,
      backgroundImagePath: prefs.backgroundImagePath,
      backgroundBlur: prefs.reducedBlurMode
          ? 0.0
          : ExtConfig.backgroundBlur.clamp(
              (prefs.backgroundImagePath?.isNotEmpty == true ||
                      (prefs.backgroundBlur -
                                  ExtConfig.backgroundBlur.defaultValue)
                              .abs() >
                          0.01)
                  ? prefs.backgroundBlur
                  : (uiM?.background.blur ?? prefs.backgroundBlur),
            ),
      backgroundDim: ExtConfig.backgroundDim.clamp(
        (prefs.backgroundImagePath?.isNotEmpty == true ||
                (prefs.backgroundDim - ExtConfig.backgroundDim.defaultValue)
                        .abs() >
                    0.01)
            ? prefs.backgroundDim
            : (uiM?.background.dim ?? prefs.backgroundDim),
      ),
      uiFontFamily: resolvedUiFont,
      uiCjkFontFamily: resolvedUiCjkFont,
      uiFontFallback: uiM?.uiFont?.fallback ?? const [],
      lyricsFontFamily: resolvedLyricsFont,
      lyricsCjkFontFamily: resolvedLyricsCjkFont,
      lyricsFontFallback: lyM?.lyricsFont?.fallback ?? const [],
      radiusMd: ExtConfig.radiusMd.clamp(
        prefs.radiusMdOverride ??
            tokens?.radiusMd ??
            ExtConfig.radiusMd.defaultValue,
      ),
      glassBlur: prefs.reducedBlurMode
          ? 0.0
          : ExtConfig.glassBlur.clamp(
              prefs.glassBlurOverride ??
                  tokens?.glassBlur ??
                  ExtConfig.glassBlur.defaultValue,
            ),
      glassOpacity: ExtConfig.glassOpacity.clamp(
        prefs.glassOpacityOverride ??
            tokens?.glassOpacity ??
            ExtConfig.glassOpacity.defaultValue,
      ),
      lyricsAlign: switch (align) {
        ThemeLyricsAlign.left => TextAlign.left,
        ThemeLyricsAlign.center => TextAlign.center,
        ThemeLyricsAlign.right => TextAlign.right,
      },
      lyricsFontSize: ExtConfig.lyricsFontSize.clamp(
        prefs.lyricsFontSizeOverride ?? np.lyricsFontSize,
      ),
      lyricsLineHeight: ExtConfig.lyricsLineHeight.clamp(
        prefs.lyricsLineHeightOverride ?? np.lyricsLineHeight,
      ),
      translationScale: ExtConfig.translationScale.clamp(np.translationScale),
      inactiveLyricsBlur: prefs.reducedBlurMode
          ? 0.0
          : ExtConfig.inactiveLyricsBlur.clamp(
              prefs.inactiveLyricsBlurOverride ?? np.inactiveLyricsBlur,
            ),
      coverRadius: ExtConfig.coverRadius.clamp(
        prefs.coverRadiusOverride ?? np.coverRadius,
      ),
      paletteMixStrength: ExtConfig.paletteMixStrength.clamp(
        np.paletteMixStrength,
      ),
      lyricsBackgroundColor: np.backgroundColor != null
          ? Color(np.backgroundColor!)
          : null,
      lyricsBackgroundImageBytes: lyricsBgBytes,
      lyricsBackgroundImagePath: prefs.lyricsBackgroundImagePath,
      lyricsBackgroundGradient: np.backgroundGradient
          ?.map(Color.new)
          .toList(growable: false),
      lyricsBackgroundGradientAngleDeg: np.backgroundGradientAngleDeg ?? 135.0,
      lyricsBackgroundBlur: prefs.reducedBlurMode
          ? 0.0
          : ExtConfig.backgroundBlur.clamp(np.backgroundBlur ?? 0.0),
      lyricsBackgroundDim: ExtConfig.backgroundDim.clamp(
        np.backgroundDim ?? 0.45,
      ),
      lyricsBackgroundNoiseOpacity: ExtConfig.noiseOpacity.clamp(
        np.backgroundNoiseOpacity ?? 0.0,
      ),
      lyricsTextColor: np.textColor != null ? Color(np.textColor!) : null,
      lyricsSecondaryTextColor: np.secondaryTextColor != null
          ? Color(np.secondaryTextColor!)
          : null,
      lyricsAccentColor: np.accentColor != null ? Color(np.accentColor!) : null,
      compactTrackList:
          prefs.compactTrackListOverride ??
          (layout.trackListDensity == ThemeListDensity.compact),
      showSidebar: prefs.showSidebarOverride ?? layout.showSidebar,
      reducedBlurMode: prefs.reducedBlurMode,
      dynamicPaletteEnabled:
          prefs.dynamicPaletteOverride ??
          (uiM?.dynamicPalette.enabled ?? false),
      hasLyricsAlignOverride: prefs.lyricsAlignOverride != null,
      hasLyricsFontSizeOverride: prefs.lyricsFontSizeOverride != null,
      hasLyricsLineHeightOverride: prefs.lyricsLineHeightOverride != null,
      hasInactiveLyricsBlurOverride: prefs.inactiveLyricsBlurOverride != null,
      hasCoverRadiusOverride: prefs.coverRadiusOverride != null,
      hasShapeStyleOverride: prefs.shapeStyleOverride != null,
      hasRadiusScaleOverride: prefs.radiusScaleOverride != null,
      // v3 resolved UI fields
      surfaceOpacity: ExtConfig.surfaceOpacity.clamp(
        prefs.surfaceOpacityOverride ?? (tokens?.surfaceOpacity ?? 1.0),
      ),
      borderWidth: ExtConfig.borderWidth.clamp(
        prefs.borderWidthOverride ?? (tokens?.borderWidth ?? 0.0),
      ),
      shadowStrength: (tokens?.shadowStrength ?? 1.0).clamp(0.0, 2.0),
      shapeStyle:
          prefs.shapeStyleOverride ??
          (uiM?.shape.style ?? ThemeShapeStyle.squircle),
      radiusScale: ExtConfig.radiusScale.clamp(
        prefs.radiusScaleOverride ?? (uiM?.shape.radiusScale ?? 1.0),
      ),
      cardRadius: uiM?.shape.cardRadius,
      buttonRadius: uiM?.shape.buttonRadius,
      darkBackgroundImageBytes: uiM?.background.darkImage == null
          ? null
          : _uiImageBytes[YpmThemePackageLoader.normalizeArchivePath(
              uiM!.background.darkImage!,
            )],
      lightBackgroundImageBytes: uiM?.background.lightImage == null
          ? null
          : _uiImageBytes[YpmThemePackageLoader.normalizeArchivePath(
              uiM!.background.lightImage!,
            )],
      backgroundGradient: uiM?.background.gradientColors
          ?.map(Color.new)
          .toList(growable: false),
      lightBackgroundGradient: uiM?.background.lightGradientColors
          ?.map(Color.new)
          .toList(growable: false),
      gradientAngleDeg: uiM?.background.gradientAngleDeg ?? 135.0,
      noiseOpacity: ExtConfig.noiseOpacity.clamp(
        uiM?.background.noiseOpacity ?? 0.0,
      ),
      fontScale: ExtConfig.fontScale.clamp(
        prefs.fontScaleOverride ?? (uiM?.typography.fontScale ?? 1.0),
      ),
      letterSpacingOffset: uiM?.typography.letterSpacingOffset ?? 0.0,
      weightOffset: uiM?.typography.weightOffset ?? 0,
      iconTintMode: uiM?.icons.tintMode ?? ThemeIconTintMode.tint,
      iconScale: uiM?.icons.scale ?? 1.0,
      iconOverrides: {
        if (uiM != null)
          for (final e in uiM.icons.overrides.entries)
            if (_uiIconBytes[YpmThemePackageLoader.normalizeArchivePath(
                  e.value,
                )] !=
                null)
              e.key:
                  _uiIconBytes[YpmThemePackageLoader.normalizeArchivePath(
                    e.value,
                  )]!,
      },
      iconOverrideIsSvg: {
        if (uiM != null)
          for (final e in uiM.icons.overrides.entries)
            e.key: e.value.toLowerCase().endsWith('.svg'),
      },
      sidebarStyle: prefs.sidebarStyleOverride ?? layout.sidebarStyle,
      sidebarWidth: ExtConfig.sidebarWidth.clamp(layout.sidebarWidth),
      miniPlayerStyle: prefs.miniPlayerStyleOverride ?? layout.miniPlayerStyle,
      mobileNavStyle:
          prefs.mobileNavStyleOverride ??
          (uiM == null ? ThemeMobileNavStyle.floating : layout.mobileNavStyle),
      contentPaddingScale: layout.contentPaddingScale,
      nowPlayingLayout: prefs.nowPlayingLayoutOverride ?? np.layoutStyle,
      scrubberStyle: prefs.scrubberStyleOverride ?? np.scrubberStyle,
      lyricHighlightStyle: prefs.lyricHighlightOverride ?? np.lyricHighlight,
      spectrumColor: np.spectrumColor != null ? Color(np.spectrumColor!) : null,
      motionSpeed: ExtConfig.motionSpeed.clamp(
        prefs.motionSpeedOverride ?? (uiM?.motion.speedScale ?? 1.0),
      ),
      motionCurve: uiM?.motion.curve ?? ThemeMotionCurve.spring,
    );
  }

  void _bump() {
    revision++;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
