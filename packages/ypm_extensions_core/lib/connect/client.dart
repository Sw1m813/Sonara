// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'arbitration.dart';
import 'protocol.dart';
import 'server.dart';
import 'tls_security.dart';

/// Creates an `HttpClient` pinned strictly to [expectedFingerprintSha256].
///
/// Any self-signed certificate whose SHA-256 DER digest does not match in
/// constant time is immediately rejected.
HttpClient createPinnedHttpClient(
  String expectedFingerprintSha256, {
  Duration connectionTimeout = const Duration(seconds: 5),
}) {
  final ctx = SecurityContext(withTrustedRoots: false);
  final client = HttpClient(context: ctx)
    ..connectionTimeout = connectionTimeout
    ..badCertificateCallback = (X509Certificate cert, String host, int port) {
      return SelfSignedTlsIdentity.verifyDerFingerprint(
        cert.der,
        expectedFingerprintSha256,
      );
    };
  return client;
}

/// Formats a host suitable for URLs (wrapping bare IPv6 literals in brackets).
String formatUrlHost(String host) {
  final trimmed = host.trim();
  if (trimmed.contains(':') && !trimmed.startsWith('[')) {
    return '[$trimmed]';
  }
  return trimmed;
}

/// Encrypted WebSocket Connect client with strict TLS fingerprint pinning,
/// heartbeat pings, RTT tracking, and exponential backoff auto-reconnect.
class ConnectClient {
  ConnectClient({
    required this.deviceId,
    required this.deviceName,
    required this.capabilities,
    required this.diagnostics,
    this.onMessage,
    this.onConnectionChanged,
    this.onRttUpdated,
  });

  final String deviceId;
  final String deviceName;
  final Set<ConnectCapability> capabilities;
  final DiagnosticLog diagnostics;

  final Future<void> Function(ConnectMessage message)? onMessage;
  final void Function(bool connected, PairedDeviceRecord? peer)?
  onConnectionChanged;
  final void Function(int rttMs)? onRttUpdated;

  WebSocket? _socket;
  PairedDeviceRecord? _target;
  String _activeHost = '';
  bool _manualDisconnect = false;
  int _connectGen = 0;
  int _lastPongAtMs = 0;
  int _reconnectAttempt = 0;
  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;
  Completer<void>? _resumeProbe;
  int _msgSeq = 0;

  NegotiatedSession? negotiated;
  int lastRttMs = 0;
  final ClockSyncEstimator clockSync = ClockSyncEstimator();

  /// Estimated `remoteMs - localMs` clock skew derived from pong exchanges.
  int get clockOffsetMs => clockSync.clockOffsetMs;

  /// Most recent round-trip time in milliseconds.
  int get rttMs => lastRttMs;

  bool get isConnected => _socket != null;
  bool get isSocketOpen => _socket?.readyState == WebSocket.open;
  bool get isConnecting =>
      _target != null && _socket == null && _reconnectTimer?.isActive != true;
  PairedDeviceRecord? get activePeer => _target;
  String get activeHost => _activeHost;

