// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:ypm_extensions_core/connect/apple_pcm.dart';
import 'package:ypm_extensions_core/connect/connect.dart';
import 'package:ypm_extensions_core/music/playback_models.dart'
    show AudioStream;

import 'mp4_audio_type_test.dart' show mp4Fixture;

// Tests use loopback only. These two fixture origins are intercepted entirely
// in the test zone. Private-address tests use the unmodified network policy.
class _FixtureHTTP implements HttpClient {
  _FixtureHTTP(this.client, this.port);
  final HttpClient client;
  final int port;
  @override
  set connectionFactory(
    Future<ConnectionTask<Socket>> Function(Uri, String?, int?)? factory,
  ) {
    client.connectionFactory = (uri, _, _) {
      if (!{'a.invalid', 'b.invalid'}.contains(uri.host)) {
        return factory!(uri, null, null);
      }
      return Socket.startConnect(InternetAddress.loopbackIPv4, port);
    };
  }

  @override
  set autoUncompress(bool value) => client.autoUncompress = value;
  @override
  set connectionTimeout(Duration? value) => client.connectionTimeout = value;
  @override
  set findProxy(String Function(Uri)? f) => client.findProxy = f;
  @override
  Future<HttpClientRequest> getUrl(Uri url) => client.getUrl(url);
  @override
  void close({bool force = false}) => client.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Uint8List _pcm({int channels = 2, int rate = 48000, int frames = 32}) {
  final length = frames * 2 * channels;
  final result = Uint8List(44 + length);
  result.setRange(0, 4, ascii.encode('RIFF'));
  result.setRange(8, 16, ascii.encode('WAVEfmt '));
  result.setRange(36, 40, ascii.encode('data'));
  ByteData.sublistView(result)
    ..setUint32(4, 36 + length, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, channels, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2 * channels, Endian.little)
    ..setUint16(32, channels * 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(40, length, Endian.little);
  for (var i = 44; i < result.length; i++) {
    result[i] = i % 255;
  }
  return result;
}

void main() {
  final wave = _pcm();
  final decoded = <String>[];
  Future<void> decode(String input, String output) async {
    decoded.add(input);
    await File(output).writeAsBytes(wave);
  }

  final identity = SelfSignedTlsIdentity.generate();
  final mp3 = Uint8List.fromList([
    ...ascii.encode('ID3'),
    ...List.filled(2048, 0),
  ]);
  final png = latin1.encode('\x89PNG\r\n\x1a\nTEST');
  late Directory folder;
  late File file;
  late LocalMediaWhitelist media;
  late PairingManager pairs;
  late ConnectServer server;
  late HttpServer upstream;
  late HttpClient client;
  late String ownerToken;
  late int port;
  late List<HttpRequest> hits;

  String pair(String peer) => pairs
      .completePairing(
        submittedCode: pairs.rotateCode(),
        peerDeviceId: peer,
        peerDeviceName: peer,
        peerHosts: const ['127.0.0.1'],
        peerPort: 37421,
        peerFingerprintSha256: 'a' * 64,
      )!
      .token;

  Future<({int status, HttpHeaders headers, List<int> body})> get(
    String id, {
    String? token,
    String query = '',
    bool artwork = false,
    bool lyrics = false,
  }) async {
    final path = lyrics ? 'lyrics' : artwork ? 'artwork' : 'stream';
    final request = await client.getUrl(
      Uri.parse('https://127.0.0.1:$port/$path/$id$query'),
    );
    if (token != null) request.headers.set('authorization', 'Bearer $token');
    request.headers.set('range', 'bytes=0-268435456');
    final response = await request.close();
    final body = await response.fold(
      <int>[],
      (List<int> acc, bytes) => acc..addAll(bytes),
    );
    return (status: response.statusCode, headers: response.headers, body: body);
  }

  String route(
    String url, {
    String? artwork,
    String type = 'mp3',
    int size = 0,
  }) => media.registerPlugin(
    decodeToWave: decode,
    peerId: 'tv',
    artworkUrl: artwork,
    resolve: () async => AudioStream(
      url: url,
      type: type,
      size: size,
      headers: const {
        'Authorization': 'Bearer secret',
        'X-Plugin': 'custom',
        'Cookie': 'credential',
        'Host': 'forbidden.invalid',
        'Range': 'bytes=1-3',
      },
    ),
  );

  setUp(() async {
    decoded.clear();
    folder = await Directory.systemTemp.createTemp('relay-test-');
    addTearDown(() => folder.delete(recursive: true));
    file = await File('${folder.path}/track.mp3').writeAsBytes(mp3);
    media = LocalMediaWhitelist();
    pairs = PairingManager();
    ownerToken = pair('tv');
    server = ConnectServer(
      identity: identity,
      pairingManager: pairs,
      mediaWhitelist: media,
      deviceId: 'desk',
      deviceName: 'Desk',
      capabilities: ConnectCapability.values.toSet(),
      diagnostics: DiagnosticLog(),
      onSnapshotRequested: () => PlaybackSnapshot.fromJson({
        'currentTrack': {
          'title': 'Track',
          'sourceId': 'plugin',
          'trackId': 'secret',
          'coverUrl': 'https://a.invalid/art?token=secret',
        },
      }),
    );
    addTearDown(() => server.stop());
    upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => upstream.close(force: true));
    hits = [];
    upstream.listen((req) async {
      hits.add(req);
      final res = req.response;
      res.headers.set('X-Secret', 'secret');
      res.headers.set('Set-Cookie', 'private=1');
      switch (req.uri.path) {
        case '/fragmented':
          final bytes = await File('${folder.path}/fragmented.m4a').readAsBytes();
          res.contentLength = bytes.length;
          res.add(bytes);
          await res.close();
        case '/redirect':
          await res.redirect(Uri.parse('http://b.invalid/audio'));
        case '/local':
          await res.redirect(
            Uri.parse('http://127.0.0.1:${upstream.port}/audio'),
          );
        case '/loop':
          await res.redirect(Uri.parse('http://a.invalid/loop'));
        case '/full206':
        case '/part206':
          res.statusCode = 206;
          res.contentLength = mp3.length;
          final total = mp3.length + (req.uri.path == '/part206' ? 1 : 0);
          res.headers.set('content-range', 'bytes 0-${mp3.length - 1}/$total');
          res.add(mp3);
          await res.close();
        case '/audio':
          res.contentLength = mp3.length;
          res.add(mp3);
          await res.close();
        case '/unknown':
          res.add(mp3.sublist(0, 4));
          await res.flush();
          res.add(mp3.sublist(4));
          await res.close();
        case '/cover':
          res.add(png);
          await res.close();
        case '/large-cover':
          res.contentLength = (8 << 20) + 1;
          try {
            res.add(Uint8List(res.contentLength));
            await res.close();
          } catch (_) {}
        case '/hls':
          res.headers.set('content-type', 'application/vnd.apple.mpegurl');
          res.add(mp3);
          await res.close();
        default:
          res.statusCode = 404;
          res.write('secret');
          await res.close();
      }
    });
    client = createPinnedHttpClient(identity.fingerprintSha256);
    addTearDown(() => client.close(force: true));
    final base = HttpOverrides.current;
    port = await HttpOverrides.runZoned(
      () => server.start(port: 0, bindAddress: InternetAddress.loopbackIPv4),
      createHttpClient: (context) => _FixtureHTTP(
        (base ?? _DefaultHTTP()).createHttpClient(context),
        upstream.port,
      ),
    );
  });

  test('lyrics are restricted to the active peer and plugin', () async {
    var enabled = true;
    var calls = 0;
    final id = media.registerPlugin(
      peerId: 'tv', isAllowed: () => enabled, decodeToWave: decode,
      resolve: () async => throw StateError('audio must not open'),
      lyrics: () async { calls++; return '[00:01.00]Test'; },
    );
    expect((await get(id, lyrics: true, token:pair('other'))).status,401);
    expect(calls,0);
    final reply = await get(id,lyrics:true,token:ownerToken);
    expect(reply.status,200);
    expect(utf8.decode(reply.body),'[00:01.00]Test');
    enabled = false;
    expect((await get(id, lyrics:true,token:ownerToken)).status,401);
    expect(calls,1);
  });

  test('only the intended paired bearer can resolve a plugin route', () async {
    int resolutions = 0;
    bool enabled = true;
    final id = media.registerPlugin(
      decodeToWave: decode,
      peerId: 'tv',
      artworkUrl: 'http://a.invalid/cover',
      isAllowed: () => enabled,
      resolve: () async {
        resolutions++;
        return AudioStream(url: file.uri.toString(), type: 'mp3');
      },
    );
    final placeholder = media.issueStreamToken(id);
    expect(media.validateStreamToken(id, placeholder), isFalse);
    for (final artwork in [false, true]) {
      expect(
        (await get(id, query: '?token=$placeholder', artwork: artwork)).status,
        401,
      );
      expect(
        (await get(id, token: pair('other'), artwork: artwork)).status,
        401,
      );
    }
    expect(hits, isEmpty);
    expect(resolutions, 0);
    final picture = await get(id, token: ownerToken, artwork: true);
    expect(picture.body, png);
    expect(picture.headers.contentType?.mimeType, 'image/png');
    expect(resolutions, 0);
    final song = await get(
      id,
      token: ownerToken,
      query: '?url=http://a.invalid/audio',
    );
    expect(song.status, 200);
    expect(song.body, wave);
    expect(decoded, [file.path]);
    expect(song.headers.contentType?.mimeType, 'audio/wav');
    expect(song.headers.value('cache-control'), 'no-store');
    expect(hits.length, 1);
    enabled = false;
    expect((await get(id, token: ownerToken, artwork: true)).status, 401);
    expect((await get(id, token: ownerToken)).status, 401);
    expect(resolutions, 1);
    media.remove(id);
    expect(media.lookupPlugin(id), isNull);
  });

  test('revocation during resolution prevents the first byte', () async {
    final id = media.registerPlugin(
      decodeToWave: decode,
      peerId: 'tv',
      resolve: () async {
        pairs.revokeDevice('tv');
        return AudioStream(url: file.uri.toString(), type: 'mp3');
      },
    );
    final received = await get(id, token: ownerToken);
    expect(received.status, 401);
    expect(received.body, isEmpty);
  });

  test('the whole queue shares a bounded transfer budget', () async {
    final block = Completer<void>();
    final resolving = Completer<void>();
    var started = 0;
    final ids = List.generate(
      5,
      (_) => media.registerPlugin(
        decodeToWave: decode,
        peerId: 'tv',
        resolve: () async {
          if (++started == 4) resolving.complete();
          await block.future;
          return AudioStream(url: file.uri.toString(), type: 'mp3');
        },
      ),
    );
    final pending = ids
        .take(4)
        .map((id) => get(id, token: ownerToken))
        .toList();
    try {
      await resolving.future.timeout(const Duration(seconds: 5));
      expect((await get(ids.last, token: ownerToken)).status, 429);
      expect(started, 4);
    } finally {
      media.clearPlugins(peerId: 'tv');
      block.complete();
    }
    for (final request in pending) {
      expect((await request).status, 401);
    }
  });

  test('HTTP and unknown length bodies stay intact, redirect drops all plugin headers', () async {
    for (final path in ['redirect', 'unknown']) {
      final result = await get(
        route('http://a.invalid/$path'),
        token: ownerToken,
      );
      expect(result.status, 200);
      expect(result.body, wave);
      expect(decoded.last, endsWith('.mp3'));
      expect(result.headers.contentLength, wave.length);
      expect(result.headers.value('x-secret'), isNull);
      expect(result.headers.value('set-cookie'), isNull);
    }
    expect(hits.length, 3);
    for (final input in decoded) {
      expect(File(input).parent.existsSync(), isFalse);
    }
    expect(hits.first.headers.value('authorization'), 'Bearer secret');
    expect(hits.first.headers.host, 'a.invalid');
    expect(hits.first.headers.value('range'), isNull);
    for (final header in ['authorization', 'x-plugin', 'cookie', 'range']) {
      expect(hits[1].headers.value(header), isNull);
    }
  });

  test('private destinations, non-image covers, HLS and excessive files are rejected', () async {
    for (final url in [
      'http://127.0.0.1:${upstream.port}/audio',
      'http://[::1]/audio',
      'http://[::ffff:127.0.0.1]/audio',
      'http://a.invalid/local',
      'http://a.invalid/hls',
      'http://a.invalid/music.m3u8',
      'http://user:pass@a.invalid/audio',
    ]) {
      expect(
        (await get(route(url), token: ownerToken)).status,
        415,
        reason: url,
      );
    }
    expect(hits.map((req) => req.uri.path), ['/local', '/hls']);
    for (final url in [
      file.uri.toString(),
      'http://a.invalid/audio',
      'http://127.0.0.1:${upstream.port}/cover',
    ]) {
      expect(
        (await get(
          route('', artwork: url),
          token: ownerToken,
          artwork: true,
        )).status,
        415,
      );
    }
    expect(
      (await get(
        route('', artwork: 'http://a.invalid/large-cover'),
        token: ownerToken,
        artwork: true,
      )).status,
      413,
    );
    expect(
      (await get(
        route(file.uri.toString(), size: (256 << 20) + 1),
        token: ownerToken,
      )).status,
      413,
    );
    expect(
      (await get(
        route(file.uri.toString(), type: 'drm'),
        token: ownerToken,
      )).status,
      415,
    );
    await file.writeAsString('#EXTM3U\n#EXT-X-STREAM-INF');
    expect(
      (await get(route(file.uri.toString()), token: ownerToken)).status,
      415,
    );
  });

  test('MP4 protection metadata after audio data fails closed', () async {
    for (final protected in [false, true]) {
      await file.writeAsBytes(mp4Fixture(codec: protected ? 'enca' : 'mp4a'));
      final result = await get(
        route(file.uri.toString(), type: 'm4a'),
        token: ownerToken,
      );
      expect(result.status, protected ? 415 : 200);
      if (!protected) expect(result.headers.contentType?.mimeType, 'audio/wav');
      if (Platform.isIOS || Platform.isMacOS) {
        expect(decoded.single, endsWith('/input.m4a'));
        expect(File(decoded.single).existsSync(), isFalse);
      } else {
        expect(decoded, [file.path]);
      }
    }
  });

  test(
    'malformed, compressed or incorrectly sampled output never reaches the TV',
    () async {
      for (final bytes in [
        mp3,
        _pcm(rate: 44100),
        _pcm(channels: 3),
        _pcm(frames: 0),
        _pcm()..[20] = 3,
        _pcm()..[34] = 24,
        _pcm()..[40] = 1,
        _pcm()..[4] = 0,
      ]) {
        final id = media.registerPlugin(
          peerId: 'tv',
          resolve: () async =>
              AudioStream(url: file.uri.toString(), type: 'mp3'),
          decodeToWave: (input, output) async {
            await File(output).writeAsBytes(bytes);
          },
        );
        final result = await get(id, token: ownerToken);
        expect(result.status, 415);
        expect(result.body, isEmpty);
      }
      for (final error in [
        const FormatException('private'),
        RangeError('private'),
        Exception('private'),
      ]) {
        final id = media.registerPlugin(
          peerId: 'tv',
          resolve: () async =>
              AudioStream(url: file.uri.toString(), type: 'mp3'),
          decodeToWave: (input, output) async => throw error,
        );
        final result = await get(id, token: ownerToken);
        expect(
          result.status,
          error is FormatException
              ? 415
              : error is RangeError
              ? 413
              : 502,
        );
        expect(result.body, isEmpty);
      }
    },
  );

  test('mono samples are preserved, decoder metadata is removed', () async {
    final mono = _pcm(channels: 1);
    final tagged = Uint8List.fromList([
      ...mono,
      ...ascii.encode('LIST'),
      6,
      0,
      0,
      0,
      ...ascii.encode('secret'),
    ]);
    ByteData.sublistView(tagged).setUint32(4, tagged.length - 8, Endian.little);
    final id = media.registerPlugin(
      peerId: 'tv',
      resolve: () async => AudioStream(url: file.uri.toString(), type: 'mp3'),
      decodeToWave: (input, output) async {
        await File(output).writeAsBytes(tagged);
      },
    );
    final result = await get(id, token: ownerToken);
    expect(result.status, 200);
    expect(result.body, mono);
  });

  test('cancel during host decoding releases both staged files', () async {
    final ready = Completer<String>();
    final waiting = Completer<void>();
    final id = media.registerPlugin(
      peerId: 'tv',
      resolve: () async =>
          const AudioStream(url: 'http://a.invalid/audio', type: 'mp3'),
      decodeToWave: (input, output) async {
        await File(output).writeAsBytes(wave);
        ready.complete(input);
        await waiting.future;
      },
    );
    final result = get(id, token: ownerToken);
    final staged = await ready.future;
    expect(await File(staged).readAsBytes(), mp3);
    media.remove(id);
    try {
      expect((await result.timeout(const Duration(seconds: 3))).status, 401);
      expect(File(staged).parent.existsSync(), isFalse);
    } finally {
      waiting.complete();
    }
  });

  if (Platform.isMacOS) {
    test('complete clear fragmented AAC relays as PCM, incomplete and protected fragments fail', () async {
      final file = File('${folder.path}/fragmented.m4a');
      final generated = await Process.run('/opt/homebrew/bin/ffmpeg', [
        '-loglevel','error','-f','lavfi','-i','sine=frequency=445:duration=2',
        '-c:a','aac','-movflags','empty_moov+default_base_moof+frag_keyframe',
        '-frag_duration','500000',file.path
      ]);
      expect(generated.exitCode,0);
      final id = media.registerPlugin(peerId:'tv',resolve:() async =>
        AudioStream(url:'http://a.invalid/fragmented',type:'m4a'),decodeToWave:decodeAppleWave);
      final result = await get(id,token:ownerToken);
      expect(result.status,200);
      expect(result.body.length,greaterThan(180000));
      expect(ByteData.sublistView(Uint8List.fromList(result.body)).getUint32(24,Endian.little),48000);
      final bytes = await file.readAsBytes();
      final local = media.registerPlugin(
        peerId: 'tv',
        resolve: () async => AudioStream(url: file.uri.toString(), type: 'm4a'),
        decodeToWave: decodeAppleWave,
      );
      final cached = await get(local, token: ownerToken);
      expect(cached.status, 200);
      expect(cached.body, result.body);
      final text = latin1.decode(bytes);
      final start = text.indexOf('moof') - 4;
      final end = text.indexOf('mfra') - 4;
      expect(start, greaterThan(0));
      expect(end, greaterThan(start));
      final segmented = [
        ...bytes.take(start),
        0, 0, 0, 24, ...ascii.encode('stypmsdh'),
        0, 0, 0, 0, ...ascii.encode('msdhmsix'),
        ...bytes.sublist(start, end),
      ];
      await file.writeAsBytes(segmented);
      final segment = await get(local, token: ownerToken);
      expect(segment.status, 200);
      expect(segment.body, result.body);
      segmented.setRange(start + 8, start + 12, ascii.encode('M4P '));
      await file.writeAsBytes(segmented);
      expect((await get(local, token: ownerToken)).status, 415);
      final index = text.indexOf('trun');
      final traf = text.indexOf('traf') - 4;
      final data = ByteData.sublistView(bytes);
      final insert = traf + data.getUint32(traf);
      final samples = data.getUint32(index + 8);
      for (final tag in ['free', 'skip', 'sdtp', 'zzzz', 'badCount']) {
        final dependency = tag == 'sdtp' || tag == 'badCount';
        final box = [
          0, 0, 0, 0, ...ascii.encode(dependency ? 'sdtp' : tag),
          if (dependency) ...List.filled(4 + samples + (tag == 'badCount' ? 1 : 0), 0),
        ];
        final edited = Uint8List.fromList([
          ...bytes.take(insert), ...box, ...bytes.sublist(insert, end),
        ]);
        final view = ByteData.sublistView(edited)..setUint32(insert, box.length);
        for (final field in [start, traf, index + 12]) {
          view.setUint32(field, data.getUint32(field) + box.length);
        }
        await file.writeAsBytes(edited);
        final received = await get(local, token: ownerToken);
        if (tag == 'zzzz' || tag == 'badCount') {
          expect(received.status, 415);
          if (tag == 'zzzz') {
            expect(received.headers.value('X-Sonara-Relay-Error'), 'trackExtension-7a7a7a7a');
          }
        } else {
          expect(received.status, 200, reason: tag);
          expect(received.body, result.body);
        }
      }
      for (final group in ['roll', 'prol', 'seig', 'xxxx']) {
        final box = [
          0, 0, 0, 26, ...ascii.encode('sgpd'), 1, 0, 0, 0,
          ...ascii.encode(group), 0, 0, 0, 2, 0, 0, 0, 1, 255, 255,
        ];
        final edited = Uint8List.fromList([
          ...bytes.take(insert), ...box, ...bytes.sublist(insert, end),
        ]);
        final view = ByteData.sublistView(edited);
        for (final field in [start, traf, index + 12]) {
          view.setUint32(field, data.getUint32(field) + box.length);
        }
        await file.writeAsBytes(edited);
        final received = await get(local, token: ownerToken);
        if (group == 'roll' || group == 'prol') {
          expect(received.status, 200, reason: group);
          expect(received.body, result.body);
        } else {
          expect(received.status, 415);
          expect(received.headers.value('X-Sonara-Relay-Error'),
              group == 'seig' ? 'protected' : 'sampleGroup');
        }
      }
      expect(index,greaterThan(0));
      await file.writeAsBytes(bytes.sublist(0,index));
      expect((await get(id,token:ownerToken)).status,415);
      expect((await get(local, token: ownerToken)).status, 415);
      bytes.setRange(index,index+4,ascii.encode('senc'));
      await file.writeAsBytes(bytes);
      expect((await get(id,token:ownerToken)).status,415);
      final blocked = await get(local, token: ownerToken);
      expect(blocked.status, 415);
      expect(blocked.headers.value('X-Sonara-Relay-Error'), 'protected');
    },skip:!File('/opt/homebrew/bin/ffmpeg').existsSync());

    test('Apple AudioToolbox decodes a real 44.1 kHz file into 48 kHz PCM for the receiver', () async {
      final source = await File('${folder.path}/original.wav')
          .writeAsBytes(_pcm(channels: 1, rate: 44100, frames: 4410));
      final id = media.registerPlugin(
        peerId: 'tv',
        resolve: () async =>
            AudioStream(url: source.uri.toString(), type: 'wav'),
        decodeToWave: decodeAppleWave,
      );
      final result = await get(id, token: ownerToken);
      expect(result.status, 200);
      expect(
        result.body.sublist(0, 44),
        _pcm(channels: 1, frames: 4800).sublist(0, 44),
      );
      expect(result.body.length, 44 + 4800 * 2);
      expect(source.existsSync(), isTrue);
    });
  }

  test('accept complete CDN ranges only', () async {
    for (final name in ['full206', 'part206']) {
      final result = await get(route('http://a.invalid/$name'), token: ownerToken);
      expect(result.status, name == 'full206' ? 200 : 502);
    }
  });

  test('resolver failures and upstream errors stay private', () async {
    final id = media.registerPlugin(
      decodeToWave: decode,
      peerId: 'tv',
      resolve: () async => throw Exception('secret'),
    );
    for (final routeId in [
      id,
      route('http://a.invalid/missing'),
      route('http://a.invalid/loop'),
    ]) {
      final result = await get(routeId, token: ownerToken);
      expect(result.status, 502);
      expect(result.body, isEmpty);
      expect(server.diagnostics.asText(), isNot(contains('secret')));
    }
  });

  test(
    'relay remains opt-in until hello, disconnect invalidates its routes',
    () async {
      final ws = await WebSocket.connect(
        'wss://127.0.0.1:$port/ws',
        headers: {'Authorization': 'Bearer $ownerToken'},
        customClient: client,
      );
      final messages = StreamIterator(ws);
      expect(await messages.moveNext(), isTrue);
      final hello = ConnectMessage.tryDecode(messages.current as String)!;
      expect(hello.payload['capabilities'], contains('pluginRelay'));
      expect(messages.current, isNot(contains('secret')));
      expect(server.peers.single.helloReceived, isFalse);
      expect(
        server.peers.single.negotiated.supports(ConnectCapability.pluginRelay),
        isFalse,
      );
      ws.add(
        const ConnectMessage(
          type: ConnectMessageType.hello,
          id: 'hello',
          payload: {
            'protocolVersion': 1,
            'capabilities': ['l3Stream', 'pluginRelay'],
          },
        ).encode(),
      );
      expect(await messages.moveNext(), isTrue);
      expect(messages.current, isNot(contains('secret')));
      expect(server.peers.single.helloReceived, isTrue);
      expect(
        server.peers.single.negotiated.supports(ConnectCapability.pluginRelay),
        isTrue,
      );
      final id = route(file.uri.toString());
      await ws.close();
      await messages.cancel();
      for (var i = 0; i < 20 && media.lookupPlugin(id) != null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(media.lookupPlugin(id), isNull);
    },
  );
}

class _DefaultHTTP extends HttpOverrides {}
