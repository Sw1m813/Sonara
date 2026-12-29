// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:ypm_extensions_core/connect/album_thumbnail.dart';

import '../cache/image_cache.dart';
import '../cache/requests.dart';
import '../data.dart';
import '../l10n/l10n.dart';
import '../music/images.dart';
import '../music/models.dart' as m;
import '../music/source.dart';
import '../state.dart';

part 'connect_watch.dart';

typedef _Json = Map<String, Object?>;

const _pageSize = 20;
// Leave space for the reply before the controller's nine-second timeout.
const _requestLimit = Duration(seconds: 7);
final _token = RegExp(r'^[0-9a-f]{64}$');
final _location = RegExp(
  r'(?:[a-z][a-z0-9+.-]*://|\bfile:|(?:^|\s)(?:/[^/ ]|[a-z]:[\\/]|\\\\|~/))',
  caseSensitive: false,
);

String _label(String text, {String fallback = ''}) {
  final trimmed = text.trim();
  if (trimmed.isEmpty || _location.hasMatch(trimmed)) return fallback;
  return String.fromCharCodes(trimmed.runes.take(100));
}

String _id(List<Object> parts) =>
    sha256.convert(utf8.encode(jsonEncode(parts))).toString();

// The visible position makes lookup constant-time, even for large libraries.
// Verify the digest again when playing so a reorder cannot pick another song.
String _trackId(String playlist, int index, Track track) =>
    index.toRadixString(16).padLeft(8, '0') +
    _id([playlist, index, track.key]).substring(8);

_Json _result({
  String? error,
  List<_Json> items = const [],
  bool more = false,
}) => {'items': items, 'more': more, 'error': ?error};

_Json _page(int total, int offset, _Json Function(int index) item) {
  final items = <_Json>[];
  for (var i = offset; i < total && items.length < _pageSize; i++) {
    items.add(item(i));
  }
  return _result(items: items, more: offset + items.length < total);
}

class _Playlist {
  _Playlist(this.id, this.title, this.from, {this.tracks, this.summary});
  final String id, title, from;
  final List<Track>? tracks;
  final m.Playlist? summary;

  _Json toJson() => {
    'id': id,
    'title': _label(title, fallback: L.navLibrary),
    'subtitle': _label(summary?.subtitle ?? ''),
    'count': tracks?.length ?? summary!.trackCount,
  };
}

bool _playable(Track track) => track.ref?.unavailable == false;

// Library refreshes replace the album list as a whole. Reuse its token lookup
// across thumbnail requests, but never across accounts or library snapshots.
final _albumIndexes = Expando<({String scope, Map<String, Album> rows})>();

Map<String, Album> _albumIndex(String scope, List<Album> albums) {
  final cached = _albumIndexes[albums];
  if (cached != null && cached.scope == scope) return cached.rows;
  final rows = {
    for (final album in albums)
      if (album.id.isNotEmpty) _id([scope, 'album', album.id]): album,
  };
  _albumIndexes[albums] = (scope: scope, rows: rows);
  return rows;
}

_Json _albumPage(
  AppState app,
  String scope,
  Map<String, Album> albums,
  int offset, {
  required bool compact,
}) {
  final rows = albums.entries.skip(offset).take(compact ? 200 : _pageSize);
  int releaseYear(Album album) {
    final year = album.year > 0 ? album.year : album.released?.year ?? 0;
    if (year > 0 && year <= 9999) return year;
    if (album.id.startsWith('al:')) {
      return app.local?.firstTaggedYear(album.id) ?? 0;
    }
    for (final t in app.albumTracks(album.id) ?? const <Track>[]) {
      final tagged = t.ref?.album.year ?? 0;
      if (tagged > 0 && tagged <= 9999) return tagged;
    }
    return 0;
  }

  int added(Album album) {
    final ms = album.added?.millisecondsSinceEpoch ?? 0;
    return ms > 0 && ms <= 253402300799999 ? ms : 0;
  }

  final items = <_Json>[
    for (final MapEntry(key: id, value: album) in rows)
      {
        'id': id,
        'title': _label(album.title, fallback: L.tabAlbums),
        'subtitle': _label(album.artist),
        'count': album.trackCount > 0
            ? album.trackCount
            : app.albumTracks(album.id)?.length ?? 0,
        'year': releaseYear(album),
        'added': added(album),
        // Empty means no artwork. Older peers omit this field entirely.
        'artRevision': album.cover.isEmpty
            ? ''
            : _id([scope, album.cover]).substring(0, 12),
      },
  ];
  // Direct watch requests may combine pages. Account for JSON escaping in
  // unusually long titles, reserving room for the response envelope.
  if (compact &&
      items.length > 100 &&
      utf8.encode(jsonEncode(items)).length >= 249 * 1024) {
    items.length = 100;
  }
  return _result(items: items, more: offset + items.length < albums.length);
}

