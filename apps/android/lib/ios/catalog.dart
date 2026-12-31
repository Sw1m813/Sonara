part of 'host.dart';

extension _Catalog on _IOSHost {
  List<T> _unique<T>(Iterable<T> rows, Object Function(T) keyOf) {
    final seen = <Object>{};
    return [
      for (final row in rows)
        if (seen.add(keyOf(row))) row,
    ];
  }

  List<String> _terms(Iterable<String> values) => _unique(
    values.map((term) => term.trim()).where((term) => term.isNotEmpty),
    (term) => term.toLowerCase(),
  );

  _Json searchHit(SearchHit hit) {
    final ref = hit.track;
    return {
      'id': hit.key,
      'item': card(hit.kind, hit.id, hit.title, hit.sub, hit.cover),
      if (ref != null) 'song': song(_catalog[ref.key] ?? Track.of(ref)),
    };
  }

  _Json song(Track t) {
    final ref = t.ref;
    _catalog[t.key] = t;
    final path = ref?.source == 'local' ? ref!.id : '';
    final root = AppState.iosDocumentsDir;
    final rel = root != null && path.isNotEmpty && p.isWithin(root, path)
        ? p.relative(path, from: root)
        : '';
    return {
      'id': t.key,
      'title': t.title,
      'artist': t.artist,
      'album': t.album,
      'cover': t.cover,
      'duration': (ref?.duration ?? 0) > 0 ? ref!.duration / 1000 : t.seconds,
      'source': ref?.source ?? '',
      'albumId': ref?.album.id ?? '',
      'artistId': ref?.artists.firstOrNull?.id ?? '',
      'explicit': t.explicit,
      'unavailable': ref?.unavailable ?? false,
      'added': t.added?.millisecondsSinceEpoch ?? 0,
      'file': rel,
      'url': ref?.url ?? '',
    };
  }

  _Json remoteSong(ConnectTrackRef t) => {
    'id': '${t.sourceId}:${t.trackId}',
    'title': t.title,
    'artist': t.artist,
    'album': t.album,
    'cover': _remoteCover(t.coverUrl),
    'duration': t.durationMs / 1000,
    'source': t.sourceId,
    'albumId': '',
    'artistId': '',
    'explicit': false,
    'unavailable': false,
    'added': 0,
    'file': '',
    'url': '',
  };

  String _remoteCover(String value) =>
      value.startsWith('https://') || value.startsWith('http://') ? value : '';

  _Json card(
    String kind,
    String id,
    String title,
    String sub,
    String cover, {
    int count = 0,
    int year = 0,
    bool editable = false,
    String description = '',
  }) => {
    'kind': kind,
    'id': id,
    'title': title,
    'subtitle': sub,
    'cover': cover,
    'count': count,
    'year': year,
    'editable': editable,
    'detail': description,
  };

  _Json playlist(m.Playlist x) => card(
    'playlist',
    x.id,
    x.name,
    x.subtitle.isNotEmpty ? x.subtitle : x.owner,
    x.imageUrl,
    count: x.trackCount,
    editable: x.mine && !x.fixed,
    description: x.description,
  );

  _Json album(m.Album x) => card(
    'album',
    x.id,
    x.name,
    x.artists.map((a) => a.name).join(', '),
    x.imageUrl,
    count: x.trackCount,
    year: x.year ?? 0,
    description: x.copyright,
  );

  _Json artist(m.Artist x) => card('artist', x.id, x.name, '', x.imageUrl);

  void publishCatalog() {
    final lib = app.library;
    final source = app.effectiveSourceId;
    final stamp = (
      source,
      lib?.tracks,
      lib?.tracks.length,
      lib?.albums,
      lib?.artists,
      lib?.playlists,
      lib?.loading.length,
      lib?.errors.length,
      app.pluginsLoaded,
    );
    if (_libraryStamp == stamp) return;
    _libraryStamp = stamp;
    final prefix = '@$source/';
    send('library', {
      'source': source,
      'loading': (lib?.loading.isNotEmpty ?? false) || !app.pluginsLoaded,
      'error': lib?.errors.values.firstOrNull?.toString() ?? '',
      'songs': [
        if (lib != null)
          for (final t in lib.tracks) song(t),
      ],
      'cards': [
        if (lib != null) ...[
          for (final a in lib.albums)
            card(
              'album',
              a.id.startsWith(prefix) ? a.id.substring(prefix.length) : a.id,
              a.title,
              a.artist,
              a.cover,
              year: a.year,
              description: a.copyright,
            ),
          for (final a in lib.artists)
            card('artist', a.id, a.name, '', a.cover, count: a.weight),
          for (final item in lib.playlists) playlist(item),
        ],
      ],
    });
  }

