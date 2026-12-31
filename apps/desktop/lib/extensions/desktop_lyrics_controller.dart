// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../cache/image_cache.dart';
import '../data.dart';
import '../l10n/l10n.dart';
import '../music/lyric_clock.dart';
import '../state.dart';
import '../theme.dart';
import 'lyric_cues.dart';

typedef _OverlayFont = ({String family, String path, String name});

enum TrackBannerAnimation { pop, fade }

enum TrackBannerDirection { top, bottom, left, right }

/// Only the current Windows line needs animation buffers. Keep ordinary lists
/// here: the native method codec expects EncodableList, not typed arrays.
class _WindowsKaraokeLine {
  _WindowsKaraokeLine(this.track, this.line, this.simulate, String primary) {
    endMs = line.end > line.start
        ? line.end
        : (track.seconds > 0 ? track.seconds * 1000 : line.start + 4000);
    words = [
      for (final w in line.words)
        (startMs: w.start, endMs: w.end, text: w.text),
    ];
    units = words.isNotEmpty
        ? expandWordTimingsForDisplay(words, endMs)
        : buildSimulatedWordTimings(
            text: primary,
            lineStartMs: line.start,
            lineEndMs: endMs,
          );
    texts = [for (final u in units) u.text];
    fracs = List.filled(units.length, 0.0);
    lifts = List.filled(units.length, 0.0);
    glows = List.filled(units.length, 0.0);
  }

  final Track track;
  final LyricLine line;
  final bool simulate;
  late final int endMs;
  late final List<KaraokeWordTiming> words, units;
  late final List<String> texts;
  late final List<double> fracs, lifts, glows;

  bool matches(Track t, LyricLine next, bool simulate) {
    if (!identical(track, t) ||
        !identical(line, next) ||
        this.simulate != simulate ||
        words.length != next.words.length) {
      return false;
    }
    // The list can be edited in place even though the line's fields are final.
    for (var i = 0; i < words.length; i++) {
      final w = next.words[i];
      final saved = words[i];
      if (w.start != saved.startMs ||
          w.end != saved.endMs ||
          w.text != saved.text) {
        return false;
      }
    }
    return true;
  }

  double progressAt(int nowMs) => computeKaraokeLineProgress(
    currentMs: nowMs,
    lineStartMs: line.start,
    lineEndMs: endMs,
    words: words,
    simulateStandardLrc: simulate,
  );

  /// Compare the same quantized values as the old signature, without building
  /// strings. A changed bucket always sends a frame, so a skipped sample
  /// remains in exactly the same buckets as the last transmitted sample.
  bool sample(int nowMs, {required bool liftWords, required bool glowWords}) {
    var changed = false;
    for (var i = 0; i < units.length; i++) {
      final u = units[i];
      final frac = computeWordFillFraction(
        currentMs: nowMs,
        startMs: u.startMs,
        endMs: u.endMs,
      );
      final lift = computeAppleMusicLift(
        frac: frac,
        nowMs: nowMs,
        startMs: u.startMs,
        endMs: u.endMs,
        enabled: liftWords,
      );
      final glow = glowWords
          ? computeKaraokeWordGlow(
              frac: frac,
              durationMs: (u.endMs - u.startMs).clamp(1, 60000),
              nowMs: nowMs,
              endMs: u.endMs,
            )
          : 0.0;
      if (!changed &&
          ((fracs[i] * 100).round() != (frac * 100).round() ||
              (lifts[i] * 20).round() != (lift * 20).round() ||
              (glows[i] * 50).round() != (glow * 50).round())) {
        changed = true;
      }
      fracs[i] = frac;
      lifts[i] = lift;
      glows[i] = glow;
    }
    return changed;
  }
}

/// Bridges live lyric lines, cover art and theme tokens to the native
/// Windows layered window or macOS non-activating lyrics panel.
class DesktopLyricsController extends ChangeNotifier {
  DesktopLyricsController(this.app);

  final AppState app;
  static const MethodChannel _channel = MethodChannel('sonara/desktop_lyrics');

  // Menus and keyboard commands reflect the user's choice even when paused.
  bool visible = false;
  bool hideOnPause = false;
  bool _hiddenForPause = false;
  bool get _displaying => visible && !_hiddenForPause;
  bool locked = false;
  bool showTranslation = true;
  bool showCover = true;
  bool showProgress = true;
  bool boldFont = true;
  bool textStroke = true;
  double fontSize = 28.0;
  double widthScale = 1.0;
  double windowScale = 1.0;

  /// Horizontal text alignment in text-only (classic) mode: 'left', 'center', or 'right'.
  String textAlign = 'center';

  /// Floating album art and track details (Windows).
  bool trackBannerEnabled = false;
  double trackBannerDurationSec = 4.5;
  bool trackBannerAlwaysShow = false;
  bool trackBannerPositionLocked = true;
  TrackBannerAnimation trackBannerAnimation = TrackBannerAnimation.pop;
  TrackBannerDirection trackBannerDirection = TrackBannerDirection.right;
  bool trackBannerShowTitle = true;
  bool trackBannerShowArtist = true;
  static const defaultBannerAppearance = (
    coverRadius: 0.0,
    panelRadius: 7.0,
    panelOpacity: 0.20,
    shadowOpacity: 1.0,
  );
  var _bannerAppearance = defaultBannerAppearance;
  Timer? _bannerSaveTimer;
  double get trackBannerCoverRadius => _bannerAppearance.coverRadius;
  double get trackBannerPanelRadius => _bannerAppearance.panelRadius;
  double get trackBannerPanelOpacity => _bannerAppearance.panelOpacity;
  double get trackBannerShadowOpacity => _bannerAppearance.shadowOpacity;
  String _lastBannerTrackKey = '';
  String _lastBannerCoverKey = '';
  int _bannerCoverGen = 0;
  (int, bool)? _bannerTheme;

  _OverlayFont? _fontOverride;
  int _fontRequest = 0;
  int _configRevision = 0;

  String? get overlayFontFamily => _fontOverride?.family;
  String? get overlayFontName => _fontOverride?.name;
  bool get supportsFontOverride => Platform.isWindows;

  /// Null means "follow active theme's style (defaulting to card)".
  ThemeDesktopLyricsStyle? userStyleOverride;

  /// Null means "follow active theme's opacity".
  double? userOpacityOverride;

  /// Null means "follow active theme's glow setting".
  bool? glowOverride;

  /// When true, custom ARGB colors below override the active theme colors.
  bool customColorsEnabled = false;
  int? customActiveColor;
  int? customInactiveColor;
  int? customBgColor;

