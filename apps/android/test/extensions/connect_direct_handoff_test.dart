// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/data.dart' show Track;
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/plugin/plugin_source.dart';
import 'package:sonara/state.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../plugin/fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'paired TV receives L1 direct URLs for plugin streams it can load',
    () async {
      expect(Platform.environment['FLUTTER_TEST'], 'true');
      final old = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = old);
      final temp = Directory.systemTemp.createTempSync('sonara_l1_');
      addTearDown(() => temp.deleteSync(recursive: true));
      final dir = writeFixture(temp.path);
      File(p.join(dir, 'index.js')).writeAsStringSync('''
      export function stream({id}) {
        if (id === "hls") return {url: "https://cdn.example.com/audio/hls.m3u8", type: "hls"};
        if (id === "headers") return {url: "https://cdn.example.com/audio/a.mp3", type: "mp3",
          headers: {Referer: "https://example.com"}};
        if (id === "loopback") return {url: "https://127.0.0.1/a.wav", type: "wav"};
        if (id === "expired") return {url: "https://cdn.example.com/old.mp3",type:"mp3",expiresIn:3};
        if (id === "drm") return {url: "https://cdn.example.com/audio/a.m4p", type: "m4a"};
        throw new Error("wrong song");
      }
    ''');
      final plugin = await PluginSource.start(
        dir,
        dataRoot: p.join(temp.path, 'data'),
      );
      addTearDown(plugin.close);
      final app = AppState();
      addTearDown(app.dispose);
      app.sources.add(plugin);
      app.plugins = [plugin];
      Track track(String id) =>
          Track.of(m.Track(id: id, name: id, source: 'fixture'));
      app.queue = [
        track('headers'),
        track('hls'),
        track('drm'),
        track('loopback'),
        track('expired'),
      ];
      app.index = 1;
      final host = app.connect;
      await host.init(loopbackOnly: true);
      addTearDown(host.stopService);
      final events = StreamController<ConnectMessage>.broadcast();
      addTearDown(events.close);
      host.rotatePairingCode();
      final record = await ConnectClient.pairWithHost(
        hosts: ['127.0.0.1'],
        port: host.listeningPort,
        expectedFingerprintSha256: host.fingerprintFull,
        code: host.pairingCode,
        localDeviceId: 'tv',
        localDeviceName: 'tv',
        localPort: 0,
        localFingerprintSha256: host.fingerprintFull,
      );
      final ready = Completer<void>();
      final client = ConnectClient(
        deviceId: 'tv',
        deviceName: 'tv',
        diagnostics: DiagnosticLog(),
        capabilities: {
          ConnectCapability.l3Stream,
          ConnectCapability.pluginRelay,
          ConnectCapability.pluginDirect,
          ConnectCapability.tvPlugin,
        },
        onMessage: (msg) async {
          if (msg.type == ConnectMessageType.helloAck &&
              msg.id != 'server-hello') {
            ready.complete();
          }
          events.add(msg);
        },
      );
      addTearDown(client.disconnect);
      await client.connect(record);
      await ready.future.timeout(const Duration(seconds: 5));
      expect(
        client.negotiated!.supports(ConnectCapability.pluginDirect),
        isTrue,
      );
      final offered = events.stream
          .firstWhere((msg) => msg.type == ConnectMessageType.handoffRequest)
          .timeout(const Duration(seconds: 5));
      client.send(
        ConnectMessage(
          type: ConnectMessageType.command,
          id: 'pull',
          payload: const {'action': 'requestHandoff'},
        ),
      );
      final payload = HandoffRequestPayload.fromJson((await offered).payload);
      expect(payload.snapshot.queueIndex, 1);
      // Only the headerless HTTPS stream itself is offered as L1. Custom
      // headers, DRM paths and protected types keep the relay outcome.
      expect(payload.l1Tracks, hasLength(1));
      expect(payload.l1Tracks.single.queueIndex, 1);
      expect(
        payload.l1Tracks.single.url,
        'https://cdn.example.com/audio/hls.m3u8',
      );
      expect(payload.l1Tracks.single.mimeType, 'hls');
      expect(
        jsonEncode(payload.snapshot.toJson()),
        isNot(contains('cdn.example.com')),
      );
      // Relay routes for the plugin entries remain present alongside L1.
      expect(payload.l3Tracks.map((e) => e.queueIndex), [0, 1, 2, 3, 4]);
    },
    skip: !Platform.isMacOS,
  );
}
