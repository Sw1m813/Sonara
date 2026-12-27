import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'data.dart';
import 'playback_artwork.dart';
import 'state.dart';

/// Publishes Now Playing and receives media commands via MPRemoteCommandCenter
/// on macOS, System Media Transport Controls on Windows, MPRIS on Linux, and a
/// MediaSession-backed foreground service on Android (notification, lock screen).
class MediaSession {
  MediaSession(
    this.app, {
    @visibleForTesting MethodChannel? channel,
    @visibleForTesting bool? isWindows,
    @visibleForTesting bool? isMacOS,
    @visibleForTesting bool? isLinux,
    @visibleForTesting bool? isAndroid,
  }) : _channel = channel ?? _defaultChannel,
       _isWindows = isWindows ?? Platform.isWindows,
       _isMacOS = isMacOS ?? Platform.isMacOS,
       _isLinux = isLinux ?? Platform.isLinux,
       _isAndroid = isAndroid ?? Platform.isAndroid;
  final AppState app;

  static bool get supportsMediaKeys =>
      Platform.isMacOS ||
      Platform.isWindows ||
      Platform.isLinux ||
      Platform.isAndroid;

  static const _defaultChannel = MethodChannel('yesplaymusic/media');
  static const _driftInterval = Duration(seconds: 3);
  final MethodChannel _channel;
  final bool _isWindows;
  final bool _isMacOS;
  final bool _isLinux;
  final bool _isAndroid;
  bool get _supported => _isMacOS || _isWindows || _isLinux || _isAndroid;
  bool get _followsConnect => _isAndroid || _isWindows;
  bool get _remoteOutput =>
      _followsConnect && !app.playing && app.connect.isControllingRemote;
  bool _sentRemote = false;
  Timer? _drift;
  bool _attached = false;

  // State last sent to the system; it extrapolates progress from the playback rate, so only resend on changes or when progress drifts.
  String? _key;
  String? _cover;
  String? _title;
  String? _artist;
  String? _album;
  int _artworkRevision = 0;
  bool? _playing;
  bool? _island;
  bool? _dockArt;
  bool? _shuffle;
  LoopMode? _repeatMode;
  bool? _liked;
  double? _volume;
  double? _duration;
  double _sentPos = 0;
  DateTime _sentAt = DateTime(0);

  void attach() {
    if (!_supported || _attached) return;
    _attached = true;
    _channel.setMethodCallHandler(_onCommand);
    app.addListener(_sync);
    if (_followsConnect) app.connect.addListener(_onOutputChanged);
    _sync();
  }

  void _onOutputChanged() {
    if (_sentRemote || _remoteOutput) _sync();
  }

  void _syncDriftTimer() {
    final active =
        _attached && app.playing && !identical(app.track, Track.none);
    if (active) {
      _drift ??= Timer.periodic(_driftInterval, (_) => _sync());
    } else {
      _drift?.cancel();
      _drift = null;
    }
  }

  void detach() {
    if (!_attached) return;
    _attached = false;
    _drift?.cancel();
    _drift = null;
    app.removeListener(_sync);
    if (_followsConnect) app.connect.removeListener(_onOutputChanged);
    _channel.setMethodCallHandler(null);
    _resetSent();
    _send('clear');
  }

  void _resetSent() {
    _sentRemote = false;
    _key = null;
    _cover = null;
    _title = null;
    _artist = null;
    _album = null;
    _playing = null;
    _shuffle = null;
    _repeatMode = null;
    _liked = null;
    _volume = null;
    _duration = null;
    _artworkRevision++;
  }

