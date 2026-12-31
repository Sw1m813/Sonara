// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../state.dart';
import '../theme.dart';
import '../ui/misc.dart';

enum DesktopLyricsAlign {
  left('left'),
  center('center'),
  right('right');

  const DesktopLyricsAlign(this.wire);
  final String wire;

  static DesktopLyricsAlign fromWire(Object? raw) => switch (raw) {
    'left' => DesktopLyricsAlign.left,
    'right' => DesktopLyricsAlign.right,
    _ => DesktopLyricsAlign.center,
  };
}

/// Independent X (horizontal offset), Y (vertical offset) and Z (overlay width)
/// layout parameters stored separately for portrait and landscape orientations.
class DesktopLyricsAxis {
  const DesktopLyricsAxis({required this.x, required this.y, required this.z});

  /// Horizontal offset from center in [-1.0, 1.0]. 0.0 means horizontally centered.
  final double x;

  /// Vertical position fraction in [0.0, 1.0] (top to bottom).
  final double y;

  /// Overlay width as a fraction of the current screen width in [0.30, 1.0].
  final double z;

  static const portraitDefault = DesktopLyricsAxis(x: 0.0, y: 0.12, z: 0.88);
  static const landscapeDefault = DesktopLyricsAxis(x: 0.0, y: 0.08, z: 0.60);

  DesktopLyricsAxis copyWith({double? x, double? y, double? z}) =>
      DesktopLyricsAxis(
        x: (x ?? this.x).clamp(-1.0, 1.0),
        y: (y ?? this.y).clamp(0.0, 1.0),
        z: (z ?? this.z).clamp(0.30, 1.0),
      );

  Map<String, double> toJson() => {'x': x, 'y': y, 'z': z};

