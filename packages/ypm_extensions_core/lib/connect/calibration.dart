// Copyright (c) 2026 Sonara contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'client.dart';
import 'protocol.dart';
import 'server.dart';
import 'tls_security.dart';

/// Bind calibration to one authenticated WebSocket, independent of the current
/// playback target. A peer can have simultaneous inbound and outbound sessions.
class ConnectCalibrationTransport {
  const ConnectCalibrationTransport(this._client, this._server);

  final ConnectClient _client;
  final ConnectServer _server;

  bool _trusted(NegotiatedSession? session, PairedDeviceRecord? record) {
    if (session == null ||
        record == null ||
        session.peerDeviceId != record.deviceId ||
        !session.supports(ConnectCapability.roomCalibration)) {
      return false;
    }
    // Discovery may update host addresses without changing credentials.
    // Re-pairing the same device must invalidate a previous socket.
    return _server.pairingManager.devices.any(
      (device) =>
          device.deviceId == record.deviceId &&
          device.fingerprintSha256 == record.fingerprintSha256 &&
          device.token.isNotEmpty &&
          SelfSignedTlsIdentity.constantTimeEquals(device.token, record.token),
    );
  }

  bool get _outboundReady =>
      _client.isSocketOpen && _trusted(_client.negotiated, _client.activePeer);

  bool _inboundReady(ConnectedPeerSession peer) =>
      peer.socket.readyState == WebSocket.open &&
      _trusted(peer.negotiated, peer.record);

  Map<NegotiatedSession, String> get peers {
    final sessions = Map<NegotiatedSession, String>.identity();
    if (_outboundReady) {
      sessions[_client.negotiated!] = _client.activePeer!.deviceName;
    }
    for (final peer in _server.peers) {
      if (_inboundReady(peer)) {
        sessions[peer.negotiated] = peer.record.deviceName;
      }
    }
    return sessions;
  }

  bool _allows(ConnectMessage message, {required bool sending}) {
    if (!message.isValidCalibration) return false;
    final speaker = _server.capabilities.contains(
      ConnectCapability.roomCalibrationSpeaker,
    );
    return switch (message.type) {
      ConnectMessageType.roomCalPrepare => sending == speaker,
      ConnectMessageType.roomCalReady ||
      ConnectMessageType.roomCalSweepDone => sending != speaker,
      ConnectMessageType.roomCalCancel => true,
      _ => false,
    };
  }

  /// Called synchronously by the socket's receive handler. A stale inbound
  /// peer must never fall back to the outbound session of the same device.
  NegotiatedSession? sourceOf(
    ConnectMessage message, {
    ConnectedPeerSession? inbound,
  }) {
    if (!_allows(message, sending: false)) return null;
    if (inbound == null) return _outboundReady ? _client.negotiated : null;
    if (!_server.peers.contains(inbound) || !_inboundReady(inbound)) {
      return null;
    }
    return inbound.negotiated;
  }

  bool send(NegotiatedSession session, ConnectMessage message) {
    if (!_allows(message, sending: true)) return false;
    if (identical(_client.negotiated, session)) {
      return _outboundReady && _client.send(message);
    }
    for (final peer in _server.peers) {
      if (!identical(peer.negotiated, session)) continue;
      if (!_inboundReady(peer)) return false;
      try {
        peer.socket.add(message.encode());
        return true;
      } catch (_) {
        return false;
      }
    }
    return false;
  }
}
