// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

/// Current Connect wire protocol version negotiated during handshake.
const int ypmConnectProtocolVersion = 1;

/// mDNS service type advertised by Connect-enabled players on the LAN.
const String ypmConnectMdnsServiceType = '_ypmconnect._tcp';

/// Default listening port for the Connect TLS server.
const int ypmConnectDefaultPort = 37421;

/// Dedicated UDP port for LAN Connect auto-discovery & instant probes.
/// Avoids collisions with OS mDNS responders bound to UDP 5353 (e.g. Windows dnscache).
const int ypmConnectDiscoveryPort = 37422;

/// Incoming AirPlay-style pairing prompt request raised on the target device.
class IncomingPairRequest {
  const IncomingPairRequest({
    required this.deviceId,
    required this.deviceName,
    required this.remoteIp,
    required this.code,
    required this.expiresAtMs,
  });

  final String deviceId;
  final String deviceName;
  final String remoteIp;
  final String code;
  final int expiresAtMs;
}

/// Optional capabilities advertised by each peer during session handshake.
enum ConnectCapability {
  /// Supports L1 direct plugin-source playback handoff.
  pluginDirect,

  /// Supports L2 cross-source search fallback matching.
  crossSourceSearch,

  /// Supports L3 raw HTTP Range streaming for local tracks.
  l3Stream,

  /// Supports read-only `/artwork/:trackId` proxy endpoint.
  artworkProxy,

  /// Supports read-only `/lyrics/:trackId` proxy endpoint.
  lyricsProxy,

  /// Supports remote volume control events.
  remoteVolume,

  /// Allows a paired controller to page through playlists and start a song.
  playlistLibrary,

  /// Supports peer-bound L3 playback resolved by a plugin on the source host.
  tvPlugin,
  rawPush,
  pluginRelay,

  /// Calibrate a speaker using a separately paired microphone.
  roomCalibration,

  /// Handshake-only role markers. Exactly one role is advertised per device.
  roomCalibrationSpeaker,
  roomCalibrationMicrophone;

  static ConnectCapability? fromWire(String raw) {
    for (final c in values) {
      if (c.name == raw) return c;
    }
    return null;
  }
}

/// Playback repeat modes exchanged across Connect peers.
enum ConnectRepeatMode {
  off,
  all,
  one;

  static ConnectRepeatMode fromWire(String? raw) => switch (raw) {
    'all' => ConnectRepeatMode.all,
    'one' => ConnectRepeatMode.one,
    _ => ConnectRepeatMode.off,
  };
}

/// Supported Connect command actions.
enum ConnectCommandAction {
  play,
  pause,
  toggle,
  next,
  prev,
  seek,
  setVolume,
  setMute,
  setShuffle,
  setRepeat,
  playQueueAt,
  replaceQueue,
  requestHandoff,
  volumeDelta;

  static ConnectCommandAction? fromWire(String? raw) {
    for (final a in values) {
      if (a.name == raw) return a;
    }
    return null;
  }
}

/// Wire message types for the Connect WebSocket channel.
enum ConnectMessageType {
  hello,
  helloAck,
  stateUpdate,
  queueRequest,
  queueResponse,
  tvPlugin,
  rawAudio,
  libraryRequest,
  libraryResponse,
  command,
  handoffRequest,
  handoffAck,
  roomCalPrepare,
  roomCalReady,
  roomCalPlaySweep,
  roomCalSweepDone,
  roomCalCancel,
  roomCalApplyProfile,
  roomCalAbToggle,
  ping,
  pong,
  error;

  bool get isCalibration => switch (this) {
    roomCalPrepare || roomCalReady || roomCalSweepDone || roomCalCancel => true,
    _ => false,
  };

  static ConnectMessageType? fromWire(String? raw) {
    for (final t in values) {
      if (t.name == raw) return t;
    }
    return null;
  }
}

/// Handoff resolution tier reported in `handoffAck`.
enum HandoffTier {
  rawPush,
  l1,
  l2,
  l3;

  String get label => switch (this) {
    HandoffTier.rawPush => 'RAW',
    HandoffTier.l1 => 'L1',
    HandoffTier.l2 => 'L2',
    HandoffTier.l3 => 'L3',
  };