  _Json result(
    String source, {
    String title = '',
    String subtitle = '',
    List<m.Track> tracks = const [],
    List<m.Album> albums = const [],
    List<m.Artist> artists = const [],
    List<m.Playlist> playlists = const [],
    List<m.Mode> modes = const [],
    _Json? entity,
    bool? saved,
    bool more = false,
    bool distinct = false,
  }) {
    // Deduplicate recommendations within each shelf. Search needs raw page
    // counts, and ordered album/playlist entries can intentionally repeat.
    final songs = distinct ? _unique(tracks, (t) => t.id) : tracks;
    final cards = [
      ...albums.map(album),
      ...artists.map(artist),
      ...playlists.map(playlist),
      for (final mode in modes)
        if (mode.playlist.isNotEmpty || mode.station.isNotEmpty)
          card(
            mode.playlist.isEmpty ? 'station' : 'playlist',
            mode.playlist.isEmpty ? mode.station : mode.playlist,
            mode.title,
            mode.subtitle,
            mode.imageUrl,
          ),
    ];
    return {
      'title': title,
      'subtitle': subtitle,
      'more': more,
      'entity': ?entity,
      'saved': ?saved,
      'songs': [for (final t in songs) song(Track.of(t.withSource(source)))],
      'cards': distinct ? _unique(cards, (c) => (c['kind'], c['id'])) : cards,
    };
  }

