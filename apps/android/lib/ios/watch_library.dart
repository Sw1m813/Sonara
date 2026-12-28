// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:ypm_extensions_core/connect/album_thumbnail.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart'
    show ImageVariants;

import '../cache/image_cache.dart';
import '../cache/requests.dart';
import '../data.dart';
import '../l10n/l10n.dart';
import '../music/source.dart';
import '../state.dart';

typedef _Json = Map<String, Object?>;

const _pageSize = 20;
const _albumActions = {'albums', 'albumCover', 'albumTracks', 'playAlbum'};
const _maxAdded = 253402300799999;
final _token = RegExp(r'^[0-9a-f]{64}$');
final _artRevision = RegExp(r'^[0-9a-f]{12}$');
bool _validID(Object? id) => id is String && _token.hasMatch(id);
String _id(List<Object> key) =>
    sha256.convert(utf8.encode(jsonEncode(key))).toString();
final _location = RegExp(
  r'(?:[a-z][a-z0-9+.-]*://|\bfile:|(?:^|\s)(?:/[^/ ]|[a-z]:[\\/]|\\\\|~/))',
  caseSensitive: false,
);
String _text(String text, {String fallback = ''}) {
  final label = text.trim();
  if (label.isEmpty || _location.hasMatch(label)) return fallback;
  return String.fromCharCodes(label.runes.take(100));
}

_Json _result({
  String? error,
  String? thumbnail,
  List<_Json> items = const [],
  bool more = false,
}) => {'items': items, 'more': more, 'error': ?error, 'thumbnail': ?thumbnail};

_Json _item(String id, String title, String subtitle, int count) => {
  'id': id,
  'title': _text(title, fallback: L.tabSongs),
  'subtitle': _text(subtitle),
  'count': count,
};

_Json? _request(_Json args) {
  final action = args['action'];
  final offset = args['offset'] ?? 0;
  final playlist = args['playlistID'];
  final track = args['trackID'];
  if (offset is! int || offset < 0 || offset > 1000000) return null;
  switch (action) {
    case 'playlists':
    case 'albums':
      if (playlist != null || track != null) return null;
    case 'tracks':
    case 'albumTracks':
      if (!_validID(playlist) || track != null) return null;
    case 'albumCover':
      if (!_validID(playlist) || track != null || offset != 0) return null;
    case 'playPlaylist':
    case 'playAlbum':
      if (!_validID(playlist) ||
          (track != null && !_validID(track)) ||
          offset != 0) {
        return null;
      }
    default:
      return null;
  }
  return {
    'action': action,
    'playlistID': ?playlist,
    'trackID': ?track,
    if (action == 'playlists' ||
        action == 'tracks' ||
        action == 'albums' ||
        action == 'albumTracks')
      'offset': offset,
  };
}

Future<bool> _validThumbnail(String value) async {
  if (value.length > 40 * 1024 || value.length < 8) return false;
  try {
    final bytes = base64Decode(value);
    if (bytes.length > 30 * 1024 ||
        base64Encode(bytes) != value ||
        bytes[0] != 0xff ||
        bytes[1] != 0xd8 ||
        bytes[bytes.length - 2] != 0xff ||
        bytes.last != 0xd9) {
      return false;
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final image = await ui.ImageDescriptor.encoded(buffer);
      try {
        if (image.width > 256 || image.height > 256) return false;
        final codec = await image.instantiateCodec();
        try {
          final frame = await codec.getNextFrame();
          frame.image.dispose();
          return true;
        } finally {
          codec.dispose();
        }
      } finally {
        image.dispose();
      }
    } finally {
      buffer.dispose();
    }
  } catch (_) {
    return false;
  }
}

