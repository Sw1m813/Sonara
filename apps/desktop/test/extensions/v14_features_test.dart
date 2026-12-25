import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/cache/swr.dart';
import 'package:sonara/music/local/local_source.dart';
import 'package:sonara/net/proxy.dart';
import 'package:ypm_extensions_core/net/updater_helpers.dart';

void main() {
  group('HttpProxy Windows <local> and wildcard bypass', () {
    test('bypasses <local> single-label hosts and wildcard IP prefix', () {
      final cfg = parseWindowsRegistryProxy('''
HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings
    ProxyEnable    REG_DWORD    0x1
    ProxyServer    REG_SZ    127.0.0.1:7890
    ProxyOverride  REG_SZ    localhost;192.168.*;*.internal;<local>
''');
      expect(cfg, isNotNull);
      final proxy = HttpProxy(cfg!.host, cfg.port, exceptions: cfg.exceptions);
      expect(proxy.bypass('intranet'), isTrue);
      expect(proxy.bypass('192.168.1.5'), isTrue);
      expect(proxy.bypass('api.internal'), isTrue);
      expect(proxy.bypass('github.com'), isFalse);
      expect(
        proxy.findProxy(Uri.parse('https://github.com')),
        'PROXY 127.0.0.1:7890',
      );
      expect(proxy.findProxy(Uri.parse('http://intranet/api')), 'DIRECT');
    });
  });

  group('LocalSource custom playlists CRUD & persistence', () {
    late Directory tmp;
    late String playlistsFile;
    late String audioA;
    late String audioB;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('sonara_lpl_test_');
      playlistsFile = p.join(tmp.path, 'local_playlists.json');
      audioA = p.join(tmp.path, 'a.mp3');
      audioB = p.join(tmp.path, 'b.mp3');
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    LocalSource makeSource() {
      final src = LocalSource(
        folders: [tmp.path],
        cacheDir: p.join(tmp.path, 'cache'),
        playlistsPath: playlistsFile,
      );
      src.hydrate([
        LocalEntry(
          path: audioA,
          title: 'Song A',
          artists: ['Artist 1'],
          album: 'Album 1',
          albumArtist: 'Artist 1',
          year: 2026,
          disc: 1,
          number: 1,
          durationMs: 180000,
          cover: '',
          modified: DateTime.utc(2026, 1, 1),
        ),
        LocalEntry(
          path: audioB,
          title: 'Song B',
          artists: ['Artist 2'],
          album: 'Album 2',
          albumArtist: 'Artist 2',
          year: 2026,
          disc: 1,
          number: 1,
          durationMs: 200000,
          cover: '',
          modified: DateTime.utc(2026, 1, 2),
        ),
      ]);
      return src;
    }

    test('create, rename, add duplicates, reorder, remove single copy, persist, delete', () async {
      final src = makeSource();
      final created = await src.createPlaylist('Favorites');
      expect(created.name, 'Favorites');
      expect(created.mine, isTrue);

      await src.renamePlaylist(created.id, 'My Mix');
      await src.addToPlaylist(created.id, [audioA, audioB, audioA]);

      var detail = await src.playlist(created.id);
      expect(detail.name, 'My Mix');
      expect(detail.tracks.map((t) => t.id).toList(), [audioA, audioB, audioA]);

      await src.movePlaylistTrack(created.id, 1, 0);
      detail = await src.playlist(created.id);
      expect(detail.tracks.map((t) => t.id).toList(), [audioB, audioA, audioA]);

      // Remove only one occurrence of audioA.
      await src.removeFromPlaylist(created.id, [audioA]);
      detail = await src.playlist(created.id);
      expect(detail.tracks.map((t) => t.id).toList(), [audioB, audioA]);

      // Reload from disk with a brand-new LocalSource instance.
      final reloaded = makeSource();
      final list = await reloaded.playlists();
      expect(list.length, 1);
      expect(list.first.name, 'My Mix');
      expect(list.first.trackCount, 2);

      await reloaded.deletePlaylist(created.id);
      expect(await reloaded.playlists(), isEmpty);
    });
  });

  group('SwrStore memory LRU bounds', () {
    test('evicts least recently used entries past maxMemoryEntries', () async {
      final tmp = Directory.systemTemp.createTempSync('sonara_swr_lru_');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      final store = SwrStore(
        dir: tmp.path,
        maxMemoryEntries: 3,
        maxMemoryBytes: 1 << 20,
      );
      const policy = CachePolicy(
        fresh: Duration(minutes: 5),
        maxAge: Duration(hours: 1),
        persist: false,
      );

      await store.fetch('a', policy, () async => '1');
      await store.fetch('b', policy, () async => '2');
      await store.fetch('c', policy, () async => '3');
      // Touch 'a' so 'b' becomes LRU.
      expect(store.peek('a', policy)?.data, '1');
      await store.fetch('d', policy, () async => '4');

      expect(store.peek('a', policy)?.data, '1');
      expect(store.peek('b', policy), isNull);
      expect(store.peek('c', policy)?.data, '3');
      expect(store.peek('d', policy)?.data, '4');
      store.dispose();
    });
  });
}