  bool _attached = false;
  bool _disposed = false;
  bool _prefsLoaded = false;
  String _lastPrimary = '';
  String _lastTranslation = '';
  String _lastSubtitle = '';
  bool _lastPlaying = false;
  double _lastSongProg = -1.0;
  double _lastKaraokeProg = -2.0;
  String _lastCoverKey = '';
  int _coverGen = 0;
  int _lastThemeRev = -1;
  bool _lastDark = true;
  bool _lastAppGlowEnabled = true;
  double _lastAppGlowRadius = 16.0;
  double _lastAppGlowIntensity = 0.70;
  bool _lastAppWordFloat = true;
  _WindowsKaraokeLine? _windowsLine;
  Track? _subtitleTrack;
  String _subtitle = '';
  Timer? _smoothTimer;
  final _clock = LyricClock();

  Locale? _lastLocale;
  DateTime _lastPosPushAt = DateTime.fromMillisecondsSinceEpoch(0);
  ({LyricLine? line, String text, bool simulate, int duration})? _lastTimeline;
  int? _lastPosition;
  bool? _lastRunning;

  bool get supported => Platform.isWindows || Platform.isMacOS;
  bool get supportsResize => Platform.isMacOS;
  bool get supportsTrackBanner => Platform.isWindows;

  ThemeDesktopLyricsStyle get effectiveStyle =>
      userStyleOverride ?? ThemeDesktopLyricsStyle.card;

  double get effectiveOpacity =>
      (userOpacityOverride ??
              (activeTheme.isDefault ? 0.88 : activeTheme.glassOpacity))
          .clamp(0.0, 1.0);

  bool get effectiveGlow => glowOverride ?? app.karaokeGlowEnabled;

  void _loadPrefs() {
    if (_prefsLoaded) return;
    _prefsLoaded = true;
    final raw = AppState.readExtPref('desktopLyrics');
    if (raw is! Map) return;
    hideOnPause = raw['hideOnPause'] == true;
    if (raw['showTranslation'] is bool) {
      showTranslation = raw['showTranslation'] as bool;
    }
    if (raw['showCover'] is bool) showCover = raw['showCover'] as bool;
    if (raw['showProgress'] is bool) {
      showProgress = raw['showProgress'] as bool;
    }
    if (raw['boldFont'] is bool) boldFont = raw['boldFont'] as bool;
    if (raw['textStroke'] is bool) textStroke = raw['textStroke'] as bool;
    if (raw['fontSize'] is num) {
      fontSize = (raw['fontSize'] as num).toDouble().clamp(16.0, 56.0);
    }
    if (raw['fontOverride'] case final Map font when supportsFontOverride) {
      final family = font['family'];
      final path = font['path'];
      final name = font['name'];
      if (family is String &&
          family.trim().isNotEmpty &&
          path is String &&
          (path.isEmpty ||
              (app.themeEngine.ownsOverlayFont(path) &&
                  File(path).existsSync()))) {
        _fontOverride = (
          family: family,
          path: path,
          name: name is String && name.isNotEmpty ? p.basename(name) : family,
        );
      }
    }
    if (raw['widthScale'] is num) {
      widthScale = (raw['widthScale'] as num).toDouble().clamp(0.75, 1.4);
    }
    if (raw['textAlign'] is String) {
      final a = raw['textAlign'] as String;
      if (a == 'left' || a == 'center' || a == 'right') textAlign = a;
    }
    if (raw['trackBannerEnabled'] is bool) {
      trackBannerEnabled = raw['trackBannerEnabled'] as bool;
    }
    if (raw['trackBannerDurationSec'] is num) {
      trackBannerDurationSec = (raw['trackBannerDurationSec'] as num)
          .toDouble()
          .clamp(1.5, 15.0);
    }
    if (raw['trackBannerAlwaysShow'] is bool) {
      trackBannerAlwaysShow = raw['trackBannerAlwaysShow'] as bool;
    }
    trackBannerPositionLocked = raw['trackBannerPositionLocked'] != false;
    trackBannerAnimation = TrackBannerAnimation.values.firstWhere(
      (a) => a.name == raw['trackBannerAnimation'],
      orElse: () => TrackBannerAnimation.pop,
    );
    trackBannerDirection = TrackBannerDirection.values.firstWhere(
      (d) => d.name == raw['trackBannerDirection'],
      orElse: () => TrackBannerDirection.right,
    );
    if (raw['trackBannerShowTitle'] is bool) {
      trackBannerShowTitle = raw['trackBannerShowTitle'] as bool;
    }
    if (raw['trackBannerShowArtist'] is bool) {
      trackBannerShowArtist = raw['trackBannerShowArtist'] as bool;
    }
    _applyBannerAppearance(
      coverRadius: raw['trackBannerCoverRadius'],
      panelRadius: raw['trackBannerPanelRadius'],
      panelOpacity: raw['trackBannerPanelOpacity'],
      shadowOpacity: raw['trackBannerShadowOpacity'],
    );
    if (supportsResize) windowScale = _scale(raw['windowScale']) ?? 1.0;
    if (raw['style'] is String) {
      userStyleOverride = ThemeDesktopLyricsStyle.fromWire(
        raw['style'] as String,
      );
    }
    if (raw['opacity'] is num) {
      userOpacityOverride = (raw['opacity'] as num).toDouble().clamp(0.0, 1.0);
    }
    if (raw['glow'] is bool) glowOverride = raw['glow'] as bool;
    if (raw['customColorsEnabled'] is bool) {
      customColorsEnabled = raw['customColorsEnabled'] as bool;
    }
    if (raw['customActiveColor'] is int) {
      customActiveColor = raw['customActiveColor'] as int;
    }
    if (raw['customInactiveColor'] is int) {
      customInactiveColor = raw['customInactiveColor'] as int;
    }
    if (raw['customBgColor'] is int) {
      customBgColor = raw['customBgColor'] as int;
    }
  }

