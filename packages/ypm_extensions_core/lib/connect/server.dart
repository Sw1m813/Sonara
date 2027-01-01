// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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
  bool helloReceived = false;
}

const List<String> _virtualIfaceTokens = [
  'wintun',
  'utun',
  'clash',
  'mihomo',
  'sing-box',
  'singbox',
  'meta',
  'vethernet',
  'wsl',
  'hyper-v',
  'docker',
  'vmware',
  'virtualbox',
  'vbox',
  'vgate',
  'zerotier',
  'radmin',
  'hamachi',
  'npcap',
  'loopback',
  'tailscale',
];

/// Returns `true` when [name] matches a common VPN, proxy TUN, or hypervisor virtual adapter.
bool isIgnoredVirtualInterfaceName(String name) {
  final lower = name.trim().toLowerCase();
  if (lower.isEmpty) return false;
  for (final token in _virtualIfaceTokens) {
    if (lower.contains(token)) return true;
  }
  return false;
}

/// Returns `true` when [ip] should not be advertised for LAN pairing/discovery
/// (fake-IP ranges, link-local, and IPv6 ULA such as proxy TUN `fdfd::...`).
bool isExcludedAddress(String ip, {required bool isIpv6}) {
  final clean = ip.trim().toLowerCase().split('%').first;
  if (clean.isEmpty) return true;
  if (isIpv6) {
    return clean.startsWith('fe80:') ||
        clean.startsWith('fc') ||
        clean.startsWith('fd') ||
        clean == '::1';
  }
  if (clean.startsWith('127.') || clean.startsWith('169.254.')) return true;
  final parts = clean.split('.');
  if (parts.length != 4) return true;
  final a = int.tryParse(parts[0]) ?? -1;
  final b = int.tryParse(parts[1]) ?? -1;
  // RFC 2544 benchmarking block widely used by Clash/Mihomo Fake-IP.
  if (a == 198 && (b == 18 || b == 19)) return true;
  return false;
}

bool _isRfc1918Ipv4(String ip) {
  final parts = ip.split('.');
  if (parts.length != 4) return false;
  final a = int.tryParse(parts[0]) ?? -1;
  final b = int.tryParse(parts[1]) ?? -1;
  return a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168);
}

/// Pure address ranker useful for unit tests and [listCandidateAddresses].
List<String> filterCandidateAddresses(
  List<({String interfaceName, String address, bool isIpv6})> raw,
) {
  final lanIpv4 = <String>[];
  final otherIpv4 = <String>[];
  final tailscale = <String>[];
  final virtualIpv4 = <String>[];
  final globalIpv6 = <String>[];
  final seen = <String>{};

  for (final entry in raw) {
    final ip = entry.address.trim().split('%').first;
    if (isExcludedAddress(ip, isIpv6: entry.isIpv6)) continue;
    if (!seen.add(ip)) continue;
    final isVirtual = isIgnoredVirtualInterfaceName(entry.interfaceName);
    if (entry.isIpv6) {
      if (!isVirtual) globalIpv6.add(ip);
      continue;
    }
    if (_isTailscaleIpv4(ip)) {
      tailscale.add(ip);
    } else if (isVirtual) {
      virtualIpv4.add(ip);
    } else if (_isRfc1918Ipv4(ip)) {
      lanIpv4.add(ip);
    } else {
      otherIpv4.add(ip);
    }
  }

  return [
    ...lanIpv4,
    ...otherIpv4,
    ...tailscale,
    if (lanIpv4.isEmpty && otherIpv4.isEmpty) ...virtualIpv4,
    ...globalIpv6,
  ];
}

/// Enumerates local candidate addresses prioritized for reliable LAN pairing
/// (real LAN IPv4 -> other real IPv4 -> Tailscale -> global IPv6).
Future<List<String>> listCandidateAddresses() async {
  final raw = <({String interfaceName, String address, bool isIpv6})>[];
  try {
    final ifaces = await NetworkInterface.list(
      includeLoopback: false,
      includeLinkLocal: false,
    );
    for (final iface in ifaces) {
      for (final addr in iface.addresses) {
        if (addr.isLoopback) continue;
        if (addr.type == InternetAddressType.IPv4) {
          raw.add((
            interfaceName: iface.name,
            address: addr.address,
            isIpv6: false,
          ));
        } else if (addr.type == InternetAddressType.IPv6) {
          raw.add((
            interfaceName: iface.name,
            address: addr.address,
            isIpv6: true,
          ));
        }
      }
    }
  } catch (_) {
    // Best-effort enumeration.
  }
  return filterCandidateAddresses(raw);
}

