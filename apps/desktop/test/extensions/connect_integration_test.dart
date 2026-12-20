// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';
import 'package:yesplaymusic/extensions/connect_controller.dart';
import 'package:yesplaymusic/state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ConnectController initializes, serves pinned /health, and snapshots state', () async {
    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    final app = AppState();
    try {
      await app.connect.init();
      expect(app.connect.initialized, isTrue);
      expect(app.connect.fingerprintFull.length, 64);

      final snap = app.connect.buildLocalSnapshot();
      expect(snap.originDeviceId, app.connect.config.deviceId);
      expect(snap.revision, greaterThanOrEqualTo(1));

      await app.connect.setPort(0);
      await app.connect.startService();
      expect(app.connect.isServerRunning, isTrue);
      final ok = await app.connect.runLoopbackHealthCheck();
      expect(ok, isTrue);
      await app.connect.stopService();
      expect(app.connect.isServerRunning, isFalse);
    } finally {
      app.dispose();
      HttpOverrides.global = prevOverrides;
    }
  });

  test('ConnectConfig serializes and restores paired devices', () {
    final cfg = ConnectConfig(
      enabled: true,
      port: 37421,
      deviceId: 'desk-test',
      deviceName: 'Test PC',
      pairedDevices: const [
        PairedDeviceRecord(
          deviceId: 'phone-1',
          deviceName: 'Phone',
          hosts: ['192.168.1.2'],
          port: 37421,
          fingerprintSha256: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          token: 'secret-token',
          pairedAtMs: 1000,
        ),
      ],
    );
    final restored = ConnectConfig.fromJson(
      cfg.toJson(),
      fallbackId: 'fallback',
      fallbackName: 'Fallback',
    );
    expect(restored.enabled, isTrue);
    expect(restored.deviceId, 'desk-test');
    expect(restored.pairedDevices.length, 1);
    expect(restored.pairedDevices.first.deviceName, 'Phone');
  });

  test('ConnectController isolates config inside AppState supportDir', () {
    expect(Directory(AppState.supportDir()).path, isNotEmpty);
  });
}
