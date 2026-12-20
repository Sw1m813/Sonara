// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'local_media_registry.dart';
import 'protocol.dart';
import 'tls_security.dart';

/// Single diagnostic log entry captured by the Connect transport.
class DiagnosticLogEntry {
  const DiagnosticLogEntry({
    required this.timestampMs,
    required this.level,
    required this.category,
    required this.message,
  });

  final int timestampMs;
  final String level;
  final String category;
  final String message;

  String format() {
    final dt = DateTime.fromMillisecondsSinceEpoch(timestampMs);
    String two(int v) => v.toString().padLeft(2, '0');
    return '[${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}] [$level/$category] $message';
  }
}

/// Bounded ring buffer holding the last [capacity] diagnostic log lines.
class DiagnosticLog {
  DiagnosticLog({this.capacity = 50});

  final int capacity;
  final Queue<DiagnosticLogEntry> _entries = Queue<DiagnosticLogEntry>();

  List<DiagnosticLogEntry> get entries => _entries.toList(growable: false);

  void add(String level, String category, String message) {
    if (_entries.length >= capacity) _entries.removeFirst();
    _entries.addLast(
      DiagnosticLogEntry(
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        level: level,
        category: category,
        message: message,
      ),
    );
  }

  void clear() => _entries.clear();

  String asText() => _entries.map((e) => e.format()).join('\n');
}

/// Active WebSocket peer connected to [ConnectServer].
class ConnectedPeerSession {
  ConnectedPeerSession({
    required this.socket,
    required this.record,
    required this.negotiated,
  });

  final WebSocket socket;
  final PairedDeviceRecord record;
  NegotiatedSession negotiated;
}

/// Enumerates local candidate addresses (LAN IPv4, Tailscale, IPv6) for pairing QR.
Future<List<String>> listCandidateAddresses() async {
  final ipv4 = <String>[];
  final tailscale = <String>[];
  final ipv6 = <String>[];
  try {
    final ifaces = await NetworkInterface.list(
      includeLoopback: false,
      includeLinkLocal: false,
    );
    for (final iface in ifaces) {
      for (final addr in iface.addresses) {
        if (addr.isLoopback) continue;
        if (addr.type == InternetAddressType.IPv4) {
          final ip = addr.address;
          if (_isTailscaleIpv4(ip)) {
            tailscale.add(ip);
          } else {
            ipv4.add(ip);
          }
        } else if (addr.type == InternetAddressType.IPv6) {
          final ip = addr.address.split('%').first;
          if (!ip.startsWith('fe80:')) {
            ipv6.add(ip);
          }
        }
      }
    }
  } catch (_) {
    // Best-effort enumeration.
  }
  return [...ipv4, ...tailscale, ...ipv6];
}

bool _isTailscaleIpv4(String ip) {
  final parts = ip.split('.');
  if (parts.length != 4) return false;
  final a = int.tryParse(parts[0]) ?? -1;
  final b = int.tryParse(parts[1]) ?? -1;
  return a == 100 && b >= 64 && b <= 127;
}

/// Encrypted (`wss://` / `https://`) Connect server hosting control WS,
/// pairing endpoint, and whitelisted L3 Range audio/artwork/lyrics endpoints.
class ConnectServer {
  ConnectServer({
    required this.identity,
    required this.pairingManager,
    required this.mediaWhitelist,
    required this.deviceId,
    required this.deviceName,
    required this.capabilities,
    required this.diagnostics,
    this.onSnapshotRequested,
    this.onMessage,
    this.onPeersChanged,
  });

  final SelfSignedTlsIdentity identity;
  final PairingManager pairingManager;
  final LocalMediaWhitelist mediaWhitelist;
  final String deviceId;
  final String deviceName;
  final Set<ConnectCapability> capabilities;
  final DiagnosticLog diagnostics;

  final PlaybackSnapshot? Function()? onSnapshotRequested;
  final Future<void> Function(
    ConnectedPeerSession peer,
    ConnectMessage message,
  )? onMessage;
  final void Function(List<ConnectedPeerSession> peers)? onPeersChanged;

  HttpServer? _server;
  final Map<String, ConnectedPeerSession> _peers = {};

  bool get isRunning => _server != null;
  int get port => _server?.port ?? 0;
  List<ConnectedPeerSession> get peers => _peers.values.toList(growable: false);

