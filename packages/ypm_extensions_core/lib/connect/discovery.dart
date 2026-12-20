// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'protocol.dart';

/// Peer discovered on the LAN via mDNS (`_ypmconnect._tcp.local`).
class DiscoveredPeer {
  const DiscoveredPeer({
    required this.deviceId,
    required this.deviceName,
    required this.host,
    required this.port,
    required this.fingerprintSha256,
    required this.protocolVersion,
    required this.lastSeenMs,
  });

  final String deviceId;
  final String deviceName;
  final String host;
  final int port;
  final String fingerprintSha256;
  final int protocolVersion;
  final int lastSeenMs;
}

/// Pure-Dart lightweight mDNS beacon & listener for `_ypmconnect._tcp.local`.
///
/// Falls back silently if the host OS or network blocks UDP multicast (e.g., AP
/// isolation or restricted container), so manual IP / QR pairing always works.
class ConnectMdnsDiscovery {
  ConnectMdnsDiscovery({
    required this.localDeviceId,
    this.onPeersChanged,
  });

  static final InternetAddress mdnsGroup = InternetAddress('224.0.0.251');
  static const int mdnsPort = 5353;
  static const String _magicPrefix = 'YPMC1:';

  final String localDeviceId;
  final void Function(List<DiscoveredPeer> peers)? onPeersChanged;

  RawDatagramSocket? _socket;
  Timer? _beaconTimer;
  final Map<String, DiscoveredPeer> _peers = {};
  bool _running = false;
  String _lastError = '';

  bool get isRunning => _running;
  String get lastError => _lastError;
  List<DiscoveredPeer> get peers => _peers.values.toList(growable: false);

  /// Encodes a compact JSON discovery payload suitable for DNS TXT / mDNS payload tests.
  static Uint8List encodeBeaconPacket({
    required String deviceId,
    required String deviceName,
    required String host,
    required int port,
    required String fingerprintSha256,
    int protocolVersion = ypmConnectProtocolVersion,
  }) {
    final json = jsonEncode({
      'svc': ypmConnectMdnsServiceType,
      'id': deviceId,
      'name': deviceName,
      'host': host,
      'port': port,
      'fp': fingerprintSha256.toLowerCase(),
      'pv': protocolVersion,
    });
    return Uint8List.fromList(utf8.encode('$_magicPrefix$json'));
  }

  /// Decodes a discovery packet produced by [encodeBeaconPacket].
  static DiscoveredPeer? decodeBeaconPacket(
    Uint8List bytes, {
    String fallbackHost = '',
    int? nowMs,
  }) {
    try {
      final text = utf8.decode(bytes);
      if (!text.startsWith(_magicPrefix)) return null;
      final parsed = jsonDecode(text.substring(_magicPrefix.length));
      if (parsed is! Map) return null;
      if (parsed['svc'] != ypmConnectMdnsServiceType) return null;
      final id = (parsed['id'] as String?) ?? '';
      final name = (parsed['name'] as String?) ?? 'Music Player';
      final host = ((parsed['host'] as String?) ?? '').isNotEmpty
          ? parsed['host'] as String
          : fallbackHost;
      final port = (parsed['port'] as num?)?.toInt() ?? 0;
      final fp = ((parsed['fp'] as String?) ?? '').toLowerCase();
      final pv = (parsed['pv'] as num?)?.toInt() ?? 1;
      if (id.isEmpty || host.isEmpty || port <= 0 || port > 65535) return null;
      return DiscoveredPeer(
        deviceId: id,
        deviceName: name,
        host: host,
        port: port,
        fingerprintSha256: fp,
        protocolVersion: pv,
        lastSeenMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> start({
    required String deviceName,
    required String Function() hostProvider,
    required int Function() portProvider,
    required String fingerprintSha256,
  }) async {
    if (_running) return;
    _lastError = '';
    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        mdnsPort,
        reuseAddress: true,
        reusePort: !Platform.isWindows,
      );
      try {
        socket.joinMulticast(mdnsGroup);
      } catch (e) {
        _lastError = 'Multicast join unavailable: $e';
      }
      _socket = socket;
      _running = true;

      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = socket.receive();
        if (dg == null) return;
        final peer = decodeBeaconPacket(
          dg.data,
          fallbackHost: dg.address.address,
        );
        if (peer == null || peer.deviceId == localDeviceId) return;
        _peers[peer.deviceId] = peer;
        _prune();
        onPeersChanged?.call(peers);
      });

      void sendBeacon() {
        final port = portProvider();
        final host = hostProvider();
        if (port <= 0 || host.isEmpty) return;
        try {
          final packet = encodeBeaconPacket(
            deviceId: localDeviceId,
            deviceName: deviceName,
            host: host,
            port: port,
            fingerprintSha256: fingerprintSha256,
          );
          socket.send(packet, mdnsGroup, mdnsPort);
        } catch (e) {
          _lastError = 'Beacon send skipped: $e';
        }
        _prune();
      }

      sendBeacon();
      _beaconTimer = Timer.periodic(const Duration(seconds: 4), (_) => sendBeacon());
    } catch (e) {
      _running = false;
      _lastError = 'Discovery unavailable: $e';
    }
  }

  void _prune() {
    final cutoff = DateTime.now().millisecondsSinceEpoch - 20000;
    final before = _peers.length;
    _peers.removeWhere((_, p) => p.lastSeenMs < cutoff);
    if (_peers.length != before) {
      onPeersChanged?.call(peers);
    }
  }

  void stop() {
    _running = false;
    _beaconTimer?.cancel();
    _beaconTimer = null;
    _socket?.close();
    _socket = null;
  }
}