  /// Triggers an AirPlay-style PIN prompt on a discovered peer without leaking the PIN.
  static Future<void> requestPairingPrompt({
    required List<String> hosts,
    required int port,
    required String expectedFingerprintSha256,
    required String localDeviceId,
    required String localDeviceName,
  }) async {
    Object? preferredIpv4Error;
    Object? fallbackError;
    final filteredHosts = hosts
        .map((h) => h.trim())
        .where((h) => h.isNotEmpty)
        .toSet()
        .toList();
    for (final host in filteredHosts) {
      final isIpv6 = host.contains(':');
      final client = createPinnedHttpClient(
        expectedFingerprintSha256,
        connectionTimeout: const Duration(seconds: 3),
      );
      try {
        final uri = Uri.parse(
          'https://${formatUrlHost(host)}:$port/pair/request',
        );
        final req = await client.postUrl(uri);
        req.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/json; charset=utf-8',
        );
        req.add(
          utf8.encode(
            jsonEncode({
              'deviceId': localDeviceId,
              'deviceName': localDeviceName,
            }),
          ),
        );
        final res = await req.close().timeout(const Duration(seconds: 4));
        final bodyStr = await utf8.decoder.bind(res).join();
        if (res.statusCode == HttpStatus.ok) return;
        throw HttpException(
          'PIN request rejected (${res.statusCode}): $bodyStr',
        );
      } catch (e) {
        if (!isIpv6 && preferredIpv4Error == null) {
          preferredIpv4Error = e;
        }
        fallbackError ??= e;
      } finally {
        client.close(force: true);
      }
    }
    throw preferredIpv4Error ??
        fallbackError ??
        const SocketException('No reachable pairing host');
  }

  /// Pairs with a remote server using its multi-host addresses, pinned cert
  /// fingerprint, and 6-digit pairing code.
  static Future<PairedDeviceRecord> pairWithHost({
    required List<String> hosts,
    required int port,
    required String expectedFingerprintSha256,
    required String code,
    required String localDeviceId,
    required String localDeviceName,
    required int localPort,
    required String localFingerprintSha256,
    List<String> localHosts = const [],
  }) async {
    Object? preferredIpv4Error;
    Object? fallbackError;
    final filteredHosts = hosts
        .map((h) => h.trim())
        .where((h) => h.isNotEmpty)
        .toSet()
        .toList();
    for (final host in filteredHosts) {
      final isIpv6 = host.contains(':');
      final client = createPinnedHttpClient(
        expectedFingerprintSha256,
        connectionTimeout: const Duration(milliseconds: 3500),
      );
      try {
        final uri = Uri.parse('https://${formatUrlHost(host)}:$port/pair');
        final req = await client.postUrl(uri);
        req.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/json; charset=utf-8',
        );
        req.add(
          utf8.encode(
            jsonEncode({
              'code': code.trim(),
              'deviceId': localDeviceId,
              'deviceName': localDeviceName,
              'port': localPort,
              'fingerprintSha256': localFingerprintSha256,
              'hosts': localHosts,
            }),
          ),
        );
        final res = await req.close().timeout(const Duration(seconds: 5));
        final bodyStr = await utf8.decoder.bind(res).join();
        if (res.statusCode != HttpStatus.ok) {
          throw HttpException('Pairing rejected (${res.statusCode}): $bodyStr');
        }
        final json = (jsonDecode(bodyStr) as Map).cast<String, Object?>();
        return PairedDeviceRecord(
          deviceId: (json['deviceId'] as String?) ?? '',
          deviceName: (json['deviceName'] as String?) ?? 'Music Player',
          hosts: [host, ...filteredHosts.where((h) => h != host)],
          port: port,
          fingerprintSha256:
              ((json['fingerprintSha256'] as String?) ??
                      expectedFingerprintSha256)
                  .toLowerCase(),
          token: (json['token'] as String?) ?? '',
          pairedAtMs: DateTime.now().millisecondsSinceEpoch,
        );
      } catch (e) {
        if (!isIpv6 && preferredIpv4Error == null) {
          preferredIpv4Error = e;
        }
        fallbackError ??= e;
        if (e is HttpException && e.message.contains('(401)')) rethrow;
      } finally {
        client.close(force: true);
      }
    }
    throw preferredIpv4Error ??
        fallbackError ??
        const SocketException('No reachable pairing host');
  }

  /// Connects to a paired remote peer over pinned `wss://` WebSocket.
  Future<void> connect(PairedDeviceRecord peer) async {
    final closing = disconnect(suppressCallback: true);
    final closingGeneration = _connectGen;
    await closing;
    if (_connectGen != closingGeneration) return;
    final gen = ++_connectGen;
    _target = peer;
    _manualDisconnect = false;
    _reconnectAttempt = 0;
    await _openOnce(peer, gen);
  }

  Future<void> _openOnce(PairedDeviceRecord peer, int gen) async {
    if (_manualDisconnect || gen != _connectGen) return;
    Object? lastError;
    for (final host in peer.hosts) {
      if (_manualDisconnect || gen != _connectGen) return;
      final httpClient = createPinnedHttpClient(peer.fingerprintSha256);
      try {
        final url = 'wss://${formatUrlHost(host)}:${peer.port}/ws';
        final ws = await WebSocket.connect(
          url,
          headers: {HttpHeaders.authorizationHeader: 'Bearer ${peer.token}'},
          customClient: httpClient,
        ).timeout(const Duration(seconds: 6));
        if (_manualDisconnect || gen != _connectGen) {
          await ws.close();
          httpClient.close(force: true);
          return;
        }
        _socket = ws;
        _activeHost = host;
        _lastPongAtMs = DateTime.now().millisecondsSinceEpoch;
        _reconnectAttempt = 0;
        diagnostics.add(
          'I',
          'client',
          'Connected to ${peer.deviceName} ($host)',
        );
        onConnectionChanged?.call(true, peer);

        ws.add(
          ConnectMessage(
            type: ConnectMessageType.hello,
            id: nextId('hello'),
            payload: {
              'protocolVersion': ypmConnectProtocolVersion,
              'capabilities': capabilities.map((c) => c.name).toList(),
              'deviceId': deviceId,
              'deviceName': deviceName,
            },
          ).encode(),
        );
        _startHeartbeat(ws, peer);

        ws.listen(
          (dynamic raw) async {
            if (!identical(_socket, ws)) return;
            _lastPongAtMs = DateTime.now().millisecondsSinceEpoch;
            _finishResumeProbe();
            if (raw is! String) return;
            final msg = ConnectMessage.tryDecode(raw);
            if (msg == null) return;
            if (msg.type == ConnectMessageType.helloAck) {
              negotiated = negotiateSession(
                localVersion: ypmConnectProtocolVersion,
                localCapabilities: capabilities,
                remoteVersion:
                    (msg.payload['protocolVersion'] as num?)?.toInt() ?? 1,
                remoteCapabilities:
                    ((msg.payload['capabilities'] as List?) ?? const [])
                        .whereType<String>(),
                peerDeviceId: peer.deviceId,
                peerDeviceName:
                    (msg.payload['deviceName'] as String?) ?? peer.deviceName,
              );
            } else if (msg.type == ConnectMessageType.pong) {
              final sent =
                  (msg.payload['clientSentAtMs'] as num?)?.toInt() ?? 0;
              final serverAt =
                  (msg.payload['serverAtMs'] as num?)?.toInt() ?? 0;
              if (sent > 0) {
                final nowMs = DateTime.now().millisecondsSinceEpoch;
                lastRttMs = PeerStateArbiter.estimateRttMs(
                  sentAtMs: sent,
                  receivedAtMs: nowMs,
                );
                if (serverAt > 0) {
                  clockSync.recordPong(
                    clientSentAtMs: sent,
                    serverAtMs: serverAt,
                    clientReceivedAtMs: nowMs,
                  );
                }
                onRttUpdated?.call(lastRttMs);
              }
              return;
            }
            try {
              await onMessage?.call(msg);
            } catch (e) {
              diagnostics.add('W', 'client', 'Message handler error: $e');
            }
          },
          onDone: () => _handleDrop(peer, ws),
          onError: (Object err) {
            diagnostics.add('W', 'client', 'WS error: $err');
            _handleDrop(peer, ws);
          },
        );
        return;
      } catch (e) {
        httpClient.close(force: true);
        lastError = e;
      }
    }
    if (_manualDisconnect || gen != _connectGen) return;
    diagnostics.add(
      'W',
      'client',
      'Connect failed to ${peer.deviceName}: $lastError',
    );
    _scheduleReconnect(peer, gen);
    if (lastError != null && _reconnectAttempt == 1) {
      throw lastError;
    }
  }

  void _handleDrop(PairedDeviceRecord peer, WebSocket ws) {
    if (!identical(_socket, ws)) return;
    _stopHeartbeat();
    clockSync.reset();
    _socket = null;
    negotiated = null;
    _activeHost = '';
    onConnectionChanged?.call(false, peer);
    if (!_manualDisconnect) {
      _scheduleReconnect(peer, _connectGen);
    }
  }

  // After suspension the OS can leave a disconnected socket looking open
  // until the next heartbeat. Only probe idle connections, without sending
  // playback commands or disturbing a newer connection.
  Future<void> checkAfterResume() async {
    final socket = _socket;
    final peer = _target;
    if (socket == null || peer == null) return;
    if (socket.readyState == WebSocket.open &&
        DateTime.now().millisecondsSinceEpoch - _lastPongAtMs < 12000) {
      return;
    }
    if (_resumeProbe case final current?) return current.future;
    final probe = _resumeProbe = Completer<void>();
    final sent = send(
      ConnectMessage(
        type: ConnectMessageType.ping,
        id: nextId('resume'),
        payload: {'sentAtMs': DateTime.now().millisecondsSinceEpoch},
      ),
    );
    if (sent) {
      await probe.future.timeout(
        const Duration(milliseconds: 1000),
        onTimeout: () {},
      );
    }
    if (!identical(_socket, socket) || probe.isCompleted) return;
    _handleDrop(peer, socket);
    unawaited(socket.close().catchError((_) {}));
  }

  void _finishResumeProbe() {
    _resumeProbe?.complete();
    _resumeProbe = null;
  }

  void _scheduleReconnect(PairedDeviceRecord peer, int gen) {
    _reconnectTimer?.cancel();
    const delays = [1, 2, 4, 8, 15];
    final sec =
        delays[_reconnectAttempt < delays.length
            ? _reconnectAttempt
            : delays.length - 1];
    _reconnectAttempt++;
    diagnostics.add(
      'I',
      'client',
      'Reconnecting to ${peer.deviceName} in ${sec}s',
    );
    _reconnectTimer = Timer(Duration(seconds: sec), () {
      if (!_manualDisconnect && gen == _connectGen && _target != null) {
        unawaited(_openOnce(_target!, gen).catchError((_) {}));
      }
    });
  }

  void _startHeartbeat(WebSocket ws, PairedDeviceRecord peer) {
    _stopHeartbeat();
    _lastPongAtMs = DateTime.now().millisecondsSinceEpoch;
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!identical(_socket, ws)) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _lastPongAtMs > 35000) {
        diagnostics.add(
          'W',
          'client',
          'Heartbeat timeout for ${peer.deviceName}',
        );
        unawaited(ws.close().catchError((_) {}));
        _handleDrop(peer, ws);
        return;
      }
      send(
        ConnectMessage(
          type: ConnectMessageType.ping,
          id: nextId('ping'),
          payload: {'sentAtMs': now},
        ),
      );
    });
  }

  void _stopHeartbeat() {
    _finishResumeProbe();
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
  }

  bool send(ConnectMessage message) {
    final ws = _socket;
    if (ws == null || ws.readyState != WebSocket.open) return false;
    try {
      ws.add(message.encode());
      return true;
    } catch (e) {
      diagnostics.add('W', 'client', 'Send failed: $e');
      return false;
    }
  }

  String nextId([String prefix = 'msg']) => '$prefix-${++_msgSeq}';

  /// Fetches read-only bytes (e.g., `/artwork/:id`) over pinned HTTPS.
  Future<Uint8List?> fetchBytes({
    required String host,
    required int port,
    required String path,
    required String expectedFingerprintSha256,
    String? bearerToken,
    String? queryToken,
  }) async {
    final client = createPinnedHttpClient(expectedFingerprintSha256);
    try {
      final uri = Uri(
        scheme: 'https',
        host: host,
        port: port,
        path: path,
        queryParameters: queryToken != null && queryToken.isNotEmpty
            ? {'token': queryToken}
            : null,
      );
      final req = await client.getUrl(uri);
      if (bearerToken != null && bearerToken.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearerToken');
      }
      final res = await req.close().timeout(const Duration(seconds: 6));
      if (res.statusCode != HttpStatus.ok) return null;
      final builder = BytesBuilder(copy: false);
      await for (final chunk in res) {
        builder.add(chunk);
      }
      return builder.takeBytes();
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Checks remote `/health` over pinned HTTPS.
  static Future<bool> checkHealth({
    required String host,
    required int port,
    String? expectedFingerprintSha256,
  }) async {
    final client =
        expectedFingerprintSha256 != null &&
            expectedFingerprintSha256.length == 64
        ? createPinnedHttpClient(expectedFingerprintSha256)
        : HttpClient();
    client.connectionTimeout = const Duration(seconds: 3);
    try {
      final uri = Uri.parse('https://${formatUrlHost(host)}:$port/health');
      final req = await client.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 3));
      return res.statusCode == HttpStatus.ok;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> disconnect({bool suppressCallback = false}) async {
    _connectGen++;
    _manualDisconnect = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _stopHeartbeat();
    final ws = _socket;
    _socket = null;
    final peer = _target;
    _target = null;
    _activeHost = '';
    negotiated = null;
    if (ws != null) {
      try {
        await ws.close();
      } catch (_) {}
      if (!suppressCallback) {
        onConnectionChanged?.call(false, peer);
      }
    }
  }
}

class _ProxyRoute {
  const _ProxyRoute({
    required this.remoteHost,
    required this.remotePort,
    required this.remotePath,
    required this.fingerprintSha256,
    required this.streamToken,
  });

  final String remoteHost;
  final int remotePort;
  final String remotePath;
  final String fingerprintSha256;
  final String streamToken;
}

/// Loopback (`127.0.0.1`) HTTP proxy that terminates pinned TLS connections to
/// a peer's `/stream/:id` endpoint so `libmpv` can play L3 lossless streams
/// with full HTTP Range seeking without disabling TLS verification.
class LoopbackTlsProxy {
  HttpServer? _server;
  final Map<String, _ProxyRoute> _routes = {};
  int _seq = 0;

  int get port => _server?.port ?? 0;

  Future<String> registerStream({
    required String remoteHost,
    required int remotePort,
    required String remotePath,
    required String fingerprintSha256,
    required String streamToken,
  }) async {
    if (_server == null) {
      _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _server!.listen(_handle);
    }
    final key = 's${++_seq}_${DateTime.now().microsecondsSinceEpoch}';
    _routes[key] = _ProxyRoute(
      remoteHost: remoteHost,
      remotePort: remotePort,
      remotePath: remotePath,
      fingerprintSha256: fingerprintSha256,
      streamToken: streamToken,
    );
    return 'http://127.0.0.1:${_server!.port}/proxy/$key';
  }

  Future<void> _handle(HttpRequest req) async {
    if (!req.uri.path.startsWith('/proxy/')) {
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
      return;
    }
    final key = req.uri.path.substring('/proxy/'.length);
    final route = _routes[key];
    if (route == null) {
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
      return;
    }
    final client = createPinnedHttpClient(route.fingerprintSha256);
    try {
      final upstreamUri = Uri(
        scheme: 'https',
        host: route.remoteHost,
        port: route.remotePort,
        path: route.remotePath,
        queryParameters: {'token': route.streamToken},
      );
      final upReq = await client.getUrl(upstreamUri);
      final range = req.headers.value(HttpHeaders.rangeHeader);
      if (range != null && range.isNotEmpty) {
        upReq.headers.set(HttpHeaders.rangeHeader, range);
      }
      final upRes = await upReq.close();
      req.response.statusCode = upRes.statusCode;
      for (final header in [
        HttpHeaders.contentTypeHeader,
        HttpHeaders.acceptRangesHeader,
        HttpHeaders.contentRangeHeader,
        HttpHeaders.contentLengthHeader,
      ]) {
        final v = upRes.headers.value(header);
        if (v != null) req.response.headers.set(header, v);
      }
      await req.response.addStream(upRes);
      await req.response.close();
    } catch (_) {
      try {
        req.response.statusCode = HttpStatus.badGateway;
        await req.response.close();
      } catch (_) {}
    } finally {
      client.close(force: true);
    }
  }

  void clearRoutes() => _routes.clear();

  Future<void> stop() async {
    _routes.clear();
    final s = _server;
    _server = null;
    if (s != null) await s.close(force: true);
  }
}