  void _persistPrefs() {
    _bannerSaveTimer?.cancel();
    _bannerSaveTimer = null;
    AppState.saveExtPref('desktopLyrics', {
      'hideOnPause': hideOnPause,
      'showTranslation': showTranslation,
      'showCover': showCover,
      'showProgress': showProgress,
      'boldFont': boldFont,
      'textStroke': textStroke,
      'fontSize': fontSize,
      if (_fontOverride case final font?)
        'fontOverride': {
          'family': font.family,
          'path': font.path,
          'name': font.name,
        },
      'widthScale': widthScale,
      'textAlign': textAlign,
      'trackBannerEnabled': trackBannerEnabled,
      'trackBannerDurationSec': trackBannerDurationSec,
      'trackBannerAlwaysShow': trackBannerAlwaysShow,
      'trackBannerPositionLocked': trackBannerPositionLocked,
      'trackBannerAnimation': trackBannerAnimation.name,
      'trackBannerDirection': trackBannerDirection.name,
      'trackBannerShowTitle': trackBannerShowTitle,
      'trackBannerShowArtist': trackBannerShowArtist,
      'trackBannerCoverRadius': trackBannerCoverRadius,
      'trackBannerPanelRadius': trackBannerPanelRadius,
      'trackBannerPanelOpacity': trackBannerPanelOpacity,
      'trackBannerShadowOpacity': trackBannerShadowOpacity,
      if (supportsResize) 'windowScale': windowScale,
      if (userStyleOverride != null) 'style': userStyleOverride!.name,
      if (userOpacityOverride != null) 'opacity': userOpacityOverride,
      if (glowOverride != null) 'glow': glowOverride,
      'customColorsEnabled': customColorsEnabled,
      if (customActiveColor != null) 'customActiveColor': customActiveColor,
      if (customInactiveColor != null)
        'customInactiveColor': customInactiveColor,
      if (customBgColor != null) 'customBgColor': customBgColor,
    });
  }

  void attach() {
    if (_attached || _disposed) return;
    _loadPrefs();
    if (!supported) return;
    _attached = true;
    _channel.setMethodCallHandler(_onNativeCall);
    app.addListener(_onAppChanged);
    app.pos.addListener(_onPositionTick);
    app.themeEngine.addListener(_onThemeChanged);
    if (_fontOverride case final font?) {
      unawaited(_verifyRestoredFont(font, _fontRequest));
    }
    _lastBannerTrackKey = app.hasQueue ? app.track.key : '';
    unawaited(_syncPauseVisibility());
    unawaited(_syncConfig());
    if (supportsTrackBanner) {
      unawaited(_syncBannerConfig());
      if (trackBannerEnabled && trackBannerAlwaysShow && app.hasQueue) {
        unawaited(_triggerTrackBanner(preview: false));
      }
    }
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
        final opened = nextVis && !visible;
        var changed = false;
        if (nextVis != visible || nextLock != locked) {
          visible = nextVis;
          locked = nextLock;
          _syncAnchor();
          _syncSmoothTimer();
          changed = true;
        }
        if (hasSavedStyle && nextStyle != null && nextStyle != effectiveStyle) {
          userStyleOverride = nextStyle;
          _persistPrefs();
          changed = true;
        }
        if (changed) notifyListeners();
        if (opened) await _syncConfig();
        if (_displaying && (!Platform.isMacOS || opened)) {
          unawaited(_syncCoverIfNeeded(force: opened));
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
      case 'onResize':
        // The native panel has already applied the gesture. Do not send a
        // stale configure back while the next gesture is starting.
        if (supportsResize) _rememberScale(args['windowScale']);
      case 'onSeek':
        final fracRaw = args['fraction'];
        final frac = fracRaw is num ? fracRaw.toDouble() : null;
        if (frac != null && frac.isFinite && app.hasQueue) {
          app.seek(frac.clamp(0.0, 1.0));
        }
    }
  }

  void _onAppChanged() {
    if (supportsTrackBanner) {
      if (trackBannerEnabled && _bannerTheme != (app.themeRevision, P.dark)) {
        unawaited(_syncBannerConfig());
      }
      final currentKey = app.hasQueue ? app.track.key : '';
      if (currentKey != _lastBannerTrackKey) {
        _lastBannerTrackKey = currentKey;
        if (trackBannerEnabled && currentKey.isNotEmpty) {
          unawaited(_triggerTrackBanner(preview: false));
        } else if (currentKey.isEmpty && trackBannerEnabled) {
          unawaited(_hideTrackBanner());
        }
      }
    }
    if (_hiddenForPause != (hideOnPause && !app.playing)) {
      unawaited(_syncPauseVisibility());
      return;
    }
    if (!_displaying) {
      _stopSmoothTimer();
      return;
    }
    // Detect dark/light swatch, theme revision, or shared karaoke effect changes.
    final configChanged =
        app.themeRevision != _lastThemeRev ||
        P.dark != _lastDark ||
        _lastLocale != currentLocale ||
        app.karaokeGlowEnabled != _lastAppGlowEnabled ||
        (app.karaokeGlowRadius - _lastAppGlowRadius).abs() >= 0.05 ||
        (app.karaokeGlowIntensity - _lastAppGlowIntensity).abs() >= 0.005 ||
        app.karaokeWordFloat != _lastAppWordFloat;
    if (configChanged) unawaited(_syncConfig());
    _syncAnchor();
    _syncSmoothTimer();
    unawaited(_syncCoverIfNeeded());
    _pushCurrentLyrics(force: configChanged);
  }

  void _onThemeChanged() {
    if (supportsTrackBanner && trackBannerEnabled) {
      unawaited(_syncBannerConfig());
    }
    if (!_displaying) return;
    unawaited(_syncConfig());
    _pushCurrentLyrics(force: true);
  }

  void _onPositionTick() {
    if (!_displaying) {
      _stopSmoothTimer();
      return;
    }
    if (Platform.isMacOS) {
      // AppKit interpolates locally. Only send position and timing changes.
      if (app.lyricClockRunning &&
          !_needsImmediateUpdate() &&
          DateTime.now().difference(_lastPosPushAt).inMilliseconds < 30) {
        return;
      }
      _pushCurrentLyrics();
      return;
    }
    _syncAnchor();
    final lineChanged = _needsImmediateUpdate();
    if (lineChanged) {
      _pushCurrentLyrics();
    }
    _syncSmoothTimer();
    if (!lineChanged && _smoothTimer == null) {
      _pushCurrentLyrics();
    }
  }

  void _syncAnchor() =>
      _clock.sync(app.effectiveLyricPositionMs, playing: app.playing);

