// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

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
    this.lyricsAlignOverride,
    this.lyricsFontSizeOverride,
    this.lyricsLineHeightOverride,
    this.inactiveLyricsBlurOverride,
    this.coverRadiusOverride,
    this.compactTrackListOverride,
    this.showSidebarOverride,
  });

  final String activeThemeId;
  final bool reducedBlurMode;
  final bool? dynamicPaletteOverride;
  final ThemeLyricsAlign? lyricsAlignOverride;
  final double? lyricsFontSizeOverride;
  final double? lyricsLineHeightOverride;
  final double? inactiveLyricsBlurOverride;
  final double? coverRadiusOverride;
  final bool? compactTrackListOverride;
  final bool? showSidebarOverride;

  ThemeEnginePrefs copyWith({
    String? activeThemeId,
    bool? reducedBlurMode,
    bool? dynamicPaletteOverride,
    bool clearDynamicPalette = false,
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
  }) => ThemeEnginePrefs(
    activeThemeId: activeThemeId ?? this.activeThemeId,
    reducedBlurMode: reducedBlurMode ?? this.reducedBlurMode,
    dynamicPaletteOverride: clearDynamicPalette
        ? null
        : (dynamicPaletteOverride ?? this.dynamicPaletteOverride),
    lyricsAlignOverride: clearLyricsAlign
        ? null
        : (lyricsAlignOverride ?? this.lyricsAlignOverride),
    lyricsFontSizeOverride: clearLyricsFontSize
        ? null
        : (lyricsFontSizeOverride ?? this.lyricsFontSizeOverride),
    lyricsLineHeightOverride: clearLyricsLineHeight
        ? null
        : (lyricsLineHeightOverride ?? this.lyricsLineHeightOverride),
    inactiveLyricsBlurOverride: clearInactiveLyricsBlur
        ? null
        : (inactiveLyricsBlurOverride ?? this.inactiveLyricsBlurOverride),
    coverRadiusOverride: clearCoverRadius
        ? null
        : (coverRadiusOverride ?? this.coverRadiusOverride),
    compactTrackListOverride: clearCompactTrackList
        ? null
        : (compactTrackListOverride ?? this.compactTrackListOverride),
    showSidebarOverride: clearShowSidebar
        ? null
        : (showSidebarOverride ?? this.showSidebarOverride),
  );

  Map<String, Object?> toJson() => {
    'activeThemeId': activeThemeId,
    'reducedBlurMode': reducedBlurMode,
    if (dynamicPaletteOverride != null)
      'dynamicPaletteOverride': dynamicPaletteOverride,
    if (lyricsAlignOverride != null)
      'lyricsAlignOverride': lyricsAlignOverride!.name,
    if (lyricsFontSizeOverride != null)
      'lyricsFontSizeOverride': lyricsFontSizeOverride,
    if (lyricsLineHeightOverride != null)
      'lyricsLineHeightOverride': lyricsLineHeightOverride,
    if (inactiveLyricsBlurOverride != null)
      'inactiveLyricsBlurOverride': inactiveLyricsBlurOverride,
    if (coverRadiusOverride != null)
      'coverRadiusOverride': coverRadiusOverride,
    if (compactTrackListOverride != null)
      'compactTrackListOverride': compactTrackListOverride,
    if (showSidebarOverride != null)
      'showSidebarOverride': showSidebarOverride,
  };

  factory ThemeEnginePrefs.fromJson(Map<String, Object?> json) =>
      ThemeEnginePrefs(
        activeThemeId: (json['activeThemeId'] as String?) ?? '',
        reducedBlurMode: (json['reducedBlurMode'] as bool?) ?? false,
        dynamicPaletteOverride: json['dynamicPaletteOverride'] as bool?,
        lyricsAlignOverride: json['lyricsAlignOverride'] is String
            ? ThemeLyricsAlign.fromWire(json['lyricsAlignOverride'] as String)
            : null,
        lyricsFontSizeOverride: (json['lyricsFontSizeOverride'] as num?)
            ?.toDouble(),
        lyricsLineHeightOverride: (json['lyricsLineHeightOverride'] as num?)
            ?.toDouble(),
        inactiveLyricsBlurOverride: (json['inactiveLyricsBlurOverride'] as num?)
            ?.toDouble(),
        coverRadiusOverride: (json['coverRadiusOverride'] as num?)?.toDouble(),
        compactTrackListOverride: json['compactTrackListOverride'] as bool?,
        showSidebarOverride: json['showSidebarOverride'] as bool?,
      );
}