  void _sync({bool forcePosition = false}) {
    _syncDriftTimer();
    final t = app.track;
    final remote = _remoteOutput;
    final peer = remote ? app.connect.remoteTrack : null;
    if (remote ? peer == null : identical(t, Track.none)) {
      if (_key != null) {
        _resetSent();
        _send('clear');
      }
      // An empty remote queue can still be the selected output. Its
      // disconnect must restore a paused local session without an app tick.
      _sentRemote = remote;
      return;
    }
    // Metadata and button state must describe the same output that receives
    // the commands, even when the controlling device has an empty queue.
    final key = peer == null
        ? t.key
        : '${app.connect.connectedPeerId}:${peer.sourceId}:${peer.trackId}:${peer.title}';
    final title = peer?.title ?? t.title;
    final artist = peer?.artist ?? t.artist;
    final album = peer?.album ?? t.album;
    // A filesystem path from another device cannot identify local artwork.
    final cover = peer == null
        ? t.cover
        : peer.coverUrl.startsWith('https://') ||
              peer.coverUrl.startsWith('http://')
        ? peer.coverUrl
        : '';
    final playing = remote ? app.connect.remotePlaying : app.playing;
    final shuffle = remote ? app.connect.remoteShuffle : app.shuffle;
    final repeat = remote ? app.connect.remoteRepeatMode : app.repeatMode;
    final pos = remote ? app.connect.remotePositionSec : app.position;
    final duration = peer == null
        ? app.playbackDuration
        : app.connect.remoteDurationSec > 0
        ? app.connect.remoteDurationSec
        : peer.durationMs / 1000;
    final expected = _playing == true
        ? _sentPos + DateTime.now().difference(_sentAt).inMilliseconds / 1000
        : _sentPos;
    final trackChanged = remote != _sentRemote || key != _key;
    final artworkChanged = trackChanged || cover != _cover;
    final metadataChanged =
        title != _title || artist != _artist || album != _album;
    final liked = !remote && app.isLiked;
    final volume = app.effectiveVolume;
    if (!forcePosition &&
        !artworkChanged &&
        !metadataChanged &&
        playing == _playing &&
        app.island == _island &&
        app.dockArt == _dockArt &&
        shuffle == _shuffle &&
        repeat == _repeatMode &&
        (!_isWindows || liked == _liked) &&
        (!_isLinux || volume == _volume) &&
        duration == _duration &&
        (pos - expected).abs() < 1.5) {
      return;
    }
    _sentRemote = remote;
    _key = key;
    _cover = cover;
    _title = title;
    _artist = artist;
    _album = album;
    _playing = playing;
    _island = app.island;
    _dockArt = app.dockArt;
    _shuffle = shuffle;
    _repeatMode = repeat;
    _liked = liked;
    _volume = volume;
    _duration = duration;
    _sentPos = pos;
    _sentAt = DateTime.now();
    _send('update', {
      'title': title,
      'artist': artist,
      'album': album,
      'duration': duration,
      'position': pos,
      'playing': playing,
      'shuffle': shuffle,
      'repeat': repeat != LoopMode.off,
      'repeatMode': repeat.name,
      // Dynamic Island toggle (native code in DynamicIsland.swift)
      'island': app.island,
      // macOS Dock icon as album art (native code in MainFlutterWindow.swift);
      // ignored on Windows and Linux. Sent on every sync so a changed setting
      // takes effect immediately.
      'dockArt': app.dockArt,
      if (_isMacOS || _isLinux) 'key': key,
      if (_isLinux) 'volume': volume,
      if (_isWindows) 'liked': liked,
      if (_isAndroid) 'remote': remote,
      if (_isWindows || _isAndroid) 'artworkChanged': artworkChanged,
      if ((_isMacOS || _isLinux) && artworkChanged) 'art': _art(cover),
    });
    if ((_isWindows || _isAndroid) && artworkChanged) {
      final revision = ++_artworkRevision;
      if (cover.isNotEmpty) unawaited(_loadArtwork(cover, revision));
    }
  }

  static String _art(String cover) =>
      cover.startsWith('http') ||
          cover.startsWith('file://') ||
          cover.startsWith('/')
      ? cover
      : '';

  Future<void> _loadArtwork(String cover, int revision) async {
    try {
      final bytes = await loadPlaybackArtwork(cover);
      if (revision == _artworkRevision) await _send('artwork', bytes);
    } catch (error) {
      if (revision == _artworkRevision) {
        debugPrint('Media artwork failed: ${error.runtimeType}');
      }
    }
  }

  Future<void> _send(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } catch (error) {
      if (_isMacOS) debugPrint('Now Playing $method failed: $error');
      if (_isWindows) debugPrint('SMTC $method failed: $error');
      if (_isLinux) debugPrint('MPRIS $method failed: $error');
      if (_isAndroid) debugPrint('MediaSession $method failed: $error');
    }
  }

  Future<void> _onCommand(MethodCall call) async {
    switch (call.method) {
      case 'play':
        if (!(_remoteOutput ? app.connect.remotePlaying : app.playing)) {
          app.play();
        }
      case 'pause':
        app.pause();
      case 'audioDuck':
        final arg = call.arguments;
        final factor = arg is num ? arg.toDouble() : 1.0;
        app.setAudioFocusDuck(factor);
      case 'stop':
        app.pause();
        app.seekTo(0);
      case 'toggle':
        app.togglePlay();
      case 'next':
        app.next(play: (call.arguments as bool?) ?? true);
      case 'previous':
        app.prev(play: (call.arguments as bool?) ?? true);
      case 'seek':
        final argument = call.arguments;
        if (argument is! num || !argument.isFinite) return;
        app.seekTo(argument.toDouble());
      case 'shuffle':
        final target = call.arguments;
        final shuffle = _remoteOutput ? app.connect.remoteShuffle : app.shuffle;
        if (target is! bool || shuffle != target) app.toggleShuffle();
      case 'repeat':
        final target = call.arguments;
        if (target is bool) {
          final mode = _remoteOutput
              ? app.connect.remoteRepeatMode
              : app.repeatMode;
          if ((mode != LoopMode.off) != target) {
            app.setLoopMode(target ? LoopMode.all : LoopMode.off);
          }
        } else if (target is String) {
          final mode = switch (target.toLowerCase()) {
            'none' || 'off' => LoopMode.off,
            'track' || 'one' => LoopMode.one,
            'playlist' || 'all' => LoopMode.all,
            _ => null,
          };
          if (mode != null) app.setLoopMode(mode);
        } else {
          final mode = switch (target) {
            'off' => LoopMode.off,
            'all' => LoopMode.all,
            'one' => LoopMode.one,
            _ => null,
          };
          if (mode != null) {
            app.setLoopMode(mode);
          } else {
            app.toggleRepeat();
          }
        }
      case 'volume':
        final target = call.arguments;
        if (target is num && target.isFinite) app.setVolume(target.toDouble());
      case 'like':
        if (!_remoteOutput && !identical(app.track, Track.none)) {
          app.toggleLike();
        }
      case 'openNowPlaying':
        app.openNowPlaying();
    }
    _sync(forcePosition: call.method == 'seek' || call.method == 'stop');
  }
}