// Never forward a raw Connect response, source IDs, artwork paths, or errors.
Future<_Json> _pageFromPeer(_Json page, String action) async {
  final error = page['error'];
  if (error != null) {
    // Older players support playlists but reject the newer album actions.
    if (error == 'invalid' && _albumActions.contains(action)) {
      return _result(error: 'unsupported');
    }
    const known = {'stale', 'empty', 'unsupported', 'invalid', 'disconnected'};
    return _result(
      error: error is String && known.contains(error) ? error : 'unavailable',
    );
  }
  final rows = page['items'];
  final more = page['more'];
  if (rows is! List ||
      rows.length > _pageSize ||
      more is! bool ||
      (more && rows.isEmpty) ||
      ((action == 'playPlaylist' ||
              action == 'playAlbum' ||
              action == 'albumCover') &&
          rows.isNotEmpty)) {
    return _result(error: 'unavailable');
  }
  if (action == 'albumCover') {
    final value = page['thumbnail'];
    if (value == null) return _result();
    if (value is! String || !await _validThumbnail(value)) {
      return _result(error: 'unavailable');
    }
    return _result(thumbnail: value);
  }
  final items = <_Json>[];
  for (final row in rows) {
    if (row
        case {
          'id': String id,
          'title': String title,
          'subtitle': String subtitle,
          'count': int count,
        }
        when _validID(id) && count >= 0 && count <= 0x7fffffff) {
      final item = _item(id, title, subtitle, count);
      if (action == 'albums') {
        final year = row['year'];
        final added = row['added'];
        if (year is! int ||
            year < 0 ||
            year > 9999 ||
            added is! int ||
            added < 0 ||
            added > _maxAdded) {
          return _result(error: 'unavailable');
        }
        item['year'] = year;
        item['added'] = added;
        // A missing field is an older player. Only an explicit empty string
        // tells the watch it can skip fetching this album's artwork.
        if (row.containsKey('artRevision')) {
          final revision = row['artRevision'];
          if (revision is! String ||
              (revision.isNotEmpty && !_artRevision.hasMatch(revision))) {
            return _result(error: 'unavailable');
          }
          item['artRevision'] = revision;
        }
      }
      items.add(item);
    } else {
      return _result(error: 'unavailable');
    }
  }
  return _result(items: items, more: more);
}

/// The target belongs to the iPhone's list of live players. A missing peer
/// never falls back to a local playlist with the same title or identifier.
Future<Map<String, Object?>> watchLibrary(
  AppState app,
  Map<String, Object?> args,
) async {
  final target = args['target'];
  if (target == 'local') return localWatchLibrary(app, args, () => true);
  final payload = _request(args);
  if (target is! String || payload == null) return _result(error: 'invalid');
  final c = app.connect;
  if (!target.startsWith('peer:')) return _result(error: 'invalid');
  final id = target.substring('peer:'.length);
  final peer = c.sessionForPeer(id);
  if (peer == null) return _result(error: 'disconnected');
  final reply = await c.requestLibrary(peer, payload);
  final page = await _pageFromPeer(reply, payload['action'] as String).timeout(
    const Duration(milliseconds: 750),
    onTimeout: () => _result(error: 'unavailable'),
  );
  if (!identical(c.sessionForPeer(id), peer)) {
    return _result(error: 'disconnected');
  }
  return page;
}

class _Playlist {
  _Playlist(
    this.id,
    this.title,
    this.subtitle,
    this.count, {
    this.tracks,
    this.sourceID,
    this.queue = false,
  });
  final String id, title, subtitle;
  final int count;
  final List<Track>? tracks;
  final String? sourceID;
  final bool queue;
}

bool _playable(Track t) => t.ref?.unavailable == false;

List<_Playlist> _playlists(AppState app, SourceLibrary? library, String scope) {
  final result = <_Playlist>[];
  void add(String kind, String title, List<Track> tracks) {
    if (tracks.isEmpty) return;
    result.add(
      _Playlist(
        _id([scope, kind]),
        title,
        '',
        tracks.length,
        tracks: tracks,
        queue: kind == 'queue',
      ),
    );
  }

  final all = library == null || library.errors.containsKey('tracks')
      ? const <Track>[]
      : library.tracks.where(_playable).toList();
  final whole = app.sources[app.effectiveSourceId]?.can(Op.library) ?? true;
  if (whole) add('library', L.tabSongs, all);
  if (!whole || app.liked.isNotEmpty) {
    add(
      'liked',
      L.capFavorites,
      whole ? all.where((t) => app.liked.contains(t.key)).toList() : all,
    );
  }
  add('queue', L.miniQueue, app.queue.where(_playable).toList());
  if (library != null) {
    for (final p in library.playlists) {
      if (p.id.isEmpty) continue;
      result.add(
        _Playlist(
          _id([scope, 'playlist', p.id]),
          p.name,
          p.subtitle.isEmpty ? p.owner : p.subtitle,
          p.trackCount,
          sourceID: p.id,
        ),
      );
    }
  }
  return result;
}

_Json _page(int total, int offset, _Json Function(int index) row) => _result(
  items: [
    for (var i = offset; i < total && i < offset + _pageSize; i++) row(i),
  ],
  more: offset + _pageSize < total,
);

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

