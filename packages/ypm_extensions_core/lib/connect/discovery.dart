// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'protocol.dart';
import 'server.dart';

/// Peer discovered on the LAN via UDP broadcast beacon / mDNS (`_ypmconnect._tcp`).
class DiscoveredPeer {
  DiscoveredPeer({
    required this.deviceId,
    required this.deviceName,
    required this.host,
    List<String>? hosts,
    required this.port,
    required this.fingerprintSha256,
    required this.protocolVersion,
    required this.lastSeenMs,
    this.isProbe = false,
  }) : hosts = (hosts == null || hosts.isEmpty) ? [host] : hosts;

  final String deviceId;
  final String deviceName;
  final String host;
  final List<String> hosts;
  final int port;
  final String fingerprintSha256;
  final int protocolVersion;
  final int lastSeenMs;
  final bool isProbe;
}

/// Pure-Dart multi-NIC LAN auto-discovery (UDP 37422 directed subnet broadcast +
/// global broadcast + optional mDNS 5353 multicast).
///
/// Using dedicated UDP port [ypmConnectDiscoveryPort] avoids conflicts with OS
/// mDNS responders on port 5353 (e.g. Windows `dnscache`) and traverses Wi-Fi/LAN
/// adapters even when a proxy TUN interface owns the default route.
class ConnectMdnsDiscovery {
  ConnectMdnsDiscovery({
    required this.localDeviceId,
    this.onPeersChanged,
    Future<RawDatagramSocket> Function(int port)? bindSocket,
  }) : _bindSocket = bindSocket ?? _bindDiscoverySocket;