Future<String?> _libraryCover(
  AppState app,
  String scope,
  String sourceId,
  String originalCover,
) async {
  if (originalCover.isEmpty) return null;
  // Only a library-provided URL or an indexed local cover is eligible.
  // A remote request cannot supply a path, URL or encoded image.
  final cover = sourceId == 'local'
      ? originalCover
      : ImageVariants.resolve(originalCover, 200);
  final uri = Uri.tryParse(cover);
  final local = app.local;
  Future<Uint8List> load() async {
    if (sourceId == 'local' && local != null) {
      if (uri?.host.isNotEmpty == true) return Uint8List(0);
      final original = uri?.scheme == 'file' ? File.fromUri(uri!) : File(cover);
      if (!p.isAbsolute(original.path)) return Uint8List(0);
      final path = await original.resolveSymbolicLinks();
      for (final root in [p.join(local.cacheDir, 'covers'), ...local.folders]) {
        if (!p.isWithin(root, original.path)) continue;
        final directory = await Directory(root).resolveSymbolicLinks();
        if (!p.isWithin(directory, path)) continue;
        final file = File(path);
        if (await file.length() > maxAlbumCoverBytes) break;
        return file.readAsBytes();
      }
    } else if (uri != null &&
        uri.host.isNotEmpty &&
        (uri.scheme == 'https' || uri.scheme == 'http')) {
      return ImageDiskCache.instance.bytes(cover);
    }
    return Uint8List(0);
  }

  return cachedAlbumThumbnail(_id([scope, cover]), load);
}