  static HandoffTier? fromWire(String? raw) => switch (raw?.toUpperCase()) {
    'RAW' => HandoffTier.rawPush,
    'L1' => HandoffTier.l1,
    'L2' => HandoffTier.l2,
    'L3' => HandoffTier.l3,
    _ => null,
  };
}

/// Opaque track metadata carried across peers.
///
/// Raw OS filesystem paths are intentionally never serialized onto the wire;
/// local files are represented only by an opaque [localStreamId] registered in
/// `LocalMediaWhitelist`.
class ConnectTrackRef {
  const ConnectTrackRef({
    required this.title,
    required this.artist,
    this.sourceId = '',
    this.trackId = '',
    this.album = '',
    this.durationMs = 0,
    this.coverUrl = '',
    this.isLocal = false,
    this.localStreamId = '',
  });

  final String sourceId;
  final String trackId;
  final String title;
  final String artist;
  final String album;
  final int durationMs;
  final String coverUrl;
  final bool isLocal;
  final String localStreamId;

  Map<String, Object?> toJson() => {
    'sourceId': sourceId,
    'trackId': trackId,
    'title': title,
    'artist': artist,
    'album': album,
    'durationMs': durationMs,
    'coverUrl': coverUrl,
    'isLocal': isLocal,
    if (localStreamId.isNotEmpty) 'localStreamId': localStreamId,
  };

  factory ConnectTrackRef.fromJson(Map<String, Object?> json) =>
      ConnectTrackRef(
        sourceId: (json['sourceId'] as String?) ?? '',
        trackId: (json['trackId'] as String?) ?? '',
        title: (json['title'] as String?) ?? '',
        artist: (json['artist'] as String?) ?? '',
        album: (json['album'] as String?) ?? '',
        durationMs: (json['durationMs'] as num?)?.round() ?? 0,
        coverUrl: (json['coverUrl'] as String?) ?? '',
        isLocal: (json['isLocal'] as bool?) ?? false,
        localStreamId: (json['localStreamId'] as String?) ?? '',
      );
}

/// Lightweight playback state snapshot exchanged across peers.
///
/// High-frequency `stateUpdate` messages omit [queue] and send only
/// [queueVersion] and [queueTotal]; peers request the full queue lazily via
/// `queueRequest` / `queueResponse` when [queueVersion] changes.
class PlaybackSnapshot {
  const PlaybackSnapshot({
    required this.originDeviceId,
    required this.revision,
    required this.timestampMs,
    required this.playing,
    required this.positionMs,
    required this.positionCapturedAtMs,
    required this.durationMs,
    required this.volume,
    required this.muted,
    required this.shuffle,
    required this.repeatMode,
    this.currentTrack,
    this.queueIndex = 0,
    this.queueVersion = 0,
    this.queueTotal = 0,
    this.queue,
  });

  final String originDeviceId;
  final int revision;
  final int timestampMs;
  final bool playing;
  final int positionMs;
  final int positionCapturedAtMs;
  final int durationMs;
  final double volume;
  final bool muted;
  final bool shuffle;
  final ConnectRepeatMode repeatMode;
  final ConnectTrackRef? currentTrack;
  final int queueIndex;
  final int queueVersion;
  final int queueTotal;
  final List<ConnectTrackRef>? queue;

  /// L3 receivers need only display metadata. Source track IDs and cover URLs
  /// can themselves be signed URLs, so do not pass them to a relay receiver.
  PlaybackSnapshot forPluginRelay() {
    ConnectTrackRef metadata(ConnectTrackRef t) => ConnectTrackRef(
      title: t.title,
      artist: t.artist,
      album: t.album,
      durationMs: t.durationMs,
      isLocal: t.isLocal,
      sourceId: t.sourceId,
    );
    final current = currentTrack;
    return copyWith(
      currentTrack: current == null ? null : metadata(current),
      queue: queue?.take(200).map(metadata).toList(),
    );
  }

