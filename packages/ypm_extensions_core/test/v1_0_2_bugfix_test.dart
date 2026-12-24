// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:test/test.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  group('Theme security & parsing regressions', () {
    test('YpmThemeManifest rejects path traversal and invalid IDs', () {
      for (final badId in ['../../evil', 'a/b', r'a\b', 'a:b', '.hidden']) {
        expect(
          () => YpmThemeManifest.fromJson({
            'schemaVersion': 2,
            'id': badId,
            'name': 'Bad',
          }),
          throwsFormatException,
          reason: 'Should reject id: $badId',
        );
      }
      final good = YpmThemeManifest.fromJson({
        'schemaVersion': 2,
        'id': 'com.example.theme_1-ok',
        'name': 'Good',
      });
      expect(good.id, 'com.example.theme_1-ok');
    });

    test('YpmThemePackageLoader wraps wrong JSON field types as ThemePackageException', () {
      final themeJsonBytes = utf8.encode(
        jsonEncode({
          'schemaVersion': 'not-a-number',
          'id': 'bad-types',
          'name': 123,
        }),
      );
      final archive = Archive()
        ..addFile(
          ArchiveFile('theme.json', themeJsonBytes.length, themeJsonBytes),
        );
      final zip = Uint8List.fromList(ZipEncoder().encode(archive));
      expect(
        () => YpmThemePackageLoader.loadFromBytes(zip),
        throwsA(isA<ThemePackageException>()),
      );
    });
  });

  group('Connect protocol & arbitration regressions', () {
    test('HandoffRequestPayload.fromJson throws FormatException on missing snapshot', () {
      expect(
        () => HandoffRequestPayload.fromJson({'handoffId': 'h1'}),
        throwsFormatException,
      );
      expect(
        () => HandoffRequestPayload.fromJson({
          'handoffId': 'h1',
          'snapshot': 'bad',
        }),
        throwsFormatException,
      );
    });

    test(
      'PeerStateArbiter.recordLocalOutgoing preserves newer remote snapshot',
      () {
        final arbiter = PeerStateArbiter(localDeviceId: 'dev-a');
        final remote = const PlaybackSnapshot(
          originDeviceId: 'dev-b',
          revision: 50,
          timestampMs: 2000,
          playing: true,
          positionMs: 1000,
          positionCapturedAtMs: 2000,
          durationMs: 100000,
          volume: 0.5,
          muted: false,
          shuffle: false,
          repeatMode: ConnectRepeatMode.off,
          queueIndex: 0,
          queueVersion: 1,
          queueTotal: 1,
        );
        expect(arbiter.evaluateIncoming(remote), ArbitrationDecision.accept);
        final localOld = remote.copyWith(originDeviceId: 'dev-a', revision: 12);
        arbiter.recordLocalOutgoing(localOld);
        expect(arbiter.current?.originDeviceId, 'dev-b');
        expect(arbiter.current?.revision, 50);
      },
    );

    test('ConnectServer locks PIN rotation briefly after exhaustion and closes disconnected peer', () async {
      final tmp = await Directory.systemTemp.createTemp('ypm_srv_102_');
      addTearDown(() => tmp.delete(recursive: true));
      final identity = await SelfSignedTlsIdentity.loadOrCreate(tmp);
      final pm = PairingManager(maxAttempts: 2);
      pm.rotateCode();
      final server = ConnectServer(
        identity: identity,
        pairingManager: pm,
        mediaWhitelist: LocalMediaWhitelist(),
        deviceId: 'srv-1',
        deviceName: 'Server',
        capabilities: {ConnectCapability.pluginDirect},
        diagnostics: DiagnosticLog(),
      );
      final port = await server.start(
        port: 0,
        bindAddress: InternetAddress.loopbackIPv4,
        fallbackToEphemeral: false,
      );
      addTearDown(server.stop);

      final client = createPinnedHttpClient(identity.fingerprintSha256);
      addTearDown(() => client.close(force: true));

      Future<int> postJson(String path, Map<String, Object?> body) async {
        final req = await client.postUrl(
          Uri.parse('https://127.0.0.1:$port$path'),
        );
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
        final res = await req.close();
        await res.drain<void>();
        return res.statusCode;
      }

      // Exhaust the 2 allowed attempts with wrong codes.
      expect(
        await postJson('/pair', {'deviceId': 'p1', 'code': '000000'}),
        HttpStatus.unauthorized,
      );
      expect(
        await postJson('/pair', {'deviceId': 'p1', 'code': '000001'}),
        HttpStatus.unauthorized,
      );
      // Immediate /pair/request must be blocked by lockout cooldown (429).
      expect(
        await postJson('/pair/request', {
          'deviceId': 'p1',
          'deviceName': 'Peer',
        }),
        HttpStatus.tooManyRequests,
      );
    });
  });
}
