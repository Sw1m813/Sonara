import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/data.dart' show Track;
import 'package:sonara/music/local/local_index.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/music/source.dart';
import 'package:sonara/state.dart';

import '../music/local_source_test.dart' show wav;

class _FakeRemote extends Source {
  _FakeRemote(String id) : info = m.SourceInfo(id: id, name: id);

  @override
  final m.SourceInfo info;

  @override
  final Set<String> ops = const {Op.home, Op.library};
}

// Exercise the real playAlbum lookup without opening a native audio device.
class _AlbumPlaybackProbe extends AppState {
  List<Track> requested = const [];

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
    requested = ts;
  }
}

void _writePrefs(Map<String, Object?> patch) {
  final f = File(p.join(AppState.supportDir(), 'prefs.json'));
  f.parent.createSync(recursive: true);
  final existing = f.existsSync()
      ? (jsonDecode(f.readAsStringSync()) as Map).cast<String, Object?>()
      : <String, Object?>{};
  f.writeAsStringSync(jsonEncode({...existing, ...patch}));
}

void _clearTestState() {
  for (final name in ['prefs.json', 'local_index.json']) {
    final f = File(p.join(AppState.supportDir(), name));
    if (f.existsSync()) f.deleteSync();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory music;

  setUp(() {
    _clearTestState();
    music = Directory.systemTemp.createTempSync('ypm_app_local_');
  });

  tearDown(() {
    _clearTestState();
    if (music.existsSync()) music.deleteSync(recursive: true);
  });

  test('hydrates cached library immediately on startup and skips re-parsing unchanged files', () async {
    wav(
      p.join(music.path, 'SZA', 'SOS', '01.wav'),
      info: {'INAM': 'Kill Bill', 'IART': 'SZA', 'IPRD': 'SOS', 'ITRK': '1'},
    );
    _writePrefs({
      'source': 'local',
      'musicFolders': [music.path],
    });

    // First launch: full scan persists local_index.json.
    final first = AppState();
    await first.initLocalLibrary();
    expect(first.hasLibrary, isTrue);
    expect(first.libraryAlbums.map((a) => a.title), ['SOS']);
    expect(first.local!.lastScanParsedCount, 1);
    expect(
      File(p.join(AppState.supportDir(), 'local_index.json')).existsSync(),
      isTrue,
    );
    first.dispose();

    // Second launch: hydrate shows library immediately without waiting for scan.
    final second = AppState();
    second.hydrateLocalLibrary();
    expect(second.hasLibrary, isTrue);
    expect(second.libraryAlbums.map((a) => a.title), ['SOS']);
    expect(second.cachedLocalAlbumCount, 0);
    expect(second.scanning, isFalse);

    // Background incremental scan reuses cache (0 files parsed).
    await second.loadLibrary();
    expect(second.local!.lastScanParsedCount, 0);

    // Manual rescan forces full re-parse.
    await second.rescanLibrary();
    expect(second.local!.lastScanParsedCount, 1);
    second.dispose();
  });

  test(
    'local album tracks load on demand and refresh after a changed scan',
    () async {
      void addSong(String file, String title, int number) {
        wav(
          p.join(music.path, file),
          info: {'INAM': title, 'IART': 'A', 'IPRD': 'Set', 'ITRK': '$number'},
        );
      }

      addSong('a.wav', 'Second', 2);
      _writePrefs({
        'source': 'local',
        'musicFolders': [music.path],
      });
      final app = _AlbumPlaybackProbe();
      addTearDown(app.dispose);
      await app.initLocalLibrary();
      final lib = app.library!;
      await lib.tracksAndPlaylistsReady;
      await pumpEventQueue();
      expect(lib.trackCount, 1);
      expect(lib.artists.single.name, 'A');
      expect(lib.artists.single.weight, 1);
      expect(lib.hasMaterializedTracks, isFalse);
      final album = app.libraryAlbums.single;
      expect(album.trackCount, 1);
      expect(app.cachedLocalAlbumCount, 0);
      expect(app.albumTracks('al:unknown'), isNull);
      expect(app.cachedLocalAlbumCount, 0);

      final original = app.albumTracks(album.id)!;
      expect(original.single.title, 'Second');
      expect(app.cachedLocalAlbumCount, 1);
      expect(app.albumTracks(album.id), same(original));

      expect(lib.hasMaterializedTracks, isFalse);
      expect(lib.tracks.single.title, 'Second');
      expect(lib.tracks.single.ref!.source, 'local');
      expect(lib.hasMaterializedTracks, isTrue);
      expect(lib.tracks, same(lib.tracks));

      // The new file sorts last by path but first by track number.
      addSong('z.wav', 'First', 1);
      await app.loadLibrary();
      expect(app.libraryAlbums.single.trackCount, 2);
      expect(app.cachedLocalAlbumCount, 0);
      app.playAlbum(album.id);
      expect(app.requested.map((t) => t.title), ['First', 'Second']);
      expect(app.cachedLocalAlbumCount, 1);
      expect(app.albumTracks(album.id), same(app.requested));
    },
  );

  test('plugin mode startup hydrates cache without scanning disk, then syncs when switching to local', () async {
    wav(
      p.join(music.path, 'Old', '01.wav'),
      info: {'INAM': 'Old Song', 'IART': 'A', 'IPRD': 'Old Album'},
    );
    _writePrefs({
      'source': 'local',
      'musicFolders': [music.path],
    });

    // Seed local_index.json.
    final seed = AppState();
    await seed.initLocalLibrary();
    seed.dispose();

    // Add a new file on disk while app is closed, and switch saved source to a plugin.
    wav(
      p.join(music.path, 'New', '02.wav'),
      info: {'INAM': 'New Song', 'IART': 'B', 'IPRD': 'New Album'},
    );
    _writePrefs({
      'source': 'remote',
      'musicFolders': [music.path],
    });

    final app = AppState();
    app.sources.add(_FakeRemote('remote'));
    app.pluginsLoaded = true;
    await app.initLocalLibrary();

    // Cached album is hydrated, but disk was not scanned yet.
    expect(app.scanning, isFalse);
    expect(app.libraryAlbums.map((a) => a.title), ['Old Album']);

    // Switching back to local triggers lazy incremental scan.
    app.setSource('local');
    expect(app.scanning, isTrue);
    while (app.scanning) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(app.libraryAlbums.map((a) => a.title).toSet(), {
      'Old Album',
      'New Album',
    });
    expect(app.local!.lastScanParsedCount, 1);
    app.dispose();
  });

  test('unreadable folder retains cached tracks during rescan', () async {
    wav(
      p.join(music.path, '01.wav'),
      info: {'INAM': 'Track 1', 'IART': 'Artist', 'IPRD': 'Album 1'},
    );
    _writePrefs({
      'source': 'local',
      'musicFolders': [music.path],
    });

    final app = AppState();
    await app.initLocalLibrary();
    expect(app.libraryAlbums.map((a) => a.title), ['Album 1']);

    Process.runSync('chmod', ['000', music.path]);
    addTearDown(() => Process.runSync('chmod', ['755', music.path]));

    await app.rescanLibrary();
    expect(app.unreadableFolders, [music.path]);
    expect(app.hasLibrary, isTrue);
    expect(app.libraryAlbums.map((a) => a.title), ['Album 1']);
    expect(
      loadLocalIndex(p.join(AppState.supportDir(), 'local_index.json')).length,
      1,
    );
    app.dispose();
  }, skip: Platform.isWindows ? 'needs POSIX permissions' : null);
}