/// Returns real (non-virtual) IPv4 addresses alongside their interface names
/// for multi-NIC LAN broadcast discovery.
Future<List<String>> listLanBroadcastIpv4Addresses() async {
  final out = <String>[];
  final seen = <String>{};
  try {
    final ifaces = await NetworkInterface.list(
      includeLoopback: false,
      includeLinkLocal: false,
      type: InternetAddressType.IPv4,
    );
    for (final iface in ifaces) {
      if (isIgnoredVirtualInterfaceName(iface.name)) continue;
      for (final addr in iface.addresses) {
        if (addr.isLoopback) continue;
        final ip = addr.address.trim();
        if (isExcludedAddress(ip, isIpv6: false)) continue;
        if (_isTailscaleIpv4(ip)) continue;
        if (seen.add(ip)) out.add(ip);
      }
    }
  } catch (_) {
    // Best-effort enumeration.
  }
  return out;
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
    this.onPairRequested,
    this.onDevicePaired,
    this.onWatchRequest,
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
  )?
  onMessage;
  final void Function(List<ConnectedPeerSession> peers)? onPeersChanged;
  final void Function(IncomingPairRequest request)? onPairRequested;
  final void Function(PairedDeviceRecord record)? onDevicePaired;
  final Future<Map<String, Object?>> Function(
    Map<String, Object?> request,
    bool Function() connected,
  )?
  onWatchRequest;
  DateTime? _lastWatchRequest;
  int _pluginTransfers = 0;

  HttpServer? _server;
  final Map<String, ConnectedPeerSession> _peers = {};
  final Map<String, int> _pairRequestByIpMs = {};
  final Map<String, Queue<int>> _pairAttemptsByIpMs = {};
  final Queue<int> _globalPairRequestMs = Queue<int>();
  int _pinLockedUntilMs = 0;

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
    Future<HttpServer> bindWith(int targetPort) async {
      if (bindAddress != null) {
        return HttpServer.bindSecure(
          bindAddress,
          targetPort,
          ctx,
          shared: false,
        );
      }
      try {
        return await HttpServer.bindSecure(
          InternetAddress.anyIPv6,
          targetPort,
          ctx,
          v6Only: false,
          shared: false,
        );
      } on SocketException {
        return HttpServer.bindSecure(
          InternetAddress.anyIPv4,
          targetPort,
          ctx,
          shared: false,
        );
      }
    }

    try {
      _server = await bindWith(port);
    } on SocketException {
      if (!fallbackToEphemeral || port == 0) rethrow;
      _server = await bindWith(0);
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
    diagnostics.add(
      'I',
      'server',
      'Listening on https/wss port ${_server!.port}',
    );
    return _server!.port;
  }

  /// Stops the server and closes all connected peer sockets cleanly.
  Future<void> stop() async {
    final s = _server;
    _server = null;
    mediaWhitelist.clearPlugins();
    final closing = _peers.values.toList();
    _peers.clear();
    onPeersChanged?.call(const []);
    for (final peer in closing) {
      try {
        await peer.socket.close().timeout(const Duration(seconds: 1));
      } catch (_) {}
    }
    if (s != null) {
      await s.close(force: true);
      diagnostics.add('I', 'server', 'Server stopped');
    }
  }

  /// Broadcasts a message to all connected authenticated peers.
  void broadcast(ConnectMessage message, {String? excludeDeviceId}) {
    if (message.type.isCalibration) return;
    final raw = message.encode();
    for (final peer in _peers.values.toList()) {
      if (excludeDeviceId != null && peer.record.deviceId == excludeDeviceId) {
        continue;
      }
      if (peer.socket.readyState != WebSocket.open) continue;
      try {
        peer.socket.add(raw);
      } catch (e) {
        diagnostics.add(
          'W',
          'ws',
          'Send failed to ${peer.record.deviceName}: $e',
        );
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

  /// Closes and removes an active inbound peer session by [peerDeviceId].
  Future<void> disconnectPeer(String peerDeviceId) async {
    final peer = _peers.remove(peerDeviceId);
    mediaWhitelist.clearPlugins(peerId: peerDeviceId);
    if (peer == null) return;
    try {
      await peer.socket.close().timeout(const Duration(seconds: 1));
    } catch (_) {}
    onPeersChanged?.call(peers);
    diagnostics.add('I', 'ws', 'Disconnected peer: ${peer.record.deviceName}');
  }

  Future<void> _handleRequest(HttpRequest req) async {
    try {
      final path = req.uri.path;
      if (req.method == 'POST' &&
          path == '/watch/v1' &&
          onWatchRequest != null) {
        await _handleWatch(req);
        return;
      }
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
      if (req.method == 'POST' && path == '/pair/request') {
        await _handlePairRequest(req);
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
      await _writeJson(req.response, HttpStatus.notFound, {
        'error': 'not_found',
      });
    } catch (e) {
      diagnostics.add('E', 'http', 'Request ${req.uri.path} failed: $e');
      try {
        await _writeJson(req.response, HttpStatus.internalServerError, {
          'error': 'internal_error',
        });
      } catch (_) {}
    }
  }

  // watchOS allows URLSession HTTPS for remotes. Keep this transport separate
  // from WebSocket sessions, queue handoff, streams and peer discovery.
  Future<void> _handleWatch(HttpRequest req) async {
    final server = _server;
    final response = req.response;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    final header = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
    final token = header.startsWith('Bearer ') ? header.substring(7) : '';
    bool authorized() =>
        token.length == 64 &&
        server != null &&
        identical(server, _server) &&
        pairingManager.devices.any(
          (peer) =>
              peer.token.isNotEmpty &&
              SelfSignedTlsIdentity.constantTimeEquals(
                watchAccessToken(peer.token, deviceId),
                token,
              ),
        );
    if (!authorized()) {
      await _writeJson(response, HttpStatus.unauthorized, {
        'error': 'unauthorized',
      });
      return;
    }
    if (req.contentLength > 4096) {
      await _writeJson(response, HttpStatus.requestEntityTooLarge, {
        'error': 'invalid',
      });
      return;
    }
    final bytes = <int>[];
    await for (final part in req.timeout(const Duration(seconds: 5))) {
      if (bytes.length + part.length > 4096) {
        await _writeJson(response, HttpStatus.requestEntityTooLarge, {
          'error': 'invalid',
        });
        return;
      }
      bytes.addAll(part);
    }
    final Map<String, Object?> request;
    try {
      final json = jsonDecode(utf8.decode(bytes));
      if (json is! Map<String, Object?> || json['action'] is! String) {
        throw const FormatException();
      }
      request = json;
    } on FormatException {
      await _writeJson(response, HttpStatus.badRequest, {'error': 'invalid'});
      return;
    }
    if (!authorized()) {
      await _writeJson(response, HttpStatus.unauthorized, {
        'error': 'unauthorized',
      });
      return;
    }
    final result = await onWatchRequest!(request, authorized);
    if (!authorized()) {
      await _writeJson(response, HttpStatus.unauthorized, {
        'error': 'unauthorized',
      });
      return;
    }
    final now = DateTime.now();
    if (_lastWatchRequest == null ||
        now.difference(_lastWatchRequest!) > const Duration(seconds: 30)) {
      diagnostics.add('I', 'watch', 'Direct HTTPS request from Apple Watch');
    }
    _lastWatchRequest = now;
    await _writeJson(response, HttpStatus.ok, result);
  }

  Future<void> _handlePairRequest(HttpRequest req) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final remoteIp = (req.connectionInfo?.remoteAddress.address ?? '')
        .split('%')
        .first;
    _pairRequestByIpMs.removeWhere((_, ts) => now - ts > 60000);
    final prevIp = _pairRequestByIpMs[remoteIp] ?? 0;
    while (_globalPairRequestMs.isNotEmpty &&
        now - _globalPairRequestMs.first > 60000) {
      _globalPairRequestMs.removeFirst();
    }
    if (now < _pinLockedUntilMs ||
        (remoteIp.isNotEmpty && now - prevIp < 2000) ||
        _globalPairRequestMs.length >= 12) {
      await _writeJson(req.response, HttpStatus.tooManyRequests, {
        'error': 'rate_limited',
      });
      return;
    }
    if (remoteIp.isNotEmpty) _pairRequestByIpMs[remoteIp] = now;
    _globalPairRequestMs.addLast(now);

    final bodyStr = await utf8.decoder.bind(req).join();
    Map<String, Object?> body;
    try {
      final parsed = jsonDecode(bodyStr);
      if (parsed is! Map) throw const FormatException('Expected object');
      body = parsed.cast<String, Object?>();
    } on FormatException {
      await _writeJson(req.response, HttpStatus.badRequest, {
        'error': 'invalid_json',
      });
      return;
    }

    final peerId = (body['deviceId'] as String?) ?? '';
    final peerName = ((body['deviceName'] as String?) ?? '').trim();
    if (peerId.isEmpty) {
      await _writeJson(req.response, HttpStatus.badRequest, {
        'error': 'missing_device_id',
      });
      return;
    }
    if (!pairingManager.hasValidCode) {
      pairingManager.rotateCode(nowMs: now);
    }
    final expiresAtMs = pairingManager.activeCodeExpiresAtMs;
    final expiresInSec = ((expiresAtMs - now) / 1000).ceil().clamp(1, 600);
    final prompt = IncomingPairRequest(
      deviceId: peerId,
      deviceName: peerName.isEmpty ? 'Music Player' : peerName,
      remoteIp: remoteIp,
      code: pairingManager.activeCode,
      expiresAtMs: expiresAtMs,
    );
    diagnostics.add(
      'I',
      'pair',
      'PIN prompt shown for ${prompt.deviceName} ($remoteIp)',
    );
    onPairRequested?.call(prompt);
    // Intentionally never leak `code` in HTTP response; user reads it from target screen.
    await _writeJson(req.response, HttpStatus.ok, {
      'ok': true,
      'deviceId': deviceId,
      'deviceName': deviceName,
      'expiresInSec': expiresInSec,
    });
  }

  Future<void> _handlePair(HttpRequest req) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final remoteIp = (req.connectionInfo?.remoteAddress.address ?? '')
        .split('%')
        .first;
    _pairAttemptsByIpMs.removeWhere((_, q) {
      while (q.isNotEmpty && now - q.first > 60000) {
        q.removeFirst();
      }
      return q.isEmpty;
    });
    if (remoteIp.isNotEmpty) {
      final attempts = _pairAttemptsByIpMs.putIfAbsent(
        remoteIp,
        Queue<int>.new,
      );
      if (attempts.length >= 10) {
        await _writeJson(req.response, HttpStatus.tooManyRequests, {
          'error': 'rate_limited',
        });
        return;
      }
      attempts.addLast(now);
    }

    final bodyStr = await utf8.decoder.bind(req).join();
    Map<String, Object?> body;
    try {
      final parsed = jsonDecode(bodyStr);
      if (parsed is! Map) throw const FormatException('Expected object');
      body = parsed.cast<String, Object?>();
    } on FormatException {
      await _writeJson(req.response, HttpStatus.badRequest, {
        'error': 'invalid_json',
      });
      return;
    }

    final code = (body['code'] as String?) ?? '';
    final peerId = (body['deviceId'] as String?) ?? '';
    final peerName = (body['deviceName'] as String?) ?? 'Music Player';
    final peerPort = (body['port'] as num?)?.toInt() ?? ypmConnectDefaultPort;
    final peerFp = (body['fingerprintSha256'] as String?) ?? '';
    final hosts = <String>[
      if (remoteIp.isNotEmpty &&
          !isExcludedAddress(remoteIp, isIpv6: remoteIp.contains(':')))
        remoteIp,
      ...((body['hosts'] as List?) ?? const [])
          .whereType<String>()
          .map((h) => h.trim().split('%').first)
          .where((h) => h.isNotEmpty),
    ];

    if (peerId.isEmpty) {
      await _writeJson(req.response, HttpStatus.badRequest, {
        'error': 'missing_device_id',
      });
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
      if (!pairingManager.hasValidCode) {
        _pinLockedUntilMs = now + 30000;
      }
      diagnostics.add(
        'W',
        'pair',
        'Rejected pairing attempt from $peerName ($remoteIp)',
      );
      await _writeJson(req.response, HttpStatus.unauthorized, {
        'error': 'invalid_or_expired_code',
      });
      return;
    }
    _pinLockedUntilMs = 0;
    diagnostics.add('I', 'pair', 'Paired device $peerName ($peerId)');
    onDevicePaired?.call(record);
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
      await _writeJson(req.response, HttpStatus.unauthorized, {
        'error': 'unauthorized',
      });
      return;
    }
    final ws = await WebSocketTransformer.upgrade(
      req,
      compression: CompressionOptions.compressionOff,
    );
    // The unsolicited helloAck has no information about the remote role.
    // Wait for the peer's hello before enabling microphone traffic.
    final initial = NegotiatedSession(
      protocolVersion: ypmConnectProtocolVersion,
      capabilities: capabilities.difference({
        ConnectCapability.roomCalibration,
        ConnectCapability.pluginRelay,
        ...calibrationRoles,
      }),
      peerDeviceId: record.deviceId,
      peerDeviceName: record.deviceName,
    );
    final peer = ConnectedPeerSession(
      socket: ws,
      record: record,
      negotiated: initial,
    );
    final previous = _peers[record.deviceId];
    if (previous != null && !identical(previous.socket, ws)) {
      mediaWhitelist.clearPlugins(peerId: record.deviceId);
      unawaited(previous.socket.close().catchError((_) {}));
    }
    _peers[record.deviceId] = peer;
    onPeersChanged?.call(peers);
    diagnostics.add('I', 'ws', 'Peer connected: ${record.deviceName}');

    // Send helloAck immediately with current snapshot when available.
    final snap = onSnapshotRequested?.call();
    sendTo(
      record.deviceId,
      ConnectMessage(
        type: ConnectMessageType.helloAck,
        id: 'server-hello',
        payload: {
          'protocolVersion': ypmConnectProtocolVersion,
          'capabilities': [
            for (final c in initial.capabilities) c.name,
            if (capabilities.contains(ConnectCapability.pluginRelay))
              ConnectCapability.pluginRelay.name,
          ],
          'deviceId': deviceId,
          'deviceName': deviceName,
          if (snap != null)
            'snapshot': capabilities.contains(ConnectCapability.pluginRelay)
                ? snap.forPluginRelay().toJson()
                : snap.toJson(),
        },
      ),
    );

    ws.listen(
      (dynamic raw) async {
        // A replaced connection can still drain buffered messages while
        // closing. Never reply on its closed sink or act on its old commands.
        if (raw is! String || !identical(_peers[record.deviceId], peer)) return;
        final msg = ConnectMessage.tryDecode(raw);
        if (msg == null) return;
        if (msg.type == ConnectMessageType.hello) {
          final negotiated = negotiateSession(
            localVersion: ypmConnectProtocolVersion,
            localCapabilities: capabilities,
            remoteVersion:
                (msg.payload['protocolVersion'] as num?)?.toInt() ?? 1,
            remoteCapabilities:
                ((msg.payload['capabilities'] as List?) ?? const [])
                    .whereType<String>(),
            peerDeviceId: record.deviceId,
            peerDeviceName:
                (msg.payload['deviceName'] as String?) ?? record.deviceName,
          );
          final previousSession = peer.negotiated;
          peer.negotiated = negotiated;
          peer.helloReceived = true;
          sendTo(
            record.deviceId,
            ConnectMessage(
              type: ConnectMessageType.helloAck,
              id: msg.id,
              payload: {
                'protocolVersion': negotiated.protocolVersion,
                'capabilities': [
                  for (final c in negotiated.capabilities) c.name,
                  if (negotiated.supports(ConnectCapability.roomCalibration))
                    for (final c in capabilities.intersection(calibrationRoles))
                      c.name,
                ],
                'deviceId': deviceId,
                'deviceName': deviceName,
                if (onSnapshotRequested?.call() case final s?)
                  'snapshot': negotiated.supports(ConnectCapability.pluginRelay)
                      ? s.forPluginRelay().toJson()
                      : s.toJson(),
              },
            ),
          );
          if (negotiated.supports(ConnectCapability.roomCalibration) ||
              previousSession.supports(ConnectCapability.roomCalibration)) {
            onPeersChanged?.call(peers);
          }
          return;
        }
        if (msg.type == ConnectMessageType.ping) {
          sendTo(
            record.deviceId,
            ConnectMessage(
              type: ConnectMessageType.pong,
              id: msg.id,
              payload: {
                'clientSentAtMs': msg.payload['sentAtMs'] ?? 0,
                'serverAtMs': DateTime.now().millisecondsSinceEpoch,
              },
            ),
          );
          return;
        }
        try {
          await onMessage?.call(peer, msg);
        } catch (e) {
          diagnostics.add(
            'W',
            'ws',
            'Message handler error (${record.deviceName}): $e',
          );
        }
      },
      onDone: () {
        if (identical(_peers[record.deviceId], peer)) {
          mediaWhitelist.clearPlugins(peerId: record.deviceId);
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

  Future<bool> _servePlugin(
    HttpRequest req,
    String id, {
    required bool artwork,
    bool lyrics = false,
  }) async {
    final plugin = mediaWhitelist.lookupPlugin(id);
    if (plugin == null) return false;
    final headers = req.headers[HttpHeaders.authorizationHeader];
    final bearer = headers?.length == 1 ? headers!.single : null;
    final server = _server;
    bool authorized() =>
        server != null &&
        identical(server, _server) &&
        pairingManager.verifyBearerHeader(bearer)?.deviceId == plugin.peerId;
    // Bound the combined disk/network usage across all queue entries.
    if (_pluginTransfers >= 4) {
      req.response.statusCode = authorized() ? 429 : 401;
      await req.response.close();
      return true;
    }
    _pluginTransfers++;
    try {
      if (lyrics) {
        await plugin.serveLyrics(req.response, authorized);
        return true;
      }
      await plugin.serve(
        req.response,
        artwork: artwork,
        authorized: authorized,
      );
    } finally {
      _pluginTransfers--;
    }
    return true;
  }

  Future<void> _handleStream(HttpRequest req, String streamId) async {
    final decoded = Uri.decodeComponent(streamId);
    if (await _servePlugin(req, decoded, artwork: false)) return;
    if (!_isAuthorizedForMedia(req, decoded)) {
      await _writeJson(req.response, HttpStatus.unauthorized, {
        'error': 'unauthorized',
      });
      return;
    }
    final entry = mediaWhitelist.lookup(decoded);
    if (entry == null) {
      final proxy = mediaWhitelist.lookupProxy(decoded);
      if (proxy != null) {
        await _handleProxyStream(req, proxy);
        return;
      }
      await _writeJson(req.response, HttpStatus.notFound, {
        'error': 'not_found',
      });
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

  static const int _maxRelayBytes = 256 * 1024 * 1024;
  static const int _maxArtworkBytes = 8 * 1024 * 1024;
  static const int _maxLyricsBytes = 512 * 1024;

  Future<void> _writeRelayError(
    HttpResponse res,
    int status,
    String category,
  ) async {
    res.headers.set('X-Sonara-Relay-Error', category);
    await _writeJson(res, status, {'error': category});
  }

  Future<void> _handleProxyStream(
    HttpRequest req,
    ProxyMediaEntry entry,
  ) async {
    final res = req.response;
    ProxyAudioResolution resolved;
    try {
      resolved = await entry.resolveAudio().timeout(
        const Duration(seconds: 10),
      );
    } on TimeoutException {
      await _writeRelayError(res, HttpStatus.gatewayTimeout, 'source');
      return;
    } catch (_) {
      await _writeRelayError(res, HttpStatus.unsupportedMediaType, 'source');
      return;
    }
    final rawUrl = resolved.url.trim();
    final uri = Uri.tryParse(rawUrl);
    final scheme = uri?.scheme.toLowerCase();
    if (uri == null || (scheme != 'http' && scheme != 'https')) {
      await _writeRelayError(
        res,
        HttpStatus.unsupportedMediaType,
        'unsupported',
      );
      return;
    }
    if (rawUrl.toLowerCase().contains('.m3u8')) {
      await _writeRelayError(
        res,
        HttpStatus.unsupportedMediaType,
        'unsupported',
      );
      return;
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..autoUncompress = false;
    try {
      final upstreamReq = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 12));
      resolved.headers.forEach((k, v) {
        final lk = k.toLowerCase();
        if (lk == 'host' || lk == 'content-length') return;
        upstreamReq.headers.set(k, v);
      });
      final upstreamRes = await upstreamReq.close().timeout(
        const Duration(seconds: 12),
      );
      if (upstreamRes.statusCode < 200 || upstreamRes.statusCode >= 300) {
        await upstreamRes.drain<void>();
        await _writeRelayError(res, HttpStatus.unsupportedMediaType, 'source');
        return;
      }
      final upstreamLen = upstreamRes.contentLength;
      if (upstreamLen > _maxRelayBytes) {
        await upstreamRes.drain<void>();
        await _writeRelayError(res, HttpStatus.requestEntityTooLarge, 'source');
        return;
      }
      final upstreamCt =
          upstreamRes.headers.contentType?.mimeType.toLowerCase() ?? '';
      if (upstreamCt == 'text/html' ||
          upstreamCt == 'application/json' ||
          upstreamCt == 'text/plain' ||
          upstreamCt.contains('mpegurl')) {
        await upstreamRes.drain<void>();
        await _writeRelayError(res, HttpStatus.unsupportedMediaType, 'source');
        return;
      }
      final outMime = upstreamCt.startsWith('audio/')
          ? upstreamCt
          : (resolved.mimeType.isNotEmpty
                ? resolved.mimeType
                : 'application/octet-stream');
      if (!outMime.startsWith('audio/')) {
        await upstreamRes.drain<void>();
        await _writeRelayError(res, HttpStatus.unsupportedMediaType, 'source');
        return;
      }
      res.statusCode = HttpStatus.ok;
      res.headers.set(HttpHeaders.contentTypeHeader, outMime);
      if (upstreamLen > 0) {
        res.contentLength = upstreamLen;
      }
      var written = 0;
      await for (final chunk in upstreamRes) {
        written += chunk.length;
        if (written > _maxRelayBytes) {
          await res.close();
          return;
        }
        res.add(chunk);
      }
      await res.close();
    } on TimeoutException {
      try {
        await _writeRelayError(res, HttpStatus.gatewayTimeout, 'source');
      } catch (_) {}
    } catch (_) {
      try {
        await _writeRelayError(res, HttpStatus.unsupportedMediaType, 'source');
      } catch (_) {}
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _handleArtwork(HttpRequest req, String streamId) async {
    final decoded = Uri.decodeComponent(streamId);
    if (await _servePlugin(req, decoded, artwork: true)) return;
    if (!_isAuthorizedForMedia(req, decoded)) {
      await _writeJson(req.response, HttpStatus.unauthorized, {
        'error': 'unauthorized',
      });
      return;
    }
    final entry = mediaWhitelist.lookup(decoded);
    if (entry == null) {
      final proxy = mediaWhitelist.lookupProxy(decoded);
      if (proxy != null) {
        await _handleProxyArtwork(req, proxy);
        return;
      }
      await _writeJson(req.response, HttpStatus.notFound, {
        'error': 'not_found',
      });
      return;
    }
    if (entry.artworkBytes != null && entry.artworkBytes!.isNotEmpty) {
      req.response.statusCode = HttpStatus.ok;
      req.response.headers.set(
        HttpHeaders.contentTypeHeader,
        entry.artworkMimeType,
      );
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
        req.response.headers.set(
          HttpHeaders.contentTypeHeader,
          entry.artworkMimeType,
        );
        req.response.contentLength = len;
        await req.response.addStream(artFile.openRead());
        await req.response.close();
        return;
      }
    }
    await _writeJson(req.response, HttpStatus.notFound, {
      'error': 'no_artwork',
    });
  }

  Future<void> _handleProxyArtwork(
    HttpRequest req,
    ProxyMediaEntry entry,
  ) async {
    final cached = entry.artworkBytes;
    if (cached != null && cached.isNotEmpty) {
      req.response.statusCode = HttpStatus.ok;
      req.response.headers.set(
        HttpHeaders.contentTypeHeader,
        entry.artworkMimeType,
      );
      req.response.contentLength = cached.length;
      req.response.add(cached);
      await req.response.close();
      return;
    }
    final rawUrl = entry.artworkUrl?.trim() ?? '';
    final uri = Uri.tryParse(rawUrl);
    if (uri == null ||
        (uri.scheme.toLowerCase() != 'http' &&
            uri.scheme.toLowerCase() != 'https')) {
      await _writeJson(req.response, HttpStatus.notFound, {
        'error': 'no_artwork',
      });
      return;
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final upstreamReq = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 12));
      entry.artworkHeaders.forEach((k, v) {
        if (k.toLowerCase() != 'host') upstreamReq.headers.set(k, v);
      });
      final upstreamRes = await upstreamReq.close().timeout(
        const Duration(seconds: 12),
      );
      if (upstreamRes.statusCode < 200 || upstreamRes.statusCode >= 300) {
        await upstreamRes.drain<void>();
        await _writeJson(req.response, HttpStatus.notFound, {
          'error': 'no_artwork',
        });
        return;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in upstreamRes) {
        if (builder.length + chunk.length > _maxArtworkBytes) {
          await _writeJson(req.response, HttpStatus.requestEntityTooLarge, {
            'error': 'artwork_too_large',
          });
          return;
        }
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      if (bytes.isEmpty) {
        await _writeJson(req.response, HttpStatus.notFound, {
          'error': 'no_artwork',
        });
        return;
      }
      final ct = upstreamRes.headers.contentType?.mimeType.toLowerCase() ?? '';
      final mime = ct.startsWith('image/')
          ? ct
          : (bytes.length >= 4 &&
                    bytes[0] == 0x89 &&
                    bytes[1] == 0x50 &&
                    bytes[2] == 0x4E &&
                    bytes[3] == 0x47
                ? 'image/png'
                : 'image/jpeg');
      entry.artworkBytes = bytes;
      entry.artworkMimeType = mime;
      req.response.statusCode = HttpStatus.ok;
      req.response.headers.set(HttpHeaders.contentTypeHeader, mime);
      req.response.contentLength = bytes.length;
      req.response.add(bytes);
      await req.response.close();
    } catch (_) {
      try {
        await _writeJson(req.response, HttpStatus.notFound, {
          'error': 'no_artwork',
        });
      } catch (_) {}
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _handleLyrics(HttpRequest req, String streamId) async {
    final decoded = Uri.decodeComponent(streamId);
    if (await _servePlugin(req, decoded, artwork: false, lyrics: true)) return;
    if (!_isAuthorizedForMedia(req, decoded)) {
      await _writeJson(req.response, HttpStatus.unauthorized, {
        'error': 'unauthorized',
      });
      return;
    }
    final entry = mediaWhitelist.lookup(decoded);
    if (entry == null) {
      final proxy = mediaWhitelist.lookupProxy(decoded);
      if (proxy != null) {
        var text = proxy.lyricsText ?? proxy.resolvedLyrics;
        if ((text == null || text.isEmpty) && proxy.resolveLyrics != null) {
          try {
            text = await proxy.resolveLyrics!().timeout(
              const Duration(seconds: 8),
            );
            proxy.resolvedLyrics = text;
          } catch (_) {
            text = null;
          }
        }
        if (text == null || text.isEmpty) {
          await _writeJson(req.response, HttpStatus.notFound, {
            'error': 'no_lyrics',
          });
          return;
        }
        final bytes = utf8.encode(text);
        if (bytes.length > _maxLyricsBytes) {
          await _writeJson(req.response, HttpStatus.requestEntityTooLarge, {
            'error': 'lyrics_too_large',
          });
          return;
        }
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set(
          HttpHeaders.contentTypeHeader,
          'text/plain; charset=utf-8',
        );
        req.response.contentLength = bytes.length;
        req.response.add(bytes);
        await req.response.close();
        return;
      }
      await _writeJson(req.response, HttpStatus.notFound, {
        'error': 'no_lyrics',
      });
      return;
    }
    if (entry.lyricsText == null || entry.lyricsText!.isEmpty) {
      await _writeJson(req.response, HttpStatus.notFound, {
        'error': 'no_lyrics',
      });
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
    res.headers.set(
      HttpHeaders.contentTypeHeader,
      'application/json; charset=utf-8',
    );
    res.contentLength = bytes.length;
    res.add(bytes);
    await res.close();
  }
}
