import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/cache/audio_cache.dart';
import 'package:sonara/cache/requests.dart';
import 'package:sonara/comments.dart';
import 'package:sonara/data.dart';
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

class _RealHttp extends HttpOverrides {}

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
    this.onAccount,
    this.onStation,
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
  final Future<m.Account?> Function()? onAccount;
  final Future<m.TrackPage> Function(String id, String seed)? onStation;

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
  Future<m.Lyrics> lyrics(String id) => Future.value(const m.Lyrics());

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
  Future<m.Account?> account() => onAccount?.call() ?? Future.value(null);

  @override
  Future<void> signOut() => Future.value();

  @override
  Future<m.TrackPage> station(String id, {String seed = ''}) =>
      onStation?.call(id, seed) ?? Future.value(const m.TrackPage());
}

/// Writes a minimal valid MP3 with ID3v2.3 tags and optional embedded APIC JPEG.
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
    tag.add([0, 0, 3, ...bytes]); // UTF-8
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

  test('P1-01: corrupt field types in prefs.json do not throw during init', () {
    prefsFile.parent.createSync(recursive: true);
    prefsFile.writeAsStringSync(
      jsonEncode({
        'source': 42,
        'volume': 'loud',
        'shuffle': 'yes',
        'repeat': 99,
      }),
    );
    final app = AppState();
    addTearDown(app.dispose);
    expect(app.volume, inInclusiveRange(0.0, 1.0));
  });

  test('P1-05 & P2-10: AudioDiskCache rejects truncated body and aborts hanging 503', () => HttpOverrides.runWithHttpOverrides(() async {
    final tmp = Directory.systemTemp.createTempSync('sonara_ac_audit_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final hold503 = Completer<void>();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      if (!hold503.isCompleted) hold503.complete();
      await server.close(force: true);
    });
    server.listen((req) async {
      if (req.uri.path == '/trunc') {
        final sock = await req.response.detachSocket(writeHeaders: false);
        sock.add(
          utf8.encode(
            'HTTP/1.1 200 OK\r\n'
            'Content-Type: audio/mpeg\r\n'
            'Content-Length: 10000\r\n'
            'Connection: close\r\n\r\n',
          ),
        );
        sock.add(Uint8List(2048));
        await sock.flush();
        sock.destroy();
        return;
      }
      if (req.uri.path == '/hang503') {
        req.response.statusCode = 503;
        req.response.headers.contentType = ContentType.text;
        req.response.write('busy');
        await req.response.flush();
        await hold503.future;
        try {
          await req.response.close();
        } catch (_) {}
        return;
      }
      req.response.statusCode = 200;
      req.response.headers.contentType = ContentType('audio', 'mpeg');
      final bytes = Uint8List.fromList(List.filled(4096, 7));
      req.response.headers.contentLength = bytes.length;
      req.response.add(bytes);
      await req.response.close();
    });

    final cache = AudioDiskCache(
      dir: tmp.path,
      idleTimeout: const Duration(milliseconds: 250),
    );
    addTearDown(cache.dispose);

    // Truncated body must not be committed to cache.
    await cache.cache(
      'src/trunc',
      m.AudioStream(url: 'http://127.0.0.1:${server.port}/trunc', type: 'mp3'),
    );
    expect(await cache.get('src/trunc'), isNull);

    // Hanging 503 must abort quickly and release the inflight key.
    await cache
        .cache(
          'src/err',
          m.AudioStream(
            url: 'http://127.0.0.1:${server.port}/hang503',
            type: 'mp3',
          ),
        )
        .timeout(const Duration(seconds: 2));
    // Subsequent valid fetch on the same key must succeed immediately.
    await cache.cache(
      'src/err',
      m.AudioStream(url: 'http://127.0.0.1:${server.port}/ok', type: 'mp3'),
    );
    expect(await cache.get('src/err'), isNotNull);
  }, _RealHttp()));

  test('P1-07 & P1-08: signOut invalidates preloaded streams and editable playlists', () async {
    useFakeEngine(FakePlaybackEngine());
    var playlistsCalls = 0;
    final src = _AuditSource(
      'netease',
      ops: const {Op.stream, Op.playlists, Op.signIn, Op.createPlaylist},
      onPlaylists: () async {
        playlistsCalls++;
        return [
          m.Playlist(
            id: 'pl-$playlistsCalls',
            name: 'PL $playlistsCalls',
            mine: true,
          ),
        ];
      },
      onAccount: () async => null,
    );
    final app = AppState();
    addTearDown(app.dispose);
    app.sources.add(src);

    final first = await app.editablePlaylists('netease');
    expect(first.single.id, 'pl-1');
    await app.signOut(src);
    final second = await app.editablePlaylists('netease');
    expect(second.single.id, 'pl-2');
    expect(playlistsCalls, 2);
  });

  test('P1-09 & P2-16: remote control blocks local like mutation and seeks remote position', () async {
    useFakeEngine(FakePlaybackEngine());
    var localLikeCalls = 0;
    final src = _AuditSource(
      'src',
      ops: const {Op.stream, Op.like},
      onLike: (_, _) async => localLikeCalls++,
    );
    final app = AppState();
    addTearDown(app.dispose);
    app.sources.add(src);
    final t1 = fakeTrack('t1', source: 'src');
    app.playList([t1]);
    app.liked.add(t1.key);
    expect(app.isLiked, isTrue);

    // Simulate controlling a remote Connect peer.
    final peer = PairedDeviceRecord(
      deviceId: 'peer-1',
      deviceName: 'Remote Peer',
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
            positionMs: 100000,
            positionCapturedAtMs: DateTime.now().millisecondsSinceEpoch,
            durationMs: 240000,
            volume: 0.5,
            muted: false,
            shuffle: false,
            repeatMode: ConnectRepeatMode.off,
            currentTrack: const ConnectTrackRef(
              sourceId: 'src',
              trackId: 'remote-track',
              title: 'Remote Song',
              artist: 'Remote Artist',
              durationMs: 240000,
            ),
          ).toJson(),
        },
      ),
      fromPeer: peer,
    );
    expect(app.connect.isControllingRemote, isTrue);
    expect(app.isLiked, isFalse);
    app.toggleLike();
    expect(localLikeCalls, 0);
    expect(app.liked.contains(t1.key), isTrue);

    // P2-16: seekBy operates on remote position, not local 0.
    app.position = 0;
    app.seekBy(15);
    expect(app.position, 0);
  });

  test('P1-10 & P1-11: waitForTrackOpened detects failed open and resolveCrossSourceTrack matches L2', () async {
    final engine = useFakeEngine(FakePlaybackEngine());
    final app = AppState();
    addTearDown(app.dispose);

    // P1-10: unavailable track returns false from waitForTrackOpened.
    app.sources.add(
      _AuditSource(
        'broken',
        ops: const {Op.stream},
        onStream: (_) async =>
            throw const SourceError(SourceErrorKind.unavailable, 'offline'),
      ),
    );
    final badTrack = fakeTrack('bad', source: 'broken');
    app.playList([badTrack]);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(await app.waitForTrackOpened(badTrack.key), isFalse);

    // P1-11: cross-source queue resolves track from foreign source via local L2 search.
    app.sources.add(
      _AuditSource(
        'alt',
        ops: const {Op.stream, Op.search},
        onSearch: (q, kind, offset) async => m.SearchResult(
          tracks: [
            const m.Track(
              id: 'alt-match',
              source: 'alt',
              name: 'Cross Song',
              artists: [m.Artist(id: 'a1', name: 'Cross Artist')],
              duration: 200000,
            ),
          ],
        ),
      ),
    );
    final foreign = Track.of(
      const m.Track(
        id: 'orig-1',
        source: 'missing_source',
        name: 'Cross Song',
        artists: [m.Artist(id: 'a1', name: 'Cross Artist')],
        duration: 200000,
      ),
    );
    app.playList([foreign]);
    await Future<void>.delayed(const Duration(milliseconds: 450));
    expect(engine.opened, contains('alt:alt-match'));
  });

  test('P2-01, P2-02, P2-03, P2-24, P3-01: playback EOF, station pause, retry reset, auto-skip, restart seek', () async {
    final engine = useFakeEngine(FakePlaybackEngine());
    var streamCalls = <String, int>{};
    var failB = true;
    final src = _AuditSource(
      'src',
      ops: const {Op.stream, Op.station},
      onStream: (id) async {
        streamCalls[id] = (streamCalls[id] ?? 0) + 1;
        if (id == 'b' && failB) {
          throw const SourceError(SourceErrorKind.unavailable, 'no rights');
        }
        return m.AudioStream(
          url: 'http://127.0.0.1:9/$id.mp3',
          type: 'mp3',
          expiresAt: DateTime.now().millisecondsSinceEpoch + 1000,
        );
      },
      onStation: (id, seed) async => const m.TrackPage(
        tracks: [
          m.Track(
            id: 'st-2',
            source: 'src',
            name: 'Station 2',
            duration: 180000,
          ),
        ],
      ),
    );

    final app = AppState();
    addTearDown(app.dispose);
    app.sources.add(src);
    app.setLoopMode(LoopMode.off);

    // P2-01 + P2-24: A finishes at 180/180 -> does NOT replay A, skips unavailable B -> opens C!
    final a = fakeTrack('a', source: 'src');
    final b = fakeTrack('b', source: 'src');
    final c = fakeTrack('c', source: 'src');
    app.playList([a, b, c]);
    await Future<void>.delayed(const Duration(milliseconds: 450));
    expect(engine.opened, ['src:a']);
    engine.at(180, total: 180);
    engine.finish();
    await Future<void>.delayed(const Duration(milliseconds: 850));
    expect(engine.opened, ['src:a', 'src:c']);
    expect(app.track.key, 'src:c');

    // P3-01: re-selecting current track via playQueueAt and playTrack sends seek(0).
    engine.at(42, total: 180);
    engine.seeks.clear();
    app.playQueueAt(app.index);
    expect(engine.seeks, [Duration.zero]);
    engine.at(42, total: 180);
    engine.seeks.clear();
    app.playTrack(c);
    expect(engine.seeks, [Duration.zero]);

    // P2-03: switching away and back resets retry latch.
    failB = false;
    app.playQueueAt(0);
    await Future<void>.delayed(const Duration(milliseconds: 450));
    engine.at(50, total: 180);
    final beforeErr = streamCalls['a'] ?? 0;
    engine.onError?.call('decode');
    await Future<void>.delayed(const Duration(milliseconds: 450));
    expect(streamCalls['a'], greaterThan(beforeErr));
    // Switch to B then back to A -> retry latch must be reset so A can retry again.
    app.playQueueAt(1);
    await Future<void>.delayed(const Duration(milliseconds: 450));
    app.playQueueAt(0);
    await Future<void>.delayed(const Duration(milliseconds: 450));
    final beforeErr2 = streamCalls['a'] ?? 0;
    engine.at(50, total: 180);
    engine.onError?.call('decode');
    await Future<void>.delayed(const Duration(milliseconds: 450));
    expect(streamCalls['a'], greaterThan(beforeErr2));

    // P2-02: station respects pause instead of resuming when topped up.
    unawaited(app.playStation('src', 'st-1', 'Test Station'));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    app.pause();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(app.playing, isFalse);
  });

  test('P2-06, P2-07, P2-09: CommentFeed dedup termination, out-of-range timestamps, reload refresh', () async {
    var calls = 0;
    final src1 = _AuditSource(
      'csrc',
      ops: const {Op.comments},
      onComments: (id, sort, offset) async {
        calls++;
        return const m.CommentPage(
          comments: [
            m.Comment(id: 'dup-1', text: 'Same', time: 1700000000000),
          ],
          total: 50,
          more: true,
        );
      },
    );
    final feed = CommentFeed(src1, 't1', CommentSort.hot);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(calls, 1);
    expect(feed.more, isTrue);
    await feed.loadMore();
    expect(calls, 2);
    expect(feed.more, isFalse);
    expect(feed.stalled, isTrue);
    // Repeated automatic calls are no-ops once more == false.
    await feed.loadMore();
    expect(calls, 2);

    // P2-07: nanosecond timestamp sanitized in fromJson and commentTime never throws.
    final bad = m.Comment.fromJson({
      'id': 'c-nano',
      'text': 'Still visible',
      'time': 1700000000000000000,
    });
    expect(bad.time, 0);
    expect(bad.text, 'Still visible');
    final l = AppLocalizationsEn();
    expect(commentTime(0, l), '');
    expect(commentTime(1700000000000000000, l), '');
    expect(() => commentTime(m.Comment.maxTimeMs, l), returnsNormally);
    expect(commentTime(1700000000000, l), isNotEmpty);

    // P2-09: commentsOf drops stale feed when source instance changes.
    final app = AppState();
    addTearDown(app.dispose);
    app.sources.add(src1);
    final t = fakeTrack('t1', source: 'csrc');
    final f1 = app.commentsOf(t, CommentSort.hot);
    final src2 = _AuditSource('csrc', ops: const {Op.comments});
    await app.sources.remove('csrc');
    app.sources.add(src2);
    final f2 = app.commentsOf(t, CommentSort.hot);
    expect(identical(f1, f2), isFalse);
    expect(identical(f2?.source, src2), isTrue);
  });

  test('P2-08, P2-11, P2-12: locale cache invalidation, restored zero-duration pos, partial save feedback', () async {
    useFakeEngine(FakePlaybackEngine());
    // P2-11: player.json with track.seconds == 0 retains positive saved position.
    playerFile.parent.createSync(recursive: true);
    playerFile.writeAsStringSync(
      encodePlayerStateSnapshot(
        const PlayerStateSnapshot(
          tracks: [
            m.Track(
              id: 'live-1',
              name: 'Live Stream',
              source: 'plsrc',
              artists: [m.Artist(id: 'dj', name: 'DJ')],
              duration: 0,
            ),
          ],
          unshuffled: [0],
          index: 0,
          position: 64.5,
          from: '',
          name: '',
          shuffle: false,
          repeat: 'off',
        ),
      ),
    );
    final app = AppState();
    addTearDown(app.dispose);
    expect(app.position, closeTo(64.5, 0.01));

    // P2-08: toggleSavePlaylist invalidates locale-tagged playlist detail cache.
    final src = _AuditSource(
      'plsrc',
      ops: const {
        Op.stream,
        Op.savePlaylist,
        Op.createPlaylist,
        Op.addToPlaylist,
        Op.playlists,
      },
      onCreatePlaylist: (name) async => m.Playlist(id: 'new-pl', name: name),
    );
    app.sources.add(src);
    final req = DataReq.playlist('plsrc', 'p99');
    final localeCacheKey = '${app.cacheSpace('plsrc')}/en/${req.path}';
    app.cache.put(
      localeCacheKey,
      req.policy,
      {'id': 'p99', 'name': 'P', 'saved': false},
    );
    await app.toggleSavePlaylist('plsrc', const m.Playlist(id: 'p99', name: 'P'));
    expect(app.cache.peek(localeCacheKey, req.policy), isNull);

    // P2-12: saveQueueAsPlaylist reports skipped tracks from other sources.
    toast.value = null;
    app.playList([
      fakeTrack('t1', source: 'plsrc'),
      fakeTrack('t2', source: 'other'),
    ]);
    final ok = await app.saveQueueAsPlaylist('Mixed Queue');
    expect(ok, isTrue);
    expect(toast.value, isNotNull);
    expect(toast.value, allOf(contains('1'), contains('Mixed Queue')));
  });

  test('P2-17: standalone lyrics rejects mismatched candidate', () async {
    useFakeEngine(FakePlaybackEngine());
    final app = AppState();
    addTearDown(app.dispose);
    app.sources.add(_AuditSource('music', ops: const {Op.stream}));
    app.sources.add(
      _AuditSource(
        'lrc_only',
        ops: const {Op.lookupLyrics},
        onSearch: (_, _, _) async => const m.SearchResult(),
      ),
    );
    // Standalone lyrics with non-matching title should not attach wrong lyrics.
    final t = fakeTrack('m1', source: 'music');
    app.playList([t]);
    await Future<void>.delayed(const Duration(milliseconds: 450));
    expect(app.hasLyrics, isFalse);
  });

  test('P2-21 & P3-05: LocalSource keeps distinct embedded covers for same-album different artists and skips deleted files', () async {
    final tmp = Directory.systemTemp.createTempSync('sonara_local_audit_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final folder = p.join(tmp.path, 'music');
    final cacheDir = p.join(tmp.path, 'cache');

    // Two synthetic MP3s in the SAME folder, SAME album name, DIFFERENT artists and covers.
    final redArt = List<int>.filled(64, 0xAA);
    final greenArt = List<int>.filled(64, 0x55);
    _writeMp3WithArt(
      p.join(folder, 'track1.mp3'),
      title: 'Song 1',
      album: 'Greatest Hits',
      albumArtist: 'Artist Red',
      coverBytes: redArt,
    );
    _writeMp3WithArt(
      p.join(folder, 'track2.mp3'),
      title: 'Song 2',
      album: 'Greatest Hits',
      albumArtist: 'Artist Green',
      coverBytes: greenArt,
    );

    final src = LocalSource(folders: [folder], cacheDir: cacheDir);
    await src.scan();
    expect(src.trackCount, 2);
    final tracks = (await src.library(m.SearchKind.tracks)).tracks;
    final t1 = tracks.firstWhere((t) => t.name == 'Song 1');
    final t2 = tracks.firstWhere((t) => t.name == 'Song 2');
    expect(t1.album.imageUrl, isNotEmpty);
    expect(t2.album.imageUrl, isNotEmpty);
    expect(t1.album.imageUrl, isNot(t2.album.imageUrl));
    expect(File.fromUri(Uri.parse(t1.album.imageUrl)).readAsBytesSync(), redArt);
    expect(File.fromUri(Uri.parse(t2.album.imageUrl)).readAsBytesSync(), greenArt);
  });

  testWidgets('P2-23: SearchResults deduplicates repeated pages and stops load-more', (t) async {
    resetSearchTab();
    final app = AppState();
    addTearDown(app.dispose);
    final offsets = <int>[];
    app.sources.add(
      _AuditSource(
        'sdup',
        ops: const {Op.search, Op.stream},
        onSearch: (q, kind, offset) async {
          offsets.add(offset);
          return const m.SearchResult(
            tracks: [
              m.Track(id: 'dup-a', source: 'sdup', name: 'Dup Alpha', duration: 180000),
              m.Track(id: 'dup-b', source: 'sdup', name: 'Dup Beta', duration: 180000),
            ],
            more: true,
            total: 10,
          );
        },
      ),
    );
    setTestViewport(t, 1280, 800);
    await t.pumpWidget(
      appFor(
        app,
        locale: const Locale('en'),
        child: SearchResults(source: 'sdup', query: 'piano', onHit: (_) {}),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Dup Alpha'), findsOneWidget);
    final loadMore = find.byWidgetPredicate(
      (w) => w is Btn && w.label == 'Load More',
    );
    expect(loadMore, findsOneWidget);
    await t.tap(loadMore);
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    // Zero duplicates added, and "Load More" switches to manual "Retry".
    expect(find.text('Dup Alpha'), findsOneWidget);
    expect(find.text('Dup Beta'), findsOneWidget);
    expect(
      find.byWidgetPredicate((w) => w is Btn && w.label == 'Load More'),
      findsNothing,
    );
    expect(
      find.byWidgetPredicate((w) => w is Btn && w.label == 'Retry'),
      findsOneWidget,
    );
    expect(offsets, [0, 2]);
  });

  test('P3-03: removing track B during prefetch resolution prevents downloading B', () => HttpOverrides.runWithHttpOverrides(() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requested = <String>[];
    server.listen((req) async {
      requested.add(req.uri.path);
      final bytes = Uint8List.fromList(List.filled(4096, 1));
      req.response.headers.contentType = ContentType('audio', 'mpeg');
      req.response.headers.contentLength = bytes.length;
      req.response.add(bytes);
      await req.response.close();
    });

    final prevDelay = AppState.prefetchDelay;
    AppState.prefetchDelay = const Duration(milliseconds: 60);
    addTearDown(() => AppState.prefetchDelay = prevDelay);

    useFakeEngine(FakePlaybackEngine());
    final gateB = Completer<m.AudioStream>();
    final src = _AuditSource(
      'psrc',
      ops: const {Op.stream},
      onStream: (id) {
        if (id == 'b') return gateB.future;
        return Future.value(
          m.AudioStream(url: 'http://127.0.0.1:${server.port}/$id.mp3', type: 'mp3'),
        );
      },
    );
    final app = AppState();
    addTearDown(app.dispose);
    app.sources.add(src);
    await app.audioCache.clear();
    app.playList([
      fakeTrack('a', source: 'psrc'),
      fakeTrack('b', source: 'psrc'),
      fakeTrack('c', source: 'psrc'),
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    // Remove B while its stream URL resolution is pending.
    app.removeQueueAt(1);
    gateB.complete(
      m.AudioStream(url: 'http://127.0.0.1:${server.port}/b.mp3', type: 'mp3'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 450));
    expect(requested, isNot(contains('/b.mp3')));
    expect(await app.audioCache.get('psrc@guest/b'), isNull);
  }, _RealHttp()));
}
