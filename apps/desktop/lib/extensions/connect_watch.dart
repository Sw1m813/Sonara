// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

part of 'connect_library.dart';

const _watchLibraryActions = {
  'playlists',
  'tracks',
  'playPlaylist',
  'albums',
  'albumCover',
  'albumTracks',
  'playAlbum',
};

String _watchTrackId(AppState app, String target) {
  final track = app.track;
  final ref = track.ref;
  if (ref == null) return '';
  // Paths and provider IDs never leave the Mac. Include the queue index so
  // a delayed seek cannot affect another occurrence of the same recording.
  return _id([target, app.cacheSpace(ref.source), app.index, track.key]);
}

_Json _watchSnapshot(AppState app, String target, {String? error}) {
  final track = app.track;
  final hasTrack = track.ref != null;
  final duration = hasTrack ? app.playbackDuration : 0.0;
  final position = hasTrack ? app.position : 0.0;
  return {
    'active': target,
    'players': [
      {
        'id': target,
        'name': _label(app.connect.config.deviceName, fallback: 'Mac'),
        'trackID': _watchTrackId(app, target),
        'title': hasTrack ? _label(track.title) : '',
        'artist': hasTrack ? _label(track.artist) : '',
        'album': hasTrack ? _label(track.album) : '',
        'playing': hasTrack && app.playing,
        'position': position.isFinite && position > 0 ? position : 0.0,
        'duration': duration.isFinite && duration > 0 ? duration : 0.0,
        'volume': app.volume.isFinite ? app.volume.clamp(0.0, 1.0) : 0.0,
        'volumeCeiling': 1.0,
        'supportsVolume': true,
        'muted': app.muted,
        'shuffle': app.shuffle,
        'loop': app.repeatMode.name,
        'hasArtwork': hasTrack && track.cover.isNotEmpty,
        'supportsPlaylists': true,
      },
    ],
    'error': ?error,
  };
}

/// Authenticated watch requests always address this player, even if the
/// desktop UI is currently controlling another device.
Future<Map<String, Object?>> handleConnectWatchRequest(
  AppState app,
  Map<String, Object?> request, {
  required bool Function() connected,
  required void Function(void Function()) playLocally,
}) async {
  final action = request['action'];
  final library = _watchLibraryActions.contains(action);
  final target = 'peer:${app.connect.config.deviceId}';
  final selected = request['target'] ?? '';
  final trackId = request['trackID'] ?? '';
  final value = request['value'];
  final compact = request['compactAlbums'];
  final neighbors = request['neighbors'];

  _Json failure(String error) {
    if (library) return _result(error: error);
    if (action == 'artwork') return {'error': error};
    if (error == 'stale' || error == 'empty' || error == 'unsupported') {
      return _watchSnapshot(app, target, error: error);
    }
    return {'active': '', 'players': [], 'error': error};
  }

  if (!connected()) return failure('disconnected');
  if (selected != target && !(action == 'state' && selected == '')) {
    return failure('disconnected');
  }
  if (trackId is! String ||
      (compact != null && (action != 'albums' || compact is! bool)) ||
      (neighbors != null &&
          (action != 'albumCover' ||
              neighbors is! List ||
              neighbors.isEmpty ||
              neighbors.length > 3 ||
              {request['playlistID'], ...neighbors}.length !=
                  neighbors.length + 1 ||
              !neighbors.every((id) => id is String && _token.hasMatch(id))))) {
    return failure('invalid');
  }
  if (library) {
    if (value != null ||
        (request['offset'] != null &&
            (action == 'playPlaylist' ||
                action == 'playAlbum' ||
                action == 'albumCover'))) {
      return failure('invalid');
    }
    // A watch sends the empty trackID even for a list. Only forward the
    // requested row, never neighboring IDs or an arbitrary source location.
    return handleConnectLibraryRequest(
      app,
      {
        'action': action,
        'playlistID': ?request['playlistID'],
        'offset': ?request['offset'],
        if (trackId.isNotEmpty) 'trackID': trackId,
      },
      connected: connected,
      playLocally: playLocally,
      compactAlbums: compact == true,
    );
  }
  if (request['playlistID'] != null || request['offset'] != null) {
    return failure('invalid');
  }
  if (action == 'state') {
    if (trackId.isNotEmpty || value != null) return failure('invalid');
    return _watchSnapshot(app, target);
  }
  if (trackId.isEmpty ||
      (value != null && action != 'seek' && action != 'volume')) {
    return failure('invalid');
  }
  final current = _watchTrackId(app, target);
  if (current.isEmpty) return failure('empty');
  if (trackId != current) return failure('stale');
  if (action == 'artwork') {
    final track = app.track;
    final source = track.ref!.source;
    try {
      final thumbnail = await _libraryCover(
        app,
        app.cacheSpace(source),
        source,
        track.cover,
      ).timeout(_requestLimit);
      if (!connected()) return failure('disconnected');
      if (_watchTrackId(app, target) != current ||
          app.track.cover != track.cover) {
        return failure('stale');
      }
      return {'thumbnail': ?thumbnail};
    } catch (_) {
      return failure('unavailable');
    }
  }

  final void Function() command;
  switch (action) {
    case 'play':
      command = app.play;
    case 'pause':
      command = app.pause;
    case 'prev':
      command = app.prev;
    case 'next':
      command = app.next;
    case 'mute':
      command = app.toggleMute;
    case 'shuffle':
      command = app.toggleShuffle;
    case 'repeat':
      command = app.toggleRepeat;
    case 'volume':
      if (value is! num || !value.isFinite || value < 0 || value > 1) {
        return failure('invalid');
      }
      command = () => app.setVolume(value.toDouble());
    case 'seek':
      if (value is! num || !value.isFinite || value < 0) {
        return failure('invalid');
      }
      final duration = app.playbackDuration;
      if (!duration.isFinite || duration <= 0) return failure('unsupported');
      command = () => app.seekTo(value.toDouble().clamp(0.0, duration));
    default:
      return failure('invalid');
  }
  if (!connected()) return failure('disconnected');
  playLocally(command);
  return _watchSnapshot(app, target);
}