  Future<Object?> catalogCommand(String method, _Json args) async {
    final id = args['id'] as String? ?? '';
    final source = args['source'] as String? ?? app.sourceId;
    final s = app.sources[source];
    if (s == null) throw StateError(L.sourceNotFound);
    final offset = args['offset'] as int? ?? 0;
    final name = args['name'] as String? ?? '';
    switch (method) {
      case 'catalog.search':
        final kind = m.SearchKind.values.byName(args['kind'] as String);
        if (!s.searchKinds.contains(kind)) return result(source);
        final found = await s.search(id, kind, offset: offset);
        return result(
          source,
          tracks: found.tracks,
          albums: found.albums,
          artists: found.artists,
          playlists: found.playlists,
          more: found.more,
        );
      case 'catalog.suggest':
        return s.can(Op.suggest) ? _terms(await s.suggest(id)) : <String>[];
      case 'catalog.hot':
        if (!s.can(Op.hotSearches)) return <String>[];
        return _terms((await app.hotSearches(source)).map((term) => term.word));
      case 'catalog.browse':
        final data = await app.loadData(
          args['home'] == true
              ? DataReq.home(source)
              : DataReq.browse(source, id),
        );
        _Json option(m.Choice c) => {
          'title': c.title,
          'page': c.page,
          'selected': c.selected,
        };
        return {
          'tabs': data.tabs.map(option).toList(),
          'filters': [
            for (final row in data.filters)
              [
                for (final choice in row)
                  if (choice.groups.isEmpty)
                    option(choice)
                  else
                    for (final g in choice.groups) ...g.options.map(option),
              ],
          ],
          'sections': [
            for (final section in data.sections) ...[
              result(
                source,
                distinct: true,
                title: section.title,
                subtitle: section.subtitle,
                tracks: section.tracks,
                albums: section.albums,
                artists: section.artists,
                playlists: section.playlists,
                modes: section.modes,
              ),
              for (final mode in section.modes)
                if (mode.tracks.isNotEmpty)
                  result(
                    source,
                    distinct: true,
                    title: mode.title,
                    subtitle: mode.note,
                    tracks: mode.tracks,
                  ),
            ],
          ],
        };
      case 'catalog.album':
        final page = await app.loadData(DataReq.album(source, id));
        if (source != 'local') app.putAlbum(source, page);
        return result(
          source,
          entity: album(page.album),
          saved: source == 'local' || s.can(Op.saveAlbum)
              ? app.savedAlbums.contains('@$source/$id')
              : null,
          title: page.album.name,
          tracks: page.tracks,
          subtitle: page.album.copyright,
        );
      case 'catalog.artist':
        final page = await app.loadData(DataReq.artist(source, id));
        return result(
          source,
          distinct: true,
          entity: artist(page.artist),
          saved: s.can(Op.followArtist) ? page.artist.following : null,
          title: page.artist.name,
          tracks: page.tracks,
          albums: page.albums,
          artists: page.related,
        );
      case 'catalog.playlist':
        final page = await app.loadData(DataReq.playlist(source, id));
        final key = AppState.playlistKey(source, id);
        if (page.saved) app.savedPlaylists.add(key);
        return result(
          source,
          entity: playlist(page),
          saved: !page.mine && s.can(Op.savePlaylist)
              ? app.savedPlaylists.contains(key)
              : null,
          title: page.name,
          tracks: page.tracks,
          subtitle: page.description,
        );
      case 'catalog.bookmark':
        final on = args['value'] == true;
        switch (args['kind']) {
          case 'album' when source == 'local' || s.can(Op.saveAlbum):
            final key = '@$source/$id';
            if (app.savedAlbums.contains(key) == on) return on;
            if (source == 'local') {
              on ? app.savedAlbums.add(key) : app.savedAlbums.remove(key);
              storage.albums = app.savedAlbums
                  .where((key) => key.startsWith('@local/'))
                  .toList();
              storage.save();
            } else {
              final album = app.albumOf(key);
              if (album == null) throw StateError(L.sourceNotFound);
              await app.toggleSaveAlbum(album);
              app.dropData(DataReq.album(source, id));
            }
            return app.savedAlbums.contains(key);
          case 'artist' when s.can(Op.followArtist):
            await s.followArtist(id, on);
            app.dropData(DataReq.artist(source, id));
            return on;
          case 'playlist' when s.can(Op.savePlaylist):
            final key = AppState.playlistKey(source, id);
            if (app.savedPlaylists.contains(key) == on) return on;
            final playlist = await app.loadData(DataReq.playlist(source, id));
            if (!playlist.mine) await app.toggleSavePlaylist(source, playlist);
            return app.savedPlaylists.contains(key);
          default:
            throw StateError(L.sourceNotFound);
        }
      case 'catalog.similar':
        final t = trackFor(id);
        return result(
          source,
          distinct: true,
          tracks: await app.getData(DataReq.similar(source, t.ref!.id)),
        );
      case 'catalog.comments':
        final page = await s.comments(
          trackFor(id).ref!.id,
          offset: offset,
          sort: args['sort'] as String? ?? 'hot',
        );
        return {
          'total': page.total,
          'more': page.more,
          'comments': [
            for (final row in page.comments)
              {
                'id': row.id,
                'author': row.userName,
                'time': row.time,
                'text': row.text,
                'likes': row.likes,
                'liked': row.liked,
                'avatar': row.userImageUrl,
                'reply': row.replyTo == null
                    ? ''
                    : '${row.replyTo!.userName} · ${row.replyTo!.text}',
              },
          ],
        };
      case 'catalog.post':
        await s.postComment(
          trackFor(id).ref!.id,
          args['text'] as String,
          replyTo: args['reply'] as String? ?? '',
        );
      case 'catalog.likeComment':
        await s.likeComment(
          trackFor(id).ref!.id,
          args['comment'] as String,
          args['value'] == true,
        );
      case 'catalog.station':
        await app.playStation(source, id, name);
      case 'catalog.playlists':
        return (await app.editablePlaylists(source)).map(playlist).toList();
      case 'catalog.create':
        final list = await app.createEmptyPlaylist(source, name);
        if (list == null) return false;
        if (args['keys'] case final List keys when keys.isNotEmpty) {
          return app.addTracksToPlaylist(
            source,
            list.id,
            name,
            keys.map(trackFor).toList(),
          );
        }
        return true;
      case 'catalog.rename':
        return app.renamePlaylist(source, id, name);
      case 'catalog.delete':
        return app.deletePlaylist(source, id, name);
      case 'catalog.add':
        return app.addTracksToPlaylist(
          source,
          id,
          name,
          (args['keys'] as List).map(trackFor).toList(),
        );
      case 'catalog.remove':
        return app.removeTracksFromPlaylist(
          source,
          id,
          (args['keys'] as List).map(trackFor).toList(),
        );
      case 'catalog.move':
        return app.movePlaylistTrack(
          source,
          id,
          args['from'] as int,
          args['to'] as int,
        );
      case 'catalog.saveQueue':
        return app.saveQueueAsPlaylist(name);
      default:
        throw MissingPluginException(method);
    }
    return null;
  }
}
