// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/cache/requests.dart';
import 'package:sonara/data.dart' show Album;
import 'package:sonara/extensions/connect_library.dart';
import 'package:sonara/l10n/l10n.dart';
import 'package:sonara/music/local/local_source.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/music/player.dart' show PlaybackEngine;
import 'package:sonara/music/source.dart';
import 'package:sonara/plugin/plugin_source.dart';
import 'package:sonara/state.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

// Exercise the real transport controls without opening native audio hardware.
class _SilentEngine implements PlaybackEngine {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      invocation.isMethod ? Future<void>.value() : null;
}

class _Local extends LocalSource {
  _Local(String root) : super(folders: [root], cacheDir: root);

  Completer<void>? playlistGate;
  Completer<void>? secondPage;
  Completer<void>? artistsGate;

  @override
  Future<m.SearchResult> library(m.SearchKind kind, {int offset = 0}) async {
    if (kind == m.SearchKind.artists) await artistsGate?.future;
    if (kind == m.SearchKind.tracks && secondPage != null) {
      if (offset > 0) await secondPage!.future;
      return m.SearchResult(
        tracks: [track(entries[offset])],
        more: offset == 0,
      );
    }
    return super.library(kind, offset: offset);
  }

  @override
  Future<List<m.Playlist>> playlists() async {
    await playlistGate?.future;
    return super.playlists();
  }

  // Exercise the real queue and stop before opening an audio device.
  final requested = <String>[];
  @override
  Future<m.AudioStream> stream(String id, {String quality = 'high'}) {
    requested.add(id);
    return Completer<m.AudioStream>().future;
  }
}

// Exercise the real plugin cache reader while the network refresh is blocked.
class _RefreshingPlugin extends Source implements PluginSource {
  @override
  final info = const m.SourceInfo(id: 'watch-test', name: 'Test');
  @override
  final ops = {Op.liked, Op.playlists, Op.savedAlbums, Op.album};
  final refresh = Completer<Object?>();
  Map<String, Object?>? albumDetail;
  @override
  Future<Object?> raw(
    String op, [
    Map<String, Object?>? params,
    bool trackList = false,
  ]) => op == Op.album ? Future.value(albumDetail) : refresh.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

typedef _Json = Map<String, Object?>;

List<_Json> _items(_Json page) => (page['items'] as List).cast<_Json>();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late AppState app;
  late _Local local;
  late String rawId;
  late bool connected;