  PlaybackSnapshot copyWith({
    String? originDeviceId,
    int? revision,
    int? timestampMs,
    bool? playing,
    int? positionMs,
    int? positionCapturedAtMs,
    int? durationMs,
    double? volume,
    bool? muted,
    bool? shuffle,
    ConnectRepeatMode? repeatMode,
    ConnectTrackRef? currentTrack,
    int? queueIndex,
    int? queueVersion,
    int? queueTotal,
    List<ConnectTrackRef>? queue,
  }) => PlaybackSnapshot(
    originDeviceId: originDeviceId ?? this.originDeviceId,
    revision: revision ?? this.revision,
    timestampMs: timestampMs ?? this.timestampMs,
    playing: playing ?? this.playing,
    positionMs: positionMs ?? this.positionMs,
    positionCapturedAtMs: positionCapturedAtMs ?? this.positionCapturedAtMs,
    durationMs: durationMs ?? this.durationMs,
    volume: volume ?? this.volume,
    muted: muted ?? this.muted,
    shuffle: shuffle ?? this.shuffle,
    repeatMode: repeatMode ?? this.repeatMode,
    currentTrack: currentTrack ?? this.currentTrack,
    queueIndex: queueIndex ?? this.queueIndex,
    queueVersion: queueVersion ?? this.queueVersion,
    queueTotal: queueTotal ?? this.queueTotal,
    queue: queue ?? this.queue,
  );

  Map<String, Object?> toJson() => {
    'originDeviceId': originDeviceId,
    'revision': revision,
    'timestampMs': timestampMs,
    'playing': playing,
    'positionMs': positionMs,
    'positionCapturedAtMs': positionCapturedAtMs,
    'durationMs': durationMs,
    'volume': volume.clamp(0.0, 1.0),
    'muted': muted,
    'shuffle': shuffle,
    'repeatMode': repeatMode.name,
    'currentTrack': currentTrack?.toJson(),
    'queueIndex': queueIndex,
    'queueVersion': queueVersion,
    'queueTotal': queueTotal,
    if (queue != null) 'queue': queue!.map((t) => t.toJson()).toList(),
  };