  void _syncSmoothTimer() {
    if (!Platform.isWindows ||
        !_displaying ||
        !app.playing ||
        _disposed ||
        _clock.stalled) {
      _stopSmoothTimer();
      return;
    }
    final activeWindow = _activeKaraokeWindowMs(_currentLine);
    if (activeWindow == null) {
      // Plain LRC line or no lyric line: 0 Hz timer; push strictly on line/track/style change.
      _stopSmoothTimer();
      return;
    }
    final nowMs = _clock.positionMs;
    final inSungWindow =
        nowMs >= activeWindow.startMs - 150 &&
        nowMs <= activeWindow.endMs + 480;
    if (!inSungWindow) {
      // Interlude gap outside active sung window: 0 Hz timer.
      _stopSmoothTimer();
      return;
    }
    _smoothTimer ??= Timer.periodic(const Duration(milliseconds: 20), (_) {
      if (_disposed || !_displaying || !app.playing) {
        _stopSmoothTimer();
        return;
      }
      final line = _currentLine;
      final w = _activeKaraokeWindowMs(line);
      final posMs = _clock.positionMs;
      _pushCurrentLyrics(overrideNowMs: posMs, activeLine: line);
      if (_clock.stalled ||
          w == null ||
          posMs < w.startMs - 150 ||
          posMs > w.endMs + 480) {
        _stopSmoothTimer();
      }
    });
  }

  LyricLine? get _currentLine {
    // Blank timestamps end singing, but the overlay holds the last line.
    // Resolve from the current track on every seek, including backwards.
    final idx = app.lyricAnchorIndex;
    final lines = app.lyricLines;
    return idx >= 0 && idx < lines.length ? lines[idx] : null;
  }

  /// Returns the active karaoke sung time window `(startMs, endMs)`, or `null`
  /// when the current line is plain LRC / translation-only (needs 0 Hz timer).
  ({int startMs, int endMs})? _activeKaraokeWindowMs(LyricLine? line) {
    if (line == null) return null;
    final transOnly =
        app.lyricMode == LyricMode.trans && line.trans.trim().isNotEmpty;
    if (transOnly || line.start < 0 || line.start >= (1 << 30)) return null;
    final useWords = line.hasWordTimings;
    final useSim = !useWords && app.simulateKaraokeLrc;
    if (!useWords && !useSim) return null;
    final fallbackEnd = line.end > line.start
        ? line.end
        : (app.track.seconds > 0
              ? app.track.seconds * 1000
              : line.start + 4000);
    if (useWords) {
      final first = line.words.first.start;
      final last = line.words.last.end > first
          ? line.words.last.end
          : fallbackEnd;
      return (startMs: first, endMs: last);
    }
    return (startMs: line.start, endMs: fallbackEnd);
  }

  void _stopSmoothTimer() {
    _smoothTimer?.cancel();
    _smoothTimer = null;
  }

  bool _needsImmediateUpdate() {
    final current = _currentLine;
    if (Platform.isMacOS) {
      final delta = app.effectiveLyricPositionMs - (_lastPosition ?? 0);
      return current != _lastTimeline?.line ||
          _lastRunning != app.lyricClockRunning ||
          delta < 0 ||
          delta > 250;
    }
    String primary = app.track.title.isEmpty ? 'Sonara' : app.track.title;
    if (current != null && current.text.trim().isNotEmpty) {
      primary = current.text.trim();
    }
    return primary != _lastPrimary;
  }

  Future<void> toggleVisible() => setVisible(!visible);

  Future<void> setHideOnPause(bool value) async {
    if (hideOnPause == value) return;
    hideOnPause = value;
    _persistPrefs();
    notifyListeners();
    await _syncPauseVisibility();
  }

  Future<void> _syncPauseVisibility() async {
    final hide = hideOnPause && !app.playing;
    if (_disposed || !supported || _hiddenForPause == hide) return;
    _hiddenForPause = hide;
    if (hide) {
      _stopSmoothTimer();
      ++_coverGen;
    } else if (visible) {
      // Queue the current track before revealing the window after a seek
      // or a track change. The method channel preserves message order.
      _syncAnchor();
      _syncSmoothTimer();
      unawaited(_syncConfig());
      unawaited(_syncCoverIfNeeded(force: true));
      _pushCurrentLyrics(force: true);
    }
    await _channel
        .invokeMethod<void>('setHiddenForPause', hide)
        .catchError((_) {});
  }

