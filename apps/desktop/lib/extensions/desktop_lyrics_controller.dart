// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../cache/image_cache.dart';
import '../state.dart';
import '../theme.dart';

/// Bridges live lyric lines, playback progress, karaoke word sweep, cover art,
/// and Sonara theme tokens to the native Windows layered floating lyrics window
/// (`sonara/desktop_lyrics`).
///
/// Gracefully no-ops on macOS, Linux, and test environments where the native
/// channel is not registered.
class DesktopLyricsController extends ChangeNotifier {
  DesktopLyricsController(this.app);

  final AppState app;
  static const MethodChannel _channel = MethodChannel('sonara/desktop_lyrics');

  bool visible = false;
  bool locked = false;
  bool showTranslation = true;
  double fontSize = 28.0;

  /// Null means "follow active theme's style (defaulting to card)".
  ThemeDesktopLyricsStyle? userStyleOverride;

  /// Null means "follow active theme's opacity".
  double? userOpacityOverride;

  bool _attached = false;
  bool _disposed = false;
  String _lastPrimary = '';
  String _lastTranslation = '';
  String _lastSubtitle = '';
  bool _lastPlaying = false;
  double _lastSongProg = -1.0;
  double _lastKaraokeProg = -2.0;
  String _lastCoverKey = '';
  int _coverGen = 0;
  DateTime _lastPosPushAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastThemeRev = -1;
  bool _lastDark = true;

  bool get supported => Platform.isWindows;

  ThemeDesktopLyricsStyle get effectiveStyle =>
      userStyleOverride ??
      activeTheme.desktopLyricsTheme?.style ??
      ThemeDesktopLyricsStyle.card;

  double get effectiveOpacity =>
      (userOpacityOverride ??
              activeTheme.desktopLyricsTheme?.backgroundOpacity ??
              (activeTheme.isDefault ? 0.88 : activeTheme.glassOpacity))
          .clamp(0.35, 1.0);

  void attach() {
    if (_attached || _disposed || !supported) return;
    _attached = true;
    _channel.setMethodCallHandler(_onNativeCall);
    app.addListener(_onAppChanged);
    app.pos.addListener(_onPositionTick);
    app.themeEngine.addListener(_onThemeChanged);
    unawaited(_syncConfig());
  }

  Future<void> _onNativeCall(MethodCall call) async {
    if (_disposed) return;
    final args = call.arguments is Map ? call.arguments as Map : const {};
    switch (call.method) {
      case 'onStateChanged':
        final nextVis = args['visible'] == true;
        final nextLock = args['locked'] == true;
        final hasSavedStyle = args['hasSavedStyle'] == true;
        final styleStr = args['style'] as String?;
        final nextStyle = styleStr != null
            ? ThemeDesktopLyricsStyle.fromWire(styleStr)
            : null;
        var changed = false;
        if (nextVis != visible || nextLock != locked) {
          visible = nextVis;
          locked = nextLock;
          changed = true;
        }
        if (hasSavedStyle && nextStyle != null && nextStyle != effectiveStyle) {
          userStyleOverride = nextStyle;
          changed = true;
        }
        if (changed) notifyListeners();
        if (visible) {
          unawaited(_syncCoverIfNeeded());
          _pushCurrentLyrics(force: true);
        }
      case 'onAction':
        final action = args['action']?.toString() ?? '';
        switch (action) {
          case 'prev':
            app.prev();
          case 'togglePlay':
            app.togglePlay();
          case 'next':
            app.next();
          case 'toggleStyle':
            await toggleStyle();
        }
      case 'onSeek':
        final fracRaw = args['fraction'];
        final frac = fracRaw is num ? fracRaw.toDouble() : null;
        if (frac != null && frac.isFinite && app.hasQueue) {
          app.seek(frac.clamp(0.0, 1.0));
        }
    }
  }

  void _onAppChanged() {
    if (!visible) return;
    // Detect dark/light swatch or theme revision changes that bypass themeEngine.
    if (app.themeRevision != _lastThemeRev || P.dark != _lastDark) {
      unawaited(_syncConfig());
    }
    unawaited(_syncCoverIfNeeded());
    _pushCurrentLyrics();
  }

  void _onThemeChanged() {
    if (!visible) return;
    unawaited(_syncConfig());
    _pushCurrentLyrics(force: true);
  }

