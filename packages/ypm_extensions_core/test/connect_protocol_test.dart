// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:test/test.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  test('playlist messages retain request IDs and paged payloads', () {
    expect(
      ConnectCapability.fromWire('playlistLibrary'),
      ConnectCapability.playlistLibrary,
    );
    for (final (type, payload) in [
      (
        ConnectMessageType.libraryRequest,
        {'action': 'playlists', 'offset': 20},
      ),
      (ConnectMessageType.libraryResponse, {'items': [], 'more': false}),
    ]) {
      final message = ConnectMessage(
        type: type,
        id: 'list-2',
        payload: payload,
      );
      final decoded = ConnectMessage.tryDecode(message.encode());
      expect(decoded?.type, type);
      expect(decoded?.id, 'list-2');
      expect(decoded?.payload, payload);
    }
  });

  test('ConnectMessage encodes and decodes cleanly', () {
    final snap = PlaybackSnapshot(
      originDeviceId: 'dev-a',
      revision: 3,
      timestampMs: 1000,
      playing: true,
      positionMs: 42000,
      positionCapturedAtMs: 1000,
      durationMs: 240000,
      volume: 0.72,
      muted: false,
      shuffle: true,
      repeatMode: ConnectRepeatMode.all,
      currentTrack: const ConnectTrackRef(
        sourceId: 'plugin.demo',
        trackId: 't-100',
        title: 'Midnight Song',
        artist: 'Artist A',
        durationMs: 240000,
      ),
      queueVersion: 5,
      queueTotal: 42,
    );
    final raw = ConnectMessage(
      type: ConnectMessageType.stateUpdate,
      id: 'm1',
      payload: {'snapshot': snap.toJson()},
    ).encode();

    final decoded = ConnectMessage.tryDecode(raw);
    expect(decoded, isNotNull);
    expect(decoded!.type, ConnectMessageType.stateUpdate);
    final roundTrip = PlaybackSnapshot.fromJson(
      (decoded.payload['snapshot'] as Map).cast<String, Object?>(),
    );
    expect(roundTrip.originDeviceId, 'dev-a');
    expect(roundTrip.revision, 3);
    expect(roundTrip.repeatMode, ConnectRepeatMode.all);
    expect(roundTrip.currentTrack?.sourceId, 'plugin.demo');
    expect(roundTrip.queue, isNull);
    expect(roundTrip.queueVersion, 5);
  });

  test('negotiateSession selects min version and intersects capabilities', () {
    final neg = negotiateSession(
      localVersion: 2,
      localCapabilities: {
        ConnectCapability.pluginDirect,
        ConnectCapability.l3Stream,
        ConnectCapability.remoteVolume,
      },
      remoteVersion: 1,
      remoteCapabilities: ['pluginDirect', 'l3Stream', 'futureCap'],
      peerDeviceId: 'peer-1',
      peerDeviceName: 'Phone',
    );
    expect(neg.protocolVersion, 1);
    expect(neg.supports(ConnectCapability.pluginDirect), isTrue);
    expect(neg.supports(ConnectCapability.l3Stream), isTrue);
    expect(neg.supports(ConnectCapability.remoteVolume), isFalse);
  });

  test('PairingPayload round-trips multi-host URI including IPv6', () {
    final fp = List.filled(64, 'a').join();
    final original = PairingPayload(
      hosts: const ['192.168.1.10', '100.64.0.9', 'fd00::42'],
      port: 37421,
      fingerprintSha256: fp,
      code: '482910',
      deviceId: 'desk-1',
      deviceName: 'My Desktop',
    );
    final uriStr = original.toUriString();
    expect(uriStr.startsWith('ypmconnect://v1?'), isTrue);
    final parsed = PairingPayload.tryParse(uriStr);
    expect(parsed, isNotNull);
    expect(parsed!.hosts, original.hosts);
    expect(parsed.port, 37421);
    expect(parsed.fingerprintSha256, fp);
    expect(parsed.code, '482910');
    expect(parsed.deviceName, 'My Desktop');
  });

  test('PairingPayload rejects invalid URIs and short fingerprints', () {
    expect(PairingPayload.tryParse('http://example.com'), isNull);
    expect(
      PairingPayload.tryParse(
        'ypmconnect://v1?hosts=1.2.3.4&port=37421&fp=short&code=123456&id=a',
      ),
      isNull,
    );
  });

  test('ConnectCommandAction supports requestHandoff wire round-trip', () {
    expect(
      ConnectCommandAction.fromWire(ConnectCommandAction.requestHandoff.name),
      ConnectCommandAction.requestHandoff,
    );
    expect(
      ConnectCommandAction.fromWire('requestHandoff'),
      ConnectCommandAction.requestHandoff,
    );
  });

  test('HandoffRequestPayload round-trips l1Tracks and pluginRelay cap', () {
    final l1 = HandoffL1Track(
      queueIndex: 0,
      url: 'https://cdn.example.com/audio.mp3',
      mimeType: 'audio/mpeg',
      durationMs: 180000,
    );
    final req = HandoffRequestPayload(
      handoffId: 'h-1',
      snapshot: PlaybackSnapshot(
        originDeviceId: 'dev-a',
        revision: 1,
        timestampMs: 1000,
        playing: true,
        positionMs: 0,
        positionCapturedAtMs: 1000,
        durationMs: 180000,
        volume: 1.0,
        muted: false,
        shuffle: false,
        repeatMode: ConnectRepeatMode.off,
        queueIndex: 0,
      ),
      l1Tracks: [l1],
    );
    final decodedReq = HandoffRequestPayload.fromJson(req.toJson());
    expect(decodedReq.l1Tracks.length, 1);
    expect(decodedReq.l1Tracks.first.url, 'https://cdn.example.com/audio.mp3');
    expect(decodedReq.l1Tracks.first.mimeType, 'audio/mpeg');
    expect(
      ConnectCapability.fromWire('pluginRelay'),
      ConnectCapability.pluginRelay,
    );
  });
}
