// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../state.dart';
import '../theme.dart';

enum GlassMode { off, standard, ultra }

enum ControlShape { capsule, roundedRectangle }

/// New Mac profiles use the system material; an explicit saved choice wins.
GlassMode get defaultGlassMode => defaultTargetPlatform == TargetPlatform.macOS
    ? GlassMode.standard
    : GlassMode.off;

/// Persisted Theme Engine preferences stored under `<supportDir>/themes/prefs.json`.
class ThemeEnginePrefs {
  const ThemeEnginePrefs({
    this.activeThemeId = '',
    this.activeUiThemeId = '',
    this.activeLyricsThemeId = '',
    this.reducedBlurMode = false,
    this.glassMode = GlassMode.off,
    this.controlShape = ControlShape.capsule,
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
  final ControlShape controlShape;
  bool get capsuleControls => controlShape == ControlShape.capsule;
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

  static double? _clampOpt(double? v, RangeSpec s) =>
      v == null ? null : s.clamp(v);
  static double? _jNum(Map<String, Object?> j, String k, RangeSpec s) {
    final v = j[k];
    return v is num ? s.clamp(v.toDouble()) : null;
  }

  static T? _jEnum<T>(Map<String, Object?> j, String k, T Function(String) f) {
    final v = j[k];
    return v is String ? f(v) : null;
  }

  static bool _ne(String? s) => s != null && s.isNotEmpty;

  bool get hasAnyEasyOverride =>
      preferUserSwatch ||
      userAccentColorValue != null ||
      _ne(backgroundImagePath) ||
      _ne(lyricsBackgroundImagePath) ||
      (backgroundBlur - ExtConfig.backgroundBlur.defaultValue).abs() > 0.01 ||
      (backgroundDim - ExtConfig.backgroundDim.defaultValue).abs() > 0.01 ||
      _ne(customUiFontFamily) ||
      _ne(customUiFontPath) ||
      _ne(customUiCjkFontFamily) ||
      _ne(customUiCjkFontPath) ||
      _ne(customLyricsFontFamily) ||
      _ne(customLyricsFontPath) ||
      _ne(customLyricsCjkFontFamily) ||
      _ne(customLyricsCjkFontPath) ||
      reducedBlurMode ||
      [
        glassBlurOverride,
        glassOpacityOverride,
        radiusMdOverride,
        lyricsAlignOverride,
        lyricsFontSizeOverride,
        lyricsLineHeightOverride,
        inactiveLyricsBlurOverride,
        coverRadiusOverride,
        compactTrackListOverride,
        showSidebarOverride,
        shapeStyleOverride,
        radiusScaleOverride,
        surfaceOpacityOverride,
        borderWidthOverride,
        fontScaleOverride,
        sidebarStyleOverride,
        miniPlayerStyleOverride,
        mobileNavStyleOverride,
        nowPlayingLayoutOverride,
        scrubberStyleOverride,
        lyricHighlightOverride,
        motionSpeedOverride,
        dynamicPaletteOverride,
      ].any((v) => v != null);

  ThemeEnginePrefs copyWith({
    String? activeThemeId,
    String? activeUiThemeId,
    String? activeLyricsThemeId,
    bool? reducedBlurMode,
    GlassMode? glassMode,
    ControlShape? controlShape,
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
    controlShape: controlShape ?? this.controlShape,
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
        : (_clampOpt(glassBlurOverride, ExtConfig.glassBlur) ??
              this.glassBlurOverride),
    glassOpacityOverride: clearGlassOpacity
        ? null
        : (_clampOpt(glassOpacityOverride, ExtConfig.glassOpacity) ??
              this.glassOpacityOverride),
    radiusMdOverride: clearRadiusMd
        ? null
        : (_clampOpt(radiusMdOverride, ExtConfig.radiusMd) ??
              this.radiusMdOverride),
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
        : (_clampOpt(lyricsFontSizeOverride, ExtConfig.lyricsFontSize) ??
              this.lyricsFontSizeOverride),
    lyricsLineHeightOverride: clearLyricsLineHeight
        ? null
        : (_clampOpt(lyricsLineHeightOverride, ExtConfig.lyricsLineHeight) ??
              this.lyricsLineHeightOverride),
    inactiveLyricsBlurOverride: clearInactiveLyricsBlur
        ? null
        : (_clampOpt(
                inactiveLyricsBlurOverride,
                ExtConfig.inactiveLyricsBlur,
              ) ??
              this.inactiveLyricsBlurOverride),
    coverRadiusOverride: clearCoverRadius
        ? null
        : (_clampOpt(coverRadiusOverride, ExtConfig.coverRadius) ??
              this.coverRadiusOverride),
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
        : (_clampOpt(radiusScaleOverride, ExtConfig.radiusScale) ??
              this.radiusScaleOverride),
    surfaceOpacityOverride: clearSurfaceOpacity
        ? null
        : (_clampOpt(surfaceOpacityOverride, ExtConfig.surfaceOpacity) ??
              this.surfaceOpacityOverride),
    borderWidthOverride: clearBorderWidth
        ? null
        : (_clampOpt(borderWidthOverride, ExtConfig.borderWidth) ??
              this.borderWidthOverride),
    fontScaleOverride: clearFontScale
        ? null
        : (_clampOpt(fontScaleOverride, ExtConfig.fontScale) ??
              this.fontScaleOverride),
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
        : (_clampOpt(motionSpeedOverride, ExtConfig.motionSpeed) ??
              this.motionSpeedOverride),
  );

  Map<String, Object?> toJson() => {
    'activeThemeId': activeThemeId,
    'activeUiThemeId': activeUiThemeId,
    'activeLyricsThemeId': activeLyricsThemeId,
    'reducedBlurMode': reducedBlurMode,
    'glassMode': glassMode.name,
    'controlShape': controlShape.name,
    'preferUserSwatch': preferUserSwatch,
    'backgroundBlur': backgroundBlur,
    'backgroundDim': backgroundDim,
    if (dynamicPaletteOverride != null)
      'dynamicPaletteOverride': dynamicPaletteOverride,
    if (userAccentColorValue != null)
      'userAccentColorValue': userAccentColorValue,
    if (backgroundImagePath != null) 'backgroundImagePath': backgroundImagePath,
    if (lyricsBackgroundImagePath != null)
      'lyricsBackgroundImagePath': lyricsBackgroundImagePath,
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

  factory ThemeEnginePrefs.fromJson(Map<String, Object?> j) {
    final legacyId = (j['activeThemeId'] as String?) ?? '';
    return ThemeEnginePrefs(
      activeThemeId: legacyId,
      activeUiThemeId: j.containsKey('activeUiThemeId')
          ? ((j['activeUiThemeId'] as String?) ?? '')
          : legacyId,
      activeLyricsThemeId: j.containsKey('activeLyricsThemeId')
          ? ((j['activeLyricsThemeId'] as String?) ?? '')
          : legacyId,
      reducedBlurMode: (j['reducedBlurMode'] as bool?) ?? false,
      glassMode:
          GlassMode.values.asNameMap()[j['glassMode']] ?? defaultGlassMode,
      controlShape:
          ControlShape.values.asNameMap()[j['controlShape']] ??
          ControlShape.capsule,
      dynamicPaletteOverride: j['dynamicPaletteOverride'] as bool?,
      preferUserSwatch: (j['preferUserSwatch'] as bool?) ?? false,
      userAccentColorValue: (j['userAccentColorValue'] as num?)?.toInt(),
      backgroundImagePath: j['backgroundImagePath'] as String?,
      lyricsBackgroundImagePath: j['lyricsBackgroundImagePath'] as String?,
      backgroundBlur:
          _jNum(j, 'backgroundBlur', ExtConfig.backgroundBlur) ??
          ExtConfig.backgroundBlur.defaultValue,
      backgroundDim:
          _jNum(j, 'backgroundDim', ExtConfig.backgroundDim) ??
          ExtConfig.backgroundDim.defaultValue,
      glassBlurOverride: _jNum(j, 'glassBlurOverride', ExtConfig.glassBlur),
      glassOpacityOverride: _jNum(
        j,
        'glassOpacityOverride',
        ExtConfig.glassOpacity,
      ),
      radiusMdOverride: _jNum(j, 'radiusMdOverride', ExtConfig.radiusMd),
      customUiFontFamily: j['customUiFontFamily'] as String?,
      customUiFontPath: j['customUiFontPath'] as String?,
      customUiCjkFontFamily: j['customUiCjkFontFamily'] as String?,
      customUiCjkFontPath: j['customUiCjkFontPath'] as String?,
      customLyricsFontFamily: j['customLyricsFontFamily'] as String?,
      customLyricsFontPath: j['customLyricsFontPath'] as String?,
      customLyricsCjkFontFamily: j['customLyricsCjkFontFamily'] as String?,
      customLyricsCjkFontPath: j['customLyricsCjkFontPath'] as String?,
      lyricsAlignOverride: _jEnum(
        j,
        'lyricsAlignOverride',
        ThemeLyricsAlign.fromWire,
      ),
      lyricsFontSizeOverride: _jNum(
        j,
        'lyricsFontSizeOverride',
        ExtConfig.lyricsFontSize,
      ),
      lyricsLineHeightOverride: _jNum(
        j,
        'lyricsLineHeightOverride',
        ExtConfig.lyricsLineHeight,
      ),
      inactiveLyricsBlurOverride: _jNum(
        j,
        'inactiveLyricsBlurOverride',
        ExtConfig.inactiveLyricsBlur,
      ),
      coverRadiusOverride: _jNum(
        j,
        'coverRadiusOverride',
        ExtConfig.coverRadius,
      ),
      compactTrackListOverride: j['compactTrackListOverride'] as bool?,
      showSidebarOverride: j['showSidebarOverride'] as bool?,
      shapeStyleOverride: _jEnum(
        j,
        'shapeStyleOverride',
        ThemeShapeStyle.fromWire,
      ),
      radiusScaleOverride: _jNum(
        j,
        'radiusScaleOverride',
        ExtConfig.radiusScale,
      ),
      surfaceOpacityOverride: _jNum(
        j,
        'surfaceOpacityOverride',
        ExtConfig.surfaceOpacity,
      ),
      borderWidthOverride: _jNum(
        j,
        'borderWidthOverride',
        ExtConfig.borderWidth,
      ),
      fontScaleOverride: _jNum(j, 'fontScaleOverride', ExtConfig.fontScale),
      sidebarStyleOverride: _jEnum(
        j,
        'sidebarStyleOverride',
        ThemeSidebarStyle.fromWire,
      ),
      miniPlayerStyleOverride: _jEnum(
        j,
        'miniPlayerStyleOverride',
        ThemeMiniPlayerStyle.fromWire,
      ),
      mobileNavStyleOverride: _jEnum(
        j,
        'mobileNavStyleOverride',
        ThemeMobileNavStyle.fromWire,
      ),
      nowPlayingLayoutOverride: _jEnum(
        j,
        'nowPlayingLayoutOverride',
        ThemeNowPlayingLayout.fromWire,
      ),
      scrubberStyleOverride: _jEnum(
        j,
        'scrubberStyleOverride',
        ThemeScrubberStyle.fromWire,
      ),
      lyricHighlightOverride: _jEnum(
        j,
        'lyricHighlightOverride',
        ThemeLyricHighlight.fromWire,
      ),
      motionSpeedOverride: _jNum(
        j,
        'motionSpeedOverride',
        ExtConfig.motionSpeed,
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

  final AppState app;

  ThemeEnginePrefs prefs = ThemeEnginePrefs(glassMode: defaultGlassMode);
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
  int _lastOverlayFontId = 0;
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
        final saved = await _loadPrefs();
        prefs = saved.copyWith(
          activeThemeId: '',
          activeUiThemeId: '',
          activeLyricsThemeId: '',
          shapeStyleOverride: saved.shapeStyleOverride == ThemeShapeStyle.sharp
              ? ThemeShapeStyle.pill
              : null,
        );
        await _savePrefs();
        _applyActiveStyle();
        _bump();
        return;
      }

      prefs = await _loadPrefs();
      // Migrate legacy temporary picker paths into managed persistent storage.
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
      await _migrateRetiredAppearance();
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

  Future<void> _migrateRetiredAppearance() async {
    // Keep an explicitly installed file even if it uses a former preset ID.
    String retained(String id) =>
        BuiltinThemes.allBuiltinIds.contains(id) && !installedIds.contains(id)
        ? ''
        : id;
    final ui = retained(prefs.activeUiThemeId);
    final lyrics = retained(prefs.activeLyricsThemeId);
    final sharp = prefs.shapeStyleOverride == ThemeShapeStyle.sharp;
    if (!sharp &&
        ui == prefs.activeUiThemeId &&
        lyrics == prefs.activeLyricsThemeId &&
        retained(prefs.activeThemeId) == prefs.activeThemeId) {
      return;
    }
    prefs = prefs.copyWith(
      activeThemeId: ui.isNotEmpty ? ui : lyrics,
      activeUiThemeId: ui,
      activeLyricsThemeId: lyrics,
      shapeStyleOverride: sharp ? ThemeShapeStyle.pill : null,
    );
    await _savePrefs();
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
    return ThemeEnginePrefs(glassMode: defaultGlassMode);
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
        if (appRenderPaused) {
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

  /// Applies an installed package (`''` resets the targeted slot).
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
      final file = _themeFile(id);
      if (!installedIds.contains(id) || !await file.exists()) {
        statusMessage = id;
        _notify();
        return false;
      }
      return await applyPackageBytes(
        await file.readAsBytes(),
        targetScope: targetScope,
        saveToLibrary: false,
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

  Future<String?> chooseFontFile() async {
    const group = XTypeGroup(
      label: 'Font',
      extensions: ExtConfig.fontExtensions,
    );
    return (await openFile(acceptedTypeGroups: const [group]))?.path;
  }

  /// Keep the native overlay's copy independent of the four theme slots.
  /// Replacing or resetting a theme must not remove its current font.
  Future<({String family, String path})?> importOverlayFont(
    String source,
  ) async {
    final ext = p.extension(source).toLowerCase();
    if (!ExtConfig.fontExtensions.any((e) => ext == '.$e')) return null;
    // Only the Windows renderer consumes this file. Registering it in Flutter
    // would keep every imported overlay font resident in the main window.
    final input = File(source);
    final length = await input.length();
    if (length <= 0 || length > YpmThemePackageLoader.maxSingleFileBytes) {
      return null;
    }
    await _fontsDir.create(recursive: true);
    final now = DateTime.now().microsecondsSinceEpoch;
    final id = now > _lastOverlayFontId ? now : _lastOverlayFontId + 1;
    _lastOverlayFontId = id;
    final file = p.join(_fontsDir.path, 'overlay-$id$ext');
    try {
      await input.copy(file);
      return (family: 'ypm_overlay_$id', path: file);
    } on FileSystemException {
      await discardOverlayFont(file);
      rethrow;
    }
  }

  bool ownsOverlayFont(String path) =>
      p.equals(p.dirname(path), _fontsDir.path) &&
      RegExp(r'^overlay-\d+\.(ttf|otf|ttc)$').hasMatch(p.basename(path));

  Future<void> discardOverlayFont(String path) async {
    if (!ownsOverlayFont(path)) return;
    try {
      await File(path).delete();
    } on FileSystemException {
      // A previous native font collection may still hold the file.
    }
  }

  /// Picks a local `.ttf`/`.otf`/`.ttc` font file and registers it immediately.
  Future<String?> pickCustomFont({
    required bool forLyrics,
    bool forCjk = false,
  }) async {
    try {
      final file = await chooseFontFile();
      if (file == null) return null;
      final ok = await setCustomFont(
        forLyrics: forLyrics,
        forCjk: forCjk,
        filePath: file,
      );
      return ok ? p.basename(file) : null;
    } catch (e) {
      statusMessage = '$e';
      _notify();
      return null;
    }
  }

  Directory get _fontsDir => Directory(p.join(_themesDir.path, 'fonts'));

  /// Flutter's FontLoader names are private to its engine. The native
  /// overlay needs the matching managed file, or an installed family name.
  ({String family, String path}) desktopLyricsFont({required bool cjk}) {
    final lyricAlias = cjk
        ? _loadedUserLyricsCjkFontFamily
        : _loadedUserLyricsFontFamily;
    final uiAlias = cjk ? _loadedUserUiCjkFontFamily : _loadedUserUiFontFamily;
    final family =
        <String?>[
              lyricAlias,
              cjk
                  ? prefs.customLyricsCjkFontFamily
                  : prefs.customLyricsFontFamily,
              if (!cjk) activeTheme.desktopLyricsTheme?.fontFamily,
              cjk
                  ? activeTheme.lyricsCjkFontFamily
                  : activeTheme.lyricsFontFamily,
              uiAlias,
              cjk ? activeTheme.uiCjkFontFamily : activeTheme.uiFontFamily,
            ]
            .whereType<String>()
            .map((name) => name.trim())
            .firstWhere((name) => name.isNotEmpty, orElse: () => '');
    final path = family == lyricAlias
        ? (cjk ? prefs.customLyricsCjkFontPath : prefs.customLyricsFontPath)
        : family == uiAlias
        ? (cjk ? prefs.customUiCjkFontPath : prefs.customUiFontPath)
        : null;
    return (family: family, path: path ?? '');
  }

  /// Managed copies use an internal slot and timestamp, not a font name.
  String? customFontName(String path) =>
      _managedFont(path) ? null : p.basename(path);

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

  void _applyCustomFontSlot({
    required bool forLyrics,
    required bool forCjk,
    String? loadedFamily,
    String? family,
    String? path,
  }) {
    final clearFamily = family == null;
    final clearPath = path == null;
    if (forLyrics && forCjk) {
      _loadedUserLyricsCjkFontFamily = loadedFamily;
      prefs = prefs.copyWith(
        customLyricsCjkFontFamily: family,
        clearCustomLyricsCjkFontFamily: clearFamily,
        customLyricsCjkFontPath: path,
        clearCustomLyricsCjkFontPath: clearPath,
      );
    } else if (forLyrics) {
      _loadedUserLyricsFontFamily = loadedFamily;
      prefs = prefs.copyWith(
        customLyricsFontFamily: family,
        clearCustomLyricsFontFamily: clearFamily,
        customLyricsFontPath: path,
        clearCustomLyricsFontPath: clearPath,
      );
    } else if (forCjk) {
      _loadedUserUiCjkFontFamily = loadedFamily;
      prefs = prefs.copyWith(
        customUiCjkFontFamily: family,
        clearCustomUiCjkFontFamily: clearFamily,
        customUiCjkFontPath: path,
        clearCustomUiCjkFontPath: clearPath,
      );
    } else {
      _loadedUserUiFontFamily = loadedFamily;
      prefs = prefs.copyWith(
        customUiFontFamily: family,
        clearCustomUiFontFamily: clearFamily,
        customUiFontPath: path,
        clearCustomUiFontPath: clearPath,
      );
    }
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
      _applyCustomFontSlot(
        forLyrics: forLyrics,
        forCjk: forCjk,
        loadedFamily: loadedFamily,
        path: savedFontPath,
      );
    } else if (family != null && family.isNotEmpty) {
      _applyCustomFontSlot(
        forLyrics: forLyrics,
        forCjk: forCjk,
        family: family,
      );
    } else {
      _applyCustomFontSlot(forLyrics: forLyrics, forCjk: forCjk);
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

    Future<(String, Map<int, String>)> packFontSlot({
      required String? customPath,
      required String? loadedFamily,
      required String? customFamily,
      required String baseFamily,
      required Map<int, String>? inheritedWeights,
      required Map<String, Uint8List> sourceFontBytes,
      required String assetStem,
    }) async {
      final weights = <int, String>{};
      if (customPath != null &&
          customPath.isNotEmpty &&
          await File(customPath).exists()) {
        final ext = p.extension(customPath).toLowerCase();
        final assetName = 'fonts/$assetStem$ext';
        assets[assetName] = await File(customPath).readAsBytes();
        weights[400] = assetName;
        return (
          loadedFamily ?? p.basenameWithoutExtension(customPath),
          weights,
        );
      }
      if (customFamily != null && customFamily.isNotEmpty) {
        return (customFamily, weights);
      }
      if (inheritedWeights != null) {
        for (final e in inheritedWeights.entries) {
          final norm = YpmThemePackageLoader.normalizeArchivePath(e.value);
          final bytes = norm == null ? null : sourceFontBytes[norm];
          if (norm != null && bytes != null) {
            assets[norm] = bytes;
            weights[e.key] = norm;
          }
        }
      }
      return (baseFamily, weights);
    }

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
      final fallback = inherited?.fallback ?? const <String>[];
      final (family, keptWeights) = await packFontSlot(
        customPath: customPath,
        loadedFamily: loadedFamily,
        customFamily: customFamily,
        baseFamily: inherited?.family ?? '',
        inheritedWeights: inherited?.weights,
        sourceFontBytes: sourceFontBytes,
        assetStem: baseAssetName,
      );
      final (cjkFamily, keptCjkWeights) = await packFontSlot(
        customPath: customCjkPath,
        loadedFamily: loadedCjkFamily,
        customFamily: customCjkFamily,
        baseFamily: inherited?.cjkFamily ?? '',
        inheritedWeights: inherited?.cjkWeights,
        sourceFontBytes: sourceFontBytes,
        assetStem: '${baseAssetName}_cjk',
      );
      if (family.isEmpty &&
          keptWeights.isEmpty &&
          cjkFamily.isEmpty &&
          keptCjkWeights.isEmpty &&
          fallback.isEmpty) {
        return null;
      }
      return ThemeFontConfig(
        family: family,
        weights: keptWeights,
        cjkFamily: cjkFamily.isEmpty ? null : cjkFamily,
        cjkWeights: keptCjkWeights,
        fallback: fallback,
      );
    }

    Future<String?> packUserBg(String? path, String stem) async {
      if (path == null || path.isEmpty || !await File(path).exists()) {
        return null;
      }
      final ext = p.extension(path).toLowerCase();
      final safeExt = (ext == '.jpg' || ext == '.jpeg' || ext == '.webp')
          ? ext
          : '.png';
      final key = 'assets/$stem$safeExt';
      assets[key] = await File(path).readAsBytes();
      return key;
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
      assets.addAll(_uiImageBytes);
      final bgKey = await packUserBg(prefs.backgroundImagePath, 'wallpaper');
      if (bgKey != null) {
        if (P.dark) {
          darkBgAsset = bgKey;
        } else {
          lightBgAsset = bgKey;
        }
      }
      if (activeUiManifest != null) {
        for (final e in activeUiManifest!.icons.overrides.entries) {
          final norm = YpmThemePackageLoader.normalizeArchivePath(e.value);
          final b = norm == null ? null : _uiIconBytes[norm];
          if (norm != null && b != null) {
            assets[norm] = b;
            iconOverrides[e.key] = norm;
          }
        }
      }
    }

    if (includeLyrics) {
      assets.addAll(_lyricsImageBytes);
      lyricsBgAsset =
          await packUserBg(prefs.lyricsBackgroundImagePath, 'lyrics_bg') ??
          lyricsBgAsset;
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
      desktopLyrics: activeTheme.desktopLyricsTheme,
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
    prefs = ThemeEnginePrefs(
      reducedBlurMode: prefs.reducedBlurMode,
      glassMode: defaultGlassMode,
    );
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
    // Accept legacy files without reinstating their square shape or tiny radii.
    final shape = uiM?.shape.style == ThemeShapeStyle.sharp
        ? const ShapeThemeConfig(style: ThemeShapeStyle.pill)
        : uiM?.shape;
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
      desktopLyricsTheme: lyM?.desktopLyrics ?? uiM?.desktopLyrics,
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
          prefs.shapeStyleOverride ?? shape?.style ?? ThemeShapeStyle.squircle,
      radiusScale: ExtConfig.radiusScale.clamp(
        prefs.radiusScaleOverride ?? (shape?.radiusScale ?? 1.0),
      ),
      cardRadius: shape?.cardRadius,
      buttonRadius: shape?.buttonRadius,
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
      mobileNavStyle: prefs.mobileNavStyleOverride ?? layout.mobileNavStyle,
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