  void _onPositionTick() {
    if (!visible) return;
    final now = DateTime.now();
    // Throttle high-frequency position ticks to ~33fps; line changes bypass below.
    final idxChanged = _wouldLineChange();
    if (!idxChanged && now.difference(_lastPosPushAt).inMilliseconds < 30) {
      return;
    }
    _pushCurrentLyrics();
  }

  bool _wouldLineChange() {
    final idx = app.lyricIndex;
    final lines = app.lyricLines;
    String primary = app.track.title.isEmpty ? 'Sonara' : app.track.title;
    if (idx >= 0 && idx < lines.length && lines[idx].text.trim().isNotEmpty) {
      primary = lines[idx].text.trim();
    }
    return primary != _lastPrimary;
  }

  Future<void> toggleVisible() => setVisible(!visible);

  Future<void> setVisible(bool next) async {
    if (!supported) return;
    visible = next;
    notifyListeners();
    try {
      await _channel.invokeMethod<void>(next ? 'show' : 'hide');
      if (next) {
        await _syncConfig();
        unawaited(_syncCoverIfNeeded(force: true));
        _pushCurrentLyrics(force: true);
      }
    } catch (_) {}
  }

  Future<void> toggleLocked() => setLocked(!locked);

  Future<void> setLocked(bool next) async {
    if (!supported) return;
    locked = next;
    notifyListeners();
    try {
      await _channel.invokeMethod<void>('setLocked', {'locked': next});
    } catch (_) {}
  }

  Future<void> toggleStyle() => setStyle(
    effectiveStyle == ThemeDesktopLyricsStyle.card
        ? ThemeDesktopLyricsStyle.classic
        : ThemeDesktopLyricsStyle.card,
  );

  Future<void> setStyle(ThemeDesktopLyricsStyle next) async {
    userStyleOverride = next;
    notifyListeners();
    if (!supported) return;
    await _syncConfig();
    if (visible && next == ThemeDesktopLyricsStyle.card) {
      unawaited(_syncCoverIfNeeded(force: true));
    }
    _pushCurrentLyrics(force: true);
  }

  Future<void> setOpacity(double value) async {
    userOpacityOverride = value.clamp(0.35, 1.0);
    notifyListeners();
    await _syncConfig();
  }

  Future<void> setFontSize(double size) async {
    fontSize = size.clamp(16.0, 56.0);
    notifyListeners();
    await _syncConfig();
  }

  Future<void> setShowTranslation(bool show) async {
    showTranslation = show;
    notifyListeners();
    await _syncConfig();
    _pushCurrentLyrics(force: true);
  }

  Future<void> _syncConfig() async {
    if (!supported) return;
    _lastThemeRev = app.themeRevision;
    _lastDark = P.dark;
    final dl = activeTheme.desktopLyricsTheme;
    final baseBg = dl?.backgroundColor != null
        ? Color(dl!.backgroundColor!)
        : P.floating;
    final baseBorder = dl?.borderColor != null
        ? Color(dl!.borderColor!)
        : (P.border ?? P.line);
    final baseText = dl?.textColor != null
        ? Color(dl!.textColor!)
        : (activeTheme.lyricsTextColor ?? P.ink);
    final baseSecondary = dl?.secondaryTextColor != null
        ? Color(dl!.secondaryTextColor!)
        : (activeTheme.lyricsSecondaryTextColor ?? P.muted);
    final baseAccent = dl?.accentColor != null
        ? Color(dl!.accentColor!)
        : (activeTheme.lyricsAccentColor ?? accent);
    final baseProgress = dl?.progressColor != null
        ? Color(dl!.progressColor!)
        : baseAccent;
    final cornerR =
        (dl?.cornerRadius ??
                (activeTheme.isDefault ? 18.0 : activeTheme.radiusMd))
            .clamp(0.0, 36.0);
    final coverR =
        (dl?.coverRadius ??
                (activeTheme.isDefault ? 12.0 : activeTheme.coverRadius))
            .clamp(0.0, 28.0);
    final glow =
        dl?.glow ??
        (activeTheme.lyricHighlightStyle == ThemeLyricHighlight.glow);
    final fontFamily = dl?.fontFamily ?? activeTheme.lyricsFontFamily ?? '';

    try {
      await _channel.invokeMethod<void>('configure', {
        'style': effectiveStyle.name,
        'fontSize': fontSize,
        'showTranslation': showTranslation,
        'bgArgb': baseBg.toARGB32(),
        'bgOpacity': effectiveOpacity,
        'borderArgb': baseBorder.toARGB32(),
        'textArgb': baseText.toARGB32(),
        'secondaryArgb': baseSecondary.toARGB32(),
        'accentArgb': baseAccent.toARGB32(),
        'progressArgb': baseProgress.toARGB32(),
        'cornerRadius': cornerR,
        'coverRadius': coverR,
        'fontFamily': fontFamily,
        'glow': glow,
        'isDark': P.dark,
      });
    } catch (_) {}
  }