/// Reads only the receiving device's current library. Source IDs, file paths,
/// plugin payloads and artwork URLs never travel in library responses.
Future<Map<String, Object?>> handleConnectLibraryRequest(
  AppState app,
  Map<String, Object?> request, {
  required bool Function() connected,
  required void Function(void Function()) playLocally,
  bool compactAlbums = false,
}) async {
  final action = request['action'];
  final offset = request['offset'] ?? 0;
  final playlistId = request['playlistID'];
  final trackId = request['trackID'];
  final albumAction = const {
    'albums',
    'albumCover',
    'albumTracks',
    'playAlbum',
  }.contains(action);
  final browsing = action == 'playlists' || action == 'albums';
  final playing = action == 'playPlaylist' || action == 'playAlbum';
  if (offset is! int ||
      offset < 0 ||
      offset > 1000000 ||
      (!albumAction &&
          !const {'playlists', 'tracks', 'playPlaylist'}.contains(action)) ||
      (browsing && playlistId != null) ||
      (!browsing && (playlistId is! String || !_token.hasMatch(playlistId))) ||
      (!playing && trackId != null) ||
      ((playing || action == 'albumCover') && offset != 0) ||
      (trackId != null && (trackId is! String || !_token.hasMatch(trackId)))) {
    return _result(error: 'invalid');
  }

  try {
    final clock = Stopwatch()..start();
    Duration remaining() => _requestLimit - clock.elapsed;
    final sourceId = app.effectiveSourceId;
    final scope = app.cacheSpace(sourceId);
    final source = app.sources[sourceId];
    final lib = app.library;
    bool stale() =>
        app.effectiveSourceId != sourceId ||
        app.cacheSpace(sourceId) != scope ||
        app.sources[sourceId] != source ||
        app.library != lib;
    // Songs and the queue can appear before the provider's playlists. A
    // timeout must give the watch a retry, not a seemingly complete page.
    if (browsing &&
        (app.pendingPluginSource || (app.scanning && lib == null))) {
      return _result(error: 'unavailable');
    }
    final ready = albumAction ? lib?.albumsReady : lib?.tracksAndPlaylistsReady;
    if (ready != null) {
      await ready.timeout(remaining());
    }
    if (!connected()) return _result(error: 'disconnected');
    if (stale()) return _result(error: 'stale');

    late final queue = app.queue.indexed.where((e) => _playable(e.$2)).toList();
    final _Playlist list;
    final List<Track> tracks;
    Album? selectedAlbum;
    if (albumAction) {
      if (lib?.errors.containsKey('albums') == true) {
        return _result(error: 'unavailable');
      }
      final albums = _albumIndex(scope, lib?.albums ?? const []);
      if (action == 'albums') {
        return _albumPage(app, scope, albums, offset, compact: compactAlbums);
      }
      final album = albums[playlistId];
      if (album == null || lib == null || source == null) {
        return _result(error: 'stale');
      }
      final id = playlistId as String;
      selectedAlbum = album;
      bool removed() =>
          stale() || !_albumIndex(scope, lib.albums).containsKey(id);
      if (action == 'albumCover') {
        final thumbnail = await _libraryCover(
          app,
          scope,
          sourceId,
          album.cover,
        ).timeout(remaining());
        if (!connected()) return _result(error: 'disconnected');
        if (stale() ||
            _albumIndex(scope, lib.albums)[id]?.cover != album.cover) {
          return _result(error: 'stale');
        }
        return {..._result(), 'thumbnail': ?thumbnail};
      }
      final local = sourceId == 'local';
      final prefix = '@$sourceId/';
      if (!local && !album.id.startsWith(prefix)) {
        return _result(error: 'stale');
      }
      final sourceAlbumId = local
          ? album.id
          : album.id.substring(prefix.length);
      final indexed = local ? app.albumTracks(album.id) : null;
      if (indexed != null) {
        tracks = indexed.where(_playable).toList();
      } else {
        if (!source.can(Op.album) || sourceAlbumId.isEmpty) {
          return _result(error: 'unavailable');
        }
        final detail = await app
            .loadData(DataReq.album(sourceId, sourceAlbumId))
            .timeout(remaining());
        if (!connected()) return _result(error: 'disconnected');
        if (removed()) return _result(error: 'stale');
        tracks = [
          for (final t in detail.tracks)
            if (!t.unavailable) Track.of(t.withSource(sourceId)),
        ];
      }
      list = _Playlist(id, album.title, 'album:${album.id}', tracks: tracks);
    } else {
      // The desktop UI retains partial pages after an error for browsing.
      // Do not present an incomplete collection as a playable whole.
      final songs = lib == null || lib.errors.containsKey('tracks')
          ? const <Track>[]
          : lib.tracks.where(_playable).toList();
      final whole = source?.can(Op.library) == true;
      final favorites = !whole
          ? songs
          : app.liked.isEmpty
          ? const <Track>[]
          : songs.where((t) => app.liked.contains(t.key)).toList();
      final lists = [
        if (whole && songs.isNotEmpty)
          _Playlist(
            _id([scope, 'library']),
            L.tabSongs,
            'library',
            tracks: songs,
          ),
        if (favorites.isNotEmpty)
          _Playlist(
            _id([scope, 'liked']),
            L.capFavorites,
            'liked',
            tracks: favorites,
          ),
        if (queue.isNotEmpty)
          _Playlist(
            _id([scope, 'queue']),
            L.miniQueue,
            'queue',
            tracks: [for (final e in queue) e.$2],
          ),
        for (final p in lib?.playlists ?? const <m.Playlist>[])
          if (p.id.isNotEmpty)
            _Playlist(
              _id([scope, 'playlist', p.id]),
              p.name,
              'playlist:$sourceId/${p.id}',
              summary: p,
            ),
      ];
      if (action == 'playlists') {
        if (lib?.loading.contains('playlists') == true ||
            (lists.isEmpty &&
                (app.scanning ||
                    lib?.errors.containsKey('playlists') == true ||
                    lib?.errors.containsKey('tracks') == true ||
                    lib?.loading.contains('tracks') == true))) {
          return _result(error: 'unavailable');
        }
        return _page(lists.length, offset, (i) => lists[i].toJson());
      }

      final selectedList = lists.where((p) => p.id == playlistId).firstOrNull;
      if (selectedList == null) return _result(error: 'stale');
      list = selectedList;
      final summary = list.summary;
      if (summary != null) {
        if (source == null) return _result(error: 'unavailable');
        final detail = source.can(Op.playlist)
            ? await app
                  .loadData(DataReq.playlist(sourceId, summary.id))
                  .timeout(remaining())
            : summary;
        if (!connected()) return _result(error: 'disconnected');
        if (stale() || !lib!.playlists.any((p) => p.id == summary.id)) {
          return _result(error: 'stale');
        }
        tracks = [
          for (final t in detail.tracks)
            if (!t.unavailable) Track.of(t.withSource(sourceId)),
        ];
      } else {
        tracks = list.tracks!;
      }
    }
    if (!playing) {
      return _page(tracks.length, offset, (i) {
        final t = tracks[i];
        return {
          'id': _trackId(list.id, i, t),
          'title': _label(t.title, fallback: L.tabSongs),
          'subtitle': _label(t.artist),
          'count': 0,
        };
      });
    }
    if (tracks.isEmpty) return _result(error: 'empty');
    final start = trackId is String
        ? int.parse(trackId.substring(0, 8), radix: 16)
        : 0;
    if (start >= tracks.length ||
        (trackId != null &&
            _trackId(list.id, start, tracks[start]) != trackId)) {
      return _result(error: 'stale');
    }
    final selected = tracks[start];
    final ref = selected.ref!;
    if (ref.source == 'local' &&
        !await File(ref.id).exists().timeout(remaining())) {
      return _result(error: 'unavailable');
    }
    if (!connected()) return _result(error: 'disconnected');
    if (stale() ||
        (selectedAlbum != null &&
            !_albumIndex(scope, lib!.albums).containsKey(list.id)) ||
        (list.from == 'queue' &&
            !identical(app.queue.elementAtOrNull(queue[start].$1), selected))) {
      return _result(error: 'stale');
    }
    // Timers can run late if a large library blocked the event loop.
    if (remaining() <= Duration.zero) return _result(error: 'unavailable');
    playLocally(() {
      if (list.from == 'queue') {
        app.playQueueAt(queue[start].$1);
      } else {
        final fallback = selectedAlbum?.cover ?? '';
        app.playList(
          fallback.isEmpty
              ? tracks
              : [
                  for (final t in tracks)
                    t.cover.isEmpty ? t.copy(cover: fallback) : t,
                ],
          start: start,
          from: list.from,
          name: list.title,
          shuffled: false,
        );
      }
    });
    return _result();
  } catch (_) {
    return _result(error: 'unavailable');
  }
}
