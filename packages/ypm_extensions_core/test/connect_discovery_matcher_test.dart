// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  test('mDNS beacon encodes and decodes peer info', () {
    final fp = 'ab' * 32;
    final packet = ConnectMdnsDiscovery.encodeBeaconPacket(
      deviceId: 'desk-9',
      deviceName: 'Studio PC',
      host: '192.168.1.50',
      port: 37421,
      fingerprintSha256: fp,
    );
    final peer = ConnectMdnsDiscovery.decodeBeaconPacket(packet, nowMs: 5000);
    expect(peer, isNotNull);
    expect(peer!.deviceId, 'desk-9');
    expect(peer.deviceName, 'Studio PC');
    expect(peer.host, '192.168.1.50');
    expect(peer.port, 37421);
    expect(peer.fingerprintSha256, fp);
    expect(
      ConnectMdnsDiscovery.decodeBeaconPacket(Uint8List.fromList([1, 2, 3])),
      isNull,
    );
  });

  test('TrackHandoffMatcher handles L1 direct and L2 fuzzy matching', () {
    const track = ConnectTrackRef(
      sourceId: 'plugin.qq',
      trackId: 'q1',
      title: 'Blue Sky (Live)',
      artist: 'The Band',
      durationMs: 210000,
    );
    expect(TrackHandoffMatcher.canAttemptL1(track, {'plugin.qq'}), isTrue);
    expect(TrackHandoffMatcher.canAttemptL1(track, {'plugin.netease'}), isFalse);

    final match = TrackHandoffMatcher.pickBestL2Match(track, const [
      ConnectTrackRef(
        sourceId: 'plugin.netease',
        trackId: 'n1',
        title: 'Completely Different',
        artist: 'Nobody',
        durationMs: 120000,
      ),
      ConnectTrackRef(
        sourceId: 'plugin.netease',
        trackId: 'n2',
        title: 'Blue Sky',
        artist: 'The Band',
        durationMs: 212000,
      ),
    ]);
    expect(match, isNotNull);
    expect(match!.candidate.trackId, 'n2');
    expect(match.score, greaterThan(0.8));
  });
}
