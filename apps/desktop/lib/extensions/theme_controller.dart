// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../state.dart';
import '../theme.dart';

enum GlassMode { off, standard, ultra }

const double defaultGlassIntensity = 0.70;
const double minGlassIntensity = 0.10;
const double maxGlassIntensity = 1.00;

double _clampGlassIntensity(double v) => v.isFinite
    ? v.clamp(minGlassIntensity, maxGlassIntensity).toDouble()
    : defaultGlassIntensity;

enum ControlShape { capsule, roundedRectangle }

/// New Mac profiles use the system material; an explicit saved choice wins.
GlassMode get defaultGlassMode => defaultTargetPlatform == TargetPlatform.macOS
    ? GlassMode.standard
    : GlassMode.off;

/// Persisted Theme Engine preferences stored under `<supportDir>/themes/prefs.json`.
class ThemeEnginePrefs {
  const ThemeEnginePrefs({
    this.reducedBlurMode = false,
    this.glassMode = GlassMode.off,
    this.glassIntensity = defaultGlassIntensity,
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
    this.radiusScaleOverride,
    this.surfaceOpacityOverride,
    this.borderWidthOverride,
    this.fontScaleOverride,
    this.mobileNavStyleOverride,
    this.nowPlayingLayoutOverride,
    this.scrubberStyleOverride,
    this.lyricHighlightOverride,
    this.motionSpeedOverride,
  });

