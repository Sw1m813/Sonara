import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/cache/requests.dart';
import 'package:sonara/comments.dart';
import 'package:sonara/l10n/generated/app_localizations_en.dart';
import 'package:sonara/music/local/local_source.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/music/source.dart';
import 'package:sonara/pages/comments.dart';
import 'package:sonara/pages/search_results.dart';
import 'package:sonara/player_state_store.dart';
import 'package:sonara/state.dart';
import 'package:sonara/ui.dart' show Btn, toast;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import 'helpers/fakes.dart';
import 'pages/pages_smoke_test.dart' show appFor, prepareEnv;

class _AuditSource extends Source {
  _AuditSource(
    this.id, {
    Set<String>? ops,
    this.onStream,
    this.onComments,
    this.onSearch,
    this.onPlaylists,
    this.onCreatePlaylist,
    this.onLike,
  }) : ops = ops ?? const {Op.stream};

  @override
  final String id;

  @override
  m.SourceInfo get info => m.SourceInfo(id: id, name: id);

  @override
  final Set<String> ops;

  final Future<m.AudioStream> Function(String id)? onStream;
  final Future<m.CommentPage> Function(String id, String sort, int offset)?
  onComments;
  final Future<m.SearchResult> Function(
    String query,
    m.SearchKind kind,
    int offset,
  )?
  onSearch;
  final Future<List<m.Playlist>> Function()? onPlaylists;
  final Future<m.Playlist> Function(String name)? onCreatePlaylist;
  final Future<void> Function(String id, bool like)? onLike;

  @override
  Future<m.AudioStream> stream(String id, {String quality = 'high'}) =>
      onStream?.call(id) ??
      Future.value(m.AudioStream(url: 'file:///tmp/$id.flac', type: 'flac'));

  @override
  Future<m.CommentPage> comments(
    String id, {
    String sort = 'hot',
    int offset = 0,
  }) => onComments?.call(id, sort, offset) ?? Future.value(const m.CommentPage());

  @override
  Future<m.SearchResult> search(
    String query,
    m.SearchKind kind, {
    int offset = 0,
  }) =>
      onSearch?.call(query, kind, offset) ??
      Future.value(const m.SearchResult());

  @override
  Future<List<m.Playlist>> playlists() =>
      onPlaylists?.call() ?? Future.value(const []);

  @override
  Future<void> savePlaylist(String id, bool save) => Future.value();

  @override
  Future<m.Playlist> createPlaylist(String name) =>
      onCreatePlaylist?.call(name) ??
      Future.value(m.Playlist(id: 'created-1', name: name));

  @override
  Future<void> addToPlaylist(String id, List<String> trackIds) => Future.value();

  @override
  Future<void> like(String id, bool on) =>
      onLike?.call(id, on) ?? Future.value();

  @override
  Future<void> signOut() => Future.value();

  @override
  Future<m.TrackPage> station(String id, {String seed = ''}) =>
      Future.value(const m.TrackPage());
}

void _writeMp3WithArt(
  String path, {
  required String title,
  required String album,
  required String albumArtist,
  required List<int> coverBytes,
}) {
  final tag = BytesBuilder();
  void textFrame(String id, String value) {
    if (value.isEmpty) return;
    final bytes = utf8.encode(value);
    tag.add(id.codeUnits);
    tag.add((ByteData(4)..setUint32(0, bytes.length + 1)).buffer.asUint8List());
    tag.add([0, 0, 3, ...bytes]);
  }

  textFrame('TIT2', title);
  textFrame('TPE1', albumArtist);
  textFrame('TPE2', albumArtist);
  textFrame('TALB', album);

  if (coverBytes.isNotEmpty) {
    final pic = [0, ...'image/jpeg'.codeUnits, 0, 3, 0, ...coverBytes];
    tag.add('APIC'.codeUnits);
    tag.add((ByteData(4)..setUint32(0, pic.length)).buffer.asUint8List());
    tag.add([0, 0, ...pic]);
  }

  final body = tag.takeBytes();
  final size = body.length;
  final file = File(path)..parent.createSync(recursive: true);
  file.writeAsBytesSync([
    ...'ID3'.codeUnits,
    3,
    0,
    0,
    for (final shift in [21, 14, 7, 0]) (size >> shift) & 0x7f,
    ...body,
    for (var i = 0; i < 3; i++) ...[0xff, 0xfb, 0x90, 0x64, ...Uint8List(413)],
  ]);
}