  factory DesktopLyricsAxis.fromJson(
    Object? raw, {
    required DesktopLyricsAxis fallback,
  }) {
    if (raw is! Map) return fallback;
    final x = raw['x'] is num ? (raw['x'] as num).toDouble() : fallback.x;
    final y = raw['y'] is num ? (raw['y'] as num).toDouble() : fallback.y;
    final z = raw['z'] is num ? (raw['z'] as num).toDouble() : fallback.z;
    return DesktopLyricsAxis(
      x: x.clamp(-1.0, 1.0),
      y: y.clamp(0.0, 1.0),
      z: z.clamp(0.30, 1.0),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DesktopLyricsAxis &&
      (other.x - x).abs() < 0.0005 &&
      (other.y - y).abs() < 0.0005 &&
      (other.z - z).abs() < 0.0005;

  @override
  int get hashCode =>
      Object.hash((x * 1000).round(), (y * 1000).round(), (z * 1000).round());
}

/// Bridges live lyrics, appearance settings and per-orientation (x, y, z) layout
/// to the native Android `WindowManager` desktop lyrics overlay.
class AndroidDesktopLyricsController extends ChangeNotifier {
  AndroidDesktopLyricsController(this.app);

  static const MethodChannel channel = MethodChannel('sonara/desktop_lyrics');

  static const List<int> colorPresets = [
    0xFF4ADE80, // Mint green
    0xFFFFFFFF, // Pure white
    0xFF38BDF8, // Sky blue
    0xFFFBBF24, // Warm amber
    0xFFFF5C7A, // Coral pink
    0xFFC084FC, // Soft lavender
  ];

  final AppState app;

  bool enabled = false;
  bool hideOnPause = false;
  bool hasPermission = false;
  bool locked = false;
  bool transitionAnimation = true;
  bool showTranslation = true;
  double fontSize = 20.0;
  bool followThemeColor = false;
  int customColor = 0xFF4ADE80;
  DesktopLyricsAlign align = DesktopLyricsAlign.center;
  DesktopLyricsAxis portrait = DesktopLyricsAxis.portraitDefault;
  DesktopLyricsAxis landscape = DesktopLyricsAxis.landscapeDefault;
  bool currentIsLandscape = false;

  bool _initialized = false;
  bool _disposed = false;
  bool? _requestedVisible;
  int _visibilityRequest = 0;
  int _enableRequest = 0;
  Future<void> _saveChain = Future<void>.value();
  String _lastPrimary = '';
  String _lastTranslation = '';
  String _lastEmptyLabel = '';
  int _lastSentColor = 0;

  bool get supported => Platform.isAndroid;

  Color get effectiveTextColor =>
      followThemeColor ? accent : Color(customColor);

  DesktopLyricsAxis axisFor(bool isLandscape) =>
      isLandscape ? landscape : portrait;

  ({String primary, String translation}) get currentLyric {
    // Blank cues end the highlight, but the overlay should keep the last
    // line reached on this track, even when seeking directly into a gap.
    final idx = app.lyricAnchorIndex;
    final lines = app.lyricLines;
    if (idx < 0 || idx >= lines.length) {
      return (primary: '', translation: '');
    }
    final line = lines[idx];
    return (
      primary: line.text.trim(),
      translation: showTranslation ? line.trans.trim() : '',
    );
  }

  File get _storeFile =>
      File(p.join(AppState.supportDir(), 'desktop_lyrics.json'));

  Future<void> init() async {
    if (_initialized || _disposed) return;
    _initialized = true;
    await _load();
    if (_disposed) return;

    app.addListener(_onAppChanged);
    app.pos.addListener(_onPositionChanged);
    app.themeEngine.addListener(_onThemeChanged);

    if (supported) {
      channel.setMethodCallHandler(_handleNativeCall);
      hasPermission = await _invokeBool('hasPermission');
      currentIsLandscape = await _invokeBool('getOrientation');
      if (_disposed) return;
      if (enabled && !hasPermission) {
        enabled = false;
        unawaited(_persist());
      }
      await _syncOverlay();
    }
    _notify();
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (_disposed) return null;
    final args = call.arguments;
    if (call.method == 'onPositionChanged' && args is Map) {
      final isLand = args['isLandscape'] == true;
      final x = (args['x'] as num?)?.toDouble();
      final y = (args['y'] as num?)?.toDouble();
      if (x != null && y != null) {
        currentIsLandscape = isLand;
        if (isLand) {
          landscape = landscape.copyWith(x: x, y: y);
        } else {
          portrait = portrait.copyWith(x: x, y: y);
        }
        unawaited(_persist());
        _notify();
      }
    } else if (call.method == 'onOrientationChanged' && args is Map) {
      final isLand = args['isLandscape'] == true;
      if (currentIsLandscape != isLand) {
        currentIsLandscape = isLand;
        _notify();
      }
    }
    return null;
  }

  Future<void> refreshPermission() async {
    if (!supported || _disposed) return;
    final granted = await _invokeBool('hasPermission');
    final isLand = await _invokeBool('getOrientation');
    if (_disposed) return;
    var changed = granted != hasPermission || isLand != currentIsLandscape;
    hasPermission = granted;
    currentIsLandscape = isLand;
    if (!granted && enabled) {
      enabled = false;
      changed = true;
      unawaited(_persist());
      await _syncOverlay();
    }
    if (changed) _notify();
  }

  Future<bool> requestPermission() async {
    if (!supported || _disposed) return false;
    final granted = await _invokeBool('requestPermission');
    hasPermission = granted;
    _notify();
    return granted;
  }

  Future<bool> setEnabled(bool value) async {
    if (_disposed) return false;
    final request = ++_enableRequest;
    if (value && supported) {
      var granted = await _invokeBool('hasPermission');
      if (_disposed || request != _enableRequest) return false;
      if (!granted) {
        granted = await _invokeBool('requestPermission');
        if (_disposed || request != _enableRequest) return false;
      }
      hasPermission = granted;
      if (!granted) {
        enabled = false;
        unawaited(_persist());
        await _syncOverlay();
        _notify();
        showToast(ExtStrings.of(app.lang).desktopLyricsPermissionDeniedToast);
        return false;
      }
    }

    enabled = value;
    unawaited(_persist());
    await _syncOverlay();
    _notify();
    return enabled == value;
  }

  Future<void> setHideOnPause(bool value) async {
    if (_disposed || hideOnPause == value) return;
    hideOnPause = value;
    final saved = _persist();
    final updated = _syncOverlay();
    _notify();
    await Future.wait([saved, updated]);
  }

  // A pause detaches the native view without changing the user's main switch.
  Future<void> _syncOverlay() async {
    if (_disposed || !supported) return;
    final show = enabled && hasPermission && (!hideOnPause || app.playing);
    if (_requestedVisible == show) {
      if (show) await _pushLyric();
      return;
    }
    _requestedVisible = show;
    final request = ++_visibilityRequest;
    if (show) {
      // MethodChannel delivers these in order. Refresh before attaching so a
      // seek or track change while paused never flashes the old line.
      unawaited(_pushStyle());
      unawaited(_pushLyric(force: true));
    }
    final ok = await _invokeBool('setVisible', {'visible': show});
    if (_disposed || request != _visibilityRequest || !show || ok) return;
    _requestedVisible = false;
    enabled = false;
    unawaited(_persist());
    _notify();
  }

  void setLocked(bool value) {
    if (locked == value) return;
    locked = value;
    unawaited(_persist());
    unawaited(_pushStyle());
    _notify();
  }

  void setTransitionAnimation(bool value) {
    if (transitionAnimation == value) return;
    transitionAnimation = value;
    unawaited(_persist());
    unawaited(_pushStyle());
    _notify();
  }

  void setShowTranslation(bool value) {
    if (showTranslation == value) return;
    showTranslation = value;
    unawaited(_persist());
    unawaited(_pushStyle());
    unawaited(_pushLyric(force: true));
    _notify();
  }

  void setFontSize(double value) {
    final next = value.clamp(12.0, 42.0);
    if ((fontSize - next).abs() < 0.05) return;
    fontSize = next;
    unawaited(_persist());
    unawaited(_pushStyle());
    _notify();
  }

  void setAlign(DesktopLyricsAlign value) {
    if (align == value) return;
    align = value;
    unawaited(_persist());
    unawaited(_pushStyle());
    _notify();
  }

  void setCustomColor(int argb) {
    if (!followThemeColor && customColor == argb) return;
    followThemeColor = false;
    customColor = argb;
    unawaited(_persist());
    unawaited(_pushStyle());
    _notify();
  }

  void setFollowThemeColor(bool value) {
    if (followThemeColor == value) return;
    followThemeColor = value;
    unawaited(_persist());
    unawaited(_pushStyle());
    _notify();
  }

  void setAxis({required bool isLandscape, double? x, double? y, double? z}) {
    final current = axisFor(isLandscape);
    final next = current.copyWith(x: x, y: y, z: z);
    if (next == current) return;
    if (isLandscape) {
      landscape = next;
    } else {
      portrait = next;
    }
    unawaited(_persist());
    unawaited(_pushStyle());
    _notify();
  }

  void centerHorizontally({required bool isLandscape}) {
    setAxis(isLandscape: isLandscape, x: 0.0);
  }

  void resetAxis({required bool isLandscape}) {
    final def = isLandscape
        ? DesktopLyricsAxis.landscapeDefault
        : DesktopLyricsAxis.portraitDefault;
    if (isLandscape) {
      if (landscape == def) return;
      landscape = def;
    } else {
      if (portrait == def) return;
      portrait = def;
    }
    unawaited(_persist());
    unawaited(_pushStyle());
    _notify();
  }

  void _onAppChanged() {
    if (_disposed) return;
    if (followThemeColor && effectiveTextColor.toARGB32() != _lastSentColor) {
      unawaited(_pushStyle());
    }
    if (enabled) unawaited(_syncOverlay());
  }

  void _onPositionChanged() {
    if (_disposed || _requestedVisible != true) return;
    unawaited(_pushLyric());
  }

  void _onThemeChanged() {
    if (_disposed || !followThemeColor) return;
    if (effectiveTextColor.toARGB32() != _lastSentColor) {
      unawaited(_pushStyle());
      _notify();
    }
  }

  Future<void> _pushStyle() async {
    if (!supported || _disposed) return;
    final argb = effectiveTextColor.toARGB32();
    _lastSentColor = argb;
    try {
      await channel.invokeMethod<void>('updateStyle', {
        'locked': locked,
        'transitionAnimation': transitionAnimation,
        'showTranslation': showTranslation,
        'fontSize': fontSize,
        'textColor': argb,
        'align': align.wire,
        'portrait': portrait.toJson(),
        'landscape': landscape.toJson(),
      });
    } on MissingPluginException {
      // Ignored in tests or unsupported runners.
    } catch (_) {}
  }

  Future<void> _pushLyric({bool force = false}) async {
    if (!supported || _disposed || _requestedVisible != true) return;
    final (:primary, :translation) = currentLyric;
    final emptyLabel = ExtStrings.of(app.lang).desktopLyricsEmpty;
    if (!force &&
        primary == _lastPrimary &&
        translation == _lastTranslation &&
        emptyLabel == _lastEmptyLabel) {
      return;
    }
    _lastPrimary = primary;
    _lastTranslation = translation;
    _lastEmptyLabel = emptyLabel;
    try {
      await channel.invokeMethod<void>('updateLyric', {
        'primary': primary,
        'translation': translation,
        'emptyLabel': emptyLabel,
        'isPlaying': app.playing,
      });
    } on MissingPluginException {
      // Ignored in tests or unsupported runners.
    } catch (_) {}
  }

  Future<bool> _invokeBool(String method, [Object? args]) async {
    try {
      final res = await channel.invokeMethod<Object?>(method, args);
      return res == true;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> _load() async {
    try {
      final f = _storeFile;
      if (!await f.exists()) return;
      final decoded = jsonDecode(await f.readAsString());
      if (decoded is! Map) return;
      if (decoded['enabled'] is bool) enabled = decoded['enabled'] as bool;
      hideOnPause = decoded['hideOnPause'] == true;
      if (decoded['locked'] is bool) locked = decoded['locked'] as bool;
      if (decoded['transitionAnimation'] is bool) {
        transitionAnimation = decoded['transitionAnimation'] as bool;
      }
      if (decoded['showTranslation'] is bool) {
        showTranslation = decoded['showTranslation'] as bool;
      }
      if (decoded['fontSize'] is num) {
        fontSize = (decoded['fontSize'] as num).toDouble().clamp(12.0, 42.0);
      }
      if (decoded['followThemeColor'] is bool) {
        followThemeColor = decoded['followThemeColor'] as bool;
      }
      if (decoded['customColor'] is int) {
        customColor = decoded['customColor'] as int;
      }
      align = DesktopLyricsAlign.fromWire(decoded['align']);
      portrait = DesktopLyricsAxis.fromJson(
        decoded['portrait'],
        fallback: DesktopLyricsAxis.portraitDefault,
      );
      landscape = DesktopLyricsAxis.fromJson(
        decoded['landscape'],
        fallback: DesktopLyricsAxis.landscapeDefault,
      );
    } catch (_) {}
  }

  Future<void> _persist() {
    final payload = jsonEncode({
      'enabled': enabled,
      'hideOnPause': hideOnPause,
      'locked': locked,
      'transitionAnimation': transitionAnimation,
      'showTranslation': showTranslation,
      'fontSize': fontSize,
      'followThemeColor': followThemeColor,
      'customColor': customColor,
      'align': align.wire,
      'portrait': portrait.toJson(),
      'landscape': landscape.toJson(),
    });
    final next = _saveChain.then((_) async {
      final f = _storeFile;
      await f.parent.create(recursive: true);
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(payload, flush: true);
      if (await tmp.exists()) {
        await tmp.rename(f.path);
      }
    });
    _saveChain = next.catchError((Object _) {});
    return next;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    app.removeListener(_onAppChanged);
    app.pos.removeListener(_onPositionChanged);
    app.themeEngine.removeListener(_onThemeChanged);
    if (supported) {
      channel.setMethodCallHandler(null);
      unawaited(_invokeBool('setVisible', {'visible': false}));
    }
    super.dispose();
  }
}