  static Future<RawDatagramSocket> _bindDiscoverySocket(int port) =>
      RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        port,
        reuseAddress: true,
        reusePort: !Platform.isWindows,
      );

  static final InternetAddress mdnsGroup = InternetAddress('224.0.0.251');
  static final InternetAddress broadcastAll = InternetAddress(
    '255.255.255.255',
  );
  static const int mdnsPort = 5353;
  static const Duration activeBeaconInterval = Duration(seconds: 3);
  static const Duration lowPowerBeaconInterval = Duration(seconds: 25);
  static const String _magicPrefix = 'YPMC1:';

  final String localDeviceId;
  final void Function(List<DiscoveredPeer> peers)? onPeersChanged;

  final Future<RawDatagramSocket> Function(int port) _bindSocket;

  RawDatagramSocket? _lanSocket;
  RawDatagramSocket? _mdnsSocket;
  Timer? _beaconTimer;
  final Map<String, DiscoveredPeer> _peers = {};
  bool _running = false;
  bool _lowPower = false;
  bool _paused = false;
  String _lastError = '';
  String _deviceName = '';
  String Function()? _hostProvider;
  List<String> Function()? _hostsProvider;
  int Function()? _portProvider;
  String _fingerprintSha256 = '';

  bool get isRunning => _running;
  bool get isLowPower => _lowPower;
  bool get isPaused => _paused;
  Duration get currentBeaconInterval =>
      _lowPower ? lowPowerBeaconInterval : activeBeaconInterval;
  String get lastError => _lastError;
  List<DiscoveredPeer> get peers => _peers.values.toList(growable: false);

  /// Encodes a compact JSON discovery payload suitable for LAN UDP / mDNS TXT tests.
  static Uint8List encodeBeaconPacket({
    required String deviceId,
    required String deviceName,
    required String host,
    List<String> hosts = const [],
    required int port,
    required String fingerprintSha256,
    int protocolVersion = ypmConnectProtocolVersion,
    bool probe = false,
  }) {
    final cleanHosts = <String>[
      if (host.isNotEmpty) host,
      ...hosts.where((h) => h.isNotEmpty && h != host),
    ];
    final json = jsonEncode({
      'svc': ypmConnectMdnsServiceType,
      'id': deviceId,
      'name': deviceName,
      'host': cleanHosts.isNotEmpty ? cleanHosts.first : host,
      'hosts': cleanHosts,
      'port': port,
      'fp': fingerprintSha256.toLowerCase(),
      'pv': protocolVersion,
      if (probe) 'probe': true,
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
      final rawHost = (parsed['host'] as String?) ?? '';
      final rawHosts = ((parsed['hosts'] as List?) ?? const [])
          .whereType<String>()
          .map((h) => h.trim())
          .where((h) => h.isNotEmpty)
          .toList();
      final fb = fallbackHost.trim();
      final mergedHosts = <String>[
        if (fb.isNotEmpty && !isExcludedAddress(fb, isIpv6: fb.contains(':')))
          fb,
        if (rawHost.isNotEmpty) rawHost,
        ...rawHosts,
      ].toSet().toList();
      final port = (parsed['port'] as num?)?.toInt() ?? 0;
      final fp = ((parsed['fp'] as String?) ?? '').toLowerCase();
      final pv = (parsed['pv'] as num?)?.toInt() ?? 1;
      final isProbe = (parsed['probe'] as bool?) ?? false;
      if (id.isEmpty || mergedHosts.isEmpty || port <= 0 || port > 65535) {
        return null;
      }
      return DiscoveredPeer(
        deviceId: id,
        deviceName: name,
        host: mergedHosts.first,
        hosts: mergedHosts,
        port: port,
        fingerprintSha256: fp,
        protocolVersion: pv,
        lastSeenMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
        isProbe: isProbe,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> start({
    required String deviceName,
    required String Function() hostProvider,
    List<String> Function()? hostsProvider,
    required int Function() portProvider,
    required String fingerprintSha256,
  }) async {
    if (_running) return;
    _lastError = '';
    _deviceName = deviceName;
    _hostProvider = hostProvider;
    _hostsProvider = hostsProvider;
    _portProvider = portProvider;
    _fingerprintSha256 = fingerprintSha256;

    // 1. Primary LAN discovery socket on dedicated UDP port 37422.
    try {
      final socket = await _bindSocket(ypmConnectDiscoveryPort);
      socket.broadcastEnabled = true;
      try {
        socket.joinMulticast(mdnsGroup);
      } catch (_) {}
      _lanSocket = socket;
      socket.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          final dg = socket.receive();
          if (dg == null) return;
          _handleIncomingDatagram(
            dg,
            replySocket: socket,
            replyPort: ypmConnectDiscoveryPort,
          );
        },
        onError: (Object error, StackTrace stack) {
          _handleSocketError('LAN', error, stack);
        },
      );
      _running = true;
    } catch (e) {
      _lastError = 'LAN discovery unavailable: $e';
    }

    // 2. Best-effort secondary mDNS socket on UDP 5353 (silently skipped if busy on Windows).
    try {
      final socket = await _bindSocket(mdnsPort);
      try {
        socket.joinMulticast(mdnsGroup);
      } catch (_) {}
      _mdnsSocket = socket;
      socket.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          final dg = socket.receive();
          if (dg == null) return;
          _handleIncomingDatagram(dg, replySocket: socket, replyPort: mdnsPort);
        },
        onError: (Object error, StackTrace stack) {
          _handleSocketError('mDNS', error, stack);
        },
      );
      _running = true;
    } catch (_) {
      // Expected on Windows where dnscache owns UDP 5353.
    }

    if (!_running) return;
    sendProbeNow();
    _rescheduleBeaconTimer();
  }

  void _handleSocketError(String transport, Object error, StackTrace stack) {
    if (error is! SocketException) {
      Zone.current.handleUncaughtError(error, stack);
      return;
    }
    // UDP sends can report routing errors asynchronously on the socket stream,
    // outside the send() try/catch. Keep listening so discovery can recover when
    // the network returns, and retain the error for connection diagnostics.
    _lastError = '$transport discovery network error: $error';
  }

  /// Switches periodic discovery beacons between active (3s) and low-power (25s)
  /// backoff when a peer is already connected or the app is minimized/backgrounded.
  void setLowPowerMode(bool lowPower) {
    if (_lowPower == lowPower) return;
    _lowPower = lowPower;
    if (_running && !_paused) _rescheduleBeaconTimer();
  }

  /// Pauses outgoing periodic beacon broadcasts (0 idle wakeups) while keeping
  /// the UDP listener alive to answer direct probes from peers.
  void setPaused(bool paused) {
    if (_paused == paused) return;
    _paused = paused;
    if (!_running) return;
    if (_paused) {
      _beaconTimer?.cancel();
      _beaconTimer = null;
    } else {
      _rescheduleBeaconTimer();
    }
  }

  void _rescheduleBeaconTimer() {
    _beaconTimer?.cancel();
    if (_paused) {
      _beaconTimer = null;
      return;
    }
    _beaconTimer = Timer.periodic(
      currentBeaconInterval,
      (_) => unawaited(_sendBeacon(probe: false)),
    );
  }

  /// Sends an immediate discovery probe burst so nearby peers reply in <300ms.
  void sendProbeNow() {
    if (!_running) return;
    unawaited(_sendBeacon(probe: true));
  }

  void _handleIncomingDatagram(
    Datagram dg, {
    required RawDatagramSocket replySocket,
    required int replyPort,
  }) {
    final peer = decodeBeaconPacket(dg.data, fallbackHost: dg.address.address);
    if (peer == null || peer.deviceId == localDeviceId) return;
    _peers[peer.deviceId] = peer;
    _prune();
    onPeersChanged?.call(peers);

    if (peer.isProbe) {
      final packet = _buildCurrentPacket(probe: false);
      if (packet != null) {
        try {
          replySocket.send(packet, dg.address, replyPort);
        } catch (_) {}
      }
    }
  }

  Uint8List? _buildCurrentPacket({required bool probe}) {
    final port = _portProvider?.call() ?? 0;
    final hosts =
        _hostsProvider?.call() ??
        [if ((_hostProvider?.call() ?? '').isNotEmpty) _hostProvider!()];
    if (port <= 0 || hosts.isEmpty) return null;
    return encodeBeaconPacket(
      deviceId: localDeviceId,
      deviceName: _deviceName,
      host: hosts.first,
      hosts: hosts,
      port: port,
      fingerprintSha256: _fingerprintSha256,
      probe: probe,
    );
  }

  Future<void> _sendBeacon({required bool probe}) async {
    final packet = _buildCurrentPacket(probe: probe);
    if (packet == null) {
      _prune();
      return;
    }
    final lanSocket = _lanSocket;
    if (lanSocket != null) {
      final lanIps = await listLanBroadcastIpv4Addresses();
      for (final ip in lanIps) {
        final parts = ip.split('.');
        if (parts.length == 4) {
          final subnetBcast = '${parts[0]}.${parts[1]}.${parts[2]}.255';
          try {
            lanSocket.send(
              packet,
              InternetAddress(subnetBcast),
              ypmConnectDiscoveryPort,
            );
          } catch (_) {}
        }
      }
      try {
        lanSocket.send(packet, broadcastAll, ypmConnectDiscoveryPort);
      } catch (_) {}
      try {
        lanSocket.send(packet, mdnsGroup, ypmConnectDiscoveryPort);
      } catch (_) {}
    }
    final mdnsSocket = _mdnsSocket;
    if (mdnsSocket != null) {
      try {
        mdnsSocket.send(packet, mdnsGroup, mdnsPort);
      } catch (_) {}
    }
    _prune();
  }

  void _prune() {
    final ttlMs = _lowPower ? 75000 : 20000;
    final cutoff = DateTime.now().millisecondsSinceEpoch - ttlMs;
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
    _lanSocket?.close();
    _lanSocket = null;
    _mdnsSocket?.close();
    _mdnsSocket = null;
  }
}