  /// Starts listening with TLS on [port] (falls back to ephemeral `0` on collision if allowed).
  Future<int> start({
    int port = ypmConnectDefaultPort,
    InternetAddress? bindAddress,
    bool fallbackToEphemeral = true,
  }) async {
    if (_server != null) return _server!.port;
    final ctx = identity.toSecurityContext();
    final addr = bindAddress ?? InternetAddress.anyIPv4;
    try {
      _server = await HttpServer.bindSecure(addr, port, ctx, shared: false);
    } on SocketException {
      if (!fallbackToEphemeral || port == 0) rethrow;
      _server = await HttpServer.bindSecure(addr, 0, ctx, shared: false);
    }
    if (!pairingManager.hasValidCode) {
      pairingManager.rotateCode();
    }
    _server!.listen(
      _handleRequest,
      onError: (Object err) {
        diagnostics.add('E', 'server', 'Listener error: $err');
      },
    );
    diagnostics.add('I', 'server', 'Listening on https/wss port ${_server!.port}');
    return _server!.port;
  }

  /// Stops the server and closes all connected peer sockets cleanly.
  Future<void> stop() async {
    final s = _server;
    _server = null;
    for (final peer in _peers.values.toList()) {
      try {
        await peer.socket.close();
      } catch (_) {}
    }
    _peers.clear();
    onPeersChanged?.call(const []);
    if (s != null) {
      await s.close(force: true);
      diagnostics.add('I', 'server', 'Server stopped');
    }
  }

  /// Broadcasts a message to all connected authenticated peers.
  void broadcast(ConnectMessage message, {String? excludeDeviceId}) {
    final raw = message.encode();
    for (final peer in _peers.values.toList()) {
      if (excludeDeviceId != null && peer.record.deviceId == excludeDeviceId) {
        continue;
      }
      if (peer.socket.readyState != WebSocket.open) continue;
      try {
        peer.socket.add(raw);
      } catch (e) {
        diagnostics.add('W', 'ws', 'Send failed to ${peer.record.deviceName}: $e');
      }
    }
  }

  void sendTo(String peerDeviceId, ConnectMessage message) {
    final peer = _peers[peerDeviceId];
    if (peer == null || peer.socket.readyState != WebSocket.open) return;
    try {
      peer.socket.add(message.encode());
    } catch (e) {
      diagnostics.add('W', 'ws', 'Send failed to $peerDeviceId: $e');
    }
  }

  Future<void> _handleRequest(HttpRequest req) async {
    try {
      final path = req.uri.path;
      if (req.method == 'GET' && path == '/health') {
        await _writeJson(req.response, HttpStatus.ok, {
          'ok': true,
          'protocolVersion': ypmConnectProtocolVersion,
          'deviceId': deviceId,
          'deviceName': deviceName,
          'fingerprintSha256': identity.fingerprintSha256,
        });
        return;
      }
      if (req.method == 'POST' && path == '/pair') {
        await _handlePair(req);
        return;
      }
      if (path == '/ws') {
        await _handleWebSocket(req);
        return;
      }
      if (req.method == 'GET' && path.startsWith('/stream/')) {
        await _handleStream(req, path.substring('/stream/'.length));
        return;
      }
      if (req.method == 'GET' && path.startsWith('/artwork/')) {
        await _handleArtwork(req, path.substring('/artwork/'.length));
        return;
      }
      if (req.method == 'GET' && path.startsWith('/lyrics/')) {
        await _handleLyrics(req, path.substring('/lyrics/'.length));
        return;
      }
      await _writeJson(req.response, HttpStatus.notFound, {'error': 'not_found'});
    } catch (e) {
      diagnostics.add('E', 'http', 'Request ${req.uri.path} failed: $e');
      try {
        await _writeJson(
          req.response,
          HttpStatus.internalServerError,
          {'error': 'internal_error'},
        );
      } catch (_) {}
    }
  }

  Future<void> _handlePair(HttpRequest req) async {
    final bodyStr = await utf8.decoder.bind(req).join();
    Map<String, Object?> body;
    try {
      final parsed = jsonDecode(bodyStr);
      if (parsed is! Map) throw const FormatException('Expected object');
      body = parsed.cast<String, Object?>();
    } on FormatException {
      await _writeJson(req.response, HttpStatus.badRequest, {'error': 'invalid_json'});
      return;
    }

    final code = (body['code'] as String?) ?? '';
    final peerId = (body['deviceId'] as String?) ?? '';
    final peerName = (body['deviceName'] as String?) ?? 'Music Player';
    final peerPort = (body['port'] as num?)?.toInt() ?? ypmConnectDefaultPort;
    final peerFp = (body['fingerprintSha256'] as String?) ?? '';
    final remoteIp = req.connectionInfo?.remoteAddress.address ?? '';
    final hosts = <String>[
      if (remoteIp.isNotEmpty) remoteIp,
      ...((body['hosts'] as List?) ?? const []).whereType<String>(),
    ];

    if (peerId.isEmpty) {
      await _writeJson(req.response, HttpStatus.badRequest, {'error': 'missing_device_id'});
      return;
    }
    final record = pairingManager.completePairing(
      submittedCode: code,
      peerDeviceId: peerId,
      peerDeviceName: peerName,
      peerHosts: hosts.toSet().toList(),
      peerPort: peerPort,
      peerFingerprintSha256: peerFp,
    );
    if (record == null) {
      diagnostics.add('W', 'pair', 'Rejected pairing attempt from $peerName ($remoteIp)');
      await _writeJson(req.response, HttpStatus.unauthorized, {'error': 'invalid_or_expired_code'});
      return;
    }
    diagnostics.add('I', 'pair', 'Paired device $peerName ($peerId)');
    await _writeJson(req.response, HttpStatus.ok, {
      'token': record.token,
      'deviceId': deviceId,
      'deviceName': deviceName,
      'fingerprintSha256': identity.fingerprintSha256,
      'protocolVersion': ypmConnectProtocolVersion,
      'capabilities': capabilities.map((c) => c.name).toList(),
    });
  }