_Json _albumRow(AppState app, String scope, String id, Album album) {
  final tracks = app.albumTracks(album.id);
  var year = album.year > 0 ? album.year : album.released?.year ?? 0;
  if (year < 1 || year > 9999) {
    year =
        tracks
            ?.map((t) => t.ref?.album.year ?? 0)
            .where((y) => y > 0 && y <= 9999)
            .firstOrNull ??
        0;
  }
  final added = album.added?.millisecondsSinceEpoch ?? 0;
  return {
    'id': id,
    'title': _text(album.title, fallback: L.tabAlbums),
    'subtitle': _text(album.artist),
    'count': album.trackCount > 0 ? album.trackCount : tracks?.length ?? 0,
    'year': year,
    'added': added > 0 && added <= _maxAdded ? added : 0,
    'artRevision': album.cover.isEmpty
        ? ''
        : _id([scope, album.cover]).substring(0, 12),
  };
}

// A peer never chooses a URL or filename. Use the same image variant and
// cache as the phone, and confine local file reads to the scanned library.
Future<String?> _albumCover(
  AppState app,
  String source,
  String scope,
  Album album,
) async {
  if (album.cover.isEmpty) return null;
  final url = source == 'local'
      ? album.cover
      : ImageVariants.resolve(album.cover, 200);
  final uri = Uri.tryParse(url);
  if (uri == null) return null;
  final key = _id([scope, 'cover', url]);
  if (source != 'local' &&
      (uri.scheme == 'https' || uri.scheme == 'http') &&
      uri.host.isNotEmpty) {
    return cachedAlbumThumbnail(key, () => ImageDiskCache.instance.bytes(url));
  }
  if (source != 'local' || uri.scheme != 'file' || uri.host.isNotEmpty) {
    return null;
  }
  return cachedAlbumThumbnail(key, () async {
    final original = File.fromUri(uri);
    final path = await original.resolveSymbolicLinks();
    final roots = [
      ?AppState.iosDocumentsDir,
      if (app.local case final local?) p.join(local.cacheDir, 'covers'),
    ];
    for (final root in roots) {
      if (!p.isWithin(root, original.path)) continue;
      final directory = await Directory(root).resolveSymbolicLinks();
      if (!p.isWithin(directory, path)) continue;
      final file = File(path);
      if (await file.length() > maxAlbumCoverBytes) break;
      return file.readAsBytes();
    }
    throw const FileSystemException('Cover unavailable');
  });
}

