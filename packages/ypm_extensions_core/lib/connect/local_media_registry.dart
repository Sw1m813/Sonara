// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// Whitelisted local audio entry exposed under an opaque random `streamId`.
class LocalMediaEntry {
  const LocalMediaEntry({
    required this.streamId,
    required this.filePath,
    this.mimeType = 'application/octet-stream',
    this.artworkPath,
    this.artworkBytes,
    this.artworkMimeType = 'image/jpeg',
    this.lyricsText,
  });

  final String streamId;
  final String filePath;
  final String mimeType;
  final String? artworkPath;
  final Uint8List? artworkBytes;
  final String artworkMimeType;
  final String? lyricsText;
}

class _ScopedStreamToken {
  _ScopedStreamToken({
    required this.streamId,
    required this.expiresAtMs,
  });

  final String streamId;
  final int expiresAtMs;
}

/// Strict whitelist mapping opaque stream IDs to local audio files.
///
/// Rejects path traversal attempts and enforces scoped expiring tokens so
/// remote peers can never probe arbitrary filesystem paths.
class LocalMediaWhitelist {
  LocalMediaWhitelist({Random? random}) : _rng = random ?? Random.secure();

  final Random _rng;
  final Map<String, LocalMediaEntry> _entries = {};
  final Map<String, String> _pathToId = {};
  final Map<String, _ScopedStreamToken> _tokens = {};

  /// Registers a local audio file and returns its stable opaque `streamId`.
  String register({
    required String filePath,
    String? artworkPath,
    Uint8List? artworkBytes,
    String artworkMimeType = 'image/jpeg',
    String? lyricsText,
  }) {
    final normalized = p.normalize(p.absolute(filePath));
    final existingId = _pathToId[normalized];
    final streamId = existingId ?? _randomHex(16);
    _entries[streamId] = LocalMediaEntry(
      streamId: streamId,
      filePath: normalized,
      mimeType: inferAudioMimeType(normalized),
      artworkPath: artworkPath == null ? null : p.normalize(p.absolute(artworkPath)),
      artworkBytes: artworkBytes,
      artworkMimeType: artworkMimeType,
      lyricsText: lyricsText,
    );
    _pathToId[normalized] = streamId;
    return streamId;
  }

  /// Issues a short-lived token scoped strictly to [streamId].
  String issueStreamToken(
    String streamId, {
    Duration ttl = const Duration(hours: 6),
    int? nowMs,
  }) {
    if (!_isSafeId(streamId) || !_entries.containsKey(streamId)) {
      throw ArgumentError.value(streamId, 'streamId', 'Unknown stream ID');
    }
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    _prune(now);
    final token = _randomHex(24);
    _tokens[token] = _ScopedStreamToken(
      streamId: streamId,
      expiresAtMs: now + ttl.inMilliseconds,
    );
    return token;
  }

  /// Validates a scoped token against [streamId] using constant-time equality.
  bool validateStreamToken(String streamId, String? token, {int? nowMs}) {
    if (token == null || token.isEmpty || !_isSafeId(streamId)) return false;
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    _prune(now);
    final entry = _tokens[token];
    if (entry == null) return false;
    return _constantTimeEquals(entry.streamId, streamId);
  }

  /// Looks up a whitelisted entry; strictly rejects traversal patterns.
  LocalMediaEntry? lookup(String streamId) {
    if (!_isSafeId(streamId)) return null;
    final entry = _entries[streamId];
    if (entry == null) return null;
    if (!File(entry.filePath).existsSync()) return null;
    return entry;
  }

  void remove(String streamId) {
    final removed = _entries.remove(streamId);
    if (removed != null) {
      _pathToId.remove(removed.filePath);
    }
    _tokens.removeWhere((_, v) => v.streamId == streamId);
  }

  void clear() {
    _entries.clear();
    _pathToId.clear();
    _tokens.clear();
  }

  void _prune(int nowMs) {
    _tokens.removeWhere((_, v) => v.expiresAtMs < nowMs);
  }

  String _randomHex(int byteCount) {
    final bytes = List<int>.generate(byteCount, (_) => _rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static bool _isSafeId(String id) {
    if (id.isEmpty || id.length > 128) return false;
    if (id.contains('..') ||
        id.contains('/') ||
        id.contains('\\') ||
        id.contains(':')) {
      return false;
    }
    return RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id);
  }

  static bool _constantTimeEquals(String a, String b) {
    final ba = utf8.encode(a);
    final bb = utf8.encode(b);
    if (ba.length != bb.length) return false;
    var diff = 0;
    for (var i = 0; i < ba.length; i++) {
      diff |= ba[i] ^ bb[i];
    }
    return diff == 0;
  }

  static String inferAudioMimeType(String filePath) {
    final ext = p.extension(filePath).toLowerCase();
    return switch (ext) {
      '.flac' => 'audio/flac',
      '.mp3' => 'audio/mpeg',
      '.m4a' || '.aac' || '.mp4' => 'audio/mp4',
      '.wav' => 'audio/wav',
      '.ogg' || '.opus' => 'audio/ogg',
      '.ape' => 'audio/x-ape',
      '.wv' => 'audio/x-wavpack',
      _ => 'application/octet-stream',
    };
  }
}