  Future<void> setVisible(bool next) async {
    if (!supported) return;
    visible = next;
    _syncAnchor();
    _syncSmoothTimer();
    notifyListeners();
    try {
      await _channel.invokeMethod<void>(next ? 'show' : 'hide');
      if (next && _displaying) {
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

  Future<void> _updatePref(
    void Function() apply, {
    bool syncLyrics = false,
    bool syncCover = false,
  }) async {
    apply();
    _persistPrefs();
    notifyListeners();
    if (!supported) return;
    await _syncConfig();
    if (syncCover &&
        _displaying &&
        effectiveStyle == ThemeDesktopLyricsStyle.card) {
      unawaited(_syncCoverIfNeeded(force: true));
    }
    if (syncLyrics) _pushCurrentLyrics(force: true);
  }

  Future<void> toggleStyle() => setStyle(
    effectiveStyle == ThemeDesktopLyricsStyle.card
        ? ThemeDesktopLyricsStyle.classic
        : ThemeDesktopLyricsStyle.card,
  );

  Future<void> setStyle(ThemeDesktopLyricsStyle next) => _updatePref(
    () => userStyleOverride = next,
    syncLyrics: true,
    syncCover: next == ThemeDesktopLyricsStyle.card,
  );

  Future<void> setOpacity(double value) =>
      _updatePref(() => userOpacityOverride = value.clamp(0.0, 1.0));

  Future<void> setTextAlign(String align) {
    final normalized = switch (align) {
      'left' => 'left',
      'right' => 'right',
      _ => 'center',
    };
    if (normalized == textAlign) return Future.value();
    return _updatePref(() => textAlign = normalized);
  }

  Future<void> setTrackBannerEnabled(bool enabled) async {
    if (!supportsTrackBanner || _disposed) return;
    trackBannerEnabled = enabled;
    _persistPrefs();
    notifyListeners();
    await _syncBannerConfig();
    if (!enabled) {
      await _hideTrackBanner();
    } else if (trackBannerAlwaysShow && app.hasQueue) {
      _lastBannerTrackKey = app.track.key;
      await _triggerTrackBanner(preview: false);
    } else {
      _lastBannerTrackKey = app.hasQueue ? app.track.key : '';
    }
  }

  Future<void> setTrackBannerDurationSec(double sec) async {
    if (!supportsTrackBanner || _disposed) return;
    trackBannerDurationSec = sec.clamp(1.5, 15.0);
    _persistPrefs();
    notifyListeners();
    await _syncBannerConfig();
  }

  Future<void> setTrackBannerAlwaysShow(bool always) async {
    if (!supportsTrackBanner || _disposed) return;
    trackBannerAlwaysShow = always;
    _persistPrefs();
    notifyListeners();
    await _syncBannerConfig();
    if (trackBannerEnabled && always && app.hasQueue) {
      await _triggerTrackBanner(preview: false);
    }
  }

  Future<void> setTrackBannerPositionLocked(bool locked) async {
    if (!supportsTrackBanner ||
        _disposed ||
        trackBannerPositionLocked == locked) {
      return;
    }
    trackBannerPositionLocked = locked;
    _persistPrefs();
    notifyListeners();
    await _syncBannerConfig();
    if (!locked && !trackBannerPositionLocked) {
      await _triggerTrackBanner(preview: true);
    }
  }

  Future<void> resetTrackBannerPosition() async {
    if (!supportsTrackBanner || _disposed) return;
    await _channel.invokeMethod<void>('resetBannerPosition').catchError((_) {});
    await previewTrackBanner();
  }

  Future<void> setTrackBannerMotion({
    TrackBannerAnimation? animation,
    TrackBannerDirection? direction,
  }) async {
    if (!supportsTrackBanner || _disposed) return;
    final nextAnimation = animation ?? trackBannerAnimation;
    final nextDirection = direction ?? trackBannerDirection;
    if (nextAnimation == trackBannerAnimation &&
        nextDirection == trackBannerDirection) {
      return;
    }
    trackBannerAnimation = nextAnimation;
    trackBannerDirection = nextDirection;
    _persistPrefs();
    notifyListeners();
    await previewTrackBanner();
  }

  Future<void> setTrackBannerShowTitle(bool show) async {
    if (!supportsTrackBanner || _disposed) return;
    trackBannerShowTitle = show;
    _persistPrefs();
    notifyListeners();
    await _syncBannerConfig();
  }

  Future<void> setTrackBannerShowArtist(bool show) async {
    if (!supportsTrackBanner || _disposed) return;
    trackBannerShowArtist = show;
    _persistPrefs();
    notifyListeners();
    await _syncBannerConfig();
  }

  bool _applyBannerAppearance({
    Object? coverRadius,
    Object? panelRadius,
    Object? panelOpacity,
    Object? shadowOpacity,
  }) {
    double read(Object? value, double current, double max) =>
        value is num && value.isFinite
        ? value.toDouble().clamp(0.0, max)
        : current;

    final next = (
      coverRadius: read(coverRadius, trackBannerCoverRadius, 47),
      panelRadius: read(panelRadius, trackBannerPanelRadius, 42),
      panelOpacity: read(panelOpacity, trackBannerPanelOpacity, 1),
      shadowOpacity: read(shadowOpacity, trackBannerShadowOpacity, 1),
    );
    if (_bannerAppearance == next) return false;
    _bannerAppearance = next;
    return true;
  }

  Future<void> setTrackBannerAppearance({
    double? coverRadius,
    double? panelRadius,
    double? panelOpacity,
    double? shadowOpacity,
  }) async {
    if (!supportsTrackBanner || _disposed) return;
    final changed = _applyBannerAppearance(
      coverRadius: coverRadius,
      panelRadius: panelRadius,
      panelOpacity: panelOpacity,
      shadowOpacity: shadowOpacity,
    );
    if (!changed) return;
    // Update the overlay immediately, but avoid synchronous disk writes on
    // every pointer event while dragging a slider.
    if (_bannerAppearance == defaultBannerAppearance) {
      _persistPrefs();
    } else {
      _bannerSaveTimer?.cancel();
      _bannerSaveTimer = Timer(
        const Duration(milliseconds: 160),
        _persistPrefs,
      );
    }
    notifyListeners();
    await _syncBannerConfig();
  }

  Future<void> resetTrackBannerAppearance() => setTrackBannerAppearance(
    coverRadius: defaultBannerAppearance.coverRadius,
    panelRadius: defaultBannerAppearance.panelRadius,
    panelOpacity: defaultBannerAppearance.panelOpacity,
    shadowOpacity: defaultBannerAppearance.shadowOpacity,
  );

  Future<void> previewTrackBanner() async {
    if (!supportsTrackBanner || _disposed) return;
    await _syncBannerConfig();
    await _triggerTrackBanner(preview: true);
  }

  Future<void> _syncBannerConfig() async {
    if (!supportsTrackBanner || _disposed) return;
    // The banner can be running while the lyrics window is hidden.
    _bannerTheme = (app.themeRevision, P.dark);
    final themeBg = P.floating;
    final themeAccent = accent;
    final baseBg = customColorsEnabled && customBgColor != null
        ? Color(customBgColor!)
        : themeBg;
    final baseAccent = customColorsEnabled && customActiveColor != null
        ? Color(customActiveColor!)
        : themeAccent;
    final selected = _fontOverride;
    final font = selected == null
        ? app.themeEngine.desktopLyricsFont(cjk: false)
        : (family: selected.family, path: selected.path);
    final cjkFont = selected == null
        ? app.themeEngine.desktopLyricsFont(cjk: true)
        : font;
    try {
      await _channel.invokeMethod<void>('configureBanner', {
        'enabled': trackBannerEnabled,
        'alwaysShow': trackBannerAlwaysShow,
        'showTitle': trackBannerShowTitle,
        'showArtist': trackBannerShowArtist,
        'coverRadius': trackBannerCoverRadius,
        'panelRadius': trackBannerPanelRadius,
        'panelOpacity': trackBannerPanelOpacity,
        'shadowOpacity': trackBannerShadowOpacity,
        'positionLocked': trackBannerPositionLocked,
        'animation': trackBannerAnimation.name,
        'direction': trackBannerDirection.name,
        'durationSec': trackBannerDurationSec,
        'bgArgb': baseBg.toARGB32(),
        'accentArgb': baseAccent.toARGB32(),
        'isDark': P.dark,
        'fontFamily': font.family,
        'fontPath': font.path,
        'cjkFontFamily': cjkFont.family,
        'cjkFontPath': cjkFont.path,
      });
    } catch (_) {}
  }

  Future<void> _hideTrackBanner() async {
    ++_bannerCoverGen;
    _lastBannerCoverKey = '';
    await _channel.invokeMethod<void>('hideBanner').catchError((_) {});
  }

  Future<void> _triggerTrackBanner({required bool preview}) async {
    if (!supportsTrackBanner || _disposed) return;
    final hasTrack = app.hasQueue;
    final title = hasTrack && app.track.title.trim().isNotEmpty
        ? app.track.title.trim()
        : 'Horizon Pulse';
    final artist = hasTrack && app.track.artist.trim().isNotEmpty
        ? app.track.artist.trim()
        : 'Sonara Radio';
    final coverKey = hasTrack ? app.track.cover.trim() : '';
    final clearCover = coverKey.isEmpty || coverKey != _lastBannerCoverKey;
    final gen = ++_bannerCoverGen;
    if (clearCover) _lastBannerCoverKey = '';
    // Show the new title and discard stale artwork in one native frame.
    // A slow download must never delay a track change or replay an old title.
    try {
      await _channel.invokeMethod<void>('triggerBanner', {
        'title': title,
        'artist': artist,
        'preview': preview,
        'clearCover': clearCover,
      });
      if (_disposed ||
          gen != _bannerCoverGen ||
          coverKey.isEmpty ||
          (!clearCover && !preview)) {
        return;
      }
      Uint8List? bytes;
      final localFile = coverKey.startsWith('file://')
          ? File.fromUri(Uri.parse(coverKey))
          : File(coverKey);
      if (await localFile.exists()) {
        final len = await localFile.length();
        if (len > 0 && len <= 4 * 1024 * 1024) {
          bytes = await localFile.readAsBytes();
        }
      } else if (coverKey.startsWith('http://') ||
          coverKey.startsWith('https://')) {
        bytes = await ImageDiskCache.instance.bytes(coverKey);
      }
      if (_disposed ||
          gen != _bannerCoverGen ||
          bytes == null ||
          bytes.isEmpty ||
          bytes.length > 4 * 1024 * 1024) {
        return;
      }
      await _channel.invokeMethod<void>('setBannerCover', {'bytes': bytes});
      if (gen == _bannerCoverGen) _lastBannerCoverKey = coverKey;
    } catch (_) {}
  }

  /// Enumerate installed system/user font families reported by DirectWrite.
  Future<List<String>> installedOverlayFonts() async {
    if (!supportsFontOverride) return const [];
    try {
      final names = await _channel.invokeListMethod<String>(
        'installedFontFamilies',
      );
      if (names != null) {
        return names.where((n) => n.trim().isNotEmpty).toList();
      }
    } on MissingPluginException {
      // Older runners have no full-enumeration probe.
    } on PlatformException {
      return const [];
    }
    return const [];
  }

  /// Query only when opening the menu. Flutter can silently substitute a
  /// fallback for an absent preset, but the overlay is rendered by GDI+.
  Future<List<SystemFontPreset>> availableOverlayFonts() async {
    final presets = ExtConfig.systemFonts.where((f) => f.family != null);
    try {
      final names = await _channel.invokeListMethod<String>(
        'availableFontFamilies',
        [for (final f in presets) f.family!],
      );
      if (names != null) {
        return [
          for (final f in presets)
            if (names.contains(f.family)) f,
        ];
      }
    } on MissingPluginException {
      // Older runners have no font capability probe.
    } on PlatformException {
      return const [];
    }
    return presets.toList();
  }

  // A missing native method is inconclusive. Keep existing preferences in
  // that case, but require a positive result before importing a new file.
  Future<bool?> _canUseFont(_OverlayFont font) async {
    try {
      if (font.path.isNotEmpty) {
        return await _channel.invokeMethod<bool>('canLoadFontFile', font.path);
      }
      final available = await _channel.invokeListMethod<String>(
        'availableFontFamilies',
        [font.family],
      );
      return available?.contains(font.family);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<void> _verifyRestoredFont(_OverlayFont font, int request) async {
    final available = await _canUseFont(font);
    if (_disposed || request != _fontRequest || available != false) return;
    await setOverlayFont();
  }

  /// A single explicit overlay face covers both native text lanes. Otherwise
  /// the separate lyric primary and CJK preferences continue to drive them.
  Future<bool> setOverlayFont({String? family, String? filePath}) async {
    if (_disposed || !supportsFontOverride) return false;
    final request = ++_fontRequest;
    final engine = app.themeEngine;
    _OverlayFont? next;
    if (filePath != null) {
      try {
        final loaded = await engine.importOverlayFont(filePath);
        if (loaded == null) return false;
        next = (
          family: loaded.family,
          path: loaded.path,
          name: p.basename(filePath),
        );
        if (await _canUseFont(next) != true ||
            _disposed ||
            request != _fontRequest) {
          await engine.discardOverlayFont(loaded.path);
          return false;
        }
      } on FileSystemException {
        return false;
      }
    } else if (family != null && family.trim().isNotEmpty) {
      next = (family: family.trim(), path: '', name: family.trim());
    }
    // Do not persist a selection or release the working file before the
    // native window has accepted its new configuration.
    final revision = _configRevision + 1;
    final applied = await _sendConfig(next);
    if (!applied || _disposed || request != _fontRequest) {
      // Never undo a newer change that is already in the native message queue.
      if (!_disposed && _configRevision == revision) await _syncConfig();
      if (next != null && next.path.isNotEmpty) {
        await engine.discardOverlayFont(next.path);
      }
      return false;
    }
    final previous = _fontOverride;
    _fontOverride = next;
    // A concurrent style/theme update may have sent the previous font.
    if (_configRevision != revision) unawaited(_syncConfig());
    if (supportsTrackBanner && trackBannerEnabled) {
      unawaited(_syncBannerConfig());
    }
    _persistPrefs();
    notifyListeners();
    _pushCurrentLyrics(force: true);
    if (previous != null &&
        previous.path.isNotEmpty &&
        previous.path != next?.path) {
      await engine.discardOverlayFont(previous.path);
    }
    return true;
  }

  Future<void> setFontSize(double size) =>
      _updatePref(() => fontSize = size.clamp(16.0, 56.0));

  Future<void> setShowTranslation(bool show) =>
      _updatePref(() => showTranslation = show, syncLyrics: true);

  Future<void> setShowCover(bool show) =>
      _updatePref(() => showCover = show, syncCover: show);

  Future<void> setShowProgress(bool show) =>
      _updatePref(() => showProgress = show, syncLyrics: show);

  Future<void> setBoldFont(bool bold) => _updatePref(() => boldFont = bold);

  Future<void> setTextStroke(bool stroke) =>
      _updatePref(() => textStroke = stroke);

  Future<void> setGlow(bool? glow) => _updatePref(() => glowOverride = glow);

  static double? _scale(Object? value) => value is num && value.isFinite
      ? value.toDouble().clamp(0.75, 1.75)
      : null;

  bool _rememberScale(Object? value) {
    final next = _scale(value);
    if (next == null || next == windowScale) return false;
    windowScale = next;
    _persistPrefs();
    notifyListeners();
    return true;
  }

  Future<void> setWindowScale(double value) async {
    if (supportsResize && _rememberScale(value)) await _syncConfig();
  }

  Future<void> setWidthScale(double scale) =>
      _updatePref(() => widthScale = scale.clamp(0.75, 1.4));

  Future<void> setCustomColorsEnabled(bool enabled) =>
      _updatePref(() => customColorsEnabled = enabled);

  Future<void> setCustomActiveColor(int? argb) => _updatePref(() {
    customActiveColor = argb;
    customColorsEnabled = true;
  });

  Future<void> setCustomInactiveColor(int? argb) => _updatePref(() {
    customInactiveColor = argb;
    customColorsEnabled = true;
  });

  Future<void> setCustomBgColor(int? argb) => _updatePref(() {
    customBgColor = argb;
    customColorsEnabled = true;
  });

  Future<void> resetThemeOverrides() async {
    ++_fontRequest;
    final previous = _fontOverride;
    await _updatePref(() {
      _fontOverride = null;
      userStyleOverride = null;
      textAlign = 'center';
      userOpacityOverride = null;
      glowOverride = null;
      customColorsEnabled = false;
      customActiveColor = null;
      customInactiveColor = null;
      customBgColor = null;
    });
    if (previous != null && previous.path.isNotEmpty) {
      await app.themeEngine.discardOverlayFont(previous.path);
    }
  }

  Future<void> _syncConfig() async {
    await _sendConfig(_fontOverride);
  }

  Future<bool> _sendConfig(_OverlayFont? selected) async {
    if (!supported || _disposed) return false;
    ++_configRevision;
    _lastThemeRev = app.themeRevision;
    _lastDark = P.dark;
    _lastAppGlowEnabled = app.karaokeGlowEnabled;
    _lastAppGlowRadius = app.karaokeGlowRadius;
    _lastAppGlowIntensity = app.karaokeGlowIntensity;
    _lastAppWordFloat = app.karaokeWordFloat;
    _lastLocale = currentLocale;
    final strings = ExtStrings.of(currentLocale.languageCode);
    final themeBg = P.floating;
    final themeBorder = P.border ?? P.line;
    final themeText = P.ink;
    final themeSecondary = P.muted;
    final themeAccent = accent;
    final themeProgress = themeAccent;

    final baseBg = customColorsEnabled && customBgColor != null
        ? Color(customBgColor!)
        : themeBg;
    final baseAccent = customColorsEnabled && customActiveColor != null
        ? Color(customActiveColor!)
        : themeAccent;
    final baseProgress = customColorsEnabled && customActiveColor != null
        ? Color(customActiveColor!)
        : themeProgress;
    final inactiveArgb = customColorsEnabled && customInactiveColor != null
        ? customInactiveColor!
        : 0;

    final cornerR = (activeTheme.isDefault ? 18.0 : activeTheme.radiusMd).clamp(
      0.0,
      36.0,
    );
    final coverR = (activeTheme.isDefault ? 12.0 : activeTheme.coverRadius)
        .clamp(0.0, 28.0);
    final font = selected == null
        ? app.themeEngine.desktopLyricsFont(cjk: false)
        : (family: selected.family, path: selected.path);
    final cjkFont = selected == null
        ? app.themeEngine.desktopLyricsFont(cjk: true)
        : font;

    try {
      await _channel.invokeMethod<void>('configure', {
        'style': effectiveStyle.name,
        'textAlign': textAlign,
        'fontSize': fontSize,
        'showTranslation': showTranslation,
        'showCover': showCover,
        'showProgress': showProgress,
        'boldFont': boldFont,
        'textStroke': textStroke,
        'widthScale': widthScale,
        if (supportsResize) 'windowScale': windowScale,
        'bgArgb': baseBg.toARGB32(),
        'bgOpacity': effectiveOpacity,
        'borderArgb': themeBorder.toARGB32(),
        'textArgb': themeText.toARGB32(),
        'inactiveArgb': inactiveArgb,
        'secondaryArgb': themeSecondary.toARGB32(),
        'accentArgb': baseAccent.toARGB32(),
        if (Platform.isMacOS)
          'activeArgb':
              (customColorsEnabled && customActiveColor != null ||
                          activeTheme.lyricHighlightStyle ==
                              ThemeLyricHighlight.accent
                      ? baseAccent
                      : themeText)
                  .toARGB32(),
        'progressArgb': baseProgress.toARGB32(),
        'cornerRadius': cornerR,
        'coverRadius': coverR,
        'fontFamily': font.family,
        'fontPath': font.path,
        'cjkFontFamily': cjkFont.family,
        'cjkFontPath': cjkFont.path,
        'glow': effectiveGlow,
        'glowRadius': app.karaokeGlowRadius,
        'glowIntensity': app.karaokeGlowIntensity,
        'wordFloat': app.karaokeWordFloat,
        'isDark': P.dark,
        if (Platform.isMacOS)
          'labels': {
            'title': strings.desktopLyricsTitle,
            'show': strings.desktopLyricsShow,
            'prev': strings.commandPrevTrack,
            'play': strings.connectPlayLabel,
            'pause': strings.connectPauseLabel,
            'next': strings.commandNextTrack,
            'toggleStyle': strings.desktopLyricsStyle,
            'card': strings.desktopLyricsStyleCard,
            'classic': strings.desktopLyricsStyleClassic,
            'lock': strings.desktopLyricsLock,
            'unlock': strings.desktopLyricsUnlock,
            'hide': strings.desktopLyricsHide,
            'progress': strings.desktopLyricsShowProgress,
            'size': L.desktopLyricsScale,
            'sizeHint': L.desktopLyricsScaleHint,
          },
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _syncCoverIfNeeded({bool force = false}) async {
    if (!supported ||
        !_displaying ||
        !showCover ||
        effectiveStyle != ThemeDesktopLyricsStyle.card) {
      return;
    }
    final coverKey = app.track.cover.trim();
    if (!force && coverKey == _lastCoverKey) return;
    final clearPrevious =
        Platform.isMacOS &&
        _lastCoverKey.isNotEmpty &&
        coverKey != _lastCoverKey;
    _lastCoverKey = coverKey;
    final gen = ++_coverGen;
    // Never leave the previous album visible during a cache miss or failed load.
    if (coverKey.isEmpty || clearPrevious) {
      unawaited(
        _channel
            .invokeMethod<void>('setCover', {'bytes': Uint8List(0)})
            .catchError((_) {}),
      );
      if (coverKey.isEmpty) return;
    }
    try {
      Uint8List? bytes;
      final localFile = coverKey.startsWith('file://')
          ? File.fromUri(Uri.parse(coverKey))
          : File(coverKey);
      if (await localFile.exists()) {
        final len = await localFile.length();
        if (len > 0 && len <= 4 * 1024 * 1024) {
          bytes = await localFile.readAsBytes();
        }
      } else if (coverKey.startsWith('http://') ||
          coverKey.startsWith('https://')) {
        bytes = await ImageDiskCache.instance.bytes(coverKey);
      }
      if (_disposed || gen != _coverGen || !_displaying || !showCover) return;
      if (bytes != null && bytes.isNotEmpty) {
        await _channel.invokeMethod<void>('setCover', {'bytes': bytes});
      } else {
        await _channel.invokeMethod<void>('setCover', {'bytes': Uint8List(0)});
      }
    } catch (_) {
      if (_disposed || gen != _coverGen || !_displaying) return;
      await _channel
          .invokeMethod<void>('setCover', {'bytes': Uint8List(0)})
          .catchError((_) {});
    }
  }

  void _pushCurrentLyrics({
    bool force = false,
    int? overrideNowMs,
    LyricLine? activeLine,
  }) {
    if (!supported || !_displaying) return;
    final t = app.track;
    if (!identical(t, _subtitleTrack)) {
      _subtitleTrack = t;
      _subtitle = [
        if (t.title.trim().isNotEmpty) t.title.trim(),
        if (t.artist.trim().isNotEmpty) t.artist.trim(),
      ].join(' · ');
    }
    final subtitle = _subtitle;
    String primary = t.title.trim().isEmpty ? 'Sonara' : t.title.trim();
    String translation = '';
    double karaokeProg = -1.0;
    _WindowsKaraokeLine? animation;
    var animationChanged = false;

    final line = activeLine ?? _currentLine;
    if (line != null) {
      final text = line.text.trim();
      if (text.isNotEmpty) primary = text;
      final trans = line.trans.trim();
      if (showTranslation) translation = trans;
      if (!Platform.isMacOS) {
        final transOnly = app.lyricMode == LyricMode.trans && trans.isNotEmpty;
        if (line.start < 0 || line.start >= 1 << 30 || transOnly) {
          karaokeProg = app.karaokeProgressForLine(line);
        } else if (line.hasWordTimings || app.simulateKaraokeLrc) {
          final nowMs = overrideNowMs ?? app.effectiveLyricPositionMs;
          final cached = _windowsLine;
          final simulate = app.simulateKaraokeLrc;
          animation = cached != null && cached.matches(t, line, simulate)
              ? cached
              : _WindowsKaraokeLine(t, line, simulate, primary);
          karaokeProg = animation.progressAt(nowMs);
          animationChanged = animation.sample(
            nowMs,
            liftWords: app.karaokeWordFloat,
            glowWords: effectiveGlow,
          );
        }
      }
    }

    final songProg = app.progress.clamp(0.0, 1.0);
    if (Platform.isMacOS) {
      // Send ranges only for a new line or timing source. Identical refrains
      // still carry distinct times. AppKit interpolates between position ticks.
      final timeline = (
        line: line,
        text: primary,
        simulate: app.simulateKaraokeLrc,
        duration: (app.playbackDuration * 1000).round(),
      );
      final updateLine =
          force ||
          _lastTimeline != timeline ||
          _lastSubtitle != subtitle ||
          _lastTranslation != translation;
      final position = app.effectiveLyricPositionMs;
      if (!updateLine &&
          _lastPosition == position &&
          _lastRunning == app.lyricClockRunning &&
          _lastPlaying == app.playing &&
          _lastSongProg == songProg) {
        return;
      }
      final cues = updateLine && line != null && line.text.trim().isNotEmpty
          ? lyricCues(
              line,
              text: primary,
              simulate: timeline.simulate,
              trackEndMs: timeline.duration,
            )
          : const <LyricCue>[];
      _lastTimeline = timeline;
      _lastSubtitle = subtitle;
      _lastTranslation = translation;
      _lastPosition = position;
      _lastRunning = app.lyricClockRunning;
      _lastPlaying = app.playing;
      _lastSongProg = songProg;
      _lastPosPushAt = DateTime.now();
      unawaited(
        _channel
            .invokeMethod<void>('update', {
              'playing': app.playing,
              'running': app.lyricClockRunning,
              'songProgress': songProg,
              'positionMs': position,
              if (updateLine) ...{
                'primary': primary,
                'translation': translation,
                'subtitle': line == null ? t.artist.trim() : subtitle,
                'durationMs': timeline.duration,
                'cues': [
                  for (final c in cues) [c.from, c.to, c.startMs, c.endMs],
                ],
              },
            })
            .catchError((_) {}),
      );
      return;
    }
    final progressVisible =
        showProgress && effectiveStyle == ThemeDesktopLyricsStyle.card;
    final kDelta = (karaokeProg - _lastKaraokeProg).abs();
    final kSignChanged = (karaokeProg < 0) != (_lastKaraokeProg < 0);

    if (!force &&
        primary == _lastPrimary &&
        translation == _lastTranslation &&
        subtitle == _lastSubtitle &&
        app.playing == _lastPlaying &&
        !kSignChanged &&
        kDelta < 0.004 &&
        identical(animation, _windowsLine) &&
        !animationChanged &&
        (!progressVisible || (songProg - _lastSongProg).abs() < 0.002)) {
      return;
    }

    _lastPrimary = primary;
    _lastTranslation = translation;
    _lastSubtitle = subtitle;
    _lastPlaying = app.playing;
    _lastSongProg = songProg;
    _lastKaraokeProg = karaokeProg;
    _windowsLine = animation;

    unawaited(
      _channel
          .invokeMethod<void>('update', {
            'primary': primary,
            'translation': translation,
            'subtitle': subtitle,
            'playing': app.playing,
            'songProgress': songProg,
            'karaokeProgress': karaokeProg,
            if (animation != null && animation.texts.isNotEmpty) ...{
              'wordTexts': animation.texts,
              'wordFracs': animation.fracs,
              'wordLifts': animation.lifts,
              'wordGlows': animation.glows,
            },
          })
          .catchError((_) {}),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    if (_bannerSaveTimer != null) _persistPrefs();
    _stopSmoothTimer();
    if (_attached) {
      app.removeListener(_onAppChanged);
      app.pos.removeListener(_onPositionTick);
      app.themeEngine.removeListener(_onThemeChanged);
      _channel.setMethodCallHandler(null);
    }
    super.dispose();
  }
}
