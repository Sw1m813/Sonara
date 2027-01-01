// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/data.dart' show Track;
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/music/source.dart';
import 'package:sonara/plugin/plugin_source.dart';
import 'package:sonara/state.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../plugin/fixture.dart';

class _Local extends Source {
  @override
  final info = const m.SourceInfo(id: 'local', name: 'Local');
  @override
  final ops = {Op.stream};
  @override
  Future<m.AudioStream> stream(String id, {String quality = 'high'}) async =>
      m.AudioStream(url: Uri.file(id).toString(), type: 'wav');
}

// A brief, 24 kHz mono pulse makes a raw passthrough distinguishable from
// the required host-side conversion to 48 kHz PCM.
Uint8List _pulse() {
  const size = 2400 * 2;
  final wav = Uint8List(size + 44);
  wav.setRange(0, 4, ascii.encode('RIFF'));
  wav.setRange(8, 16, ascii.encode('WAVEfmt '));
  wav.setRange(36, 40, ascii.encode('data'));
  ByteData.sublistView(wav)
    ..setUint32(4, size + 36, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, 24000, Endian.little)
    ..setUint32(28, 48000, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(40, size, Endian.little)
    ..setInt16(44 + size ~/ 2, 8192, Endian.little);
  return wav;
}

void _expectPCM(List<int> bytes) {
  expect(ascii.decode(bytes.sublist(0, 4)), 'RIFF');
  final data = ByteData.sublistView(Uint8List.fromList(bytes));
  expect(data.getUint16(20, Endian.little), 1);
  final channels = data.getUint16(22, Endian.little);
  expect(channels, inInclusiveRange(1, 2));
  expect(data.getUint32(24, Endian.little), 48000);
  expect(data.getUint16(34, Endian.little), 16);
  expect(data.getUint32(40, Endian.little), bytes.length - 44);
  expect((bytes.length - 44) / (channels * 2), closeTo(4800, 20));
  expect(bytes.skip(44).any((b) => b != 0), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('paired plugin relay supports private push, pull, search and play', () async {
    // AppState isolates prefs and Connect identity for flutter test processes.
    expect(Platform.environment['FLUTTER_TEST'], 'true');
    final old = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = old);
    final temp = Directory.systemTemp.createTempSync('sonara_relay_');
    addTearDown(() => temp.deleteSync(recursive: true));
    final dir = writeFixture(temp.path);
    // A real QuickJS call resolves a plugin-owned PCM impulse. No external
    // media service, audio hardware or real user account is involved.
    final wav = _pulse();
    File(p.join(dir, 'private.wav')).writeAsBytesSync(wav);
    final audio = File(p.join(temp.path, 'local.wav'))..writeAsBytesSync(wav);
    File(p.join(dir, 'index.js')).writeAsStringSync('''
      export function search({query, kind}) {
        if (kind !== "tracks") throw new Error("fixture-secret");
        return {tracks: [
          {id: "https://private.invalid/one", name: query + " A"},
          {id: "https://private.invalid/two", name: query + " B",
           artists: [{id: "a", name: "Artist"}]},
        ]};
      }
      export function stream({id}) {
        if (id !== "https://private.invalid/id" && id !== "https://private.invalid/two") {
          throw new Error("wrong song");
        }
        return {url: "file://" + host.dir + "/private.wav", type: "wav",
                headers: {Authorization: "Bearer fixture-secret"}};
      }
    ''');
    final plugin = await PluginSource.start(
      dir,
      dataRoot: p.join(temp.path, 'data'),
    );
    var resolutions = 0;
    plugin.onTrace = (trace) {
      if (trace.op == Op.stream) resolutions++;
    };
    final app = AppState();
    addTearDown(app.dispose);
    addTearDown(plugin.close);
    app.sources
      ..add(_Local())
      ..add(plugin);
    app.plugins = [plugin];
    final local = Track.of(
      m.Track(id: audio.path, source: 'local', name: 'Local'),
    );
    final remote = Track.of(
      const m.Track(
        id: 'https://private.invalid/id',
        name: 'Remote',
        source: 'fixture',
        album: m.Album(
          id: 'a',
          name: 'Album',
          imageUrl: 'https://private.invalid/image',
        ),
      ),
    );
    app.queue = [local, remote];
    app.index = 1;
    final host = app.connect;
    await host.init(loopbackOnly: true);
    addTearDown(host.stopService);
    expect(host.listeningPort, greaterThan(0), reason: host.statusMessage);
    final http = createPinnedHttpClient(host.fingerprintFull);
    addTearDown(() => http.close(force: true));
    final events = StreamController<ConnectMessage>.broadcast();
    addTearDown(events.close);
    final sent = <String>[];
    Future<ConnectMessage> next(ConnectMessageType type) => events.stream
        .firstWhere((msg) => msg.type == type)
        .timeout(const Duration(seconds: 5));

    Future<(ConnectClient, String)> pair(String name, bool relay) async {
      host.rotatePairingCode();
      final record = await ConnectClient.pairWithHost(
        hosts: ['127.0.0.1'],
        port: host.listeningPort,
        expectedFingerprintSha256: host.fingerprintFull,
        code: host.pairingCode,
        localDeviceId: name,
        localDeviceName: name,
        localPort: 0,
        localFingerprintSha256: host.fingerprintFull,
      );
      final ready = Completer<void>();
      final client = ConnectClient(
        deviceId: name,
        deviceName: name,
        diagnostics: DiagnosticLog(),
        capabilities: {
          ConnectCapability.l3Stream,
          if (relay) ConnectCapability.pluginRelay,
        },
        onMessage: (msg) async {
          if (relay) sent.add(msg.encode());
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
      expect(client.negotiated!.supports(ConnectCapability.pluginRelay), relay);
      return (client, record.token);
    }

    Future<List<int>> get(String path, String token, int expected) async {
      final uri = Uri.parse('https://127.0.0.1:${host.listeningPort}$path');
      final request = await http.getUrl(uri);
      if (token.isNotEmpty) {
        request.headers.set('Authorization', 'Bearer $token');
      }
      final response = await request.close();
      expect(response.statusCode, expected);
      expect(response.headers.toString(), isNot(contains('fixture-secret')));
      return response.fold<List<int>>([], (bytes, data) => bytes..addAll(data));
    }

    Future<HandoffRequestPayload> pull(ConnectClient client) async {
      final offered = next(ConnectMessageType.handoffRequest);
      client.send(
        ConnectMessage(
          type: ConnectMessageType.command,
          id: 'pull',
          payload: const {'action': 'requestHandoff'},
        ),
      );
      return HandoffRequestPayload.fromJson((await offered).payload);
    }

    var requestId = 0;
    Future<Map<String, Object?>> catalog(
      ConnectClient client,
      String action, {
      String? source,
      String? query,
      String? song,
    }) async {
      final id = 'catalog-${++requestId}';
      final reply = events.stream
          .firstWhere(
            (msg) =>
                msg.type == ConnectMessageType.libraryResponse && msg.id == id,
          )
          .timeout(const Duration(seconds: 5));
      client.send(
        ConnectMessage(
          type: ConnectMessageType.libraryRequest,
          id: id,
          payload: {
            'scope': 'pluginRelay',
            'action': action,
            'source': ?source,
            'query': ?query,
            'song': ?song,
          },
        ),
      );
      return (await reply).payload;
    }

    final (tv, tvToken) = await pair('tv', true);
    final update = next(ConnectMessageType.stateUpdate);
    host.emitLocalState(force: true);
    expect((await update).encode(), contains('Remote'));
    final queue = next(ConnectMessageType.queueResponse);
    tv.send(ConnectMessage(type: ConnectMessageType.queueRequest, id: 'list'));
    expect(
      (await queue).encode(),
      allOf(contains('Local'), contains('Remote')),
    );
    final (other, otherToken) = await pair('legacy', false);
    final pushed = next(ConnectMessageType.handoffRequest);
    await host.playListOnRemote([remote, local]);
    final first = HandoffRequestPayload.fromJson((await pushed).payload);
    expect(first.l3Tracks.map((e) => e.queueIndex), [0, 1]);
    expect(first.snapshot.currentTrack!.title, 'Remote');
    final route = first.l3Tracks.first;
    expect(route.artworkPath, isNotEmpty);
    expect(route.mimeType, 'audio/wav');
    expect(resolutions, 0);
    await get(route.streamPath, otherToken, 401);
    await get(route.artworkPath, otherToken, 401);
    await get('${route.streamPath}?token=${route.streamToken}', '', 401);
    expect(resolutions, 0);
    final legacy = await pull(other);
    expect(legacy.l3Tracks.map((e) => e.queueIndex), [0]);
    _expectPCM(await get(route.streamPath, tvToken, 200));
    expect(resolutions, 1);
    final second = await pull(tv);
    expect(second.snapshot.queueIndex, 1);
    expect(second.l3Tracks.map((e) => e.queueIndex), [0, 1]);
    expect(second.l3StreamPath, second.l3Tracks.last.streamPath);
    await get(route.streamPath, tvToken, 404);
    expect(await get(second.l3Tracks.first.streamPath, tvToken, 200), wav);
    _expectPCM(await get(second.l3StreamPath, tvToken, 200));
    expect(resolutions, 2);

    final list = await catalog(tv, 'pluginList');
    final source = (list['items'] as List).single as Map;
    expect(source['title'], 'Fixture');
    expect(source['search'], isTrue);
    final handle = source['id'] as String;
    expect(handle, isNot(plugin.id));
    final result = await catalog(
      tv,
      'pluginSearch',
      source: handle,
      query: '点播',
    );
    final songs = (result['items'] as List).cast<Map>();
    expect(songs.map((item) => item['title']), ['点播 A', '点播 B']);
    expect(songs.last['artist'], 'Artist');
    final song = songs.last['id'] as String;
    expect(song, isNot(songs.first['id']));
    final (otherTV, _) = await pair('second-tv', true);
    final rejected = await catalog(otherTV, 'pluginPlay', song: song);
    expect(rejected['error'], 'expired');
    final handoff = next(ConnectMessageType.handoffRequest);
    final accepted = await catalog(tv, 'pluginPlay', song: song);
    expect(accepted['accepted'], isTrue);
    final chosen = HandoffRequestPayload.fromJson((await handoff).payload);
    expect(chosen.snapshot.currentTrack!.title, '点播 B');
    expect(chosen.snapshot.queueIndex, 1);
    expect(chosen.l3Tracks.map((e) => e.queueIndex), [0, 1]);
    expect(chosen.l3StreamPath, chosen.l3Tracks.last.streamPath);
    expect(resolutions, 2);
    await get(second.l3StreamPath, tvToken, 404);
    _expectPCM(await get(chosen.l3StreamPath, tvToken, 200));
    expect(resolutions, 3);
    await app.sources.remove(plugin.id);
    await get(chosen.l3StreamPath, tvToken, 401);
    expect((await catalog(tv, 'pluginPlay', song: song))['error'], 'expired');
    expect((await catalog(tv, 'pluginList'))['items'], isEmpty);
    expect(resolutions, 3);
    final disabled = await pull(tv);
    expect(disabled.l3Tracks.map((e) => e.queueIndex), [0]);
    expect(sent.join(), isNot(contains('private.invalid')));
    expect(sent.join(), isNot(contains('private.wav')));
    expect(sent.join(), isNot(contains('local.wav')));
    expect(sent.join(), isNot(contains('fixture-secret')));
  }, skip: !Platform.isMacOS);
}
