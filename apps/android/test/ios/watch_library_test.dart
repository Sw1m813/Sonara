// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/cache/requests.dart';
import 'package:sonara/data.dart';
import 'package:sonara/ios/watch_library.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/music/source.dart';
import 'package:sonara/state.dart';

class _DeferredSource extends Source {
  @override
  final info = const m.SourceInfo(id: 'deferred', name: 'Deferred');
  @override
  final ops = {Op.liked, Op.playlists, Op.savedAlbums};
  final lists = Completer<List<m.Playlist>>();
  final albums = Completer<List<m.Album>>();

  @override
  Future<m.TrackPage> liked({int offset = 0}) async => const m.TrackPage(
    tracks: [m.Track(id: '1', name: 'Song')],
  );
  @override
  Future<List<m.Playlist>> playlists() => lists.future;
  @override
  Future<List<m.Album>> savedAlbums({int offset = 0}) =>
      offset == 0 ? albums.future : Future.value([]);
}

class _LibraryPlayer extends AppState {
  @override
  String effectiveSourceId = 'test-source';

  @override
  final SourceLibrary library = SourceLibrary();

  @override
  Future<T> loadData<T>(DataReq<T> r) async {
    if (r.op == Op.album) {
      requestedAlbum = r.params['id'] as String;
      return m.AlbumPage(
        album: m.Album(id: requestedAlbum!, name: 'Test album'),
        tracks: library.playlists.single.tracks,
      ) as T;
    }
    return library.playlists.single as T;
  }

  List<Track>? localAlbum;
  String? requestedAlbum, playedFrom;

  @override
  List<Track>? albumTracks(String id) => localAlbum;

  bool localPlayback = false;

  @override
  void playList(
    List<Track> ts, {
    int start = 0,
    String from = '',
    String name = '',
    bool? shuffled,
    bool preserveOrder = false,
    bool play = true,
    double startPosition = 0,
  }) {
    localPlayback = connect.suppressRemoteIntercept;
    playedFrom = from;
    queue = ts;
    index = start;
  }
}

