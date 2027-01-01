// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:ypm_extensions_core/connect/connect.dart';

void main() {
  test('ConnectServer proxies plugin audio with headers, artwork, lyrics, and blocks m3u8', () async {
    String? seenReferer;
    String? seenUa;
    final audioBytes = List<int>.generate(2048, (i) => i % 251);
    final artBytes = <int>[
      0x89,
      0x50,
      0x4E,
      0x47,
      0x0D,
      0x0A,
      0x1A,
      0x0A,
      1,
      2,
      3,
    ];

    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => upstream.close(force: true));
    upstream.listen((req) async {
      if (req.uri.path == '/song.mp3') {
        seenReferer = req.headers.value('referer');
        seenUa = req.headers.value('user-agent');
        req.response.headers.set(HttpHeaders.contentTypeHeader, 'audio/mpeg');
        req.response.contentLength = audioBytes.length;
        req.response.add(audioBytes);
        await req.response.close();
        return;
      }
      if (req.uri.path == '/cover') {
        req.response.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/octet-stream',
        );
        req.response.add(artBytes);
        await req.response.close();
        return;
      }
      req.response.statusCode = 404;
      await req.response.close();
    });

    final identity = SelfSignedTlsIdentity.generate();
    final pairing = PairingManager();
    final whitelist = LocalMediaWhitelist();
    final server = ConnectServer(
      identity: identity,
      pairingManager: pairing,
      mediaWhitelist: whitelist,
      deviceId: 'phone-test',
      deviceName: 'Test Phone',
      capabilities: {
        ConnectCapability.l3Stream,
        ConnectCapability.artworkProxy,
        ConnectCapability.lyricsProxy,
        ConnectCapability.pluginRelay,
      },
      diagnostics: DiagnosticLog(),
    );
    final port = await server.start(
      port: 0,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    addTearDown(() => server.stop());

    var lyricCalls = 0;
    final okId = whitelist.registerProxy(
      resolveAudio: () async => ProxyAudioResolution(
        url: 'http://127.0.0.1:${upstream.port}/song.mp3',
        headers: const {
          'Referer': 'https://music.example.com/',
          'User-Agent': 'SonaraTest/1.0',
        },
        mimeType: 'audio/mpeg',
      ),
      artworkUrl: 'http://127.0.0.1:${upstream.port}/cover',
      resolveLyrics: () async {
        lyricCalls++;
        return '[00:01.00]Hello TV';
      },
    );
    final okToken = whitelist.issueStreamToken(okId);

    final hlsId = whitelist.registerProxy(
      resolveAudio: () async => const ProxyAudioResolution(
        url: 'https://cdn.example.com/playlist.m3u8',
        mimeType: 'application/vnd.apple.mpegurl',
      ),
    );
    final hlsToken = whitelist.issueStreamToken(hlsId);

    final client = HttpClient()
      ..badCertificateCallback = (cert, host, port) => true;
    addTearDown(() => client.close(force: true));

    // 1. Proxied audio forwards custom headers and returns audio bytes.
    final audioReq = await client.getUrl(
      Uri.parse('https://127.0.0.1:$port/stream/$okId?token=$okToken'),
    );
    final audioRes = await audioReq.close();
    expect(audioRes.statusCode, HttpStatus.ok);
    expect(audioRes.headers.contentType?.mimeType, 'audio/mpeg');
    final receivedAudio = await audioRes.fold<List<int>>(
      <int>[],
      (acc, chunk) => acc..addAll(chunk),
    );
    expect(receivedAudio, audioBytes);
    expect(seenReferer, 'https://music.example.com/');
    expect(seenUa, 'SonaraTest/1.0');

    // 2. Proxied HLS (.m3u8) is rejected with 415 + X-Sonara-Relay-Error: unsupported.
    final hlsReq = await client.getUrl(
      Uri.parse('https://127.0.0.1:$port/stream/$hlsId?token=$hlsToken'),
    );
    final hlsRes = await hlsReq.close();
    await hlsRes.drain<void>();
    expect(hlsRes.statusCode, HttpStatus.unsupportedMediaType);
    expect(hlsRes.headers.value('X-Sonara-Relay-Error'), 'unsupported');

    // 3. Proxied artwork detects PNG magic bytes and caches.
    final artReq = await client.getUrl(
      Uri.parse('https://127.0.0.1:$port/artwork/$okId?token=$okToken'),
    );
    final artRes = await artReq.close();
    expect(artRes.statusCode, HttpStatus.ok);
    expect(artRes.headers.contentType?.mimeType, 'image/png');
    final receivedArt = await artRes.fold<List<int>>(
      <int>[],
      (acc, chunk) => acc..addAll(chunk),
    );
    expect(receivedArt, artBytes);

    // 4. Proxied lyrics lazily resolve once and return UTF-8 LRC.
    for (var i = 0; i < 2; i++) {
      final lyrReq = await client.getUrl(
        Uri.parse('https://127.0.0.1:$port/lyrics/$okId?token=$okToken'),
      );
      final lyrRes = await lyrReq.close();
      expect(lyrRes.statusCode, HttpStatus.ok);
      final text = await utf8.decoder.bind(lyrRes).join();
      expect(text, '[00:01.00]Hello TV');
    }
    expect(lyricCalls, 1);
  });
}
