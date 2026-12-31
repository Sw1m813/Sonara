// Copyright (c) 2026 Sonara contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

const _speaker = {
  ConnectCapability.roomCalibration,
  ConnectCapability.roomCalibrationSpeaker,
};
const _mic = {
  ConnectCapability.roomCalibration,
  ConnectCapability.roomCalibrationMicrophone,
};

const _prepare = ConnectMessage(
  type: ConnectMessageType.roomCalPrepare,
  id: 'm1',
);
const _ready = ConnectMessage(type: ConnectMessageType.roomCalReady, id: 'm1');
const _cancel = ConnectMessage(
  type: ConnectMessageType.roomCalCancel,
  id: 'm1',
);
const _done = ConnectMessage(
  type: ConnectMessageType.roomCalSweepDone,
  id: 'm1',
  payload: {
    'response': [1, 2, 3],
  },
);

Future<void> _until(bool Function() check) async {
  for (var i = 0; i < 250 && !check(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(check(), isTrue);
}

/// Both connections use actual paired, TLS-pinned loopback sockets.
class _Endpoint {
  _Endpoint(this.id, Set<ConnectCapability> capabilities) {
    final log = DiagnosticLog();
    server = ConnectServer(
      identity: SelfSignedTlsIdentity.generate(),
      pairingManager: pairing,
      mediaWhitelist: LocalMediaWhitelist(),
      deviceId: id,
      deviceName: id,
      capabilities: capabilities,
      diagnostics: log,
      onMessage: (peer, message) async => receive(message, peer),
      onPeersChanged: (_) => peerCounts.add(transport.peers.length),
    );
    client = ConnectClient(
      deviceId: id,
      deviceName: id,
      capabilities: capabilities,
      diagnostics: log,
      onMessage: (message) async => receive(message, null),
    );
    transport = ConnectCalibrationTransport(client, server);
  }

  final String id;
  final pairing = PairingManager();
  final peerCounts = <int>[];
  final received = <(NegotiatedSession, ConnectMessage)>[];
  late final ConnectClient client;
  late final ConnectServer server;
  late final ConnectCalibrationTransport transport;

  void receive(ConnectMessage message, ConnectedPeerSession? inbound) {
    final session = transport.sourceOf(message, inbound: inbound);
    if (session != null) received.add((session, message));
  }

  Future<void> start() async {
    await server.start(port: 0, bindAddress: InternetAddress.loopbackIPv4);
    addTearDown(server.stop);
    addTearDown(client.disconnect);
  }

  Future<void> pair(_Endpoint other) async {
    final remote = await ConnectClient.pairWithHost(
      hosts: ['127.0.0.1'],
      port: other.server.port,
      expectedFingerprintSha256: other.server.identity.fingerprintSha256,
      code: other.pairing.rotateCode(),
      localDeviceId: id,
      localDeviceName: id,
      localPort: server.port,
      localFingerprintSha256: server.identity.fingerprintSha256,
      localHosts: ['127.0.0.1'],
    );
    pairing.upsertDevice(remote);
  }
}

void main() {
  test('only opposite, unambiguous roles negotiate room calibration', () {
    for (final local in [_speaker, _mic]) {
      final opposite = local == _speaker ? _mic : _speaker;
      for (final remote in [
        local,
        opposite,
        const <ConnectCapability>{},
        {ConnectCapability.roomCalibration},
        calibrationRoles,
        {..._speaker, ..._mic},
      ]) {
        final session = negotiateSession(
          localVersion: 1,
          localCapabilities: {...local, ConnectCapability.remoteVolume},
          remoteVersion: 1,
          remoteCapabilities: [...remote.map((c) => c.name), 'remoteVolume'],
          peerDeviceId: 'peer',
          peerDeviceName: 'peer',
        );
        expect(session.capabilities, {
          ConnectCapability.remoteVolume,
          if (remote == opposite) ConnectCapability.roomCalibration,
        });
      }
    }
  });

  test('only valid request IDs, object payloads and known messages pass', () {
    for (final message in [_prepare, _ready, _done, _cancel]) {
      expect(
        ConnectMessage.tryDecode(message.encode())?.toJson(),
        message.toJson(),
      );
    }
    for (final id in ['', ' ', 'x' * 129]) {
      final message = ConnectMessage(type: _ready.type, id: id);
      expect(ConnectMessage.tryDecode(message.encode()), isNull);
    }
    expect(
      ConnectMessage.tryDecode(
        '{"type":"roomCalPrepare","id":123,"payload":{}}',
      ),
      isNull,
    );
    expect(
      ConnectMessage.tryDecode(
        '{"type":"roomCalPrepare","id":"ok","payload":[]}',
      ),
      isNull,
    );
    expect(
      ConnectMessage(type: _ready.type, id: 'x' * 128).isValidCalibration,
      isTrue,
    );
  });

  test(
    'bidirectional requests stay on one live socket, even after reconnect',
    () async {
      final mac = _Endpoint('Mac', _speaker);
      final phone = _Endpoint('iPhone', _mic);
      await mac.start();
      await phone.start();
      await phone.pair(mac);
      await phone.client.connect(phone.pairing.devices.single);
      await _until(
        () =>
            mac.transport.peers.length == 1 &&
            phone.transport.peers.length == 1,
      );
      expect(mac.peerCounts, [0, 1]);
      await mac.client.connect(mac.pairing.devices.single);
      await _until(
        () =>
            mac.transport.peers.length == 2 &&
            phone.transport.peers.length == 2,
      );
      expect(mac.transport.peers.values, everyElement('iPhone'));
      expect(phone.transport.peers.values, everyElement('Mac'));
      final incoming = mac.server.peers.single;
      final outbound = mac.client.negotiated!;
      expect(mac.transport.send(outbound, _ready), isFalse);
      expect(
        mac.transport.send(
          outbound,
          const ConnectMessage(type: ConnectMessageType.command, id: 'x'),
        ),
        isFalse,
      );
      expect(
        mac.transport.send(
          outbound,
          ConnectMessage(type: _prepare.type, id: 'x' * 129),
        ),
        isFalse,
      );
      mac.server.broadcast(_prepare);
      expect(mac.transport.send(incoming.negotiated, _prepare), isTrue);
      await _until(() => phone.received.isNotEmpty);
      final (phoneOut, prepare) = phone.received.single;
      expect(prepare.type, _prepare.type);
      expect(phoneOut, same(phone.client.negotiated));
      expect(phone.transport.send(phoneOut, _ready), isTrue);
      await _until(() => mac.received.isNotEmpty);
      expect(mac.received.single.$1, same(incoming.negotiated));
      expect(mac.received.single.$2.type, _ready.type);
      expect(mac.transport.send(outbound, _prepare), isTrue);
      await _until(() => phone.received.length >= 2);
      expect(
        phone.received.last.$1,
        same(phone.server.peers.single.negotiated),
      );
      expect(phone.transport.send(phone.received.last.$1, _done), isTrue);
      await _until(() => mac.received.length == 2);
      expect(mac.received.last.$1, same(outbound));
      expect(mac.received.last.$2.payload, _done.payload);

      await phone.client.connect(phone.pairing.devices.single);
      await _until(
        () =>
            mac.transport.peers.length == 2 &&
            phone.transport.peers.length == 2,
      );
      expect(mac.transport.send(incoming.negotiated, _prepare), isFalse);
      expect(mac.transport.sourceOf(_ready, inbound: incoming), isNull);
      expect(phone.transport.send(phoneOut, _cancel), isFalse);
      expect(mac.transport.send(outbound, _cancel), isTrue);
      await _until(() => phone.received.length == 3);
      expect(phone.received.last.$2.type, _cancel.type);
      await phone.client.disconnect();
      await _until(() => mac.transport.peers.length == 1);
      expect(mac.peerCounts.last, 1);
      expect(mac.transport.peers.keys.single, same(outbound));

      await phone.pair(mac);
      expect(mac.transport.peers, isEmpty);
      expect(phone.transport.peers, isEmpty);
      expect(mac.transport.send(outbound, _cancel), isFalse);
      expect(
        phone.transport.sourceOf(_prepare, inbound: phone.server.peers.single),
        isNull,
      );
      await mac.client.connect(mac.pairing.devices.single);
      await _until(
        () =>
            mac.transport.peers.length == 1 &&
            phone.transport.peers.length == 1,
      );
      final current = mac.client.negotiated!;
      mac.pairing.revokeDevice('iPhone');
      expect(mac.transport.peers, isEmpty);
      expect(mac.transport.send(current, _prepare), isFalse);
      expect(mac.transport.sourceOf(_ready), isNull);
    },
  );
}