  factory PlaybackSnapshot.fromJson(Map<String, Object?> json) {
    final trackRaw = json['currentTrack'];
    final queueRaw = json['queue'];
    return PlaybackSnapshot(
      originDeviceId: (json['originDeviceId'] as String?) ?? '',
      revision: (json['revision'] as num?)?.toInt() ?? 0,
      timestampMs: (json['timestampMs'] as num?)?.toInt() ?? 0,
      playing: (json['playing'] as bool?) ?? false,
      positionMs: (json['positionMs'] as num?)?.round() ?? 0,
      positionCapturedAtMs:
          (json['positionCapturedAtMs'] as num?)?.toInt() ??
          (json['timestampMs'] as num?)?.toInt() ??
          0,
      durationMs: (json['durationMs'] as num?)?.round() ?? 0,
      volume: ((json['volume'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 1.0),
      muted: (json['muted'] as bool?) ?? false,
      shuffle: (json['shuffle'] as bool?) ?? false,
      repeatMode: ConnectRepeatMode.fromWire(json['repeatMode'] as String?),
      currentTrack: trackRaw is Map
          ? ConnectTrackRef.fromJson(trackRaw.cast<String, Object?>())
          : null,
      queueIndex: (json['queueIndex'] as num?)?.toInt() ?? 0,
      queueVersion: (json['queueVersion'] as num?)?.toInt() ?? 0,
      queueTotal: (json['queueTotal'] as num?)?.toInt() ?? 0,
      queue: queueRaw is List
          ? queueRaw
                .whereType<Map>()
                .map((e) => ConnectTrackRef.fromJson(e.cast<String, Object?>()))
                .toList()
          : null,
    );
  }
}

/// Result of negotiating protocol version and capabilities between two peers.
class NegotiatedSession {
  const NegotiatedSession({
    required this.protocolVersion,
    required this.capabilities,
    required this.peerDeviceId,
    required this.peerDeviceName,
  });

  final int protocolVersion;
  final Set<ConnectCapability> capabilities;
  final String peerDeviceId;
  final String peerDeviceName;

  bool supports(ConnectCapability capability) =>
      capabilities.contains(capability);
}

/// The roles are directional and cannot be intersected like ordinary features.
const calibrationRoles = {
  ConnectCapability.roomCalibrationSpeaker,
  ConnectCapability.roomCalibrationMicrophone,
};

/// Negotiates the highest compatible protocol version and capability intersection.
NegotiatedSession negotiateSession({
  required int localVersion,
  required Set<ConnectCapability> localCapabilities,
  required int remoteVersion,
  required Iterable<String> remoteCapabilities,
  required String peerDeviceId,
  required String peerDeviceName,
}) {
  final effectiveVersion = localVersion < remoteVersion
      ? localVersion
      : remoteVersion;
  final remoteParsed = <ConnectCapability>{};
  for (final raw in remoteCapabilities) {
    final c = ConnectCapability.fromWire(raw);
    if (c != null) remoteParsed.add(c);
  }
  final common = localCapabilities.intersection(remoteParsed)
    ..removeAll(calibrationRoles);
  if (common.contains(ConnectCapability.roomCalibration)) {
    final local = localCapabilities.intersection(calibrationRoles);
    final remote = remoteParsed.intersection(calibrationRoles);
    if (local.length != 1 ||
        remote.length != 1 ||
        local.single == remote.single) {
      common.remove(ConnectCapability.roomCalibration);
    }
  }
  return NegotiatedSession(
    protocolVersion: effectiveVersion < 1 ? 1 : effectiveVersion,
    capabilities: common,
    peerDeviceId: peerDeviceId,
    peerDeviceName: peerDeviceName,
  );
}

/// Per-queue-entry L3 stream details carried by a [HandoffRequestPayload].
///
/// A handoff can contain more than one local track.  The original L3 fields on
/// [HandoffRequestPayload] describe only the currently selected track, which
/// left subsequent local queue entries without a stream route.  This optional
/// descriptor keeps every queue entry's opaque, expiring stream token and its
/// associated metadata together.  [queueIndex] refers to the index in
/// [HandoffRequestPayload.snapshot]'s queue.
class HandoffL3Track {
  const HandoffL3Track({
    required this.queueIndex,
    required this.streamToken,
    required this.streamPath,
    this.artworkPath = '',
    this.lyricsPath = '',
    this.mimeType = '',
    this.durationMs = 0,
  });

  final int queueIndex;
  final String streamToken;
  final String streamPath;
  final String artworkPath;
  final String lyricsPath;
  final String mimeType;
  final int durationMs;

  Map<String, Object?> toJson() => {
    'queueIndex': queueIndex,
    'streamToken': streamToken,
    'streamPath': streamPath,
    if (artworkPath.isNotEmpty) 'artworkPath': artworkPath,
    if (lyricsPath.isNotEmpty) 'lyricsPath': lyricsPath,
    if (mimeType.isNotEmpty) 'mimeType': mimeType,
    if (durationMs > 0) 'durationMs': durationMs,
  };

  factory HandoffL3Track.fromJson(Map<String, Object?> json) => HandoffL3Track(
    queueIndex: (json['queueIndex'] as num?)?.toInt() ?? -1,
    streamToken: (json['streamToken'] as String?) ?? '',
    streamPath: (json['streamPath'] as String?) ?? '',
    artworkPath: (json['artworkPath'] as String?) ?? '',
    lyricsPath: (json['lyricsPath'] as String?) ?? '',
    mimeType: (json['mimeType'] as String?) ?? '',
    durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
  );
}

/// Per-queue-entry L1 direct audio offer.  The paired television loads [url]
/// itself (AVPlayer handles progressive audio and HLS playlists); the source
/// does not decode or relay this track.  [queueIndex] refers to the index in
/// [HandoffRequestPayload.snapshot]'s queue.
class HandoffL1Track {
  const HandoffL1Track({
    required this.queueIndex,
    required this.url,
    this.mimeType = '',
    this.durationMs = 0,
  });

  final int queueIndex;
  final String url;
  final String mimeType;
  final int durationMs;

  Map<String, Object?> toJson() => {
    'queueIndex': queueIndex,
    'url': url,
    if (mimeType.isNotEmpty) 'mimeType': mimeType,
    if (durationMs > 0) 'durationMs': durationMs,
  };

  factory HandoffL1Track.fromJson(Map<String, Object?> json) => HandoffL1Track(
    queueIndex: (json['queueIndex'] as num?)?.toInt() ?? -1,
    url: (json['url'] as String?) ?? '',
    mimeType: (json['mimeType'] as String?) ?? '',
    durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
  );
}

/// Payload carried inside `handoffRequest` messages.
class HandoffRequestPayload {
  const HandoffRequestPayload({
    required this.handoffId,
    required this.snapshot,
    this.streamToken = '',
    this.l3StreamPath = '',
    this.l3ArtworkPath = '',
    this.l3LyricsPath = '',
    this.l3Tracks = const [],
    this.l1Tracks = const [],
  });

  final String handoffId;
  final PlaybackSnapshot snapshot;
  final String streamToken;
  final String l3StreamPath;
  final String l3ArtworkPath;
  final String l3LyricsPath;

  /// Optional per-queue-entry L3 routes.  The legacy single-track fields
  /// above remain populated for older peers and for the selected entry.
  final List<HandoffL3Track> l3Tracks;

  /// Optional per-queue-entry L1 direct audio URLs.  Only peers that
  /// negotiate `pluginDirect` receive these; older receivers ignore them.
  final List<HandoffL1Track> l1Tracks;

  Map<String, Object?> toJson() => {
    'handoffId': handoffId,
    'snapshot': snapshot.toJson(),
    if (streamToken.isNotEmpty) 'streamToken': streamToken,
    if (l3StreamPath.isNotEmpty) 'l3StreamPath': l3StreamPath,
    if (l3ArtworkPath.isNotEmpty) 'l3ArtworkPath': l3ArtworkPath,
    if (l3LyricsPath.isNotEmpty) 'l3LyricsPath': l3LyricsPath,
    if (l3Tracks.isNotEmpty)
      'l3Tracks': l3Tracks.map((track) => track.toJson()).toList(),
    if (l1Tracks.isNotEmpty)
      'l1Tracks': l1Tracks.map((track) => track.toJson()).toList(),
  };

  factory HandoffRequestPayload.fromJson(Map<String, Object?> json) {
    final l3TracksRaw = json['l3Tracks'];
    final l3Tracks = l3TracksRaw is List
        ? l3TracksRaw
              .whereType<Map>()
              .map(
                (entry) =>
                    HandoffL3Track.fromJson(entry.cast<String, Object?>()),
              )
              .where(
                (entry) =>
                    entry.queueIndex >= 0 &&
                    entry.streamToken.isNotEmpty &&
                    entry.streamPath.isNotEmpty,
              )
              .toList(growable: false)
        : const <HandoffL3Track>[];
    final l1TracksRaw = json['l1Tracks'];
    final l1Tracks = l1TracksRaw is List
        ? l1TracksRaw
              .whereType<Map>()
              .map(
                (entry) =>
                    HandoffL1Track.fromJson(entry.cast<String, Object?>()),
              )
              .where((entry) => entry.queueIndex >= 0 && entry.url.isNotEmpty)
              .toList(growable: false)
        : const <HandoffL1Track>[];
    final snapRaw = json['snapshot'];
    if (snapRaw is! Map) {
      throw const FormatException('Missing handoff snapshot');
    }
    return HandoffRequestPayload(
      handoffId: (json['handoffId'] as String?) ?? '',
      snapshot: PlaybackSnapshot.fromJson(snapRaw.cast<String, Object?>()),
      streamToken: (json['streamToken'] as String?) ?? '',
      l3StreamPath: (json['l3StreamPath'] as String?) ?? '',
      l3ArtworkPath: (json['l3ArtworkPath'] as String?) ?? '',
      l3LyricsPath: (json['l3LyricsPath'] as String?) ?? '',
      l3Tracks: l3Tracks,
      l1Tracks: l1Tracks,
    );
  }
}

/// Payload carried inside `handoffAck` messages.
class HandoffAckPayload {
  const HandoffAckPayload({
    required this.handoffId,
    required this.accepted,
    this.tier,
    this.startedAtMs = 0,
    this.error = '',
  });

  final String handoffId;
  final bool accepted;
  final HandoffTier? tier;
  final int startedAtMs;
  final String error;

  Map<String, Object?> toJson() => {
    'handoffId': handoffId,
    'accepted': accepted,
    if (tier != null) 'tier': tier!.label,
    'startedAtMs': startedAtMs,
    if (error.isNotEmpty) 'error': error,
  };

  factory HandoffAckPayload.fromJson(Map<String, Object?> json) =>
      HandoffAckPayload(
        handoffId: (json['handoffId'] as String?) ?? '',
        accepted: (json['accepted'] as bool?) ?? false,
        tier: HandoffTier.fromWire(json['tier'] as String?),
        startedAtMs: (json['startedAtMs'] as num?)?.toInt() ?? 0,
        error: (json['error'] as String?) ?? '',
      );
}

/// JSON envelope for every Connect WebSocket message.
class ConnectMessage {
  const ConnectMessage({
    required this.type,
    required this.id,
    this.payload = const {},
  });

  final ConnectMessageType type;
  final String id;
  final Map<String, Object?> payload;

  Map<String, Object?> toJson() => {
    'type': type.name,
    'id': id,
    'payload': payload,
  };

  String encode() => jsonEncode(toJson());

  bool get isValidCalibration =>
      type.isCalibration && id.length <= 128 && id.trim().isNotEmpty;

  static ConnectMessage? tryDecode(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final rawType = decoded['type'];
      final id = decoded['id'] ?? '';
      if (rawType is! String || id is! String) return null;
      final type = ConnectMessageType.fromWire(rawType);
      if (type == null) return null;
      final payloadRaw = decoded['payload'];
      if (type.isCalibration && payloadRaw is! Map) return null;
      final message = ConnectMessage(
        type: type,
        id: id,
        payload: payloadRaw is Map
            ? payloadRaw.cast<String, Object?>()
            : const {},
      );
      if (type.isCalibration && !message.isValidCalibration) return null;
      return message;
    } on FormatException {
      return null;
    }
  }
}

/// Multi-address pairing URI payload (`ypmconnect://v1?...`) encoded into QR codes.
class PairingPayload {
  const PairingPayload({
    required this.hosts,
    required this.port,
    required this.fingerprintSha256,
    required this.code,
    required this.deviceId,
    required this.deviceName,
  });

