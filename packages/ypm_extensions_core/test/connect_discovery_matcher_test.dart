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

  test('Candidate filtering excludes virtual TUN and ULA IPv6 like fdfd::', () {
    expect(isExcludedAddress('fdfd::1a51:589c', isIpv6: true), isTrue);
    expect(isExcludedAddress('fc00::1', isIpv6: true), isTrue);
    expect(isExcludedAddress('fe80::1', isIpv6: true), isTrue);
    expect(isExcludedAddress('198.18.0.1', isIpv6: false), isTrue);
    expect(isExcludedAddress('169.254.10.2', isIpv6: false), isTrue);
    expect(isExcludedAddress('192.168.1.50', isIpv6: false), isFalse);
    expect(isExcludedAddress('10.0.0.8', isIpv6: false), isFalse);
    expect(isExcludedAddress('100.64.0.9', isIpv6: false), isFalse);

    expect(isIgnoredVirtualInterfaceName('Clash'), isTrue);
    expect(isIgnoredVirtualInterfaceName('Mihomo Tunnel'), isTrue);
    expect(isIgnoredVirtualInterfaceName('wintun0'), isTrue);
    expect(isIgnoredVirtualInterfaceName('vEthernet (WSL)'), isTrue);
    expect(isIgnoredVirtualInterfaceName('Wi-Fi'), isFalse);

    final ranked = filterCandidateAddresses([
      (interfaceName: 'Clash', address: '198.18.0.1', isIpv6: false),
      (interfaceName: 'Clash', address: 'fdfd::1a51:589c', isIpv6: true),
      (interfaceName: 'Tailscale', address: '100.64.0.9', isIpv6: false),
      (interfaceName: 'Wi-Fi', address: '192.168.1.50', isIpv6: false),
    ]);
    expect(ranked, ['192.168.1.50', '100.64.0.9']);
  });

  test('Beacon encodes and decodes multi-host list and probe flag', () {
    final packet = ConnectMdnsDiscovery.encodeBeaconPacket(
      deviceId: 'desk-10',
      deviceName: 'Living Room PC',
      host: '192.168.1.50',
      hosts: const ['192.168.1.50', '100.64.0.9'],
      port: 37421,
      fingerprintSha256: 'cd' * 32,
      probe: true,
    );
    final peer = ConnectMdnsDiscovery.decodeBeaconPacket(
      packet,
      fallbackHost: '192.168.1.51',
    );
    expect(peer, isNotNull);
    expect(peer!.isProbe, isTrue);
    expect(peer.hosts.first, '192.168.1.51');
    expect(peer.hosts, contains('192.168.1.50'));
    expect(peer.hosts, contains('100.64.0.9'));
  });

  test('ConnectMdnsDiscovery switches beacon interval in low-power mode', () {
    final disc = ConnectMdnsDiscovery(localDeviceId: 'lp-1');
    expect(disc.isLowPower, isFalse);
    expect(disc.currentBeaconInterval, ConnectMdnsDiscovery.activeBeaconInterval);
    disc.setLowPowerMode(true);
    expect(disc.isLowPower, isTrue);
    expect(disc.currentBeaconInterval, ConnectMdnsDiscovery.lowPowerBeaconInterval);
    disc.setLowPowerMode(false);
    expect(disc.isLowPower, isFalse);
    expect(disc.currentBeaconInterval, ConnectMdnsDiscovery.activeBeaconInterval);
  });
}
