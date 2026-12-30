import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:ypm_extensions_core/music/local/folder_scan.dart';
import 'package:ypm_extensions_core/music/local/local_entry.dart';
import 'package:ypm_extensions_core/music/local/local_index.dart';
import 'package:ypm_extensions_core/music/local/playlist_store.dart';

LocalEntry _entry(String path, String title) => LocalEntry(
  path: path,
  title: title,
  artists: ['A', 'B'],
  album: 'Album',
  albumArtist: 'A',
  year: 2026,
  disc: 1,
  number: 2,
  durationMs: 180000,
  cover: '',
  modified: DateTime.fromMillisecondsSinceEpoch(1000),
);

void _done(SendPort out) => out.send(const FolderScan([], 2));

void main() {
  late Directory temp;
  setUp(() => temp = Directory.systemTemp.createTempSync('sonara-library-'));
  tearDown(() => temp.deleteSync(recursive: true));

  test(
    'large Unicode indexes preserve the current schema byte format across chunks',
    () {
      final path = p.join(temp.path, 'index.json');
      final title = '音乐🎵' * 18000;
      final entry = _entry('sample.flac', title);
      final expected = jsonEncode({
        'version': localIndexVersion,
        'entries': [
          {
            'path': 'sample.flac',
            'mtimeMs': 1000,
            'size': 0,
            'title': title,
            'artists': ['A', 'B'],
            'album': 'Album',
            'albumArtist': 'A',
            'year': 2026,
            'disc': 1,
            'number': 2,
            'durationMs': 180000,
            'cover': '',
          },
        ],
      });
      saveLocalIndex(path, [entry]);
      expect(File(path).readAsStringSync(), expected);
      expect(sameLocalEntries([entry], loadLocalIndex(path)), isTrue);
      saveLocalIndex(path, []);
      expect(
        File(path).readAsStringSync(),
        '{"version":$localIndexVersion,"entries":[]}',
      );
      expect(File('$path.tmp').existsSync(), isFalse);
      // Old v1 indexes are rejected so embedded covers get cleanly rescanned.
      File(path).writeAsStringSync('{"version":1,"entries":[]}');
      expect(loadLocalIndex(path), isEmpty);
    },
  );

  test(
    'folder scans cache cover misses and skip only the root Inbox on request',
    () {
      final root = temp.absolute;
      final album = p.join(root.path, '专辑 A');
      final nested = p.join(album, 'Inbox');
      final inbox = p.join(root.path, 'Inbox');
      String touch(String dir, String name) =>
          (File(p.join(dir, name))..createSync(recursive: true)).path;

      final track = touch(album, '第一 首.FLAC');
      final cover = touch(album, 'CoVeR.JpG');
      final extra = touch(nested, 'bonus.mp3');
      final staged = touch(inbox, 'import.wav');
      touch(nested, 'notes.png');
      touch(album, '._第一 首.FLAC');
      touch(p.join(album, '.hidden'), 'hidden.mp3');

      for (final skipInbox in [false, true]) {
        final files = <File>[];
        final covers = <String, String>{};
        var directories = 0;
        collectAudioFiles(
          root,
          files,
          covers,
          () => directories++,
          skipInbox: skipInbox,
        );
        expect(directories, skipInbox ? 3 : 4);
        expect(
          files.map((file) => file.path),
          unorderedEquals([track, extra, if (!skipInbox) staged]),
        );
        expect(covers[album], cover);
        expect(covers[nested], '');
        expect(covers.containsKey(inbox), !skipInbox);
      }
    },
  );

  test(
    'nested scan roots retain the last normalized path and a private copy',
    () {
      final parent = temp.path;
      final nested = p.join(parent, 'disc');
      final path = p.join(nested, 'track.wav');
      final entry = _entry(p.join(nested, '.', 'track.wav'), 'new');
      final caches = folderCachesFor(
        {parent, nested},
        [_entry(path, 'old'), entry],
      );
      for (final cache in caches.values) {
        expect(cache.keys, [path]);
        expect(cache[path]!.title, 'new');
        expect(cache[path]!.path, path);
      }
      entry.artists.clear();
      expect(caches[nested]![path]!.artists, ['A', 'B']);
    },
  );

  test(
    'playlist edits remove only the first requested copies and persist order',
    () {
      final file = p.join(temp.path, 'playlists.json');
      final store = LocalPlaylistStore(file);
      final id = store.createPlaylist('List').id;
      store.addToPlaylist(id, ['a', 'b', 'a', 'c', 'a', 'b']);
      store.removeFromPlaylist(id, ['a', 'x', 'b', 'a']);
      expect(store.records.single.trackPaths, ['c', 'a', 'b']);
      store.movePlaylistTrack(id, 2, 0);
      store.renamePlaylist(id, ' List 2 ');
      final record = LocalPlaylistStore(file).records.single;
      expect(record.name, 'List 2');
      expect(record.trackPaths, ['b', 'c', 'a']);
      store.deletePlaylist(id);
      expect(LocalPlaylistStore(file).records, isEmpty);
    },
  );

  test(
    'corrupted local playlist record does not wipe healthy playlists (P1-02)',
    () {
      final file = p.join(temp.path, 'playlists_corrupt.json');
      File(file).writeAsStringSync(
        jsonEncode([
          {
            'id': 'ok-1',
            'name': 'Healthy A',
            'trackPaths': ['/a.flac'],
            'createdAt': '2026-01-01T00:00:00Z',
            'updatedAt': '2026-01-01T00:00:00Z',
          },
          {
            'id': 'bad-1',
            'name': 'Corrupt B',
            'trackPaths': 12345,
            'createdAt': '2026-01-01T00:00:00Z',
            'updatedAt': '2026-01-01T00:00:00Z',
          },
        ]),
      );
      final store = LocalPlaylistStore(file);
      expect(store.records.map((r) => r.name), ['Healthy A']);
      final c = store.createPlaylist('New C');
      final reloaded = LocalPlaylistStore(file).records;
      expect(reloaded.map((r) => r.name), ['New C', 'Healthy A']);

      // Simulate blocked temp-file write during deletePlaylist(C): memory must
      // not lose C when disk write fails, so a subsequent createPlaylist(D)
      // keeps both C and D.
      final blocker = Directory('$file.tmp')..createSync();
      expect(() => store.deletePlaylist(c.id), throwsA(isA<FileSystemException>()));
      blocker.deleteSync();
      store.createPlaylist('New D');
      expect(
        LocalPlaylistStore(file).records.map((r) => r.name),
        containsAll(['New D', 'New C', 'Healthy A']),
      );
    },
  );

  test('completed folder scans release the cancellation listener', () async {
    final cancel = StreamController<void>.broadcast();
    addTearDown(cancel.close);
    for (var i = 0; i < 3; i++) {
      final result = await scanFolder<SendPort>(
        _done,
        (port) => port,
        const Duration(seconds: 5),
        cancel.stream,
        () {},
      );
      expect(result?.parsedCount, 2);
      expect(cancel.hasListener, isFalse);
    }
  });
}