List<Map<String, Object?>> _rows(Map<String, Object?> response) =>
    (response['items'] as List).cast<Map<String, Object?>>();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _LibraryPlayer app;
  setUp(() {
    app = _LibraryPlayer()
      ..pluginsLoaded = true
      ..queue = [];
    app.library.playlists = [
      m.Playlist(
        name: 'Test',
        id: '/private/playlist',
        tracks: [
          const m.Track(id: 'missing', name: 'Unavailable', unavailable: true),
          for (var i = 0; i < 24; i++)
            m.Track(name: 'Song $i', id: '/private/song-$i'),
        ],
      ),
    ];
  });
  tearDown(() => app.dispose());

  Future<Map<String, Object?>> request(
    String action, {
    Object? id,
    Object? song,
    int offset = 0,
    String target = 'local',
  }) => watchLibrary(app, {
    'target': target,
    'action': action,
    'playlistID': ?id,
    'trackID': ?song,
    'offset': offset,
  });

  for (final first in ['playlists', 'albums']) {
    test('a cold $first request waits only for the requested list', () async {
      final source = _DeferredSource();
      final player = AppState();
      addTearDown(player.dispose);
      player.sources.add(source);
      player.setSource(source.id);
      player.queue = [Track.of(const m.Track(id: '1', name: 'Song'))];
      final pending = watchLibrary(player, {
        'target': 'local',
        'action': first,
      });
      await pumpEventQueue();
      final lists = app.library.playlists;
      const albums = [m.Album(id: 'a', name: 'Aurora', released: '2021-11-11')];
      if (first == 'albums') {
        source.albums.complete(albums);
      } else {
        source.lists.complete(lists);
      }
      final result = await pending.timeout(const Duration(seconds: 1));
      expect(
        _rows(result).last['title'],
        first == 'albums' ? 'Aurora' : 'Test',
      );
      if (first == 'albums') {
        source.lists.complete(lists);
      } else {
        source.albums.complete(albums);
      }
      await pumpEventQueue();
    });
  }

  Album album(int i, {String cover = ''}) => Album(
    id: '@test-source/private/$i',
    title: 'Album $i',
    artist: 'Artist $i',
    year: 2000 + i,
    trackCount: i > 0 ? 24 : 0,
    added: DateTime.utc(2024, 1, i + 1),
    cover: cover,
    spine: 42,
  );

  test('art revisions change without invalidating the album token', () async {
    app.effectiveSourceId = 'local';
    app.library.albums = [album(0)];
    final empty = _rows(await request('albums')).single;
    expect(empty['artRevision'], '');
    app.library.albums = [album(0, cover: '/private/cover-a.jpg')];
    final first = _rows(await request('albums')).single;
    expect(first['id'], empty['id']);
    expect(first['artRevision'], '1353035bdd35');
    expect(jsonEncode(first), isNot(contains('/private/')));
    app.library.albums = [album(0, cover: '/private/cover-b.jpg')];
    final next = _rows(await request('albums')).single;
    expect(next['id'], first['id']);
    expect(next['artRevision'], matches(RegExp(r'^[0-9a-f]{12}$')));
    expect(next['artRevision'], isNot(first['artRevision']));
    app.effectiveSourceId = 'test-source';
    final other = _rows(await request('albums')).single;
    expect(other['artRevision'], isNot(next['artRevision']));
  });

  test(
    'album pages preserve order, dates and an opaque playback selection',
    () async {
      app.library.albums = List.generate(21, album);
      final catalog = await request('albums');
      expect(_rows(catalog), hasLength(20));
      expect(catalog['more'], isTrue);
      final last = _rows(await request('albums', offset: 20)).single;
      expect(jsonEncode(last), isNot(contains('private')));
      expect(last['title'], 'Album 20');
      expect(last['subtitle'], 'Artist 20');
      expect(last['count'], 24);
      expect(last['added'], DateTime.utc(2024, 1, 21).millisecondsSinceEpoch);
      expect(last['year'], 2020);
      expect(app.requestedAlbum, isNull);
      final id = last['id'];
      final page = await request('albumTracks', id: id, offset: 20);
      expect(_rows(page), hasLength(4));
      expect(app.requestedAlbum, 'private/20');
      expect(jsonEncode(page), isNot(contains('/private/')));
      final song = _rows(page).last['id'];
      expect((await request('playAlbum', id: id, song: song))['error'], isNull);
      expect(app.localPlayback, isTrue);
      expect(app.queue, hasLength(24));
      expect(app.track.title, 'Song 23');
      expect(app.playedFrom, 'album:@test-source/private/20');
      expect((await request('playAlbum', id: id))['error'], isNull);
      expect(app.track.title, 'Song 0');
      final wrong = _rows(catalog).first['id'];
      expect(
        (await request('playAlbum', id: wrong, song: song))['error'],
        'stale',
      );
      expect((await request('playPlaylist', id: id))['error'], 'stale');
      expect(
        (await request('albumCover', id: id, song: song))['error'],
        'invalid',
      );
      expect(
        (await request('albumCover', id: id, offset: 1))['error'],
        'invalid',
      );
      expect((await request('albums', id: id))['error'], 'invalid');
      app.library.albums = [];
      expect((await request('playAlbum', id: id))['error'], 'stale');
      expect(app.track.title, 'Song 0');
    },
  );

  test(
    'local album uses the phone library and only reads trusted artwork',
    () async {
      final temp = await Directory.systemTemp.createTemp('watch-album-');
      addTearDown(() => temp.delete(recursive: true));
      final docs = await Directory('${temp.path}/Documents').create();
      final previous = AppState.iosDocumentsDir;
      AppState.iosDocumentsDir = docs.path;
      addTearDown(() => AppState.iosDocumentsDir = previous);
      final cover = await File('${docs.path}/cover.png').writeAsBytes(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        ),
      );
      final outside = await cover.copy('${temp.path}/external.png');
      final link = await Link('${docs.path}/symbolic.png').create(outside.path);
      final song = await File('${docs.path}/song.flac').create();
      app.effectiveSourceId = 'local';
      app.localAlbum = [
        Track.of(m.Track(source: 'local', id: song.path, name: 'Local song')),
      ];
      app.library.albums = [
        album(0, cover: cover.uri.toString()),
        album(1, cover: link.uri.toString()),
      ];
      final rows = _rows(await request('albums'));
      expect(rows.first['count'], 1);
      final id = rows.first['id'];
      final data = await request('albumCover', id: id);
      expect(jsonEncode(data), isNot(contains(temp.path)));
      final jpeg = base64Decode(data['thumbnail'] as String);
      expect(jpeg.take(2), [0xff, 0xd8]);
      expect(jpeg.length, lessThanOrEqualTo(30 * 1024));
      final blocked = await request('albumCover', id: rows.last['id']);
      expect(blocked['thumbnail'], isNull);
      final title = _rows(await request('albumTracks', id: id)).single['title'];
      expect(title, 'Local song');
      expect((await request('playAlbum', id: id))['error'], isNull);
      expect(app.requestedAlbum, isNull);
      await song.delete();
      expect((await request('playAlbum', id: id))['error'], 'unavailable');
      app.effectiveSourceId = 'test-source';
      final plugin = _rows(await request('albums')).first['id'];
      expect((await request('albumCover', id: plugin))['thumbnail'], isNull);
    },
  );

  test(
    'a playlist can start on an empty phone, including from page 2',
    () async {
      final catalog = await request('playlists');
      expect(jsonEncode(catalog), isNot(contains('/private/')));
      final id = _rows(catalog).single['id'];
      final first = await request('tracks', id: id);
      expect(_rows(first), hasLength(20));
      expect(_rows(first).first['title'], 'Song 0');
      expect(first['more'], isTrue);
      final second = await request('tracks', id: id, offset: 20);
      expect(jsonEncode(second), isNot(contains('/private/')));
      expect(second['more'], isFalse);
      expect(_rows(second), hasLength(4));
      expect(app.queue, isEmpty);
      final song = _rows(second).last['id'];
      final play = await request('playPlaylist', id: id, song: song);
      expect(play['error'], isNull);
      expect(app.localPlayback, isTrue);
      expect(app.connect.suppressRemoteIntercept, isFalse);
      expect(app.track.title, 'Song 23');
      expect(app.queue, hasLength(24));
      expect((await request('playPlaylist', id: id))['error'], isNull);
      expect(app.track.title, 'Song 0');
      app.library.tracks = app.queue;
      app.liked.add(app.track.key);
      expect(_rows(await request('playlists')), hasLength(4));
    },
  );

  test(
    'changed rows, missing peers and invalid selections do not play',
    () async {
      final id = _rows(await request('playlists')).single['id'];
      final song = _rows(await request('tracks', id: id)).first['id'];
      final initial = app.library.playlists.single;
      app.library.playlists = [
        initial.copyWith(tracks: initial.tracks.reversed.toList()),
      ];
      expect(
        (await request('playPlaylist', id: id, song: song))['error'],
        'stale',
      );
      expect(
        (await request('playPlaylist', id: id, target: 'peer:none'))['error'],
        'disconnected',
      );
      expect(
        (await request('tracks', id: '/private/playlist'))['error'],
        'invalid',
      );
      expect((await request('playlists', offset: -1))['error'], 'invalid');
      expect((await request('deletePlaylist', id: id))['error'], 'invalid');
      final dropped = await localWatchLibrary(app, {
        'action': 'playPlaylist',
        'playlistID': id,
      }, () => false);
      expect(dropped['error'], 'disconnected');
      app.library.playlists = [initial.copyWith(tracks: [])];
      expect((await request('playPlaylist', id: id))['error'], 'empty');
      expect(app.queue, isEmpty);
    },
  );
}
