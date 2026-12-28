// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/connect_controller.dart';
import 'package:sonara/ios/watch_endpoints.dart';
import 'package:sonara/state.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

class _Controller extends ConnectController {
  _Controller(super.app);

  @override
  bool initialized = false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Controller connect;
  final fingerprint = 'a1' * 32;
  final secret = 'b2' * 32;
  PairedDeviceRecord desktop({
    String id = 'desktop-a12cd9',
    String name = 'Mac.lan',
    List<String> hosts = const ['192.168.10.2'],
    String? token,
    String? pin,
    int port = 37421,
  }) => PairedDeviceRecord(
    deviceId: id,
    deviceName: name,
    hosts: hosts,
    port: port,
    fingerprintSha256: pin ?? fingerprint,
    token: token ?? secret,
    pairedAtMs: 42,
  );

  List<dynamic> read() => jsonDecode(watchEndpoints(connect)!) as List;

  setUp(() {
    final player = AppState();
    connect = _Controller(player)
      ..initialized = true
      ..config = ConnectConfig(
        enabled: true,
        port: 37421,
        deviceId: 'ios-abc123',
        deviceName: 'Phone',
        pairedDevices: [desktop()],
      );
    addTearDown(() {
      connect.dispose();
      player.dispose();
    });
  });

  test('only an initialized configuration can remove watch access', () {
    connect.initialized = false;
    expect(watchEndpoints(connect), isNull);
    connect.initialized = true;
    expect(read(), hasLength(1));
    connect.config = connect.config.copyWith(enabled: false);
    expect(read(), isEmpty);
    connect.config = connect.config.copyWith(enabled: true, pairedDevices: []);
    expect(read(), isEmpty);
  });

  test(
    'offline and explicitly disconnected Macs retain scoped access',
    () async {
      final paired = desktop();
      expect(connect.isAnyPeerConnected, isFalse);
      final data = watchEndpoints(connect);
      expect(data, isNot(contains(secret)));
      expect(read(), [
        {
          'id': 'peer:${paired.deviceId}',
          'name': 'Mac.lan',
          'hosts': ['192.168.10.2'],
          'port': 37421,
          'fingerprint': fingerprint,
          'token': watchAccessToken(secret, paired.deviceId),
        },
      ]);
      await connect.disconnectClient();
      expect(watchEndpoints(connect), data);
      connect.config = connect.config.copyWith(
        pairedDevices: [desktop(token: 'c3' * 32)],
      );
      expect(watchEndpoints(connect), isNot(data));
      expect(watchEndpoints(connect), isNot(contains('c3' * 32)));
    },
  );

  test('only valid paired desktop records and local addresses are sent', () {
    connect.config = connect.config.copyWith(
      pairedDevices: [
        desktop(id: 'ios-abcdef'),
        desktop(id: 'android-abcdef'),
        desktop(id: 'desktop-invalid/id'),
        desktop(id: 'desktop-bbbbbb', pin: 'invalid'),
        desktop(id: 'desktop-cccccc', token: ''),
        desktop(id: 'desktop-dddddd', port: 0),
        desktop(id: 'desktop-eeeeee', hosts: ['8.8.8.8']),
        desktop(
          name: 'Mac\nStudio',
          pin: fingerprint.toUpperCase(),
          hosts: [
            '::ffff:192.168.10.1',
            '2001:db8::1',
            '::1',
            'fe80::a%en0',
            'http://mac.local',
            'example.com',
            'user:pass@mac.local',
            '0.0.0.0',
            '127.0.0.1',
            '172.32.0.2',
            '169.254.1.1',
            '10.0.0.999',
            '10.1.2.3',
            '172.16.0.2',
            '172.31.0.2',
            '192.168.0.4',
            'Mac.local',
            'mac.local',
            'fd12::a',
          ],
        ),
      ],
    );
    final endpoint = read().single as Map;
    expect(endpoint['id'], 'peer:desktop-a12cd9');
    expect(endpoint['name'], 'Mac Studio');
    expect(endpoint['fingerprint'], fingerprint);
    expect(endpoint['hosts'], [
      '10.1.2.3',
      '172.16.0.2',
      '172.31.0.2',
      '192.168.0.4',
      'mac.local',
      'fd12::a',
    ]);
  });
}