  final bool reducedBlurMode;
  final GlassMode glassMode;
  final double glassIntensity;
  final ControlShape controlShape;
  bool get capsuleControls => controlShape == ControlShape.capsule;
  GlassMode get effectiveGlassMode =>
      reducedBlurMode ? GlassMode.off : glassMode;
  double get effectiveGlassIntensity => effectiveGlassMode == GlassMode.off
      ? 0.0
      : _clampGlassIntensity(glassIntensity);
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
  final double? radiusScaleOverride;
  final double? surfaceOpacityOverride;
  final double? borderWidthOverride;
  final double? fontScaleOverride;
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
        radiusScaleOverride,
        surfaceOpacityOverride,
        borderWidthOverride,
        fontScaleOverride,
        mobileNavStyleOverride,
        nowPlayingLayoutOverride,
        scrubberStyleOverride,
        lyricHighlightOverride,
        motionSpeedOverride,
        dynamicPaletteOverride,
      ].any((v) => v != null);

  ThemeEnginePrefs copyWith({
    bool? reducedBlurMode,
    GlassMode? glassMode,
    double? glassIntensity,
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
    double? radiusScaleOverride,
    bool clearRadiusScale = false,
    double? surfaceOpacityOverride,
    bool clearSurfaceOpacity = false,
    double? borderWidthOverride,
    bool clearBorderWidth = false,
    double? fontScaleOverride,
    bool clearFontScale = false,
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
    reducedBlurMode: reducedBlurMode ?? this.reducedBlurMode,
    glassMode: glassMode ?? this.glassMode,
    glassIntensity: glassIntensity == null
        ? this.glassIntensity
        : _clampGlassIntensity(glassIntensity),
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
    'reducedBlurMode': reducedBlurMode,
    'glassMode': glassMode.name,
    'glassIntensity': glassIntensity,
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
    if (radiusScaleOverride != null) 'radiusScaleOverride': radiusScaleOverride,
    if (surfaceOpacityOverride != null)
      'surfaceOpacityOverride': surfaceOpacityOverride,
    if (borderWidthOverride != null) 'borderWidthOverride': borderWidthOverride,
    if (fontScaleOverride != null) 'fontScaleOverride': fontScaleOverride,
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
    final parsedMode =
        GlassMode.values.asNameMap()[j['glassMode']] ?? defaultGlassMode;
    final rawIntensity = j['glassIntensity'];
    final parsedIntensity = rawIntensity is num && rawIntensity.isFinite
        ? _clampGlassIntensity(rawIntensity.toDouble())
        : switch (parsedMode) {
            GlassMode.ultra => 1.0,
            GlassMode.standard => 0.50,
            GlassMode.off => defaultGlassIntensity,
          };
    return ThemeEnginePrefs(
      reducedBlurMode: (j['reducedBlurMode'] as bool?) ?? false,
      glassMode: parsedMode,
      glassIntensity: parsedIntensity,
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

/// Manages Quick Appearance customization: local wallpapers, custom fonts (with
/// `FontLoader` registration), accent overrides, glass/shape/lyrics settings,
/// and dynamic cover-art palette caching.
class ThemeController extends ChangeNotifier {
  ThemeController(this.app);

  final AppState app;

  ThemeEnginePrefs prefs = ThemeEnginePrefs(glassMode: defaultGlassMode);
  String statusMessage = '';
  int revision = 0;

  final Set<String> _loadedFontFamilies = {};
  int _lastOverlayFontId = 0;
  String? _loadedUserUiFontFamily;
  String? _loadedUserUiCjkFontFamily;
  String? _loadedUserLyricsFontFamily;
  String? _loadedUserLyricsCjkFontFamily;
  final Map<String, int> _dynamicAccentCache = {};
  bool _initialized = false;
  bool _disposed = false;

  Directory get _themesDir =>
      Directory(p.join(AppState.supportDir(), 'themes'));
  File get _prefsFile => File(p.join(_themesDir.path, 'prefs.json'));

  Future<void> init() async {
    if (_initialized || _disposed) return;
    _initialized = true;
    try {
      await _themesDir.create(recursive: true);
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
      await _restoreCustomUserFonts();
      _applyActiveStyle();
      _bump();
    } catch (e) {
      statusMessage = '$e';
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
      if (bytes.isEmpty || bytes.length > ExtConfig.maxFontFileBytes) {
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

  /// Marks the user's selected swatch as overriding any custom accent color.
  Future<void> selectUserSwatch() async {
    if (prefs.preferUserSwatch && prefs.userAccentColorValue == null) return;
    prefs = prefs.copyWith(preferUserSwatch: true, clearUserAccent: true);
    _applyActiveStyle();
    _bump();
    await _savePrefs();
  }

  /// Applies an explicit ARGB custom accent color overriding the active swatch.
  Future<void> setCustomAccent(int? argb) async {
    if (argb == null) {
      prefs = prefs.copyWith(preferUserSwatch: false, clearUserAccent: true);
      await _savePrefs();
      _applyActiveStyle();
      _bump();
      return;
    }
    prefs = prefs.copyWith(userAccentColorValue: argb, preferUserSwatch: true);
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
    if (length <= 0 || length > ExtConfig.maxFontFileBytes) {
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

  /// Safe one-click rollback to upstream default appearance and clear overrides.
  Future<void> resetToDefault() async {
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

  /// Computes a cached dynamic accent color when dynamic palette is enabled.
  Color? resolveDynamicAccent(
    Color? coverSeed, {
    required bool dark,
    required Color bg,
  }) {
    final enabled = prefs.dynamicPaletteOverride ?? false;
    if (!enabled || coverSeed == null) return null;
    const maxSaturation = 0.55;
    const enforceMinContrast = 4.5;
    final cacheKey =
        'default|$dark|${coverSeed.toARGB32()}|${bg.toARGB32()}|$maxSaturation|$enforceMinContrast';
    final cached = _dynamicAccentCache[cacheKey];
    if (cached != null) return Color(cached);
    final argb = deriveDynamicAccent(
      coverSeed.toARGB32(),
      dark: dark,
      backgroundArgb: bg.toARGB32(),
      maxSaturation: maxSaturation,
      enforceMinContrast: enforceMinContrast,
    );
    if (_dynamicAccentCache.length > 64) _dynamicAccentCache.clear();
    _dynamicAccentCache[cacheKey] = argb;
    return Color(argb);
  }

  void _applyActiveStyle() {
    if (_disposed) return;
    if (!prefs.hasAnyEasyOverride) {
      activeTheme = const ActiveThemeStyle();
      return;
    }

    final align = prefs.lyricsAlignOverride ?? ThemeLyricsAlign.left;
    final resolvedUiFont =
        _loadedUserUiFontFamily ??
        (prefs.customUiFontFamily?.isNotEmpty == true
            ? prefs.customUiFontFamily
            : null);
    final resolvedUiCjkFont =
        _loadedUserUiCjkFontFamily ??
        (prefs.customUiCjkFontFamily?.isNotEmpty == true
            ? prefs.customUiCjkFontFamily
            : null);
    final resolvedLyricsFont =
        _loadedUserLyricsFontFamily ??
        (prefs.customLyricsFontFamily?.isNotEmpty == true
            ? prefs.customLyricsFontFamily
            : null);
    final resolvedLyricsCjkFont =
        _loadedUserLyricsCjkFontFamily ??
        (prefs.customLyricsCjkFontFamily?.isNotEmpty == true
            ? prefs.customLyricsCjkFontFamily
            : null);

    activeTheme = ActiveThemeStyle(
      isDefault: false,
      userAccentColor: prefs.userAccentColorValue == null
          ? null
          : Color(prefs.userAccentColorValue!),
      preferUserSwatch: prefs.preferUserSwatch,
      backgroundImagePath: prefs.backgroundImagePath,
      backgroundBlur: prefs.reducedBlurMode
          ? 0.0
          : ExtConfig.backgroundBlur.clamp(prefs.backgroundBlur),
      backgroundDim: ExtConfig.backgroundDim.clamp(prefs.backgroundDim),
      uiFontFamily: resolvedUiFont,
      uiCjkFontFamily: resolvedUiCjkFont,
      lyricsFontFamily: resolvedLyricsFont,
      lyricsCjkFontFamily: resolvedLyricsCjkFont,
      radiusMd: ExtConfig.radiusMd.clamp(
        prefs.radiusMdOverride ?? ExtConfig.radiusMd.defaultValue,
      ),
      glassBlur: prefs.reducedBlurMode
          ? 0.0
          : ExtConfig.glassBlur.clamp(
              prefs.glassBlurOverride ?? ExtConfig.glassBlur.defaultValue,
            ),
      glassOpacity: ExtConfig.glassOpacity.clamp(
        prefs.glassOpacityOverride ?? ExtConfig.glassOpacity.defaultValue,
      ),
      lyricsAlign: switch (align) {
        ThemeLyricsAlign.left => TextAlign.left,
        ThemeLyricsAlign.center => TextAlign.center,
        ThemeLyricsAlign.right => TextAlign.right,
      },
      lyricsFontSize: ExtConfig.lyricsFontSize.clamp(
        prefs.lyricsFontSizeOverride ?? ExtConfig.lyricsFontSize.defaultValue,
      ),
      lyricsLineHeight: ExtConfig.lyricsLineHeight.clamp(
        prefs.lyricsLineHeightOverride ??
            ExtConfig.lyricsLineHeight.defaultValue,
      ),
      inactiveLyricsBlur: prefs.reducedBlurMode
          ? 0.0
          : ExtConfig.inactiveLyricsBlur.clamp(
              prefs.inactiveLyricsBlurOverride ??
                  ExtConfig.inactiveLyricsBlur.defaultValue,
            ),
      coverRadius: ExtConfig.coverRadius.clamp(
        prefs.coverRadiusOverride ?? ExtConfig.coverRadius.defaultValue,
      ),
      lyricsBackgroundImagePath: prefs.lyricsBackgroundImagePath,
      compactTrackList: prefs.compactTrackListOverride ?? false,
      showSidebar: prefs.showSidebarOverride ?? true,
      reducedBlurMode: prefs.reducedBlurMode,
      dynamicPaletteEnabled: prefs.dynamicPaletteOverride ?? false,
      hasLyricsAlignOverride: prefs.lyricsAlignOverride != null,
      hasLyricsFontSizeOverride: prefs.lyricsFontSizeOverride != null,
      hasLyricsLineHeightOverride: prefs.lyricsLineHeightOverride != null,
      hasInactiveLyricsBlurOverride: prefs.inactiveLyricsBlurOverride != null,
      hasCoverRadiusOverride: prefs.coverRadiusOverride != null,
      hasRadiusScaleOverride: prefs.radiusScaleOverride != null,
      surfaceOpacity: ExtConfig.surfaceOpacity.clamp(
        prefs.surfaceOpacityOverride ?? ExtConfig.surfaceOpacity.defaultValue,
      ),
      borderWidth: ExtConfig.borderWidth.clamp(
        prefs.borderWidthOverride ?? ExtConfig.borderWidth.defaultValue,
      ),
      radiusScale: ExtConfig.radiusScale.clamp(
        prefs.radiusScaleOverride ?? ExtConfig.radiusScale.defaultValue,
      ),
      fontScale: ExtConfig.fontScale.clamp(
        prefs.fontScaleOverride ?? ExtConfig.fontScale.defaultValue,
      ),
      mobileNavStyle:
          prefs.mobileNavStyleOverride ?? ThemeMobileNavStyle.docked,
      nowPlayingLayout:
          prefs.nowPlayingLayoutOverride ?? ThemeNowPlayingLayout.classic,
      scrubberStyle: prefs.scrubberStyleOverride ?? ThemeScrubberStyle.bar,
      lyricHighlightStyle:
          prefs.lyricHighlightOverride ?? ThemeLyricHighlight.standard,
      motionSpeed: ExtConfig.motionSpeed.clamp(
        prefs.motionSpeedOverride ?? ExtConfig.motionSpeed.defaultValue,
      ),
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