void main() {
  setUpAll(prepareEnv);

  late File prefsFile;
  late File playerFile;
  String? origPrefs;
  String? origPlayer;

  setUp(() {
    prefsFile = File(p.join(AppState.supportDir(), 'prefs.json'));
    playerFile = File(p.join(AppState.supportDir(), 'player.json'));
    origPrefs = prefsFile.existsSync() ? prefsFile.readAsStringSync() : null;
    origPlayer = playerFile.existsSync() ? playerFile.readAsStringSync() : null;
  });

  tearDown(() {
    if (origPrefs != null) {
      prefsFile.parent.createSync(recursive: true);
      prefsFile.writeAsStringSync(origPrefs!);
    } else if (prefsFile.existsSync()) {
      prefsFile.deleteSync();
    }
    if (origPlayer != null) {
      playerFile.parent.createSync(recursive: true);
      playerFile.writeAsStringSync(origPlayer!);
    } else if (playerFile.existsSync()) {
      playerFile.deleteSync();
    }
  });

  test('P1-01: corrupt prefs.json fields do not throw during Android init', () {
    prefsFile.parent.createSync(recursive: true);
    prefsFile.writeAsStringSync(
      jsonEncode({'source': 42, 'volume': 'bad', 'repeat': 'invalid'}),
    );
    final app = AppState();
    addTearDown(app.dispose);
    expect(app.volume, inInclusiveRange(0.0, 1.0));
  });

  test('P1-04: slow remote stream request never blocks switching to a local track', () async {
    final engine = useFakeEngine(FakePlaybackEngine());
    final slowGate = Completer<m.AudioStream>();
    final app = AppState();
    addTearDown(() {
      if (!slowGate.isCompleted) {
        slowGate.complete(
          const m.AudioStream(url: 'http://127.0.0.1:9/slow.mp3', type: 'mp3'),
        );
      }
      app.dispose();
    });
    app.sources.add(
      _AuditSource(
        'remote_slow',
        ops: const {Op.stream},
        onStream: (_) => slowGate.future,
      ),
    );
    app.sources.add(_AuditSource('local', ops: const {Op.stream}));

    final remoteTrack = fakeTrack('slow1', source: 'remote_slow');
    final localTrack = fakeTrack('loc1', source: 'local');
    app.playList([remoteTrack, localTrack]);
    // Wait for remote stream call to start hanging.
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(engine.opened, isEmpty);

    // Switch to local track while remote stream is still hanging!
    app.playQueueAt(1);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(engine.opened, ['local:loc1']);
    expect(app.track.key, 'local:loc1');
  });

  test('P1-08, P1-09, P1-14, P2-08, P2-11, P2-12, P2-16: Android state & cache regressions', () async {
    useFakeEngine(FakePlaybackEngine());
    // P1-14: profile request caches fresh for 5 minutes.
    final profReq = DataReq.profile('netease');
    expect(profReq.policy.fresh, const Duration(minutes: 5));
    expect(profReq.policy.maxAge, const Duration(days: 30));

    // P2-11: positive saved position preserved when track.seconds == 0.
    playerFile.parent.createSync(recursive: true);
    playerFile.writeAsStringSync(
      encodePlayerStateSnapshot(
        const PlayerStateSnapshot(
          tracks: [
            m.Track(
              id: 'z-1',
              name: 'Zero Duration',
              source: 'msrc',
              artists: [m.Artist(id: 'dj', name: 'DJ')],
              duration: 0,
            ),
          ],
          unshuffled: [0],
          index: 0,
          position: 48.0,
          from: '',
          name: '',
          shuffle: false,
          repeat: 'off',
        ),
      ),
    );
    final app = AppState();
    addTearDown(app.dispose);
    expect(app.position, closeTo(48.0, 0.01));

    var plCalls = 0;
    var likeCalls = 0;
    final msrc = _AuditSource(
      'msrc',
      ops: const {
        Op.stream,
        Op.playlists,
        Op.signIn,
        Op.savePlaylist,
        Op.createPlaylist,
        Op.addToPlaylist,
        Op.like,
      },
      onPlaylists: () async {
        plCalls++;
        return [m.Playlist(id: 'p-$plCalls', name: 'PL $plCalls', mine: true)];
      },
      onCreatePlaylist: (name) async => m.Playlist(id: 'created', name: name),
      onLike: (_, _) async => likeCalls++,
    );
    app.sources.add(msrc);

    // P1-08: signOut clears editable cache.
    expect((await app.editablePlaylists('msrc')).single.id, 'p-1');
    await app.signOut(msrc);
    expect((await app.editablePlaylists('msrc')).single.id, 'p-2');

    // P2-08: toggleSavePlaylist clears locale-tagged cache entry.
    final req = DataReq.playlist('msrc', 'pl42');
    final localeCacheKey = '${app.cacheSpace('msrc')}/en/${req.path}';
    app.cache.put(
      localeCacheKey,
      req.policy,
      {'id': 'pl42', 'name': 'PL', 'saved': false},
    );
    await app.toggleSavePlaylist('msrc', const m.Playlist(id: 'pl42', name: 'PL'));
    expect(app.cache.peek(localeCacheKey, req.policy), isNull);

    // P1-09 & P2-16: remote control guards local like & seeks remote position.
    final t1 = fakeTrack('t1', source: 'msrc');
    app.playList([t1, fakeTrack('t2', source: 'other')]);
    app.liked.add(t1.key);
    final peer = PairedDeviceRecord(
      deviceId: 'peer-desk',
      deviceName: 'Desktop Peer',
      hosts: const [],
      port: 0,
      fingerprintSha256: '',
      token: '',
      pairedAtMs: 0,
    );
    app.connect.debugSetClientConnection(true, peer);
    await app.connect.debugReceiveMessage(
      ConnectMessage(
        type: ConnectMessageType.helloAck,
        id: 'h1',
        payload: {
          'snapshot': PlaybackSnapshot(
            originDeviceId: peer.deviceId,
            revision: 1,
            timestampMs: 1,
            playing: true,
            positionMs: 80000,
            positionCapturedAtMs: DateTime.now().millisecondsSinceEpoch,
            durationMs: 200000,
            volume: 0.5,
            muted: false,
            shuffle: false,
            repeatMode: ConnectRepeatMode.off,
            currentTrack: const ConnectTrackRef(
              sourceId: 'msrc',
              trackId: 'remote-1',
              title: 'Remote',
              artist: 'Art',
              durationMs: 200000,
            ),
          ).toJson(),
        },
      ),
      fromPeer: peer,
    );
    expect(app.isLiked, isFalse);
    app.toggleLike();
    expect(likeCalls, 0);
    app.position = 0;
    app.seekBy(10);
    expect(app.position, 0);

    // P2-12: partial queue save toast.
    toast.value = null;
    expect(await app.saveQueueAsPlaylist('Phone Queue'), isTrue);
    expect(toast.value, isNotNull);
    expect(toast.value, allOf(contains('1'), contains('Phone Queue')));
  });

  test('P2-01, P2-06, P2-07, P2-09, P3-01: Android EOF, comments dedup/timestamps/reload, re-select seek', () async {
    final engine = useFakeEngine(FakePlaybackEngine());
    var commentCalls = 0;
    final src = _AuditSource(
      'asrc',
      ops: const {Op.stream, Op.comments},
      onStream: (id) async => m.AudioStream(
        url: 'http://127.0.0.1:9/$id.mp3',
        type: 'mp3',
        expiresAt: DateTime.now().millisecondsSinceEpoch + 1000,
      ),
      onComments: (_, _, _) async {
        commentCalls++;
        return const m.CommentPage(
          comments: [m.Comment(id: 'c1', text: 'Only', time: 1700000000000)],
          total: 10,
          more: true,
        );
      },
    );
    final app = AppState();
    addTearDown(app.dispose);
    app.sources.add(src);
    app.setLoopMode(LoopMode.off);

    final a = fakeTrack('a', source: 'asrc');
    final b = fakeTrack('b', source: 'asrc');
    app.playList([a, b]);
    await Future<void>.delayed(const Duration(milliseconds: 450));
    // P2-01: EOF at 180/180 advances to B rather than replaying A.
    engine.at(180, total: 180);
    engine.finish();
    await Future<void>.delayed(const Duration(milliseconds: 450));
    expect(app.track.key, 'asrc:b');

    // P3-01: re-selecting current track seeks to 0.
    engine.at(42, total: 180);
    engine.seeks.clear();
    app.playQueueAt(app.index);
    expect(engine.seeks, [Duration.zero]);
    engine.at(42, total: 180);
    engine.seeks.clear();
    app.playTrack(b);
    expect(engine.seeks, [Duration.zero]);

    // P2-06: duplicate comments page terminates auto-loading.
    final feed = CommentFeed(src, 'a', CommentSort.hot);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await feed.loadMore();
    expect(commentCalls, 2);
    expect(feed.more, isFalse);
    expect(feed.stalled, isTrue);

    // P2-07: out-of-range nanosecond timestamp never throws.
    final bad = m.Comment.fromJson({
      'id': 'nano',
      'text': 'Safe text',
      'time': 1700000000000000000,
    });
    expect(bad.time, 0);
    final l = AppLocalizationsEn();
    expect(commentTime(1700000000000000000, l), '');
    expect(() => commentTime(m.Comment.maxTimeMs, l), returnsNormally);

    // P2-09: source reload creates new CommentFeed.
    final f1 = app.commentsOf(a, CommentSort.hot);
    final src2 = _AuditSource('asrc', ops: const {Op.stream, Op.comments});
    await app.sources.remove('asrc');
    app.sources.add(src2);
    final f2 = app.commentsOf(a, CommentSort.hot);
    expect(identical(f1, f2), isFalse);
    expect(identical(f2?.source, src2), isTrue);
  });

  test('P2-21 & P2-22: Android LocalSource distinguishes same-album different-artist covers and keeps cover for empty album', () async {
    final tmp = Directory.systemTemp.createTempSync('sonara_android_local_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final folder = p.join(tmp.path, 'music');
    final cacheDir = p.join(tmp.path, 'cache');

    final redArt = List<int>.filled(64, 0xCC);
    final greenArt = List<int>.filled(64, 0x33);
    final looseArt = List<int>.filled(64, 0x77);
    _writeMp3WithArt(
      p.join(folder, 'a1.mp3'),
      title: 'Album Track 1',
      album: 'Shared Name',
      albumArtist: 'Artist One',
      coverBytes: redArt,
    );
    _writeMp3WithArt(
      p.join(folder, 'a2.mp3'),
      title: 'Album Track 2',
      album: 'Shared Name',
      albumArtist: 'Artist Two',
      coverBytes: greenArt,
    );
    _writeMp3WithArt(
      p.join(folder, 'loose.mp3'),
      title: 'Loose Single',
      album: '',
      albumArtist: 'Solo',
      coverBytes: looseArt,
    );

    final src = LocalSource(folders: [folder], cacheDir: cacheDir);
    await src.scan();
    final tracks = (await src.library(m.SearchKind.tracks)).tracks;
    final t1 = tracks.firstWhere((t) => t.name == 'Album Track 1');
    final t2 = tracks.firstWhere((t) => t.name == 'Album Track 2');
    final loose = tracks.firstWhere((t) => t.name == 'Loose Single');

    // P2-21: distinct covers for Artist One vs Artist Two.
    expect(t1.album.imageUrl, isNotEmpty);
    expect(t2.album.imageUrl, isNotEmpty);
    expect(t1.album.imageUrl, isNot(t2.album.imageUrl));
    expect(File.fromUri(Uri.parse(t1.album.imageUrl)).readAsBytesSync(), redArt);
    expect(File.fromUri(Uri.parse(t2.album.imageUrl)).readAsBytesSync(), greenArt);

    // P2-22: standalone track with empty album preserves embedded cover URI!
    expect(loose.album.name, isEmpty);
    expect(loose.album.imageUrl, isNotEmpty);
    expect(File.fromUri(Uri.parse(loose.album.imageUrl)).readAsBytesSync(), looseArt);
  });

  testWidgets('P2-23: Android SearchResults deduplicates repeated pages', (t) async {
    resetSearchTab();
    final app = AppState();
    addTearDown(app.dispose);
    app.sources.add(
      _AuditSource(
        'adup',
        ops: const {Op.search, Op.stream},
        onSearch: (_, _, _) async => const m.SearchResult(
          tracks: [
            m.Track(id: 'x1', source: 'adup', name: 'Only One', duration: 180000),
          ],
          more: true,
          total: 5,
        ),
      ),
    );
    setTestViewport(t, 1280, 800);
    await t.pumpWidget(
      appFor(
        app,
        locale: const Locale('en'),
        child: SearchResults(source: 'adup', query: 'test', onHit: (_) {}),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    final loadMore = find.byWidgetPredicate(
      (w) => w is Btn && w.label == 'Load More',
    );
    expect(loadMore, findsOneWidget);
    await t.tap(loadMore);
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Only One'), findsOneWidget);
    expect(
      find.byWidgetPredicate((w) => w is Btn && w.label == 'Load More'),
      findsNothing,
    );
  });
}
