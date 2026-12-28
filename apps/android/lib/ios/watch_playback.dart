// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../state.dart';

Map<String, Object?> watchState(AppState app, {String? error}) {
  final peers = app.connect.companionSessions.toList();
  final output = app.connect.companionOutput;
  return {
    'active': peers.any((p) => p.peerDeviceId == output)
        ? 'peer:$output'
        : 'local',
    'players': [
      _Player(app, null).json(),
      for (final peer in peers) _Player(app, peer).json(),
    ],
    'error': ?error,
  };
}

/// Validate and dispatch on the same isolate turn. Never reinterpret an
/// unavailable remote target as local, even if the iOS player just switched.
Map<String, Object?> watchCommand(AppState app, Map<String, Object?> args) {
  final target = args['target'];
  if (target is! String || target.isEmpty) {
    return watchState(app, error: 'invalid');
  }
  final player = _Player(
    app,
    target.startsWith('peer:')
        ? app.connect.sessionForPeer(target.substring('peer:'.length))
        : null,
  );
  if (player.id != target) return watchState(app, error: 'disconnected');
  return watchState(app, error: player.dispatch(args));
}

class _Player {
  _Player(this.app, this.peer)
    : snapshot = peer == null ? null : app.connect.companionSnapshot(peer);

  final AppState app;
  final NegotiatedSession? peer;
  final PlaybackSnapshot? snapshot;

  bool get remote => peer != null;
  String get id => remote ? 'peer:${peer!.peerDeviceId}' : 'local';
  bool get hasTrack => remote ? snapshot?.currentTrack != null : app.hasQueue;
  bool get supportsVolume =>
      peer?.supports(ConnectCapability.remoteVolume) ?? true;
  double get ceiling => remote ? 1 : app.audioPro.volumeCeiling;
  double get duration =>
      remote ? (snapshot?.durationMs ?? 0) / 1000 : app.playbackDuration;
  bool get muted => remote ? snapshot?.muted ?? false : app.muted;
  bool get shuffle => remote ? snapshot?.shuffle ?? false : app.shuffle;
  LoopMode get loop => remote
      ? LoopMode.values.byName(
          (snapshot?.repeatMode ?? ConnectRepeatMode.off).name,
        )
      : app.repeatMode;
  double get position => remote
      ? PeerStateArbiter.interpolatePositionMs(
              snapshot!,
              DateTime.now().millisecondsSinceEpoch,
            ) /
            1000
      : app.position;

  // Local source keys can contain absolute file paths. Include the queue
  // index so that a late seek also cannot jump into a repeated queue entry.
  String get trackID {
    if (!hasTrack) return '';
    final t = snapshot?.currentTrack;
    final identity = remote
        ? [
            id,
            identityHashCode(peer),
            snapshot!.queueIndex,
            t!.sourceId,
            t.trackId,
            t.title,
            t.artist,
          ]
        : [id, app.index, app.track.key];
    return sha256.convert(utf8.encode(jsonEncode(identity))).toString();
  }

  Map<String, Object?> json() {
    final local = !remote && app.hasQueue ? app.track : null;
    final other = snapshot?.currentTrack;
    final art = other?.coverUrl ?? '';
    return {
      'id': id,
      'name': peer?.peerDeviceName ?? 'iPhone',
      'trackID': trackID,
      'title': local?.title ?? other?.title ?? '',
      'artist': local?.artist ?? other?.artist ?? '',
      'album': local?.album ?? other?.album ?? '',
      // Swift resolves this reference on the phone and sends a thumbnail.
      'cover':
          local?.cover ??
          (art.startsWith('https://') || art.startsWith('http://') ? art : ''),
      'playing': hasTrack && (remote ? snapshot!.playing : app.playing),
      'position': hasTrack ? position : 0,
      'duration': hasTrack ? duration : 0,
      'volume': (remote ? snapshot?.volume ?? 0.5 : app.volume).clamp(
        0.0,
        ceiling,
      ),
      'volumeCeiling': ceiling,
      'supportsVolume': supportsVolume,
      'supportsPlaylists':
          peer?.supports(ConnectCapability.playlistLibrary) ?? true,
      'muted': muted,
      'shuffle': shuffle,
      'loop': loop.name,
    };
  }

  String? dispatch(Map<String, Object?> args) {
    final action = switch (args['action']) {
      'play' => ConnectCommandAction.play,
      'pause' => ConnectCommandAction.pause,
      'toggle' => ConnectCommandAction.toggle,
      'prev' => ConnectCommandAction.prev,
      'next' => ConnectCommandAction.next,
      'seek' => ConnectCommandAction.seek,
      'volume' => ConnectCommandAction.setVolume,
      'mute' => ConnectCommandAction.setMute,
      'shuffle' => ConnectCommandAction.setShuffle,
      'repeat' => ConnectCommandAction.setRepeat,
      _ => null,
    };
    if (action == null) return 'invalid';
    if (!hasTrack) return 'empty';
    if (args['trackID'] != null && args['trackID'] != trackID) return 'stale';
    final value = args['value'];
    final extra = <String, Object?>{};
    if (action == ConnectCommandAction.setVolume ||
        action == ConnectCommandAction.setMute) {
      if (!supportsVolume) return 'unsupported';
    }
    if (action == ConnectCommandAction.seek ||
        action == ConnectCommandAction.setVolume) {
      if (value is! num || !value.isFinite || value < 0) return 'invalid';
      if (action == ConnectCommandAction.seek) {
        if (duration <= 0) return 'unsupported';
        extra['value'] = value.toDouble().clamp(0.0, duration);
      } else {
        if (value > 1) return 'invalid';
        extra['value'] = value.toDouble().clamp(0.0, ceiling);
      }
    } else if (action == ConnectCommandAction.setMute) {
      extra['value'] = !muted;
    } else if (action == ConnectCommandAction.setShuffle) {
      extra['value'] = !shuffle;
    } else if (action == ConnectCommandAction.setRepeat) {
      extra['value'] = switch (loop) {
        LoopMode.off => ConnectRepeatMode.all.name,
        LoopMode.all => ConnectRepeatMode.one.name,
        LoopMode.one => ConnectRepeatMode.off.name,
      };
    }
    if (peer == null) {
      app.connect.applyLocalCommand(action, extra);
    } else if (!app.connect.sendCommandToPeer(
      peer!.peerDeviceId,
      action,
      extra,
    )) {
      return 'disconnected';
    }
    return null;
  }
}