  final List<String> hosts;
  final int port;
  final String fingerprintSha256;
  final String code;
  final String deviceId;
  final String deviceName;

  /// Encodes into a compact `ypmconnect://v1?...` URI safe for QR codes and copy/paste.
  String toUriString() {
    final uri = Uri(
      scheme: 'ypmconnect',
      host: 'v1',
      queryParameters: {
        'hosts': hosts.join(','),
        'port': port.toString(),
        'fp': fingerprintSha256.toLowerCase(),
        'code': code,
        'id': deviceId,
        'name': deviceName,
      },
    );
    return uri.toString();
  }

  /// Parses a `ypmconnect://v1?...` URI string; returns null if malformed.
  static PairingPayload? tryParse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme != 'ypmconnect' || uri.host != 'v1') {
      return null;
    }
    final q = uri.queryParameters;
    final port = int.tryParse(q['port'] ?? '');
    final fp = (q['fp'] ?? '').toLowerCase();
    final code = q['code'] ?? '';
    final id = q['id'] ?? '';
    final name = q['name'] ?? '';
    final hosts = (q['hosts'] ?? '')
        .split(',')
        .map((h) => h.trim())
        .where((h) => h.isNotEmpty)
        .toList();
    if (port == null || port <= 0 || port > 65535) return null;
    if (hosts.isEmpty || fp.length != 64 || code.isEmpty || id.isEmpty) {
      return null;
    }
    return PairingPayload(
      hosts: hosts,
      port: port,
      fingerprintSha256: fp,
      code: code,
      deviceId: id,
      deviceName: name.isEmpty ? 'Music Player' : name,
    );
  }
}
