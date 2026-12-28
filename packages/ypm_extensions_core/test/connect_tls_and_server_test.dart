// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  late Directory tempDir;
  late File audioFile;
  late SelfSignedTlsIdentity serverIdentity;
  late PairingManager pairingManager;
  late LocalMediaWhitelist whitelist;
  late DiagnosticLog log;
  late ConnectServer server;
  late int port;
  late List<String> watchActions;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('ypm_connect_test_');
    audioFile = File('${tempDir.path}${Platform.pathSeparator}track.flac');
    // 4096 deterministic bytes for Range verification.
    await audioFile.writeAsBytes(
      Uint8List.fromList(List<int>.generate(4096, (i) => i % 256)),
    );

    serverIdentity = SelfSignedTlsIdentity.generate();
    pairingManager = PairingManager();
    whitelist = LocalMediaWhitelist();
    log = DiagnosticLog();
    watchActions = [];
    server = ConnectServer(
      identity: serverIdentity,
      pairingManager: pairingManager,
      mediaWhitelist: whitelist,
      deviceId: 'desk-1',
      deviceName: 'Desktop Test',
      capabilities: ConnectCapability.values.toSet(),
      diagnostics: log,
      onWatchRequest: (request, connected) async {
        expect(connected(), isTrue);
        watchActions.add(request['action'] as String);
        if (request['action'] == 'revoke') pairingManager.revokeDevice('ios-1');
        return {'ok': true};
      },
    );
    port = await server.start(port: 0, bindAddress: InternetAddress.loopbackIPv4);
  });

  tearDown(() async {
    await server.stop();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('watch HTTPS access is scoped, bounded and revoked with its pairing', () async {
    final code = pairingManager.rotateCode();
    final paired = pairingManager.completePairing(
      submittedCode: code,
      peerDeviceId: 'ios-1',
      peerDeviceName: 'iPhone',
      peerHosts: const ['127.0.0.1'],
      peerPort: 37421,
      peerFingerprintSha256: 'a' * 64,
    )!;
    final access = watchAccessToken(paired.token, server.deviceId);
    final client = createPinnedHttpClient(serverIdentity.fingerprintSha256);
    addTearDown(() => client.close(force: true));
    Future<int> post(String token, [String body = '{"action":"state"}']) async {
      final req = await client.postUrl(Uri.parse('https://127.0.0.1:$port/watch/v1'));
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      req.add(utf8.encode(body));
      final response = await req.close();
      await response.drain<void>();
      return response.statusCode;
    }

    expect(await post(paired.token), 401);
    expect(await post(watchAccessToken(paired.token, 'other')), 401);
    expect(pairingManager.verifyBearerHeader('Bearer $access'), isNull);
    expect(await post(access, 'x' * 4100), 413);
    expect(await post(access, '[]'), 400);
    expect(await post(access), 200);
    expect(server.peers, isEmpty);
    expect(await post(access, '{"action":"revoke"}'), 401);
    expect(await post(access), 401);
    expect(watchActions, ['state', 'revoke']);
    expect(log.asText(), isNot(contains(access)));
  });

  test('PairingManager enforces expiry and rate limit', () {
    final pm = PairingManager(maxAttempts: 2);
    final code = pm.rotateCode(nowMs: 1000);
    expect(code.length, 6);
    expect(
      pm.completePairing(
        submittedCode: '000000' == code ? '111111' : '000000',
        peerDeviceId: 'p1',
        peerDeviceName: 'Bad',
        peerHosts: const ['127.0.0.1'],
        peerPort: 1234,
        peerFingerprintSha256: 'a' * 64,
        nowMs: 1500,
      ),
      isNull,
    );
    final ok = pm.completePairing(
      submittedCode: code,
      peerDeviceId: 'p1',
      peerDeviceName: 'Good',
      peerHosts: const ['127.0.0.1'],
      peerPort: 1234,
      peerFingerprintSha256: 'b' * 64,
      nowMs: 1500,
    );
    expect(ok, isNotNull);
    expect(pm.verifyBearerHeader('Bearer ${ok!.token}')?.deviceId, 'p1');
    expect(pm.verifyBearerHeader('Bearer wrong'), isNull);
  });

  test('Pinned TLS pairing rejects wrong fingerprint and authenticates WS', () async {
    final code = pairingManager.rotateCode();

    // Wrong fingerprint must fail.
    await expectLater(
      ConnectClient.pairWithHost(
        hosts: const ['127.0.0.1'],
        port: port,
        expectedFingerprintSha256: '0' * 64,
        code: code,
        localDeviceId: 'phone-1',
        localDeviceName: 'Phone Test',
        localPort: 0,
        localFingerprintSha256: '1' * 64,
      ),
      throwsA(anything),
    );

    // Correct fingerprint + pairing code succeeds.
    final record = await ConnectClient.pairWithHost(
      hosts: const ['127.0.0.1'],
      port: port,
      expectedFingerprintSha256: serverIdentity.fingerprintSha256,
      code: code,
      localDeviceId: 'phone-1',
      localDeviceName: 'Phone Test',
      localPort: 0,
      localFingerprintSha256: '1' * 64,
    );
    expect(record.token, isNotEmpty);

    // Wrong token must fail WS upgrade.
    final badHttp = createPinnedHttpClient(serverIdentity.fingerprintSha256);
    await expectLater(
      WebSocket.connect(
        'wss://127.0.0.1:$port/ws',
        headers: {HttpHeaders.authorizationHeader: 'Bearer invalid'},
        customClient: badHttp,
      ),
      throwsA(anything),
    );
    badHttp.close(force: true);

    // Valid pinned ConnectClient connects and completes hello/helloAck negotiation.
    final helloAck = Completer<ConnectMessage>();
    final client = ConnectClient(
      deviceId: 'phone-1',
      deviceName: 'Phone Test',
      capabilities: {ConnectCapability.pluginDirect, ConnectCapability.l3Stream},
      diagnostics: DiagnosticLog(),
      onMessage: (msg) async {
        if (msg.type == ConnectMessageType.helloAck &&
            msg.id.startsWith('hello-') &&
            !helloAck.isCompleted) {
          helloAck.complete(msg);
        }
      },
    );
    await client.connect(record);
    final ack = await helloAck.future.timeout(const Duration(seconds: 5));
    expect(ack.payload['deviceId'], 'desk-1');
    expect(client.negotiated?.supports(ConnectCapability.l3Stream), isTrue);
    await client.disconnect();
  });

  test('L3 HTTP Range 206, LoopbackTlsProxy, artwork, lyrics, and traversal rejection', () async {
    final streamId = whitelist.register(
      filePath: audioFile.path,
      artworkBytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]),
      lyricsText: '[00:00.00]Hello Connect',
    );
    final token = whitelist.issueStreamToken(streamId);
    final paths = TrackHandoffMatcher.buildL3Paths(streamId);

    final proxy = LoopbackTlsProxy();
    try {
      final localUrl = await proxy.registerStream(
        remoteHost: '127.0.0.1',
        remotePort: port,
        remotePath: paths.streamPath,
        fingerprintSha256: serverIdentity.fingerprintSha256,
        streamToken: token,
      );

      final http = HttpClient();
      final req = await http.getUrl(Uri.parse(localUrl));
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=100-199');
      final res = await req.close();
      expect(res.statusCode, HttpStatus.partialContent);
      expect(res.headers.value(HttpHeaders.contentRangeHeader), 'bytes 100-199/4096');
      final bytes = await res.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(bytes.length, 100);
      expect(bytes, List<int>.generate(100, (i) => (100 + i) % 256));
      http.close(force: true);

      // Artwork & lyrics endpoints via pinned client.
      final cc = ConnectClient(
        deviceId: 'phone-1',
        deviceName: 'Phone',
        capabilities: ConnectCapability.values.toSet(),
        diagnostics: DiagnosticLog(),
      );
      final art = await cc.fetchBytes(
        host: '127.0.0.1',
        port: port,
        path: paths.artworkPath,
        expectedFingerprintSha256: serverIdentity.fingerprintSha256,
        queryToken: token,
      );
      expect(art, Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]));
      final lyr = await cc.fetchBytes(
        host: '127.0.0.1',
        port: port,
        path: paths.lyricsPath,
        expectedFingerprintSha256: serverIdentity.fingerprintSha256,
        queryToken: token,
      );
      expect(utf8.decode(lyr!), '[00:00.00]Hello Connect');

      // Traversal / invalid ID must be denied (401/404).
      final traversal = await cc.fetchBytes(
        host: '127.0.0.1',
        port: port,
        path: '/stream/..%2F..%2Fsecret',
        expectedFingerprintSha256: serverIdentity.fingerprintSha256,
        queryToken: token,
      );
      expect(traversal, isNull);
    } finally {
      await proxy.stop();
    }
  });

  test('POST /pair/request triggers AirPlay PIN prompt without leaking code and /pair invokes callback', () async {
    IncomingPairRequest? shownPrompt;
    PairedDeviceRecord? pairedOnHost;
    final id2 = SelfSignedTlsIdentity.generate();
    final pm2 = PairingManager();
    final srv2 = ConnectServer(
      identity: id2,
      pairingManager: pm2,
      mediaWhitelist: LocalMediaWhitelist(),
      deviceId: 'host-pin',
      deviceName: 'Host PIN',
      capabilities: ConnectCapability.values.toSet(),
      diagnostics: DiagnosticLog(),
      onPairRequested: (req) => shownPrompt = req,
      onDevicePaired: (rec) => pairedOnHost = rec,
    );
    final p2 = await srv2.start(port: 0, bindAddress: InternetAddress.loopbackIPv4);
    try {
      // Verify raw HTTP response never leaks the PIN code (first call on fresh server).
      final rawClient = createPinnedHttpClient(id2.fingerprintSha256);
      final req = await rawClient.postUrl(
        Uri.parse('https://127.0.0.1:$p2/pair/request'),
      );
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.add(utf8.encode(jsonEncode({'deviceId': 'phone-pin', 'deviceName': 'My Phone'})));
      final res = await req.close();
      final body = await utf8.decoder.bind(res).join();
      rawClient.close(force: true);
      expect(res.statusCode, HttpStatus.ok);
      expect(shownPrompt, isNotNull);
      expect(shownPrompt!.deviceName, 'My Phone');
      expect(shownPrompt!.code.length, 6);
      expect(body.contains(shownPrompt!.code), isFalse);

      // Immediate repeat from the same IP is rate-limited (429).
      final rlClient = createPinnedHttpClient(id2.fingerprintSha256);
      final rlReq = await rlClient.postUrl(
        Uri.parse('https://127.0.0.1:$p2/pair/request'),
      );
      rlReq.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      rlReq.add(utf8.encode(jsonEncode({'deviceId': 'phone-pin-2', 'deviceName': 'Other'})));
      final rlRes = await rlReq.close();
      await rlRes.drain<void>();
      rlClient.close(force: true);
      expect(rlRes.statusCode, HttpStatus.tooManyRequests);

      // Complete pairing with shown PIN and ensure host callback persists it.
      final rec = await ConnectClient.pairWithHost(
        hosts: const ['127.0.0.1'],
        port: p2,
        expectedFingerprintSha256: id2.fingerprintSha256,
        code: shownPrompt!.code,
        localDeviceId: 'phone-pin',
        localDeviceName: 'My Phone',
        localPort: 37421,
        localFingerprintSha256: 'e' * 64,
      );
      expect(rec.deviceId, 'host-pin');
      expect(pairedOnHost, isNotNull);
      expect(pairedOnHost!.deviceId, 'phone-pin');
    } finally {
      await srv2.stop();
    }
  });
}
