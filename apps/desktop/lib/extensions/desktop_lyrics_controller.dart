// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../state.dart';
import '../theme.dart';

/// Bridges live lyric lines and styling from [AppState] to the native Windows
/// independent layered transparent desktop lyrics window (`sonara/desktop_lyrics`).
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

  bool _attached = false;
  bool _disposed = false;
  String _lastPrimary = '';
  String _lastTranslation = '';
  bool _lastPlaying = false;

  bool get supported => Platform.isWindows;

  void attach() {
    if (_attached || _disposed || !supported) return;
    _attached = true;
    _channel.setMethodCallHandler(_onNativeCall);
    app.addListener(_onAppChanged);
    unawaited(_syncConfig());
  }

  Future<void> _onNativeCall(MethodCall call) async {
    if (call.method == 'onStateChanged' && call.arguments is Map) {
      final map = call.arguments as Map;
      final nextVis = map['visible'] == true;
      final nextLock = map['locked'] == true;
      if (nextVis != visible || nextLock != locked) {
        visible = nextVis;
        locked = nextLock;
        if (!_disposed) notifyListeners();
      }
    }
  }

  void _onAppChanged() {
    if (!visible) return;
    _pushCurrentLyrics();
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
    try {
      await _channel.invokeMethod<void>('configure', {
        'fontSize': fontSize,
        'showTranslation': showTranslation,
        'textArgb': white.toARGB32(),
        'accentArgb': accent.toARGB32(),
      });
    } catch (_) {}
  }

  void _pushCurrentLyrics({bool force = false}) {
    if (!supported || !visible) return;
    String primary = app.track.title.isEmpty ? 'Sonara' : app.track.title;
    String translation = '';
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
    }
    if (!force &&
        primary == _lastPrimary &&
        translation == _lastTranslation &&
        app.playing == _lastPlaying) {
      return;
    }
    _lastPrimary = primary;
    _lastTranslation = translation;
    _lastPlaying = app.playing;
    unawaited(
      _channel
          .invokeMethod<void>('update', {
            'primary': primary,
            'translation': translation,
            'playing': app.playing,
          })
          .catchError((_) {}),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    if (_attached) {
      app.removeListener(_onAppChanged);
      _channel.setMethodCallHandler(null);
    }
    super.dispose();
  }
}