/// Local library reads are shared by the watch and authenticated Connect
/// peers. Re-resolve every selection on the device that owns the playlist.
Future<Map<String, Object?>> localWatchLibrary(
  AppState app,
  Map<String, Object?> args,
  bool Function() connected,
) async {
  final request = _request(args);
  if (request == null) return _result(error: 'invalid');
  // Keep the entire operation inside the requesting peer's 9-second window.
  // A blocked file provider must never start playback after the UI times out.
  const budget = Duration(seconds: 7);
  final clock = Stopwatch()..start();
  Duration remaining() {
    final left = budget - clock.elapsed;
    if (left <= Duration.zero) {
      throw TimeoutException('Library request expired');
    }
    return left;
  }

  try {
    final source = app.effectiveSourceId;
    final scope = app.cacheSpace(source);
    final library = app.library;
    final provider = app.sources[source];
    final action = request['action'] as String;
    final albumMode = _albumActions.contains(action);
    // Warm up only the requested section. A first page is not a full list,
    // but unrelated slow artist downloads must not delay a cached shelf.
    final ready = albumMode
        ? library?.albumsReady
        : library?.tracksAndPlaylistsReady;
    if (ready != null) await ready.timeout(remaining());
    bool stale() =>
        source != app.effectiveSourceId ||
        scope != app.cacheSpace(source) ||
        provider != app.sources[source] ||
        !identical(library, app.library);
    if (!connected()) return _result(error: 'disconnected');
    if (stale()) return _result(error: 'stale');
    final offset = request['offset'] as int? ?? 0;
    final id = request['playlistID'];
    final List<Track> tracks;
    final String name, from;
    final bool queue;
    final bool Function() present;
    if (albumMode) {
      final albums = _albumIndex(scope, library?.albums ?? const []);
      if (app.pendingPluginSource ||
          library?.errors.containsKey('albums') == true ||
          (albums.isEmpty &&
              (app.scanning || library?.loading.contains('albums') == true))) {
        return _result(error: 'unavailable');
      }
      if (action == 'albums') {
        return _result(
          items: [
            for (final row in albums.entries.skip(offset).take(_pageSize))
              _albumRow(app, scope, row.key, row.value),
          ],
          more: offset + _pageSize < albums.length,
        );
      }
      final album = albums[id];
      if (album == null || library == null) return _result(error: 'stale');
      present = () => _albumIndex(scope, library.albums).containsKey(id);
      if (action == 'albumCover') {
        final data = await _albumCover(
          app,
          source,
          scope,
          album,
        ).timeout(remaining());
        if (!connected()) return _result(error: 'disconnected');
        if (stale() ||
            _albumIndex(scope, library.albums)[id]?.cover != album.cover) {
          return _result(error: 'stale');
        }
        return _result(thumbnail: data);
      }
      name = album.title;
      from = 'album:${album.id}';
      queue = false;
      if (source == 'local') {
        tracks = app.albumTracks(album.id)?.where(_playable).toList() ?? [];
      } else {
        final prefix = '@$source/';
        if (!album.id.startsWith(prefix) || album.id.length <= prefix.length) {
          return _result(error: 'stale');
        }
        if (provider?.can(Op.album) == false) {
          return _result(error: 'unsupported');
        }
        final page = await app
            .loadData(DataReq.album(source, album.id.substring(prefix.length)))
            .timeout(remaining());
        tracks = [
          for (final t in page.tracks)
            if (!t.unavailable) Track.of(t.withSource(source)),
        ];
      }
    } else {
      final lists = _playlists(app, library, scope);
      if (action == 'playlists') {
        if (app.pendingPluginSource ||
            library?.loading.contains('playlists') == true ||
            (lists.isEmpty &&
                (app.scanning ||
                    library?.loading.contains('tracks') == true ||
                    library?.errors.containsKey('playlists') == true ||
                    library?.errors.containsKey('tracks') == true))) {
          return _result(error: 'unavailable');
        }
        return _page(lists.length, offset, (i) {
          final p = lists[i];
          return _item(p.id, p.title, p.subtitle, p.count);
        });
      }
      final list = lists.where((p) => p.id == id).firstOrNull;
      if (list == null) return _result(error: 'stale');
      name = list.title;
      queue = list.queue;
      from = list.sourceID == null ? '' : 'playlist:$source/${list.sourceID}';
      present = () =>
          list.sourceID == null ||
          library!.playlists.any((p) => p.id == list.sourceID);
      if (list.tracks != null) {
        tracks = list.tracks!;
      } else {
        final page = provider?.can(Op.playlist) == false
            ? library!.playlists.firstWhere((p) => p.id == list.sourceID)
            : await app
                  .loadData(DataReq.playlist(source, list.sourceID!))
                  .timeout(remaining());
        tracks = [
          for (final t in page.tracks)
            if (!t.unavailable) Track.of(t.withSource(source)),
        ];
      }
    }
    if (!connected()) return _result(error: 'disconnected');
    if (stale() || !present()) return _result(error: 'stale');
    final songs = tracks;
    // The index disambiguates duplicates. Validate it against the current
    // entry so an edit cannot silently play a different song at that index.
    // Keep the already visible row number in the token for a constant-time
    // lookup, even for large libraries. The rest binds it to the song.
    String songID(int index) =>
        index.toRadixString(16).padLeft(8, '0') +
        _id([id!, index, songs[index].key]).substring(8);
    if (action == 'tracks' || action == 'albumTracks') {
      return _page(songs.length, offset, (i) {
        final t = songs[i];
        return _item(songID(i), t.title, t.artist, 0);
      });
    }
    if (songs.isEmpty) return _result(error: 'empty');
    final token = request['trackID'];
    var start = 0;
    if (token is String) {
      start = int.parse(token.substring(0, 8), radix: 16);
      if (start >= songs.length || songID(start) != token) {
        return _result(error: 'stale');
      }
    }
    final selected = songs[start];
    final ref = selected.ref!;
    if (ref.source == 'local' &&
        !await File(ref.id).exists().timeout(remaining())) {
      return _result(error: 'unavailable');
    }
    if (!connected()) return _result(error: 'disconnected');
    if (stale() || !present()) {
      return _result(error: 'stale');
    }
    if (queue) {
      final entry = app.queue.indexed
          .where((entry) => _playable(entry.$2))
          .elementAtOrNull(start);
      if (entry == null || !identical(entry.$2, selected)) {
        return _result(error: 'stale');
      }
      if (clock.elapsed >= budget) return _result(error: 'unavailable');
      app.connect.runOnLocalPlayer(() => app.playQueueAt(entry.$1));
    } else {
      if (clock.elapsed >= budget) return _result(error: 'unavailable');
      app.connect.runOnLocalPlayer(
        () => app.playList(
          songs,
          start: start,
          name: name,
          from: from,
          shuffled: false,
        ),
      );
    }
    return _result();
  } catch (_) {
    return _result(error: 'unavailable');
  }
}