/// Manages `.ypmtheme` package loading (in background Isolate), multi-weight
/// font registration via `FontLoader`, safe mode crash recovery, P0-P2 token
/// resolution, and dynamic cover-art palette caching.
class ThemeController extends ChangeNotifier {
  ThemeController(this.app);

  static const String builtinMinimalGlassAsset =
      'assets/themes/minimal_glass.ypmtheme';
  static const String builtinWarmPaperAsset =
      'assets/themes/warm_paper.ypmtheme';

  final AppState app;

  ThemeEnginePrefs prefs = const ThemeEnginePrefs();
  YpmThemeManifest? activeManifest;
  List<String> activeWarnings = const [];
  List<String> installedIds = const [];
  String statusMessage = '';
  bool safeModeTriggered = false;
  int revision = 0;

  final Set<String> _loadedFontFamilies = {};
  final Map<String, int> _dynamicAccentCache = {};
  bool _initialized = false;
  bool _disposed = false;

  Directory get _themesDir => Directory(p.join(AppState.supportDir(), 'themes'));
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
        statusMessage = '检测到上次主题应用异常，已自动进入安全模式并回退默认主题。';
        await _clearLock();
        prefs = const ThemeEnginePrefs();
        await _savePrefs();
        _applyActiveStyle();
        _bump();
        return;
      }

      prefs = await _loadPrefs();
      await _refreshInstalled();

      if (prefs.activeThemeId.isNotEmpty) {
        await applyThemeById(prefs.activeThemeId, persist: false);
      } else {
        _applyActiveStyle();
        _bump();
      }
    } catch (e) {
      statusMessage = '主题引擎初始化失败：$e';
      activeManifest = null;
      _applyActiveStyle();
      _bump();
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
  }) async {
    await _writeLock();
    try {
      final loaded = await _decodeInIsolate(zipBytes);
      await _registerFonts(loaded);
      activeManifest = loaded.manifest;
      activeWarnings = loaded.warnings;
      safeModeTriggered = false;
      _dynamicAccentCache.clear();

      if (saveToLibrary) {
        await _themesDir.create(recursive: true);
        await _themeFile(loaded.manifest.id).writeAsBytes(zipBytes);
        await _refreshInstalled();
      }
      if (persist) {
        prefs = prefs.copyWith(activeThemeId: loaded.manifest.id);
        await _savePrefs();
      }
      _applyActiveStyle();
      statusMessage = loaded.warnings.isEmpty
          ? '已应用主题：${loaded.manifest.name}'
          : '已应用主题：${loaded.manifest.name}（含 ${loaded.warnings.length} 条对比度提示）';
      _bump();

      WidgetsBinding.instance.addPostFrameCallback((_) {
        _clearLock();
      });
      return true;
    } catch (e) {
      await _clearLock();
      statusMessage = '主题加载失败：$e';
      _notify();
      return false;
    }
  }

  /// Applies a built-in preset (`''` = upstream default, or builtin theme ID).
  Future<bool> applyThemeById(String id, {bool persist = true}) async {
    if (id.isEmpty) {
      await resetToDefault();
      return true;
    }
    try {
      Uint8List? bytes;
      if (id == BuiltinThemes.minimalGlassId) {
        final bd = await rootBundle.load(builtinMinimalGlassAsset);
        bytes = bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
      } else if (id == BuiltinThemes.warmPaperId) {
        final bd = await rootBundle.load(builtinWarmPaperAsset);
        bytes = bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
      } else {
        final f = _themeFile(id);
        if (await f.exists()) {
          bytes = await f.readAsBytes();
        }
      }
      if (bytes == null) {
        statusMessage = '找不到主题包：$id';
        _notify();
        return false;
      }
      final isBuiltin =
          id == BuiltinThemes.minimalGlassId || id == BuiltinThemes.warmPaperId;
      return await applyPackageBytes(
        bytes,
        saveToLibrary: !isBuiltin,
        persist: persist,
      );
    } catch (e) {
      statusMessage = '应用主题失败：$e';
      _notify();
      return false;
    }
  }

  /// Opens a system file picker to import an external `.ypmtheme` ZIP package.
  Future<bool> importFromPicker() async {
    const group = XTypeGroup(
      label: 'YPM Theme Package',
      extensions: ['ypmtheme', 'zip'],
    );
    final file = await openFile(acceptedTypeGroups: const [group]);
    if (file == null) return false;
    final bytes = await file.readAsBytes();
    return applyPackageBytes(bytes, saveToLibrary: true, persist: true);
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
    await _clearLock();
    activeManifest = null;
    activeWarnings = const [];
    safeModeTriggered = false;
    _dynamicAccentCache.clear();
    prefs = ThemeEnginePrefs(reducedBlurMode: prefs.reducedBlurMode);
    await _savePrefs();
    _applyActiveStyle();
    statusMessage = '已恢复默认外观';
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

  /// Computes a cached dynamic accent color when P2 dynamic palette is enabled.
  Color? resolveDynamicAccent(Color? coverSeed, {required bool dark, required Color bg}) {
    final enabled =
        prefs.dynamicPaletteOverride ??
        activeManifest?.dynamicPalette.enabled ??
        false;
    if (!enabled || coverSeed == null || activeManifest == null) return null;
    final rule = activeManifest!.dynamicPalette;
    final cacheKey =
        '${activeManifest!.id}|$dark|${coverSeed.toARGB32()}|${bg.toARGB32()}|${rule.maxSaturation}|${rule.enforceMinContrast}';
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

  void _applyActiveStyle() {
    final m = activeManifest;
    final hasAnyOverride =
        prefs.lyricsAlignOverride != null ||
        prefs.lyricsFontSizeOverride != null ||
        prefs.lyricsLineHeightOverride != null ||
        prefs.inactiveLyricsBlurOverride != null ||
        prefs.coverRadiusOverride != null ||
        prefs.compactTrackListOverride != null ||
        prefs.showSidebarOverride != null ||
        prefs.reducedBlurMode ||
        prefs.dynamicPaletteOverride != null;

    if (m == null && !hasAnyOverride) {
      activeTheme = const ActiveThemeStyle();
      return;
    }

    final tokens = m?.primaryTokens;
    final np = m?.nowPlaying ?? const NowPlayingThemeConfig();
    final layout = m?.layout ?? const LayoutThemeConfig();

    final customPalette = tokens == null
        ? null
        : Palette(
            dark: tokens.dark,
            ground: Color(tokens.background),
            surface: Color(tokens.surface),
            raised: Color(tokens.raised),
            hover: Color(tokens.hover),
            line: Color(tokens.line),
            ink: Color(tokens.textPrimary),
            muted: Color(tokens.textSecondary),
            faint: Color(tokens.textFaint),
            thumb: tokens.dark ? const Color(0xFFF7F7F8) : const Color(0xFFFFFFFF),
            floating: Color(tokens.surface),
            tip: tokens.dark ? const Color(0xFF2E2E33) : const Color(0xFF1F1B16),
          );

    final align = prefs.lyricsAlignOverride ?? np.lyricsAlign;
    activeTheme = ActiveThemeStyle(
      isDefault: m == null && !hasAnyOverride,
      isLight: m?.prefersLight ?? false,
      themeId: m?.id ?? '',
      customPalette: customPalette,
      customAccent: tokens == null ? null : Color(tokens.accent),
      uiFontFamily: m?.uiFont?.family,
      lyricsFontFamily: m?.lyricsFont?.family,
      radiusMd: tokens?.radiusMd ?? 12.0,
      glassBlur: prefs.reducedBlurMode ? 0.0 : (tokens?.glassBlur ?? 0.0).clamp(0.0, 24.0),
      glassOpacity: (tokens?.glassOpacity ?? 1.0).clamp(0.15, 1.0),
      lyricsAlign: switch (align) {
        ThemeLyricsAlign.left => TextAlign.left,
        ThemeLyricsAlign.center => TextAlign.center,
        ThemeLyricsAlign.right => TextAlign.right,
      },
      lyricsFontSize: (prefs.lyricsFontSizeOverride ?? np.lyricsFontSize).clamp(18.0, 56.0),
      lyricsLineHeight: (prefs.lyricsLineHeightOverride ?? np.lyricsLineHeight).clamp(1.1, 2.4),
      translationScale: np.translationScale.clamp(0.4, 1.0),
      inactiveLyricsBlur: prefs.reducedBlurMode
          ? 0.0
          : (prefs.inactiveLyricsBlurOverride ?? np.inactiveLyricsBlur).clamp(0.0, 4.0),
      coverRadius: (prefs.coverRadiusOverride ?? np.coverRadius).clamp(0.0, 48.0),
      paletteMixStrength: np.paletteMixStrength.clamp(0.0, 1.0),
      compactTrackList:
          prefs.compactTrackListOverride ?? (layout.trackListDensity == ThemeListDensity.compact),
      showSidebar: prefs.showSidebarOverride ?? layout.showSidebar,
      reducedBlurMode: prefs.reducedBlurMode,
      dynamicPaletteEnabled:
          prefs.dynamicPaletteOverride ?? (m?.dynamicPalette.enabled ?? false),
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
