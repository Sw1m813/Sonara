// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart';
import 'package:sonara/ios/watch_library.dart';
import 'package:sonara/ios/watch_playback.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/state.dart';
import 'package:ypm_extensions_core/connect/album_thumbnail.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppState app;
  setUp(() {
    app = AppState()
      ..queue = [
        Track.of(
          const m.Track(
            source: 'local',
            id: '/private/Documents/recording.flac',
            name: 'Phone track',
            duration: 123000,
          ),
        ),
      ]
      ..index = 0
      ..position = 15.5
      ..playing = false
      ..muted = false
      ..shuffle = false
      ..repeatMode = LoopMode.off;
  });
  tearDown(() => app.dispose());

  List<Map<String, Object?>> players() =>
      (watchState(app)['players'] as List).cast<Map<String, Object?>>();

  Object? command(
    String action, {
    String target = 'local',
    Object? value,
    Object? trackID,
  }) => watchCommand(app, {
    'target': target,
    'action': action,
    'value': ?value,
    'trackID': ?trackID,
  })['error'];

  test('watch wakes paired discovery without waking the phone UI', () async {
    final c = app.connect;
    final paired = PairedDeviceRecord(
      deviceId: 'desk',
      deviceName: 'Mac',
      hosts: const ['127.0.0.1'],
      port: 37421,
      fingerprintSha256: 'b' * 64,
      token: 'test',
      pairedAtMs: 1,
    );
    c.config = c.config.copyWith(deviceId: 'phone', pairedDevices: [paired]);
    await c.setEnabled(false);
    // A cold background launch may get the watch message before init.
    c.setWatchActive(true, background: true);
    await c.init();
    expect(c.config.enabled, isFalse);
    expect(c.isServerRunning, isFalse);
    expect(c.isDiscoveryLowPower, isTrue);
    c.setWatchActive(false, background: false);

    // Observe the controller's power profile without broadcasting on the LAN.
    await c.debugListenOnLoopback();
    c.config = c.config.copyWith(enabled: true);
    c.attachProgressUi();
    // No remote playback is active, so interpolation stays off.
    expect(c.isInterpTimerRunning, isFalse);
    c.setAppBackgrounded(true);
    expect(c.isDiscoveryLowPower, isTrue);
    var publications = 0;
    c.addListener(() => publications++);
    c.setWatchActive(true, background: true);
    c.setWatchActive(true, background: true);
    expect(c.isDiscoveryLowPower, isFalse);
    expect(c.isInterpTimerRunning, isFalse);
    expect(c.companionOutput, isNull);
    expect(app.playing, isFalse);
    c.setWatchActive(false, background: true);
    expect(c.isDiscoveryLowPower, isTrue);
    expect(c.isInterpTimerRunning, isFalse);
    expect(publications, 0);

    c.setWatchActive(true, background: true);
    c.debugSetClientConnection(true, paired);
    expect(c.isDiscoveryLowPower, isTrue);
    expect(c.isInterpTimerRunning, isFalse);
    c.debugSetClientConnection(false, null);
    expect(c.isDiscoveryLowPower, isFalse);
    await c.disconnectClient();
    c.setWatchActive(false, background: true);
    c.setWatchActive(true, background: true);
    expect(c.isDiscoveryLowPower, isTrue);
    expect(c.isInterpTimerRunning, isFalse);
    expect(c.isAnyPeerConnected, isFalse);

    c.setWatchActive(false, background: false);
    // No remote playback is active, so interpolation stays off.
    expect(c.isInterpTimerRunning, isFalse);
    c.detachProgressUi();
  });

  // Pair over TLS, then restore only the saved record on a fresh controller.
  // Keep both listeners on loopback and never start UDP discovery.
  Future<({List<String> connections, List<ConnectMessageType> controls})>
  rememberedMac() async {
    expect(Platform.environment['FLUTTER_TEST'], 'true');
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previous);
    final dir = await Directory.systemTemp.createTemp('watch-reconnect-');
    addTearDown(() => dir.delete(recursive: true));
    final identity = await SelfSignedTlsIdentity.loadOrCreate(dir);
    final pairing = PairingManager();
    final connections = <String>[];
    final controls = <ConnectMessageType>[];
    final server = ConnectServer(
      identity: identity,
      pairingManager: pairing,
      mediaWhitelist: LocalMediaWhitelist(),
      deviceId: 'desk',
      deviceName: 'Mac',
      capabilities: {ConnectCapability.playlistLibrary},
      diagnostics: DiagnosticLog(capacity: 8),
      onPeersChanged: (peers) {
        if (peers.isNotEmpty) connections.add(peers.single.record.deviceId);
      },
      onMessage: (_, message) async {
        if (message.type == ConnectMessageType.command ||
            message.type == ConnectMessageType.handoffRequest) {
          controls.add(message.type);
        }
      },
    );
    await server.start(port: 0, bindAddress: InternetAddress.loopbackIPv4);
    addTearDown(server.stop);
    final paired = await ConnectClient.pairWithHost(
      hosts: ['127.0.0.1'],
      port: server.port,
      expectedFingerprintSha256: identity.fingerprintSha256,
      code: pairing.activeCode,
      localDeviceId: 'phone',
      localDeviceName: 'iPhone',
      localPort: 37421,
      localFingerprintSha256: 'a' * 64,
    );
    final c = app.connect;
    c.config = c.config.copyWith(deviceId: 'phone', pairedDevices: [paired]);
    await c.setEnabled(false);
    await c.init();
    await c.debugListenOnLoopback();
    c.setAppBackgrounded(true);
    c.config = c.config.copyWith(enabled: true);
    expect(c.pairedDevices.single.deviceId, 'desk');
    expect(c.discoveredPeers, isEmpty);
    expect(c.isAnyPeerConnected, isFalse);
    return (connections: connections, controls: controls);
  }

  for (final wake in ['watch', 'foreground']) {
    test('$wake reconnects to a paired Mac without UDP or handoff', () async {
      final mac = await rememberedMac();
      final c = app.connect;
      final track = app.track;
      if (wake == 'watch') {
        c.setWatchActive(true, background: true);
        c.setWatchActive(true, background: true);
        await c.prepareWatchSnapshot();
        expect(c.sessionForPeer('desk'), isNotNull);
      } else {
        c.setAppBackgrounded(false);
      }
      for (var i = 0; i < 200 && c.sessionForPeer('desk') == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      expect(c.sessionForPeer('desk'), isNotNull, reason: c.statusMessage);
      expect(c.discoveredPeers, isEmpty);
      expect(mac.connections, ['phone']);
      expect(c.companionOutput, isNull);
      expect(app.queue.single, same(track));
      expect(app.playing, isFalse);
      expect(app.position, 15.5);
      await c.disconnectClient();
      c.setWatchActive(false, background: true);
      c.setWatchActive(true, background: true);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(c.isAnyPeerConnected, isFalse);
      expect(mac.connections, ['phone']);
      await c.reconnectToPeer('desk');
      expect(c.connectedPeerId, 'desk');
      expect(mac.connections, ['phone', 'phone']);
      expect(c.companionOutput, isNull);
      expect(app.queue.single, same(track));
      await c.disconnectClient();
      expect(mac.controls, isEmpty);
    });
  }

  test(
    'revocation cancels a pending wake and prevents later retries',
    () async {
      final mac = await rememberedMac();
      final c = app.connect;
      c.setWatchActive(true, background: true);
      await c.revokeDevice('desk');
      final count = mac.connections.length;
      c.setWatchActive(false, background: true);
      c.setWatchActive(true, background: true);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(c.pairedDevices, isEmpty);
      expect(c.isAnyPeerConnected, isFalse);
      expect(mac.connections, hasLength(count));
      expect(mac.controls, isEmpty);
    },
  );

  test('phone state exposes no file IDs, tokens, queue, or stale seek', () {
    final state = watchState(app);
    expect(jsonEncode(state), isNot(contains('/private/')));
    expect(state['active'], 'local');
    final local = players().single;
    expect(local['id'], 'local');
    expect(local['duration'], 123.0);
    expect(local['position'], 15.5);
    expect(local['trackID'], isNotEmpty);
    app.queue.add(app.track.copy());
    app.index++;
    expect(command('seek', value: 30, trackID: local['trackID']), 'stale');
    expect(app.position, 15.5);
    expect(
      command('seek', value: 23.125, trackID: players().single['trackID']),
      isNull,
    );
    expect(app.position, 23.125);
    app.queue.clear();
    expect(players().single['trackID'], '');
    expect(command('play'), 'empty');
    expect(app.playing, isFalse);
  });

  test('commands reject invalid data and respect the playback ceiling', () {
    final pro = app.audioPro;
    pro.profiles.put(pro.activeProfile.copyWith(maxVolume: 0.6));
    for (final value in [
      double.nan,
      double.infinity,
      -1,
      2,
      true,
      '0.5',
      null,
    ]) {
      expect(command('volume', value: value), 'invalid');
    }
    expect(command('seek', value: -1), 'invalid');
    expect(command('requestHandoff'), 'invalid');
    expect(command('replaceQueue'), 'invalid');
    expect(command('volume', value: 1), isNull);
    expect(app.volume, 0.6);
    expect(command('mute'), isNull);
    expect(app.muted, isTrue);
    expect(command('shuffle'), isNull);
    expect(app.shuffle, isTrue);
    for (final loop in [LoopMode.all, LoopMode.one, LoopMode.off]) {
      expect(command('repeat'), isNull);
      expect(app.repeatMode, loop);
    }
    expect(app.connect.suppressRemoteIntercept, isFalse);
  });

  test('named peer receives only its own commands over Connect', () async {
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previous);
    final dir = await Directory.systemTemp.createTemp('watch-peer-');
    addTearDown(() => dir.delete(recursive: true));
    final identity = await SelfSignedTlsIdentity.loadOrCreate(dir);
    final pairing = PairingManager();
    final messages = <Map<String, Object?>>[];
    final requests = <Map<String, Object?>>[];
    final playlist = 'a' * 64;
    final song = 'b' * 64;
    final album = 'c' * 64;
    final thumbnail = await albumThumbnail(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      ),
    );
    expect(thumbnail, isNotNull);
    String? image = thumbnail;
    final artwork = <String, Object?>{};
    Object year = 2026;
    bool oldPeer = false;
    final received = Completer<void>();
    var playing = true;
    final server = ConnectServer(
      identity: identity,
      pairingManager: pairing,
      mediaWhitelist: LocalMediaWhitelist(),
      deviceId: 'desk',
      deviceName: 'Mac',
      capabilities: {
        ConnectCapability.remoteVolume,
        ConnectCapability.playlistLibrary,
      },
      diagnostics: DiagnosticLog(capacity: 8),
      onSnapshotRequested: () => PlaybackSnapshot(
        originDeviceId: 'desk',
        revision: 1,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        playing: playing,
        positionMs: 1200,
        positionCapturedAtMs: DateTime.now().millisecondsSinceEpoch,
        durationMs: 65000,
        volume: 0.45,
        muted: false,
        shuffle: false,
        repeatMode: ConnectRepeatMode.all,
        currentTrack: const ConnectTrackRef(
          title: 'Mac track',
          artist: 'Artist',
          trackId: '/private/Music/song',
          coverUrl: 'file:///private/cover',
        ),
      ),
      onMessage: (peer, message) async {
        if (message.type == ConnectMessageType.command) {
          messages.add(message.payload);
          if (messages.length == 8) received.complete();
        } else if (message.type == ConnectMessageType.libraryRequest) {
          requests.add(message.payload);
          final action = message.payload['action'];
          final result = ConnectMessage(
            id: message.id,
            type: ConnectMessageType.libraryResponse,
            payload: oldPeer
                ? {'error': 'invalid'}
                : {
                    'items': [
                      if (action != 'playPlaylist' &&
                          action != 'playAlbum' &&
                          action != 'albumCover')
                        {
                          'id': switch (action) {
                            'playlists' => playlist,
                            'albums' => album,
                            _ => song,
                          },
                          'title': 'Remote',
                          'subtitle': 'Test',
                          'count': 1,
                          if (action == 'albums') ...{
                            'year': year,
                            'added': 1234,
                            ...artwork,
                          },
                          'path': '/private/hidden',
                        },
                    ],
                    'more': false,
                    'thumbnail': ?image,
                    'url': 'file:///private/cover',
                  },
          );
          peer.socket.add(result.encode());
        }
      },
      onPeersChanged: (_) {},
    );
    await server.start(port: 0, bindAddress: InternetAddress.loopbackIPv4);
    addTearDown(server.stop);
    final c = app.connect;
    c.libraryHandler = (request, connected) =>
        localWatchLibrary(app, request, connected);
    // This test uses only an outbound connection on loopback.
    c.config = c.config.copyWith(deviceId: 'phone');
    await c.setEnabled(false);
    await c.init();
    final paired = await c.pairManual(
      hosts: ['127.0.0.1'],
      port: server.port,
      fingerprintSha256: identity.fingerprintSha256,
      code: pairing.activeCode,
    );
    expect(paired, isNotNull, reason: c.statusMessage);
    for (var i = 0; i < 80 && !c.shouldShowRemotePlayer; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    const target = 'peer:desk';
    expect(watchState(app)['active'], target);
    expect(jsonEncode(watchState(app)), isNot(contains('/private/')));
    expect(jsonEncode(watchState(app)), isNot(contains(paired!.token)));
    final peer = players().last;
    expect(peer['id'], target);
    expect(peer['name'], 'Mac');
    expect(peer['title'], 'Mac track');
    expect(peer['supportsVolume'], isTrue);
    expect(peer['supportsPlaylists'], isTrue);
    expect(command('volume', value: 0.25), isNull);
    expect(app.volume, 0.25);
    expect(c.remoteVolume, 0.45);
    expect(command('next', target: 'peer:somewhere-else'), 'disconnected');
    expect(command('pause', target: target), isNull);
    expect(command('prev', target: target), isNull);
    expect(command('next', target: target), isNull);
    expect(
      command('seek', value: 19.5, trackID: peer['trackID'], target: target),
      isNull,
    );
    expect(command('volume', value: 0.55, target: target), isNull);
    expect(command('mute', target: target), isNull);
    expect(command('shuffle', target: target), isNull);
    expect(command('repeat', target: target), isNull);
    await received.future.timeout(const Duration(seconds: 5));
    expect(messages, [
      {'action': 'pause'},
      {'action': 'prev'},
      {'action': 'next'},
      {'action': 'seek', 'value': 19.5},
      {'action': 'setVolume', 'value': 0.55},
      {'action': 'setMute', 'value': true},
      {'action': 'setShuffle', 'value': true},
      {'action': 'setRepeat', 'value': 'one'},
    ]);
    expect(app.position, 15.5);
    expect(app.repeatMode, LoopMode.off);
    expect(app.volume, 0.25);
    const browse = {'action': 'playlists', 'target': target};
    final page = await watchLibrary(app, browse);
    expect((page['items'] as List).single['id'], playlist);
    expect(jsonEncode(page), isNot(contains('/private/')));
    final songs = await watchLibrary(app, {
      'action': 'tracks',
      'target': target,
      'playlistID': playlist,
    });
    expect((songs['items'] as List).single['id'], song);
    final play = await watchLibrary(app, {
      'action': 'playPlaylist',
      'target': target,
      'playlistID': playlist,
      'trackID': song,
    });
    expect(play['error'], isNull);
    expect(requests, [
      {'action': 'playlists', 'offset': 0},
      {'action': 'tracks', 'playlistID': playlist, 'offset': 0},
      {'action': 'playPlaylist', 'playlistID': playlist, 'trackID': song},
    ]);
    Future<Map<String, Object?>> library(String action) => watchLibrary(app, {
      'target': target,
      'action': action,
      if (action != 'albums') 'playlistID': album,
      if (action == 'playAlbum') 'trackID': song,
    });
    final albums = await library('albums');
    expect((albums['items'] as List).single, {
      'id': album,
      'title': 'Remote',
      'subtitle': 'Test',
      'count': 1,
      'year': 2026,
      'added': 1234,
    });
    expect(albums.containsKey('thumbnail'), isFalse);
    expect(jsonEncode(albums), isNot(contains('private')));
    final art = await library('albumCover');
    expect(art['thumbnail'], thumbnail);
    expect(jsonEncode(art), isNot(contains('private')));
    expect(
      ((await library('albumTracks'))['items'] as List).single['id'],
      song,
    );
    expect((await library('playAlbum'))['error'], isNull);
    expect(requests.skip(3), [
      {'action': 'albums', 'offset': 0},
      {'action': 'albumCover', 'playlistID': album},
      {'action': 'albumTracks', 'playlistID': album, 'offset': 0},
      {'action': 'playAlbum', 'playlistID': album, 'trackID': song},
    ]);
    for (final invalid in [
      'file:///private/cover',
      '/9j/AAAA/9k=',
      'a' * 41000,
    ]) {
      image = invalid;
      expect((await library('albumCover'))['error'], 'unavailable');
    }
    image = null;
    expect((await library('albumCover'))['error'], isNull);
    for (final revision in ['', '012345abcdef']) {
      artwork['artRevision'] = revision;
      final result = await library('albums');
      expect((result['items'] as List).single['artRevision'], revision);
    }
    for (final invalid in [
      null,
      123,
      '/private/art',
      '012345ABCDEF',
      'a' * 11,
      'a' * 13,
    ]) {
      artwork['artRevision'] = invalid;
      expect((await library('albums'))['error'], 'unavailable');
    }
    artwork.clear();
    year = 3.14;
    expect((await library('albums'))['error'], 'unavailable');
    oldPeer = true;
    expect((await library('albums'))['error'], 'unsupported');
    expect(app.playing, isFalse);
    c.remoteSnapshot = c.remoteSnapshot!.copyWith(originDeviceId: 'other');
    // The global Connect snapshot can belong to a different output.
    expect(players().last['trackID'], peer['trackID']);
    await c.disconnectClient();
    expect(players().single['id'], 'local');
    expect(command('play', target: target), 'disconnected');
    expect(app.playing, isFalse);

    // A paused peer remains selectable, without taking over the phone UI.
    server.capabilities.clear();
    playing = false;
    await c.connectToPeer(paired);
    for (var i = 0; i < 80 && c.remoteSnapshot == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    expect(watchState(app)['active'], 'local');
    expect(players().last['id'], target);
    expect(players().last['supportsVolume'], isFalse);
    expect(command('play', target: target, trackID: peer['trackID']), 'stale');
    expect(players().last['supportsPlaylists'], isFalse);
    expect((await watchLibrary(app, browse))['error'], 'unsupported');
    expect(command('mute', target: target), 'unsupported');
    expect(command('volume', value: 0.2, target: target), 'unsupported');
    expect(app.volume, 0.25);
    await c.disconnectClient();
  });

  test(
    'two incoming peers keep distinct players, lists and commands',
    () async {
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previous);
      final c = app.connect;
      c.libraryHandler = (request, connected) =>
          localWatchLibrary(app, request, connected);
      c.config = c.config.copyWith(deviceId: 'phone');
      await c.setEnabled(false);
      await c.init();
      final port = await c.debugListenOnLoopback();
      final probes = <String>[];
      final commands = <String>[];
      final received = Completer<void>();
      final clients = <ConnectClient>[];
      const timeout = Duration(seconds: 5);
      for (final id in ['a', 'b']) {
        c.rotatePairingCode();
        final phone = await ConnectClient.pairWithHost(
          hosts: ['127.0.0.1'],
          port: port,
          expectedFingerprintSha256: c.fingerprintFull,
          code: c.pairingCode,
          localDeviceId: id,
          localDeviceName: 'Paired $id',
          localPort: 37421,
          localFingerprintSha256: id * 64,
        );
        final ready = Completer<void>();
        late final ConnectClient client;
        client = ConnectClient(
          deviceId: id,
          deviceName: 'Live $id',
          capabilities: {ConnectCapability.playlistLibrary},
          diagnostics: DiagnosticLog(capacity: 4),
          onMessage: (message) async {
            if (message.type == ConnectMessageType.helloAck &&
                message.id != 'server-hello' &&
                !ready.isCompleted) {
              ready.complete();
            } else if (message.type == ConnectMessageType.queueRequest) {
              probes.add(id);
              client.send(
                ConnectMessage(
                  type: ConnectMessageType.queueResponse,
                  id: message.id,
                  payload: {
                    'snapshot': PlaybackSnapshot(
                      originDeviceId: id,
                      revision: id == 'a' ? 100 : 1,
                      timestampMs: 1,
                      playing: false,
                      positionMs: 1000,
                      positionCapturedAtMs: 1,
                      durationMs: 120000,
                      volume: 0.3,
                      muted: false,
                      shuffle: false,
                      repeatMode: ConnectRepeatMode.off,
                      currentTrack: ConnectTrackRef(
                        title: 'Track $id',
                        artist: 'Artist $id',
                      ),
                    ).toJson(),
                  },
                ),
              );
            } else if (message.type == ConnectMessageType.libraryRequest) {
              client.send(
                ConnectMessage(
                  type: ConnectMessageType.libraryResponse,
                  id: message.id,
                  payload: {
                    'items': [
                      {
                        'id': id * 64,
                        'title': 'Playlist $id',
                        'subtitle': '',
                        'count': 2,
                      },
                    ],
                    'more': false,
                  },
                ),
              );
            } else if (message.type == ConnectMessageType.command) {
              commands.add(id);
              if (!received.isCompleted) received.complete();
            }
          },
        );
        clients.add(client);
        addTearDown(() => client.disconnect());
        await client.connect(phone);
        await ready.future.timeout(timeout);
      }
      c.ensureInboundSnapshot();
      c.ensureInboundSnapshot();
      for (var i = 0; i < 80 && players().any((p) => p['trackID'] == ''); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      expect(probes, unorderedEquals(['a', 'b']));
      expect(c.remoteSnapshot, isNull);
      expect(c.connectedPeerId, 'a');
      expect(watchState(app)['active'], 'local');
      final devices = players();
      expect(devices.map((p) => p['name']), ['iPhone', 'Live a', 'Live b']);
      expect(devices.map((p) => p['title']), [
        'Phone track',
        'Track a',
        'Track b',
      ]);
      await Future.wait([
        for (final id in ['a', 'b'])
          () async {
            final page = await watchLibrary(app, {
              'action': 'playlists',
              'target': 'peer:$id',
            });
            expect((page['items'] as List).single['title'], 'Playlist $id');
          }(),
      ]);
      expect(
        command('play', target: 'peer:b', trackID: devices[1]['trackID']),
        'stale',
      );
      expect(
        command('play', target: 'peer:b', trackID: devices[2]['trackID']),
        isNull,
      );
      await received.future.timeout(timeout);
      expect(commands, ['b']);
      expect(c.connectedPeerId, 'a');
      await clients.last.disconnect();
      for (var i = 0; i < 80 && players().length > 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      expect(players().last['id'], 'peer:a');
      expect(command('play', target: 'peer:b'), 'disconnected');
      expect(app.playing, isFalse);
      await c.stopService();
    },
  );
}
