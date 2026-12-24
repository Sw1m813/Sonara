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

/// Persisted Theme Engine preferences stored under `<supportDir>/themes/prefs.json`.
class ThemeEnginePrefs {
  const ThemeEnginePrefs({
    this.activeThemeId = '',
    this.reducedBlurMode = false,
    this.dynamicPaletteOverride,
    this.preferUserSwatch = false,
    this.userAccentColorValue,
    this.backgroundImagePath,
    this.backgroundBlur = 0.0,
    this.backgroundDim = 0.55,
    this.glassBlurOverride,
    this.glassOpacityOverride,
    this.radiusMdOverride,
    this.customUiFontFamily,
    this.customUiFontPath,
    this.customLyricsFontFamily,
    this.customLyricsFontPath,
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
  final bool reducedBlurMode;
  final bool? dynamicPaletteOverride;
  final bool preferUserSwatch;
  final int? userAccentColorValue;
  final String? backgroundImagePath;
  final double backgroundBlur;
  final double backgroundDim;
  final double? glassBlurOverride;
  final double? glassOpacityOverride;
  final double? radiusMdOverride;
  final String? customUiFontFamily;
  final String? customUiFontPath;
  final String? customLyricsFontFamily;
  final String? customLyricsFontPath;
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
      glassBlurOverride != null ||
      glassOpacityOverride != null ||
      radiusMdOverride != null ||
      (customUiFontFamily != null && customUiFontFamily!.isNotEmpty) ||
      (customUiFontPath != null && customUiFontPath!.isNotEmpty) ||
      (customLyricsFontFamily != null && customLyricsFontFamily!.isNotEmpty) ||
      (customLyricsFontPath != null && customLyricsFontPath!.isNotEmpty) ||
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
    bool? reducedBlurMode,
    bool? dynamicPaletteOverride,
    bool clearDynamicPalette = false,
    bool? preferUserSwatch,
    int? userAccentColorValue,
    bool clearUserAccent = false,
    String? backgroundImagePath,
    bool clearBackgroundImage = false,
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
    String? customLyricsFontFamily,
    bool clearCustomLyricsFontFamily = false,
    String? customLyricsFontPath,
    bool clearCustomLyricsFontPath = false,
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
    reducedBlurMode: reducedBlurMode ?? this.reducedBlurMode,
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
    customLyricsFontFamily: clearCustomLyricsFontFamily
        ? null
        : (customLyricsFontFamily ?? this.customLyricsFontFamily),
    customLyricsFontPath: clearCustomLyricsFontPath
        ? null
        : (customLyricsFontPath ?? this.customLyricsFontPath),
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
    'reducedBlurMode': reducedBlurMode,
    if (dynamicPaletteOverride != null)
      'dynamicPaletteOverride': dynamicPaletteOverride,
    'preferUserSwatch': preferUserSwatch,
    if (userAccentColorValue != null)
      'userAccentColorValue': userAccentColorValue,
    if (backgroundImagePath != null) 'backgroundImagePath': backgroundImagePath,
    'backgroundBlur': backgroundBlur,
    'backgroundDim': backgroundDim,
    if (glassBlurOverride != null) 'glassBlurOverride': glassBlurOverride,
    if (glassOpacityOverride != null)
      'glassOpacityOverride': glassOpacityOverride,
    if (radiusMdOverride != null) 'radiusMdOverride': radiusMdOverride,
    if (customUiFontFamily != null) 'customUiFontFamily': customUiFontFamily,
    if (customUiFontPath != null) 'customUiFontPath': customUiFontPath,
    if (customLyricsFontFamily != null)
      'customLyricsFontFamily': customLyricsFontFamily,
    if (customLyricsFontPath != null)
      'customLyricsFontPath': customLyricsFontPath,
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

  factory ThemeEnginePrefs.fromJson(
    Map<String, Object?> json,
  ) => ThemeEnginePrefs(
    activeThemeId: (json['activeThemeId'] as String?) ?? '',
    reducedBlurMode: (json['reducedBlurMode'] as bool?) ?? false,
    dynamicPaletteOverride: json['dynamicPaletteOverride'] as bool?,
    preferUserSwatch: (json['preferUserSwatch'] as bool?) ?? false,
    userAccentColorValue: (json['userAccentColorValue'] as num?)?.toInt(),
    backgroundImagePath: json['backgroundImagePath'] as String?,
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
    customLyricsFontFamily: json['customLyricsFontFamily'] as String?,
    customLyricsFontPath: json['customLyricsFontPath'] as String?,
    lyricsAlignOverride: json['lyricsAlignOverride'] is String
        ? ThemeLyricsAlign.fromWire(json['lyricsAlignOverride'] as String)
        : null,
    lyricsFontSizeOverride: (json['lyricsFontSizeOverride'] as num?) == null
        ? null
        : ExtConfig.lyricsFontSize.clamp(
            (json['lyricsFontSizeOverride'] as num).toDouble(),
          ),
    lyricsLineHeightOverride: (json['lyricsLineHeightOverride'] as num?) == null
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
        ? ThemeMobileNavStyle.fromWire(json['mobileNavStyleOverride'] as String)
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
        ? ThemeLyricHighlight.fromWire(json['lyricHighlightOverride'] as String)
        : null,
    motionSpeedOverride: (json['motionSpeedOverride'] as num?) == null
        ? null
        : ExtConfig.motionSpeed.clamp(
            (json['motionSpeedOverride'] as num).toDouble(),
          ),
  );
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

  static String? builtinAssetFor(String id) => switch (id) {
    BuiltinThemes.minimalGlassId => builtinMinimalGlassAsset,
    BuiltinThemes.warmPaperId => builtinWarmPaperAsset,
    BuiltinThemes.vinylNoirId => builtinVinylNoirAsset,
    BuiltinThemes.editorialSharpId => builtinEditorialSharpAsset,
    _ => null,
  };

  final AppState app;

  ThemeEnginePrefs prefs = const ThemeEnginePrefs();
  YpmThemeManifest? activeManifest;
  List<String> activeWarnings = const [];
  List<String> installedIds = const [];
  String statusMessage = '';
  bool safeModeTriggered = false;
  int revision = 0;

  final Set<String> _loadedFontFamilies = {};
  Map<String, Uint8List> _activeFontBytes = const {};
  Map<String, Uint8List> _activeImageBytes = const {};
  Map<String, Uint8List> _activeIconBytes = const {};
  final Map<String, Uint8List> previewCache = {};
  String? _loadedUserUiFontFamily;
  String? _loadedUserLyricsFontFamily;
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
        prefs = (await _loadPrefs()).copyWith(activeThemeId: '');
        await _savePrefs();
        _applyActiveStyle();
        _bump();
        return;
      }

      prefs = await _loadPrefs();
      await _refreshInstalled();
      await _restoreCustomUserFonts();

      if (prefs.activeThemeId.isNotEmpty) {
        final ok = await applyThemeById(
          prefs.activeThemeId,
          persist: false,
          keepAccentChoice: true,
        );
        if (!ok) {
          _applyActiveStyle();
          _bump();
        }
      } else {
        _applyActiveStyle();
        _bump();
      }
    } catch (e) {
      statusMessage = '$e';
      activeManifest = null;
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
    if (prefs.customLyricsFontPath != null &&
        prefs.customLyricsFontPath!.isNotEmpty) {
      _loadedUserLyricsFontFamily = await _loadLocalFontFile(
        prefs.customLyricsFontPath!,
        prefix: 'ypm_user_lyrics',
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

  Future<void> _savePrefs() async {
    try {
      await _themesDir.create(recursive: true);
      await _prefsFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(prefs.toJson()),
      );
    } catch (_) {}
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

  /// Loads, validates (in background Isolate), registers fonts, and applies raw `.ypmtheme` bytes.
  Future<bool> applyPackageBytes(
    Uint8List zipBytes, {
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
      await _registerFonts(loaded);
      if (_disposed || serial != _applySerial) {
        if (useLock && serial == _applySerial) await _clearLock();
        return false;
      }
      activeManifest = loaded.manifest;
      _activeFontBytes = Map<String, Uint8List>.unmodifiable(loaded.fontBytes);
      _activeImageBytes = Map<String, Uint8List>.unmodifiable(
        loaded.imageBytes,
      );
      _activeIconBytes = Map<String, Uint8List>.unmodifiable(loaded.iconBytes);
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
      _dynamicAccentCache.clear();

      if (saveToLibrary) {
        await _themesDir.create(recursive: true);
        await _themeFile(loaded.manifest.id).writeAsBytes(zipBytes);
        await _refreshInstalled();
      }
      if (persist) {
        prefs = prefs.copyWith(
          activeThemeId: loaded.manifest.id,
          preferUserSwatch: keepAccentChoice ? prefs.preferUserSwatch : false,
          clearUserAccent: !keepAccentChoice,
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

  /// Applies a built-in preset (`''` = upstream default, or builtin theme ID).
  Future<bool> applyThemeById(
    String id, {
    bool persist = true,
    bool keepAccentChoice = false,
  }) async {
    if (id.isEmpty) {
      await resetToDefault();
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
    await _savePrefs();
    _applyActiveStyle();
    _bump();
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

  Future<void> setBackgroundImage(String? path) async {
    if (path == null || path.trim().isEmpty) {
      prefs = prefs.copyWith(clearBackgroundImage: true);
    } else {
      prefs = prefs.copyWith(backgroundImagePath: path.trim());
    }
    await _savePrefs();
    _applyActiveStyle();
    _bump();
  }

  /// Picks a local `.ttf`/`.otf` font file and registers it immediately.
  Future<String?> pickCustomFont({required bool forLyrics}) async {
    try {
      const group = XTypeGroup(
        label: 'Font',
        extensions: ExtConfig.fontExtensions,
      );
      final file = await openFile(acceptedTypeGroups: const [group]);
      if (file == null) return null;
      final ok = await setCustomFont(forLyrics: forLyrics, filePath: file.path);
      return ok ? p.basename(file.path) : null;
    } catch (e) {
      statusMessage = '$e';
      _notify();
      return null;
    }
  }

  Future<bool> setCustomFont({
    required bool forLyrics,
    String? family,
    String? filePath,
  }) async {
    if (filePath != null && filePath.isNotEmpty) {
      final loadedFamily = await _loadLocalFontFile(
        filePath,
        prefix: forLyrics ? 'ypm_user_lyrics' : 'ypm_user_ui',
      );
      if (loadedFamily == null) return false;
      if (forLyrics) {
        _loadedUserLyricsFontFamily = loadedFamily;
        prefs = prefs.copyWith(
          customLyricsFontPath: filePath,
          clearCustomLyricsFontFamily: true,
        );
      } else {
        _loadedUserUiFontFamily = loadedFamily;
        prefs = prefs.copyWith(
          customUiFontPath: filePath,
          clearCustomUiFontFamily: true,
        );
      }
    } else if (family != null && family.isNotEmpty) {
      if (forLyrics) {
        _loadedUserLyricsFontFamily = null;
        prefs = prefs.copyWith(
          customLyricsFontFamily: family,
          clearCustomLyricsFontPath: true,
        );
      } else {
        _loadedUserUiFontFamily = null;
        prefs = prefs.copyWith(
          customUiFontFamily: family,
          clearCustomUiFontPath: true,
        );
      }
    } else {
      if (forLyrics) {
        _loadedUserLyricsFontFamily = null;
        prefs = prefs.copyWith(
          clearCustomLyricsFontFamily: true,
          clearCustomLyricsFontPath: true,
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

  /// Builds a `.ypmtheme` ZIP reflecting the user's current look (palette, accent,
  /// custom fonts if loaded from disk, glass/radius/lyrics settings).
  Future<Uint8List> buildCurrentThemeBytes({
    required String name,
    String author = 'Sonara User',
  }) async {
    final assets = <String, Uint8List>{};
    ThemeFontConfig? copyInheritedFont(ThemeFontConfig? cfg) {
      if (cfg == null) return null;
      if (cfg.weights.isEmpty) return cfg;
      final keptWeights = <int, String>{};
      for (final entry in cfg.weights.entries) {
        final norm = YpmThemePackageLoader.normalizeArchivePath(entry.value);
        if (norm == null) continue;
        final bytes = _activeFontBytes[norm];
        if (bytes == null) continue;
        assets[norm] = bytes;
        keptWeights[entry.key] = norm;
      }
      return ThemeFontConfig(family: cfg.family, weights: keptWeights);
    }

    final uiPath = prefs.customUiFontPath;
    ThemeFontConfig? uiFontCfg;
    if (uiPath != null && uiPath.isNotEmpty && await File(uiPath).exists()) {
      final bytes = await File(uiPath).readAsBytes();
      final ext = p.extension(uiPath).toLowerCase();
      final assetName = 'fonts/ui$ext';
      assets[assetName] = bytes;
      uiFontCfg = ThemeFontConfig(
        family: _loadedUserUiFontFamily ?? p.basenameWithoutExtension(uiPath),
        weights: {400: assetName},
      );
    } else if (prefs.customUiFontFamily != null &&
        prefs.customUiFontFamily!.isNotEmpty) {
      uiFontCfg = ThemeFontConfig(
        family: prefs.customUiFontFamily!,
        weights: const {},
      );
    } else {
      uiFontCfg = copyInheritedFont(activeManifest?.uiFont);
    }

    final lyricsPath = prefs.customLyricsFontPath;
    ThemeFontConfig? lyricsFontCfg;
    if (lyricsPath != null &&
        lyricsPath.isNotEmpty &&
        await File(lyricsPath).exists()) {
      final bytes = await File(lyricsPath).readAsBytes();
      final ext = p.extension(lyricsPath).toLowerCase();
      final assetName = 'fonts/lyrics$ext';
      assets[assetName] = bytes;
      lyricsFontCfg = ThemeFontConfig(
        family:
            _loadedUserLyricsFontFamily ??
            p.basenameWithoutExtension(lyricsPath),
        weights: {400: assetName},
      );
    } else if (prefs.customLyricsFontFamily != null &&
        prefs.customLyricsFontFamily!.isNotEmpty) {
      lyricsFontCfg = ThemeFontConfig(
        family: prefs.customLyricsFontFamily!,
        weights: const {},
      );
    } else {
      lyricsFontCfg = copyInheritedFont(activeManifest?.lyricsFont);
    }

    // Copy bundled images & icons from active manifest when present
    String? darkBgAsset = activeManifest?.background.darkImage;
    String? lightBgAsset = activeManifest?.background.lightImage;
    String? previewAsset = activeManifest?.previewImage;
    for (final e in _activeImageBytes.entries) {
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
    final iconOverrides = <String, String>{};
    if (activeManifest != null) {
      for (final e in activeManifest!.icons.overrides.entries) {
        final norm = YpmThemePackageLoader.normalizeArchivePath(e.value);
        if (norm == null) continue;
        final b = _activeIconBytes[norm];
        if (b == null) continue;
        assets[norm] = b;
        iconOverrides[e.key] = norm;
      }
    }

    final tokens = ThemePaletteTokens(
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
    );

    final idSlug =
        'custom_${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';
    final manifest = YpmThemeManifest(
      schemaVersion: ypmThemeSchemaVersion,
      id: idSlug,
      name: name.trim().isEmpty ? 'Custom Theme' : name.trim(),
      author: author,
      version: '1.0.0',
      description: 'Exported from Sonara',
      previewImage: previewAsset,
      darkTokens: P.dark ? tokens : activeManifest?.darkTokens,
      lightTokens: P.dark ? activeManifest?.lightTokens : tokens,
      uiFont: uiFontCfg,
      lyricsFont: lyricsFontCfg,
      shape: ShapeThemeConfig(
        style: activeTheme.shapeStyle,
        radiusScale: activeTheme.radiusScale,
        cardRadius: activeTheme.cardRadius,
        buttonRadius: activeTheme.buttonRadius,
      ),
      background: BackgroundThemeConfig(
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
      ),
      typography: TypographyThemeConfig(
        fontScale: activeTheme.fontScale,
        letterSpacingOffset: activeTheme.letterSpacingOffset,
        weightOffset: activeTheme.weightOffset,
      ),
      icons: ThemeIconsConfig(
        tintMode: activeTheme.iconTintMode,
        scale: activeTheme.iconScale,
        overrides: iconOverrides,
      ),
      motion: MotionThemeConfig(
        speedScale: activeTheme.motionSpeed,
        curve: activeTheme.motionCurve,
      ),
      nowPlaying: NowPlayingThemeConfig(
        lyricsAlign:
            prefs.lyricsAlignOverride ??
            activeManifest?.nowPlaying.lyricsAlign ??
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
      ),
      layout: LayoutThemeConfig(
        trackListDensity: activeTheme.compactTrackList
            ? ThemeListDensity.compact
            : ThemeListDensity.comfortable,
        showSidebar: activeTheme.showSidebar,
        sidebarStyle: activeTheme.sidebarStyle,
        sidebarWidth: activeTheme.sidebarWidth,
        miniPlayerStyle: activeTheme.miniPlayerStyle,
        mobileNavStyle: activeTheme.mobileNavStyle,
        contentPaddingScale: activeTheme.contentPaddingScale,
      ),
      dynamicPalette: DynamicPaletteConfig(
        enabled: activeTheme.dynamicPaletteEnabled,
        maxSaturation: activeManifest?.dynamicPalette.maxSaturation ?? 0.55,
        enforceMinContrast:
            activeManifest?.dynamicPalette.enforceMinContrast ?? 4.5,
      ),
    );

    return YpmThemePackageBuilder.build(manifest: manifest, assets: assets);
  }

  /// Exports the active look to a `.ypmtheme` file chosen by the user (desktop)
  /// or inside `<supportDir>/themes/exports/` (fallback on mobile).
  Future<String?> exportCurrentTheme({
    required String name,
    String suggestedFileName = 'custom-theme.ypmtheme',
  }) async {
    final bytes = await buildCurrentThemeBytes(name: name);
    try {
      final location = await getSaveLocation(
        suggestedName: suggestedFileName,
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
      final out = File(p.join(exportDir.path, suggestedFileName));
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
    if (prefs.activeThemeId == id) {
      await resetToDefault();
    } else {
      _notify();
    }
  }

  /// Safe one-click rollback to upstream default appearance and clear overrides.
  Future<void> resetToDefault() async {
    _applySerial++;
    await _clearLock();
    activeManifest = null;
    _activeFontBytes = const {};
    _activeImageBytes = const {};
    _activeIconBytes = const {};
    activeWarnings = const [];
    safeModeTriggered = false;
    _loadedUserUiFontFamily = null;
    _loadedUserLyricsFontFamily = null;
    _dynamicAccentCache.clear();
    prefs = ThemeEnginePrefs(reducedBlurMode: prefs.reducedBlurMode);
    await _savePrefs();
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

  Future<void> _registerFonts(LoadedThemePackage loaded) async {
    Future<void> registerOne(ThemeFontConfig? cfg) async {
      if (cfg == null || cfg.family.isEmpty || cfg.weights.isEmpty) return;
      if (_loadedFontFamilies.contains(cfg.family)) return;
      final loader = FontLoader(cfg.family);
      var added = 0;
      for (final rel in cfg.weights.values) {
        final norm = YpmThemePackageLoader.normalizeArchivePath(rel);
        if (norm == null) continue;
        final bytes = loaded.fontBytes[norm];
        if (bytes == null) continue;
        loader.addFont(Future.value(ByteData.sublistView(bytes)));
        added++;
      }
      if (added > 0) {
        await loader.load();
        _loadedFontFamilies.add(cfg.family);
      }
    }

    await registerOne(loaded.manifest.uiFont);
    await registerOne(loaded.manifest.lyricsFont);
  }

  /// Computes a cached dynamic accent color when dynamic palette is enabled.
  Color? resolveDynamicAccent(
    Color? coverSeed, {
    required bool dark,
    required Color bg,
  }) {
    final enabled =
        prefs.dynamicPaletteOverride ??
        activeManifest?.dynamicPalette.enabled ??
        false;
    if (!enabled || coverSeed == null) return null;
    final rule = activeManifest?.dynamicPalette ?? const DynamicPaletteConfig();
    final cacheKey =
        '${activeManifest?.id ?? 'default'}|$dark|${coverSeed.toARGB32()}|${bg.toARGB32()}|${rule.maxSaturation}|${rule.enforceMinContrast}';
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
    final m = activeManifest;
    final hasAnyOverride = prefs.hasAnyEasyOverride;

    if (m == null && !hasAnyOverride) {
      activeTheme = const ActiveThemeStyle();
      return;
    }

    final tokens = m?.primaryTokens;
    final darkTokens = m?.darkTokens;
    final lightTokens = m?.lightTokens;
    final np = m?.nowPlaying ?? const NowPlayingThemeConfig();
    final layout = m?.layout ?? const LayoutThemeConfig();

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
            : m?.uiFont?.family);
    final resolvedLyricsFont =
        _loadedUserLyricsFontFamily ??
        (prefs.customLyricsFontFamily?.isNotEmpty == true
            ? prefs.customLyricsFontFamily
            : m?.lyricsFont?.family);

    activeTheme = ActiveThemeStyle(
      isDefault: m == null && !hasAnyOverride,
      hasPackage: m != null,
      hasBothThemeModes: darkTokens != null && lightTokens != null,
      isLight: m?.prefersLight ?? false,
      themeId: m?.id ?? '',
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
              (prefs.backgroundImagePath?.isNotEmpty == true)
                  ? prefs.backgroundBlur
                  : (m?.background.blur ?? prefs.backgroundBlur),
            ),
      backgroundDim: ExtConfig.backgroundDim.clamp(
        (prefs.backgroundImagePath?.isNotEmpty == true)
            ? prefs.backgroundDim
            : (m?.background.dim ?? prefs.backgroundDim),
      ),
      uiFontFamily: resolvedUiFont,
      lyricsFontFamily: resolvedLyricsFont,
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
      compactTrackList:
          prefs.compactTrackListOverride ??
          (layout.trackListDensity == ThemeListDensity.compact),
      showSidebar: prefs.showSidebarOverride ?? layout.showSidebar,
      reducedBlurMode: prefs.reducedBlurMode,
      dynamicPaletteEnabled:
          prefs.dynamicPaletteOverride ?? (m?.dynamicPalette.enabled ?? false),
      hasLyricsAlignOverride: prefs.lyricsAlignOverride != null,
      hasLyricsFontSizeOverride: prefs.lyricsFontSizeOverride != null,
      hasLyricsLineHeightOverride: prefs.lyricsLineHeightOverride != null,
      hasInactiveLyricsBlurOverride: prefs.inactiveLyricsBlurOverride != null,
      hasCoverRadiusOverride: prefs.coverRadiusOverride != null,
      // v3 resolved fields
      surfaceOpacity: ExtConfig.surfaceOpacity.clamp(
        prefs.surfaceOpacityOverride ?? (tokens?.surfaceOpacity ?? 1.0),
      ),
      borderWidth: ExtConfig.borderWidth.clamp(
        prefs.borderWidthOverride ?? (tokens?.borderWidth ?? 0.0),
      ),
      shadowStrength: (tokens?.shadowStrength ?? 1.0).clamp(0.0, 2.0),
      shapeStyle:
          prefs.shapeStyleOverride ??
          (m?.shape.style ?? ThemeShapeStyle.squircle),
      radiusScale: ExtConfig.radiusScale.clamp(
        prefs.radiusScaleOverride ?? (m?.shape.radiusScale ?? 1.0),
      ),
      cardRadius: m?.shape.cardRadius,
      buttonRadius: m?.shape.buttonRadius,
      darkBackgroundImageBytes: m?.background.darkImage == null
          ? null
          : _activeImageBytes[YpmThemePackageLoader.normalizeArchivePath(
              m!.background.darkImage!,
            )],
      lightBackgroundImageBytes: m?.background.lightImage == null
          ? null
          : _activeImageBytes[YpmThemePackageLoader.normalizeArchivePath(
              m!.background.lightImage!,
            )],
      backgroundGradient: m?.background.gradientColors
          ?.map(Color.new)
          .toList(growable: false),
      lightBackgroundGradient: m?.background.lightGradientColors
          ?.map(Color.new)
          .toList(growable: false),
      gradientAngleDeg: m?.background.gradientAngleDeg ?? 135.0,
      noiseOpacity: ExtConfig.noiseOpacity.clamp(
        m?.background.noiseOpacity ?? 0.0,
      ),
      fontScale: ExtConfig.fontScale.clamp(
        prefs.fontScaleOverride ?? (m?.typography.fontScale ?? 1.0),
      ),
      letterSpacingOffset: m?.typography.letterSpacingOffset ?? 0.0,
      weightOffset: m?.typography.weightOffset ?? 0,
      iconTintMode: m?.icons.tintMode ?? ThemeIconTintMode.tint,
      iconScale: m?.icons.scale ?? 1.0,
      iconOverrides: {
        if (m != null)
          for (final e in m.icons.overrides.entries)
            if (_activeIconBytes[YpmThemePackageLoader.normalizeArchivePath(
                  e.value,
                )] !=
                null)
              e.key:
                  _activeIconBytes[YpmThemePackageLoader.normalizeArchivePath(
                    e.value,
                  )]!,
      },
      iconOverrideIsSvg: {
        if (m != null)
          for (final e in m.icons.overrides.entries)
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
        prefs.motionSpeedOverride ?? (m?.motion.speedScale ?? 1.0),
      ),
      motionCurve: m?.motion.curve ?? ThemeMotionCurve.spring,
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