  Future<void> _handleWebSocket(HttpRequest req) async {
    final record = pairingManager.verifyBearerHeader(
      req.headers.value(HttpHeaders.authorizationHeader),
    );
    if (record == null) {
      diagnostics.add('W', 'ws', 'Unauthorized WS upgrade rejected');
      await _writeJson(req.response, HttpStatus.unauthorized, {'error': 'unauthorized'});
      return;
    }
    final ws = await WebSocketTransformer.upgrade(req);
    final initial = NegotiatedSession(
      protocolVersion: ypmConnectProtocolVersion,
      capabilities: capabilities,
      peerDeviceId: record.deviceId,
      peerDeviceName: record.deviceName,
    );
    final peer = ConnectedPeerSession(
      socket: ws,
      record: record,
      negotiated: initial,
    );
    _peers[record.deviceId] = peer;
    onPeersChanged?.call(peers);
    diagnostics.add('I', 'ws', 'Peer connected: ${record.deviceName}');

    // Send helloAck immediately with current snapshot when available.
    final snap = onSnapshotRequested?.call();
    ws.add(
      ConnectMessage(
        type: ConnectMessageType.helloAck,
        id: 'server-hello',
        payload: {
          'protocolVersion': ypmConnectProtocolVersion,
          'capabilities': capabilities.map((c) => c.name).toList(),
          'deviceId': deviceId,
          'deviceName': deviceName,
          if (snap != null) 'snapshot': snap.toJson(),
        },
      ).encode(),
    );

    ws.listen(
      (dynamic raw) async {
        if (raw is! String) return;
        final msg = ConnectMessage.tryDecode(raw);
        if (msg == null) return;
        if (msg.type == ConnectMessageType.hello) {
          final negotiated = negotiateSession(
            localVersion: ypmConnectProtocolVersion,
            localCapabilities: capabilities,
            remoteVersion: (msg.payload['protocolVersion'] as num?)?.toInt() ?? 1,
            remoteCapabilities:
                ((msg.payload['capabilities'] as List?) ?? const []).whereType<String>(),
            peerDeviceId: record.deviceId,
            peerDeviceName:
                (msg.payload['deviceName'] as String?) ?? record.deviceName,
          );
          peer.negotiated = negotiated;
          if (ws.readyState != WebSocket.open) return;
          ws.add(
            ConnectMessage(
              type: ConnectMessageType.helloAck,
              id: msg.id,
              payload: {
                'protocolVersion': negotiated.protocolVersion,
                'capabilities': negotiated.capabilities.map((c) => c.name).toList(),
                'deviceId': deviceId,
                'deviceName': deviceName,
                if (onSnapshotRequested?.call() case final s?)
                  'snapshot': s.toJson(),
              },
            ).encode(),
          );
          return;
        }
        if (msg.type == ConnectMessageType.ping) {
          if (ws.readyState != WebSocket.open) return;
          ws.add(
            ConnectMessage(
              type: ConnectMessageType.pong,
              id: msg.id,
              payload: {
                'clientSentAtMs': msg.payload['sentAtMs'] ?? 0,
                'serverAtMs': DateTime.now().millisecondsSinceEpoch,
              },
            ).encode(),
          );
          return;
        }
        await onMessage?.call(peer, msg);
      },
      onDone: () {
        if (identical(_peers[record.deviceId], peer)) {
          _peers.remove(record.deviceId);
          onPeersChanged?.call(peers);
        }
        diagnostics.add('I', 'ws', 'Peer disconnected: ${record.deviceName}');
      },
      onError: (Object err) {
        diagnostics.add('W', 'ws', 'Socket error (${record.deviceName}): $err');
      },
    );
  }