  Future<_Json> request(
    String action, {
    Object? list,
    Object? track,
    int offset = 0,
  }) => handleConnectLibraryRequest(
    app,
    {
      'action': action,
      'playlistID': ?list,
      'trackID': ?track,
      'offset': offset,
    },
    connected: () => connected,
    playLocally: (play) => play(),
  );

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('sonara_remote_');
    local = _Local(temp.path)
      ..hydrate([
        for (var i = 0; i < 22; i++)
          LocalEntry(
            path: p.join(temp.path, 'file$i.mp3'),
            title: i == 0 ? p.join(temp.path, 'secret.mp3') : 'Song $i',
            artists: [i == 0 ? 'https://private.example' : 'A' * 160],
            album: 'Album',
            albumArtist: 'Artist',
            year: 2026,
            disc: 1,
            number: i,
            durationMs: 120000,
            cover: i == 21 ? '' : p.join(temp.path, 'secret.jpg'),
            modified: DateTime(2026),
          ),
      ]);
    for (final entry in local.entries) {
      File(entry.path).createSync();
    }
    rawId = (await local.createPlaylist('Mix')).id;
    await local.addToPlaylist(rawId, [
      for (final entry in local.entries) entry.path,
      p.join(temp.path, 'missing.mp3'),
    ]);
    app = AppState()..clearQueue();
    app.local = local;
    app.sources.add(local);
    app.setSource('local');
    connected = true;
  });
  tearDown(() {
    app.dispose();
    temp.deleteSync(recursive: true);
  });

  Future<_Json> watch(
    String action, {
    String? target,
    Object? id,
    Object? track,
    Object? value,
    int? offset,
    bool? compact,
    bool Function()? authorized,
  }) => handleConnectWatchRequest(
    app,
    {
      'action': action,
      'target':
          target ??
          (action == 'state' ? '' : 'peer:${app.connect.config.deviceId}'),
      'trackID': track ?? '',
      'playlistID': ?id,
      'value': ?value,
      'offset': ?offset,
      'compactAlbums': ?compact,
    },
    connected: authorized ?? () => connected,
    playLocally: (play) => play(),
  );

  _Json player(_Json response) => (response['players'] as List).single as _Json;

  test('direct watch reads safe metadata, plays a playlist and controls only this track', () async {
    final oldFactory = AppState.engineFactory;
    AppState.engineFactory = _SilentEngine.new;
    addTearDown(() => AppState.engineFactory = oldFactory);
    app.repeatMode = LoopMode.off;
    app.shuffle = false;
    final empty = player(await watch('state'));
    expect(empty['trackID'], '');
    expect(empty['hasArtwork'], isFalse);
    File('assets/app_icon.png').copySync(local.entries.first.cover);
    final lists = _items(await watch('playlists'));
    final mix = lists.singleWhere((p) => p['title'] == 'Mix')['id'];
    final song = _items(await watch('tracks', id: mix)).first['id'];
    expect(
      (await watch('playPlaylist', id: mix, track: song))['error'],
      isNull,
    );
    expect(local.requested.single, local.entries.first.path);
    final state = await watch('state');
    final row = player(state);
    final id = row['trackID'];
    expect(id, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(row['id'], 'peer:${app.connect.config.deviceId}');
    expect(state['active'], row['id']);
    expect(row['hasArtwork'], isTrue);
    expect(row['supportsPlaylists'], isTrue);
    expect(row.containsKey('cover'), isFalse);
    expect(jsonEncode(row), isNot(contains(temp.path)));
    expect(jsonEncode(row), isNot(contains('private.example')));
    final art = await watch('artwork', track: id);
    final bytes = base64Decode(art['thumbnail'] as String);
    expect(art.keys, ['thumbnail']);
    expect(bytes.take(3), [0xff, 0xd8, 0xff]);
    expect(bytes.length, lessThanOrEqualTo(30 * 1024));
    expect(player(await watch('pause', track: id))['playing'], isFalse);
    expect(player(await watch('seek', track: id, value: 9))['position'], 9);
    expect(player(await watch('volume', track: id, value: 0.4))['volume'], 0.4);
    expect(player(await watch('mute', track: id))['muted'], isTrue);
    expect(player(await watch('shuffle', track: id))['shuffle'], isTrue);
    expect(player(await watch('repeat', track: id))['loop'], 'all');
    expect(player(await watch('play', track: id))['playing'], isTrue);
    final next = player(await watch('next', track: id));
    expect(next['trackID'], isNot(id));
    expect((await watch('pause', track: id))['error'], 'stale');
    expect((await watch('artwork', track: id))['error'], 'stale');
    expect(app.playing, isTrue);
    final prior = player(await watch('prev', track: next['trackID']));
    expect(prior['trackID'], id);
  });

  test('direct watch rejects wrong players, revoked requests and non-watch actions', () async {
    final mix = _items(await watch('playlists'))
        .singleWhere((p) => p['title'] == 'Mix');
    await watch('playPlaylist', id: mix['id']);
    final id = player(await watch('state'))['trackID'];
    for (final target in ['local', 'peer:elsewhere', '']) {
      expect(
        (await watch('pause', target: target, track: id))['error'],
        'disconnected',
      );
      expect(
        (await watch('playlists', target: target))['error'],
        'disconnected',
      );
    }
    for (final action in [
      'requestHandoff',
      'replaceQueue',
      'toggle',
      'pause',
    ]) {
      expect(
        (await watch(action, track: action == 'pause' ? '' : id))['error'],
        'invalid',
      );
    }
    for (final value in [-1, 2, double.infinity, double.nan, true]) {
      expect(
        (await watch('volume', track: id, value: value))['error'],
        'invalid',
      );
    }
    var checks = 0;
    expect(
      (await watch(
        'pause',
        track: id,
        authorized: () => ++checks == 1,
      ))['error'],
      'disconnected',
    );
    expect(app.playing, isTrue);
    expect(app.index, 0);
  });

  test('watch album batches preserve the same IDs and stay within the response budget', () async {
    List<Album> albums(String label) => [
      for (var i = 0; i < 201; i++)
        Album(
          id: 'album-$i',
          title: label,
          artist: label,
          year: 2020,
          cover: '',
          spine: 42,
        ),
    ];
    app.libraryAlbums = albums('Album');
    final regular = _items(await request('albums'));
    expect(regular, hasLength(20));
    final compact = await watch('albums', compact: true);
    expect(_items(compact), hasLength(200));
    expect(_items(compact).take(20), regular);
    expect(compact['more'], isTrue);
    final last = await watch('albums', offset: 200, compact: true);
    expect(_items(last), hasLength(1));
    expect(last['more'], isFalse);
    app.library!.albums = albums('\u0001' * 100);
    final escaped = await watch('albums', compact: true);
    expect(utf8.encode(jsonEncode(escaped)).length, lessThan(250 * 1024));
    expect(escaped['more'], isTrue);
    expect(_items(escaped).first['id'], regular.first['id']);
  });

  test('art revisions change without invalidating the album token', () async {
    Album album(String cover) => Album(
      id: local.albums.single.id,
      title: 'Album',
      artist: 'Artist',
      cover: cover,
      year: 2026,
      spine: 42,
    );
    app.libraryAlbums = [album('')];
    final empty = _items(await request('albums')).single;
    expect(empty['artRevision'], '');
    app.library!.albums = [album('/private/cover-a.jpg')];
    final first = _items(await request('albums')).single;
    expect(first['id'], empty['id']);
    expect(first['artRevision'], '1353035bdd35');
    expect(jsonEncode(first), isNot(contains('/private/')));
    app.library!.albums = [album('/private/cover-b.jpg')];
    final next = _items(await request('albums')).single;
    expect(next['id'], first['id']);
    expect(next['artRevision'], matches(RegExp(r'^[0-9a-f]{12}$')));
    expect(next['artRevision'], isNot(first['artRevision']));
  });

  test(
    'plays the selected album track with its original cover and order',
    () async {
      final album = local.albums.single;
      File('assets/app_icon.png').copySync(local.entries.first.cover);
      app.libraryAlbums = [
        Album(
          id: album.id,
          title: album.name,
          artist: album.artists.single.name,
          cover: album.imageUrl,
          year: album.year!,
          added: DateTime.parse(album.added),
          trackCount: local.trackCount,
          spine: 42,
        ),
      ];
      final listGate = local.playlistGate = Completer<void>();
      final page = await request('albums').timeout(const Duration(seconds: 2));
      listGate.complete();
      final row = _items(page).single;
      expect(row['id'], matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(row['title'], 'Album');
      expect(row['subtitle'], 'Artist');
      expect(row['year'], 2026);
      expect(row['added'], DateTime(2026).millisecondsSinceEpoch);
      expect(row['count'], 22);
      expect(jsonEncode(row), isNot(contains(temp.path)));
      final cover = await request('albumCover', list: row['id']);
      final bytes = base64Decode(cover['thumbnail'] as String);
      expect(bytes.take(3), [0xff, 0xd8, 0xff]);
      expect(bytes.length, lessThanOrEqualTo(30 * 1024));
      expect(cover.keys, unorderedEquals(['items', 'more', 'thumbnail']));
      expect(await watch('albumCover', id: row['id']), cover);
      final tracks = await request('albumTracks', list: row['id'], offset: 20);
      expect(await watch('albumTracks', id: row['id'], offset: 20), tracks);
      expect(_items(tracks), hasLength(2));
      final token = _items(tracks).last['id'];
      expect(
        (await request('playPlaylist', list: row['id']))['error'],
        'stale',
      );
      expect(
        (await request('playAlbum', list: row['id'], track: '0' * 64))['error'],
        'stale',
      );
      expect(local.requested, isEmpty);
      final result = await request('playAlbum', list: row['id'], track: token);
      expect(result, {'items': [], 'more': false});
      expect(app.index, 21);
      expect(app.queue, hasLength(22));
      expect(app.queueFrom, 'album:${album.id}');
      expect(app.track.cover, album.imageUrl);
      expect(local.requested.single, local.entries.last.path);
    },
  );

  test(
    'cached plugin albums retain dates, counts and pagination during refresh',
    () async {
      final plugin = _RefreshingPlugin();
      app.sources.add(plugin);
      app.setSource(plugin.id);
      final added = DateTime.utc(2024, 7, 9);
      final key = '${app.cacheSpace(plugin.id)}/library/albums';
      app.cache.put(key, Policies.mine, [
        for (var i = 0; i < 21; i++)
          {
            'id': 'album-$i',
            'name': 'Record $i',
            'trackCount': 3,
            'imageUrl': File('assets/app_icon.png').absolute.uri.toString(),
            if (i == 0) 'added': added.toIso8601String(),
            if (i == 1) 'added': added.millisecondsSinceEpoch,
            if (i == 0) 'released': '1998-05-01',
            if (i == 1) 'released': '2012',
          },
      ]);
      try {
        final page = await request('albums')
            .timeout(const Duration(seconds: 2));
        expect(page['more'], isTrue);
        final rows = _items(page);
        expect(rows, hasLength(20));
        expect(rows.first['title'], 'Record 0');
        expect(rows.first['count'], 3);
        expect(rows.first['year'], 1998);
        expect(rows[1]['year'], 2012);
        expect(rows[2]['year'], 0);
        expect(rows.first['added'], added.millisecondsSinceEpoch);
        expect(rows[1]['added'], added.millisecondsSinceEpoch);
        expect(rows[2]['added'], 0);
        final next = await request('albums', offset: 20);
        expect(next['more'], isFalse);
        expect(_items(next).single['title'], 'Record 20');
        final token = rows.first['id'];
        // Plugin-provided file URLs cannot be used to read local artwork.
        final cover = await request('albumCover', list: token);
        expect(cover, {'items': [], 'more': false});
        expect(
          (await request('albumCover', list: 'album-0'))['error'],
          'invalid',
        );
        expect(
          (await request('albumCover', list: token, offset: 1))['error'],
          'invalid',
        );
        plugin.albumDetail = {
          'album': {'id': 'album-0', 'name': 'Record 0'},
          'tracks': [
            {'id': '1', 'name': 'First'},
            {'id': '2', 'name': 'Unavailable', 'unavailable': true},
            {'id': '3', 'name': 'Last'},
          ],
        };
        final tracks = await request('albumTracks', list: token);
        expect(_items(tracks).map((t) => t['title']), ['First', 'Last']);
        expect(plugin.refresh.isCompleted, isFalse);
        expect(app.queue, isEmpty);
      } finally {
        plugin.refresh.complete([]);
        await pumpEventQueue();
      }
    },
  );

  test(
    'a cold request reads both cached lists before online refresh completes',
    () async {
      final plugin = _RefreshingPlugin();
      app.sources.add(plugin);
      app.setSource(plugin.id);
      final key = '${app.cacheSpace(plugin.id)}/library';
      app.cache.put('$key/tracks', Policies.mine, [
        {'id': 'cached', 'name': 'Song', 'duration': 180000},
      ]);
      app.cache.put('$key/playlists', Policies.mine, [
        {'id': 'mix', 'name': 'Cached mix', 'trackCount': 1},
      ]);
      try {
        final page = await request('playlists')
            .timeout(const Duration(seconds: 2));
        expect(_items(page).map((row) => row['title']), [
          L.capFavorites,
          'Cached mix',
        ]);
        expect(plugin.refresh.isCompleted, isFalse);
      } finally {
        plugin.refresh.complete([]);
        await pumpEventQueue();
      }
    },
  );

  test(
    'complete empty caches count as loaded while albums are outstanding',
    () async {
      final plugin = _RefreshingPlugin();
      app.sources.add(plugin);
      app.setSource(plugin.id);
      final key = '${app.cacheSpace(plugin.id)}/library';
      app.cache.put('$key/tracks', Policies.mine, []);
      app.cache.put('$key/playlists', Policies.mine, []);
      try {
        final page = await request('playlists')
            .timeout(const Duration(seconds: 2));
        expect(page, {'items': [], 'more': false});
        expect(plugin.refresh.isCompleted, isFalse);
      } finally {
        plugin.refresh.complete([]);
        await pumpEventQueue();
      }
    },
  );

  test('waits for the final song page without waiting for artists', () async {
    final tracks = local.secondPage = Completer<void>();
    final artists = local.artistsGate = Completer<void>();
    final lib = app.library!;
    await pumpEventQueue();
    expect(lib.tracks, hasLength(1));
    expect(lib.loading, containsAll(['artists', 'tracks']));
    final page = request('playlists');
    try {
      tracks.complete();
      final result = await page.timeout(const Duration(seconds: 2));
      expect(_items(result).first['count'], 2);
      expect(lib.loading, contains('artists'));
    } finally {
      artists.complete();
      await pumpEventQueue();
    }
  });

  test(
    'waits for provider playlists when songs and the queue arrive first',
    () async {
      final gate = local.playlistGate = Completer<void>();
      final lib = app.library!;
      await Future<void>.delayed(Duration.zero);
      expect(lib.tracks, isNotEmpty);
      expect(lib.playlists, isEmpty);
      app.queue = [lib.tracks.first];
      final page = request('playlists');
      gate.complete();
      expect(_items(await page).map((row) => row['title']), contains('Mix'));
    },
  );

  test(
    'loads on first request, bounds metadata and starts a song on page two',
    () async {
      final library = await request('playlists');
      expect(jsonEncode(library), isNot(contains(rawId)));
      final mix = _items(library).singleWhere((p) => p['title'] == 'Mix');
      expect(mix['id'], matches(RegExp(r'^[0-9a-f]{64}$')));
      final first = await request('tracks', list: mix['id']);
      expect(_items(first), hasLength(20));
      expect(first['more'], isTrue);
      expect(jsonEncode(first), isNot(contains(temp.path)));
      expect(jsonEncode(first), isNot(contains('private.example')));
      for (final item in _items(first)) {
        expect(item['id'], matches(RegExp(r'^[0-9a-f]{64}$')));
        expect((item['subtitle'] as String).length, lessThanOrEqualTo(100));
      }
      final last = await request('tracks', list: mix['id'], offset: 20);
      expect(_items(last), hasLength(2));
      expect(last['more'], isFalse);
      expect(app.playing, isFalse);
      final result = await request(
        'playPlaylist',
        list: mix['id'],
        track: _items(last).last['id'],
      );
      expect(result, {'items': [], 'more': false});
      expect(app.queueFrom, 'playlist:local/$rawId');
      expect(app.queue, hasLength(22));
      expect(app.index, 21);
      expect(app.playing, isTrue);
      expect(local.requested.single, local.entries.last.path);
    },
  );

  test('rejects invalid, stale and disconnected selections without changing playback', () async {
    final mix = _items(await request('playlists'))
        .singleWhere((p) => p['title'] == 'Mix');
    final first = _items(await request('tracks', list: mix['id'])).first;
    await local.movePlaylistTrack(rawId, 0, 1);
    expect(
      (await request(
        'playPlaylist',
        list: mix['id'],
        track: first['id'],
      ))['error'],
      'stale',
    );
    expect((await request('playPlaylist', list: rawId))['error'], 'invalid');
    expect((await request('playlists', offset: -1))['error'], 'invalid');
    final playing = request('playPlaylist', list: mix['id']);
    connected = false;
    expect((await playing)['error'], 'disconnected');
    expect(app.queue, isEmpty);
    expect(local.requested, isEmpty);
  });

  test('includes songs, favorites and the queue, preserving original queue indices', () async {
    await request('playlists');
    final songs = app.library!.tracks;
    app.liked.add(songs.first.key);
    app.queue = [songs.last, songs.first];
    final lists = _items(await request('playlists'));
    expect(lists.map((p) => p['title']), [
      L.tabSongs,
      L.capFavorites,
      L.miniQueue,
      'Mix',
    ]);
    expect(lists[1]['count'], 1);
    final id = lists[2]['id'];
    final track = _items(await request('tracks', list: id)).last;
    await request('playPlaylist', list: id, track: track['id']);
    expect(app.index, 1);
    expect(app.queue, hasLength(2));
    expect(local.requested.single, songs.first.ref!.id);
  });

  test('plays a whole playlist from the first song', () async {
    final mix = _items(await request('playlists'))
        .singleWhere((p) => p['title'] == 'Mix');
    await request('playPlaylist', list: mix['id']);
    expect(app.index, 0);
    expect(local.requested.single, local.entries.first.path);
  });

  test(
    'paired clients receive only their own library replies over TLS',
    () async {
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      final host = app.connect;
      final clients = <ConnectClient>[];
      final deliveries = <String>[];
      final replies = <String, Completer<_Json>>{};
      try {
        await host.init();
        for (final name in ['phone', 'tablet']) {
          host.rotatePairingCode();
          final peer = await ConnectClient.pairWithHost(
            hosts: ['127.0.0.1'],
            port: host.listeningPort,
            expectedFingerprintSha256: host.fingerprintFull,
            code: host.pairingCode,
            localDeviceId: name,
            localDeviceName: name,
            localPort: 0,
            localFingerprintSha256: host.fingerprintFull,
          );
          if (name == 'phone') {
            final http = createPinnedHttpClient(host.fingerprintFull);
            try {
              final post = await http.postUrl(
                Uri.https('127.0.0.1:${host.listeningPort}', '/watch/v1'),
              );
              post.headers.set(
                HttpHeaders.authorizationHeader,
                'Bearer ${watchAccessToken(peer.token, peer.deviceId)}',
              );
              post.write(
                jsonEncode({'action': 'state', 'target': '', 'trackID': ''}),
              );
              final response = await post.close();
              expect(response.statusCode, HttpStatus.ok);
              final state =
                  jsonDecode(await utf8.decoder.bind(response).join()) as _Json;
              expect(player(state)['id'], 'peer:${peer.deviceId}');
              expect(host.serverPeers, isEmpty);
            } finally {
              http.close(force: true);
            }
          }
          final reply = replies[name] = Completer<_Json>();
          final client = ConnectClient(
            deviceId: name,
            deviceName: name,
            capabilities: {ConnectCapability.playlistLibrary},
            diagnostics: DiagnosticLog(),
            onMessage: (msg) async {
              if (msg.type != ConnectMessageType.libraryResponse) return;
              deliveries.add('$name/${msg.id}');
              if (msg.id == name && !reply.isCompleted) {
                reply.complete(msg.payload);
              }
            },
          );
          clients.add(client);
          await client.connect(peer);
        }
        for (final client in clients) {
          client.send(
            ConnectMessage(
              id: client.deviceId,
              type: ConnectMessageType.libraryRequest,
              payload: {'action': 'playlists'},
            ),
          );
          final page = await replies[client.deviceId]!.future.timeout(
            const Duration(seconds: 5),
          );
          expect(
            client.negotiated!.supports(ConnectCapability.playlistLibrary),
            isTrue,
          );
          expect(_items(page).map((row) => row['title']), contains('Mix'));
        }
        expect(deliveries, ['phone/phone', 'tablet/tablet']);
      } finally {
        for (final client in clients) {
          await client.disconnect();
        }
        await host.stopService();
        HttpOverrides.global = previous;
      }
    },
  );
}
