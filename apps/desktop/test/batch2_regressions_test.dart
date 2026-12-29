import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/cache/requests.dart';
import 'package:sonara/cache/swr.dart';
import 'package:sonara/music/lyric_formats.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/music/source.dart';
import 'package:sonara/state.dart';

import 'helpers/fakes.dart';

class _TestPlaylistSource extends Source {
  _TestPlaylistSource(this.id, {required this.onPlaylists});

  @override
  final String id;
  final Future<List<m.Playlist>> Function() onPlaylists;

  @override
  m.SourceInfo get info => m.SourceInfo(id: id, name: id);

  @override
  Set<String> get ops => const {Op.playlists, Op.signIn, Op.stream};

  @override
  Future<List<m.Playlist>> playlists() => onPlaylists();

  @override
  Future<void> signOut() => Future.value();

  @override
  Future<m.AudioStream> stream(String id, {String quality = 'high'}) =>
      Future.value(
        m.AudioStream(url: 'file:///tmp/$id.flac', type: 'flac'),
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late File prefsFile;
  String? originalPrefs;

  setUp(() {
    prefsFile = File(p.join(AppState.supportDir(), 'prefs.json'));
    originalPrefs = prefsFile.existsSync()
        ? prefsFile.readAsStringSync()
        : null;
  });

  tearDown(() {
    if (originalPrefs != null) {
      prefsFile.parent.createSync(recursive: true);
      prefsFile.writeAsStringSync(originalPrefs!);
    } else if (prefsFile.existsSync()) {
      prefsFile.deleteSync();
    }
  });

  test(
    'P1-03: pausing while stream URL is loading and resuming still opens the track',
    () async {
      final engine = useFakeEngine(FakePlaybackEngine());
      final gate = Completer<m.AudioStream>();
      var streamCalls = 0;

      final app = AppState();
      addTearDown(app.dispose);

      app.sources.add(
        StubSource(
          id: 'local',
          onStream: (id, _) {
            streamCalls++;
            if (streamCalls == 1) return gate.future;
            return Future.value(
              m.AudioStream(url: 'file:///music/$id.flac', type: 'flac'),
            );
          },
        ),
      );

      // Start playing while first stream call hangs.
      app.playList([fakeTrack('t1', source: 'local')]);
      await Future<void>.delayed(Duration.zero);
      expect(streamCalls, 1);
      expect(engine.opened, isEmpty);

      // Pause while loading is still in flight.
      app.pause();
      await Future<void>.delayed(Duration.zero);

      // First load resolves after pause and must be ignored.
      gate.complete(
        const m.AudioStream(url: 'file:///music/t1-old.flac', type: 'flac'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(engine.opened, isEmpty);

      // Resuming must reopen the track instead of calling play() on an empty engine.
      app.play();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(streamCalls, 2);
      expect(engine.opened, ['local:t1']);
    },
  );

  test(
    'P1-08: signOut clears editable playlists cache even when account id was unset',
    () async {
      final app = AppState();
      addTearDown(app.dispose);

      var playlistCalls = 0;
      final src = _TestPlaylistSource(
        'mock_src',
        onPlaylists: () async {
          playlistCalls++;
          return [
            m.Playlist(
              id: 'p$playlistCalls',
              name: 'List $playlistCalls',
              mine: true,
            ),
          ];
        },
      );
      app.sources.add(src);

      final first = await app.editablePlaylists('mock_src');
      expect(first.single.id, 'p1');
      expect(playlistCalls, 1);

      // Cached before signOut.
      final cached = await app.editablePlaylists('mock_src');
      expect(cached.single.id, 'p1');
      expect(playlistCalls, 1);

      // Sign out must clear cached editable playlists so next fetch hits the source.
      await app.signOut(src);
      final after = await app.editablePlaylists('mock_src');
      expect(after.single.id, 'p2');
      expect(playlistCalls, 2);
    },
  );

  test(
    'P1-14: DataReq.profile uses non-zero freshness policy to avoid immediate refetch loops',
    () async {
      final req = DataReq.profile('mock_src');
      expect(req.policy.fresh, greaterThan(Duration.zero));

      final tmp = Directory.systemTemp.createTempSync('ypm_profile_swr_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final store = SwrStore(dir: tmp.path);
      addTearDown(store.dispose);

      var loads = 0;
      Future<Object?> loader() async {
        loads++;
        return {'name': 'Alice'};
      }

      await store.fetch('mock_src@u1/profile', req.policy, loader);
      expect(loads, 1);
      expect(store.revalidate('mock_src@u1/profile', req.policy, loader), isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(loads, 1);
    },
  );

  test(
    'P2-18: Lyrics.fromJson enforces size, line, and word caps across yrc, qrc, ttml, lines, and lrc',
    () {
      // Oversized LRC and translation are dropped.
      final bigText = 'a' * (maxLyricBytes + 16);
      final bigLrc = m.Lyrics.fromJson({'lrc': bigText, 'translation': bigText});
      expect(bigLrc.lrc, isEmpty);
      expect(bigLrc.translation, isEmpty);

      // Too many YRC lines are rejected.
      final manyYrc = List.generate(
        maxLyricLines + 1,
        (i) => '[$i,10]($i,10,0)x',
      ).join('\n');
      expect(m.Lyrics.fromJson({'yrc': manyYrc}).lines, isEmpty);

      // Too many QRC lines are rejected.
      final manyQrc = List.generate(
        maxLyricLines + 1,
        (i) => '[$i,10]x($i,10)',
      ).join('\n');
      expect(m.Lyrics.fromJson({'qrc': manyQrc}).lines, isEmpty);

      // Too many structured JSON lines are rejected.
      final manyLines = List.generate(
        maxLyricLines + 1,
        (i) => {'start': i, 'text': 'line'},
      );
      expect(m.Lyrics.fromJson({'lines': manyLines}).lines, isEmpty);

      // Too many words in a single line are rejected.
      final manyWords = List.generate(
        maxLyricWords + 1,
        (i) => {'start': i, 'end': i + 1, 'text': 'w'},
      );
      expect(
        m.Lyrics.fromJson({
          'lines': [
            {'start': 0, 'words': manyWords},
          ],
        }).lines,
        isEmpty,
      );

      // Oversized YRC / QRC / TTML raw bytes are rejected.
      expect(parseYrc('[0,100](0,10,0)$bigText'), isEmpty);
      expect(parseQrc('[0,100]$bigText(0,10)'), isEmpty);
      expect(parseTtml('<tt><body><p begin="0s">$bigText</p></body></tt>'), isEmpty);
    },
  );
}