  Future<void> _syncCoverIfNeeded({bool force = false}) async {
    if (!supported ||
        !visible ||
        effectiveStyle != ThemeDesktopLyricsStyle.card) {
      return;
    }
    final coverKey = app.track.cover.trim();
    if (!force && coverKey == _lastCoverKey) return;
    _lastCoverKey = coverKey;
    final gen = ++_coverGen;
    if (coverKey.isEmpty) {
      unawaited(
        _channel
            .invokeMethod<void>('setCover', {'bytes': Uint8List(0)})
            .catchError((_) {}),
      );
      return;
    }
    try {
      Uint8List? bytes;
      final localFile = File(coverKey);
      if (localFile.existsSync()) {
        final len = localFile.lengthSync();
        if (len > 0 && len <= 4 * 1024 * 1024) {
          bytes = await localFile.readAsBytes();
        }
      } else if (coverKey.startsWith('http://') ||
          coverKey.startsWith('https://')) {
        bytes = await ImageDiskCache.instance.bytes(coverKey);
      }
      if (_disposed || gen != _coverGen) return;
      if (bytes != null && bytes.isNotEmpty) {
        await _channel.invokeMethod<void>('setCover', {'bytes': bytes});
      } else {
        await _channel.invokeMethod<void>('setCover', {'bytes': Uint8List(0)});
      }
    } catch (_) {
      // Missing cover keeps the native placeholder artwork cleanly.
    }
  }

  void _pushCurrentLyrics({bool force = false}) {
    if (!supported || !visible) return;
    final t = app.track;
    final subtitle = [
      if (t.title.trim().isNotEmpty) t.title.trim(),
      if (t.artist.trim().isNotEmpty) t.artist.trim(),
    ].join(' · ');
    String primary = t.title.trim().isEmpty ? 'Sonara' : t.title.trim();
    String translation = '';
    double karaokeProg = -1.0;

    final idx = app.lyricIndex;
    final lines = app.lyricLines;
    if (idx >= 0 && idx < lines.length) {
      final line = lines[idx];
      if (line.text.trim().isNotEmpty) {
        primary = line.text.trim();
      }
      if (showTranslation && line.trans.trim().isNotEmpty) {
        translation = line.trans.trim();
      }
      karaokeProg = app.karaokeProgressForLine(line);
    }

    final songProg = app.progress.clamp(0.0, 1.0);
    final progDelta = (songProg - _lastSongProg).abs();
    final kDelta = (karaokeProg - _lastKaraokeProg).abs();
    final kSignChanged = (karaokeProg < 0) != (_lastKaraokeProg < 0);

    if (!force &&
        primary == _lastPrimary &&
        translation == _lastTranslation &&
        subtitle == _lastSubtitle &&
        app.playing == _lastPlaying &&
        !kSignChanged &&
        kDelta < 0.008 &&
        progDelta < 0.002) {
      return;
    }

    _lastPrimary = primary;
    _lastTranslation = translation;
    _lastSubtitle = subtitle;
    _lastPlaying = app.playing;
    _lastSongProg = songProg;
    _lastKaraokeProg = karaokeProg;
    _lastPosPushAt = DateTime.now();

    unawaited(
      _channel
          .invokeMethod<void>('update', {
            'primary': primary,
            'translation': translation,
            'subtitle': subtitle,
            'playing': app.playing,
            'songProgress': songProg,
            'karaokeProgress': karaokeProg,
          })
          .catchError((_) {}),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    if (_attached) {
      app.removeListener(_onAppChanged);
      app.pos.removeListener(_onPositionTick);
      app.themeEngine.removeListener(_onThemeChanged);
      _channel.setMethodCallHandler(null);
    }
    super.dispose();
  }
}