  bool _isAuthorizedForMedia(HttpRequest req, String streamId) {
    final bearerOk =
        pairingManager.verifyBearerHeader(
          req.headers.value(HttpHeaders.authorizationHeader),
        ) !=
        null;
    if (bearerOk) return true;
    final token = req.uri.queryParameters['token'];
    return mediaWhitelist.validateStreamToken(streamId, token);
  }

  Future<void> _handleStream(HttpRequest req, String streamId) async {
    final decoded = Uri.decodeComponent(streamId);
    if (!_isAuthorizedForMedia(req, decoded)) {
      await _writeJson(req.response, HttpStatus.unauthorized, {'error': 'unauthorized'});
      return;
    }
    final entry = mediaWhitelist.lookup(decoded);
    if (entry == null) {
      await _writeJson(req.response, HttpStatus.notFound, {'error': 'not_found'});
      return;
    }
    final file = File(entry.filePath);
    final total = await file.length();
    final res = req.response;
    res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    res.headers.set(HttpHeaders.contentTypeHeader, entry.mimeType);

    final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final spec = rangeHeader.substring(6).split(',').first.trim();
      final parts = spec.split('-');
      if (parts.length == 2) {
        final start = parts[0].isEmpty ? 0 : int.tryParse(parts[0]);
        final endRaw = parts[1].isEmpty ? total - 1 : int.tryParse(parts[1]);
        if (start != null && endRaw != null && start >= 0 && start < total) {
          final end = endRaw >= total ? total - 1 : endRaw;
          if (end >= start) {
            final len = end - start + 1;
            res.statusCode = HttpStatus.partialContent;
            res.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-$end/$total',
            );
            res.contentLength = len;
            await res.addStream(file.openRead(start, end + 1));
            await res.close();
            return;
          }
        }
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
        await res.close();
        return;
      }
    }

    res.statusCode = HttpStatus.ok;
    res.contentLength = total;
    await res.addStream(file.openRead());
    await res.close();
  }

  Future<void> _handleArtwork(HttpRequest req, String streamId) async {
    final decoded = Uri.decodeComponent(streamId);
    if (!_isAuthorizedForMedia(req, decoded)) {
      await _writeJson(req.response, HttpStatus.unauthorized, {'error': 'unauthorized'});
      return;
    }
    final entry = mediaWhitelist.lookup(decoded);
    if (entry == null) {
      await _writeJson(req.response, HttpStatus.notFound, {'error': 'not_found'});
      return;
    }
    if (entry.artworkBytes != null && entry.artworkBytes!.isNotEmpty) {
      req.response.statusCode = HttpStatus.ok;
      req.response.headers.set(HttpHeaders.contentTypeHeader, entry.artworkMimeType);
      req.response.contentLength = entry.artworkBytes!.length;
      req.response.add(entry.artworkBytes!);
      await req.response.close();
      return;
    }
    if (entry.artworkPath != null) {
      final artFile = File(entry.artworkPath!);
      if (await artFile.exists()) {
        final len = await artFile.length();
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set(HttpHeaders.contentTypeHeader, entry.artworkMimeType);
        req.response.contentLength = len;
        await req.response.addStream(artFile.openRead());
        await req.response.close();
        return;
      }
    }
    await _writeJson(req.response, HttpStatus.notFound, {'error': 'no_artwork'});
  }

  Future<void> _handleLyrics(HttpRequest req, String streamId) async {
    final decoded = Uri.decodeComponent(streamId);
    if (!_isAuthorizedForMedia(req, decoded)) {
      await _writeJson(req.response, HttpStatus.unauthorized, {'error': 'unauthorized'});
      return;
    }
    final entry = mediaWhitelist.lookup(decoded);
    if (entry == null || entry.lyricsText == null || entry.lyricsText!.isEmpty) {
      await _writeJson(req.response, HttpStatus.notFound, {'error': 'no_lyrics'});
      return;
    }
    final bytes = utf8.encode(entry.lyricsText!);
    req.response.statusCode = HttpStatus.ok;
    req.response.headers.set(
      HttpHeaders.contentTypeHeader,
      'text/plain; charset=utf-8',
    );
    req.response.contentLength = bytes.length;
    req.response.add(bytes);
    await req.response.close();
  }

  static Future<void> _writeJson(
    HttpResponse res,
    int status,
    Map<String, Object?> body,
  ) async {
    final bytes = utf8.encode(jsonEncode(body));
    res.statusCode = status;
    res.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
    res.contentLength = bytes.length;
    res.add(bytes);
    await res.close();
  }
}
