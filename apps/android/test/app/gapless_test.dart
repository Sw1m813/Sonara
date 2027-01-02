import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/cache/requests.dart';
import 'package:sonara/data.dart';
import 'package:sonara/log.dart';
import 'package:sonara/mcp/config.dart';
import 'package:sonara/mcp/resources.dart';
import 'package:sonara/mcp/tool_registry.dart';
import 'package:sonara/mcp/tools_core.dart';
import 'package:sonara/music/eq.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/music/player.dart';
import 'package:sonara/music/replay_gain.dart';
import 'package:sonara/music/source.dart';
import 'package:sonara/state.dart';

import '../music/local_source_test.dart' show wav;

class _CountingQueue extends UnmodifiableListView<Track> {
  _CountingQueue(super.source);
  int reads = 0;

  @override
  Track operator [](int index) {
    reads++;
    return super[index];
  }
}

/// Fake local source: every track is a file:// URL.
class _Local extends Source {
  @override
  final m.SourceInfo info = const m.SourceInfo(id: 'local', name: 'local');

  @override
  final Set<String> ops = {Op.stream};

  final listens = <String>[];
  final sidecars = <String, m.Lyrics>{};
  Completer<void>? resolving;

  @override
  Future<m.Lyrics> lyrics(String id) async => sidecars[id] ?? const m.Lyrics();

  @override
  Future<void> played(m.Track track) async => listens.add(track.id);

  @override
  Future<m.AudioStream> stream(String id, {String quality = 'high'}) async {
    if (resolving != null) await resolving!.future;
    return m.AudioStream(url: 'file:///music/$id.flac', type: 'flac', gain: -5);
  }
}

class _Catalog extends _Local {
  @override
  m.SourceInfo get info => const m.SourceInfo(id: 'catalog', name: 'catalog');
}

class _Provider extends Source {
  @override
  final m.SourceInfo info = const m.SourceInfo(
    id: 'provider',
    name: 'provider',
  );
  @override
  final Set<String> ops = {Op.lookupLyrics};
  final requested = Completer<String>();
  final reply = Completer<m.Lyrics>();

  @override
  Future<m.Lyrics?> lookupLyrics({
    required String title,
    required List<String> artists,
    String album = '',
    int durationMs = 0,
  }) {
    if (!requested.isCompleted) requested.complete(title);
    return reply.future;
  }
}

/// Fake engine: records opened / queued tracks; [finish] simulates the current track ending.
class _Engine implements PlaybackEngine {
  final opened = <String>[];
  final openedRg = <String>[];
  String? current;
  @override
  String? queuedKey;
  String queuedRg = '';
  double fade = 1;
  EqSettings eq = const EqSettings();
  Duration durationOnOpen = Duration.zero;
  Duration? loadedDuration;
  Duration? startedAt;
  Duration? sought;
  bool failSeek = false;
  final firstOpen = Completer<void>();
  Completer<void>? opening;

  @override
  Duration duration = Duration.zero;

  @override
  Future<Duration> readDuration() async => loadedDuration ?? duration;

  @override
  void Function(Duration)? onPosition, onDuration;
  @override
  void Function(bool)? onPlaying;
  @override
  void Function()? onCompleted;
  @override
  void Function(String)? onError;
  @override
  void Function(String key)? onAdvanced;

  /// The current track ends: move on to the queued one, otherwise everything finished.
  void finish() {
    final q = queuedKey;
    if (q == null) return onCompleted!();
    queuedKey = null;
    current = q;
    onAdvanced!(q);
  }

  /// Reports duration and position (seconds).
  void at(double pos, {double total = 180}) {
    duration = Duration(milliseconds: (total * 1000).round());
    onDuration!(duration);
    onPosition!(Duration(milliseconds: (pos * 1000).round()));
  }

  @override
  Future<void> open(
    m.AudioStream s, {
    required String key,
    bool play = true,
    Duration? start,
    String rg = 'no',
    double gainDb = 0,
  }) async {
    opened.add(key);
    openedRg.add(rg);
    startedAt = start;
    current = key;
    queuedKey = null;
    duration = durationOnOpen;
    onDuration?.call(duration);
    if (!firstOpen.isCompleted) firstOpen.complete();
    if (opening != null) await opening!.future;
  }

  @override
  Future<void> queueNext(
    m.AudioStream s, {
    required String key,
    String rg = 'no',
    double gainDb = 0,
  }) async {
    queuedKey = key;
    queuedRg = rg;
  }

  @override
  Future<void> dropQueued() async => queuedKey = null;
  @override
  Future<void> setReplayGain(String rg, double gainDb) async {}
  @override
  Future<void> setEq(EqSettings s) async => eq = s;
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> seek(Duration d) async {
    sought = d;
    if (failSeek) throw StateError('private seek failure');
  }

  @override
  Future<void> setVolume(double v) async {}
  @override
  Future<void> setFade(double f) async {
    fadeCalls++;
    fade = f;
  }

  int fadeCalls = 0;

  @override
  Future<void> stop() async {
    current = null;
    queuedKey = null;
  }

  @override
  Future<void> dispose() async {}
}

Track _t(String id, {int duration = 180000}) => Track.of(
  m.Track(id: id, name: 'Song $id', source: 'local', duration: duration),
);

String _key(String id) => _t(id).key;

Future<void> _tick() => Future<void>.delayed(const Duration(milliseconds: 30));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppState app;
  late _Engine engine;
  setUp(() async {
    engine = _Engine();
    AppState.engineFactory = () => engine;
    app = AppState();
    app.clearQueue();
    if (app.shuffle) app.toggleShuffle();
    app.setLoopMode(LoopMode.all);
    app.setGainMode(GainMode.off);
    app.setSleepTimer(null);
    app.sources.add(_Local());
  });
  tearDown(() async {
    await _tick();
    app.dispose();
    AppState.engineFactory = AudioEngine.new;
  });

  Future<void> start(List<String> ids, {String from = ''}) async {
    app.playList([for (final i in ids) _t(i)], from: from);
    await _tick();
    expect(engine.current, _key(ids.first));
  }

  Future<void> waitForLyrics() async {
    if (!app.lyricsLoading) return;
    final ready = Completer<void>();
    void onUpdate() {
      if (!app.lyricsLoading && !ready.isCompleted) ready.complete();
    }

    app.addListener(onUpdate);
    try {
      await ready.future.timeout(const Duration(seconds: 5));
    } finally {
      app.removeListener(onUpdate);
    }
  }

  test(
    'position events read the next song without walking the queue',
    () async {
      await start(['a', 'b']);
      final original = app.queue;
      final counted = _CountingQueue([
        ...original,
        ...List.filled(5000, _t('tail')),
      ]);
      app.queue = counted;
      try {
        for (var i = 1; i <= 10; i++) {
          engine.at(i / 10);
        }
        expect(counted.reads, lessThan(200));
      } finally {
        app.queue = original;
      }
    },
  );

  test(
    'position sampling keeps exact 100 ms steps and immediate rewinds',
    () async {
      await start(['sampling']);
      final sent = <int>[];
      app.pos.addListener(() => sent.add((app.position * 1000).round()));
      for (var ms = 0; ms <= 1000; ms += 25) {
        engine.onPosition!(Duration(milliseconds: ms));
      }
      expect(sent, [100, 200, 300, 400, 500, 600, 700, 800, 900, 1000]);
      engine.onPosition!(const Duration(milliseconds: 990));
      expect(sent.last, 990);
    },
  );

  test(
    'only native lyric samples bypass throttling at line boundaries',
    () async {
      final local = app.sources['local'] as _Local;
      local.ops.add(Op.lyrics);
      local.sidecars['quick'] = const m.Lyrics(
        lines: [
          m.LyricLine(
            start: 40,
            text: '灯',
            words: [m.LyricWord(start: 40, end: 90, text: '灯')],
          ),
          m.LyricLine(start: 90, text: '闪'),
          m.LyricLine(start: 120),
          m.LyricLine(start: 155, text: '再见'),
        ],
      );
      await start(['quick']);
      await waitForLyrics();
      app.setLyricOffset(10);
      final sent = <(int, int)>[];
      app.pos.addListener(() {
        sent.add(((app.position * 1000).round(), app.lyricIndex));
      });
      void sample(int ms) => engine.onPosition!(Duration(milliseconds: ms));
      sample(0);
      sample(30);
      expect(sent, isEmpty);
      app.onLyricClockReady = () {};
      for (var ms = 0; ms <= 250; ms += 5) {
        sample(ms);
      }
      expect(sent, [(30, 0), (80, 1), (110, -1), (145, 2), (245, 2)]);
      app.resetLyricOffset();
    },
  );

  test(
    'desktop lyrics hold the previous line only on the current track',
    () async {
      final local = app.sources['local'] as _Local;
      local.ops.add(Op.lyrics);
      local.sidecars['interlude'] = const m.Lyrics(
        lines: [
          m.LyricLine(
            start: 1000,
            text: '灯',
            translation: 'Light',
            words: [m.LyricWord(start: 1000, end: 2000, text: '灯')],
          ),
          m.LyricLine(start: 2000),
          m.LyricLine(start: 3000),
          m.LyricLine(start: 4000, text: '风'),
          m.LyricLine(start: 6000),
        ],
      );
      await start(['interlude']);
      await waitForLyrics();
      final overlay = app.desktopLyrics;
      const empty = (primary: '', translation: '');
      const first = (primary: '灯', translation: 'Light');
      expect(overlay.currentLyric, empty);
      engine.at(1);
      expect(overlay.currentLyric, first);
      engine.at(2);
      expect(app.lyricIndex, -1);
      expect(overlay.currentLyric, first);
      engine.at(4);
      expect(overlay.currentLyric, (primary: '风', translation: ''));
      app.seekTo(3.5);
      expect(overlay.currentLyric, first);
      overlay.showTranslation = false;
      expect(overlay.currentLyric, (primary: '灯', translation: ''));
      app.seekTo(0);
      expect(overlay.currentLyric, empty);
      app.seekTo(7);
      expect(overlay.currentLyric, (primary: '风', translation: ''));
      await start(['instrumental']);
      await waitForLyrics();
      engine.at(7);
      expect(overlay.currentLyric, empty);
    },
  );

  test(
    'opening a track preserves the latest released seek during another drag',
    () async {
      final opening = engine.opening = Completer<void>();
      await start(['a']);
      app.seekTo(18);
      app.scrub(0.5);
      app.seekTo(90.25);
      app.scrub(0.75);
      expect(engine.sought, isNull);
      opening.complete();
      await _tick();

      expect(engine.sought, const Duration(milliseconds: 90250));
      expect(app.position, 135);
      app.cancelScrub();
      expect(app.position, 90.25);
      engine.at(91);
      expect(app.position, 91);
    },
  );

  test('online playback honors a paused seek during open', () async {
    app.sources.add(_Catalog());
    final opening = engine.opening = Completer<void>();
    final song = Track.of(
      const m.Track(
        id: 'stream',
        name: 'Test',
        source: 'catalog',
        duration: 180000,
      ),
    );
    app.playList([song]);
    await engine.firstOpen.future.timeout(const Duration(seconds: 3));
    app.pause();
    app.seekTo(36);
    opening.complete();
    expect(await app.waitForTrackOpened(song.key), isTrue);
    expect(app.playing, isFalse);
    expect(engine.sought, const Duration(seconds: 36));
    expect(engine.opened, [song.key]);
  });

  test('opening a track never starts at an uncommitted preview', () async {
    final local = app.sources['local'] as _Local;
    final resolving = local.resolving = Completer<void>();
    app.playList([_t('a')]);
    await _tick();
    expect(engine.opened, isEmpty);
    app.scrub(0.5);
    resolving.complete();
    await _tick();

    expect(engine.current, _key('a'));
    expect(engine.startedAt ?? Duration.zero, Duration.zero);
    expect(engine.sought, isNull);
    expect(app.position, 90);
    app.cancelScrub();
    expect(app.position, 0);
  });

  test(
    'opening a track drops its pending seek when the track changes',
    () async {
      final opening = engine.opening = Completer<void>();
      await start(['a', 'b']);
      app.seekTo(90);
      app.next();
      opening.complete();
      await _tick();

      expect(engine.current, _key('b'));
      expect(engine.startedAt ?? Duration.zero, Duration.zero);
      expect(engine.sought, isNull);
      expect(app.position, 0);
    },
  );

  test(
    'seek logs report a confirmed sample without title or error data',
    () async {
      final dir = Directory.systemTemp.createTempSync('sonara_seek_');
      addTearDown(() {
        AppLog.close();
        dir.deleteSync(recursive: true);
      });
      AppLog.init(dir.path);
      final opening = engine.opening = Completer<void>();
      await start(['private-song']);
      app.seekTo(21);
      opening.complete();
      await _tick();
      engine.at(21);
      engine.at(22);
      engine.failSeek = true;
      app.seekTo(36);
      await _tick();
      engine.at(23);
      expect(app.position, 23);
      engine.onError!('private error https://example.invalid/?token=my-secret');
      final text = File(AppLog.path!).readAsStringSync();
      expect(text, contains('track not ready'));
      expect(text, contains('Playback seek 21000 ms (local, playing)'));
      expect(text, contains('Playback position 21000 ms'));
      expect(text, isNot(contains('Playback position 22000 ms')));
      expect(text, contains('Playback seek failed'));
      expect(text, contains('Playback error'));
      for (final secret in [
        'private-song',
        'private error',
        'private seek failure',
        'my-secret',
      ]) {
        expect(text, isNot(contains(secret)));
      }
    },
  );

  test('native lyric clock waits for real samples on open and seek', () async {
    var samePositionSamples = 0;
    app.onLyricClockReady = () => samePositionSamples++;
    final opening = engine.opening = Completer<void>();
    await start(['clock']);
    expect(app.playing, isTrue);
    engine.at(2);
    expect(app.position, 0);
    expect(app.lyricClockRunning, isFalse);
    opening.complete();
    await _tick();
    expect(app.lyricClockRunning, isFalse);
    engine.at(0);
    expect(app.lyricClockRunning, isTrue);
    expect(samePositionSamples, 1);
    engine.at(0);
    expect(samePositionSamples, 1);

    engine.at(64);
    app.scrub(0.25);
    engine.at(65);
    expect(app.position, 45);
    expect(app.lyricClockRunning, isFalse);
    app.cancelScrub();
    expect(app.position, 64);
    expect(app.lyricClockRunning, isTrue);
    expect(engine.sought, isNull);
    app.scrub(0.1);
    app.seek(0.1);
    engine.at(65);
    expect(app.position, 18);
    expect(app.lyricClockRunning, isFalse);
    await _tick();
    expect(app.lyricClockRunning, isFalse);
    engine.at(18.025);
    expect(app.position, 18.025);
    expect(app.lyricClockRunning, isTrue);
    app.pause();
    expect(app.lyricClockRunning, isFalse);
    app.scrub(0.5);
    app.clearQueue();
    app.cancelScrub();
    expect(app.position, 0);
  });

  test(
    'gapless playback uses a provider for cached empty local lyrics',
    () async {
      final local = app.sources['local'] as _Local;
      local.ops.add(Op.lyrics);
      local.sidecars['a'] = const m.Lyrics(lrc: '[00:00.00]Sidecar');
      final provider = _Provider();
      app.sources.add(provider);
      app.setLyricsSourceId(provider.id);
      await app.getData(DataReq.lyrics('local', 'a'));
      await app.getData(DataReq.lyrics('local', 'b'));
      await start(['a', 'b']);
      expect(app.lyricLines.single.text, 'Sidecar');
      expect(provider.requested.isCompleted, isFalse);
      engine.at(160);
      await _tick();
      expect(engine.queuedKey, _key('b'));
      engine.finish();
      await _tick();
      expect(app.lyricClockRunning, isFalse);
      engine.at(0);
      expect(app.lyricClockRunning, isTrue);
      expect(provider.requested.isCompleted, isTrue);
      expect(await provider.requested.future, 'Song b');
      provider.reply.complete(const m.Lyrics(lrc: '[00:00.00]Provider'));
      await waitForLyrics();
      expect(app.lyricLines.single.text, 'Provider');
      app.setLyricsSourceId('');
    },
  );

  test(
    'cached default defeats a late reply only after switching back',
    () async {
      final catalog = _Catalog();
      catalog.ops.add(Op.lyrics);
      catalog.sidecars['a'] = const m.Lyrics(lrc: '[00:00.00]Catalog');
      final provider = _Provider();
      app.sources.add(catalog);
      app.sources.add(provider);
      await app.getData(DataReq.lyrics(catalog.id, 'a'));
      app.setLyricsSourceId(provider.id);
      app.playList([
        Track.of(
          const m.Track(
            id: 'a',
            name: 'Test',
            source: 'catalog',
            duration: 180000,
          ),
        ),
      ]);
      expect(
        await provider.requested.future.timeout(const Duration(seconds: 3)),
        'Test',
      );
      expect(app.lyricLines, isEmpty);
      app.setLyricsSourceId('');
      expect(app.lyricLines.single.text, 'Catalog');
      provider.reply.complete(const m.Lyrics(lrc: '[00:00.00]Late'));
      await _tick();
      expect(app.lyricLines.single.text, 'Catalog');
    },
  );

  test(
    'late LRC files, manual overrides and same-name tracks stay separate',
    () async {
      final music = await Directory.systemTemp.createTemp('sonara_lrc_');
      addTearDown(() => music.delete(recursive: true));
      final folder = Directory(p.join(music.path, 'Other'))..createSync();
      final first = wav(p.join(music.path, 'Song.v2.wav'), ms: 180000);
      final second = wav(p.join(folder.path, 'Song.v2.wav'));
      final sidecar = File(p.join(music.path, 'Song.v2.LRC'));
      await app.sources.remove('local');
      app.musicFolders = [music.path];
      expect(await app.loadLibrary(), isTrue);
      app.playTrack(_t(first.path));
      await _tick();
      await waitForLyrics();
      expect(app.lyricLines, isEmpty);
      engine.at(30);
      sidecar.writeAsStringSync('[00:02.30]Sidecar');
      File(p.join(music.path, 'Song.v2.trans.lrc'))
          .writeAsStringSync('[00:02.30]Translation');
      // No audio data has changed, so the incremental scan keeps its source.
      final source = app.local;
      expect(await app.loadLibrary(), isTrue);
      expect(app.local, same(source));
      await waitForLyrics();
      expect(app.lyricLines.single.text, 'Sidecar');
      expect(app.lyricLines.single.trans, 'Translation');
      final key = app.lyricImportKey!;
      await app.importCurrentLrc(key, '[00:00.00]Manual'.codeUnits);
      expect(app.hasImportedLyrics, isTrue);
      await expectLater(
        app.importCurrentLrc(key, 'invalid'.codeUnits),
        throwsFormatException,
      );
      sidecar.writeAsStringSync('[00:02.30]Updated');
      await app.loadLibrary();
      expect(app.lyricLines.single.text, 'Manual');
      expect(app.position, 30);
      expect(app.playing, isTrue);
      expect(engine.opened, [_key(first.path)]);
      app.playTrack(_t(second.path));
      await _tick();
      await waitForLyrics();
      expect(app.hasImportedLyrics, isFalse);
      expect(app.lyricLines, isEmpty);
      await expectLater(
        app.importCurrentLrc(key, '[00:01]Stale'.codeUnits),
        throwsStateError,
      );
      app.playTrack(_t(first.path));
      await _tick();
      await waitForLyrics();
      expect(app.lyricLines.single.text, 'Manual');
      await app.removeCurrentLrc(key);
      expect(app.hasImportedLyrics, isFalse);
      expect(app.lyricLines.single.text, 'Updated');
      expect(sidecar.readAsStringSync(), '[00:02.30]Updated');
    },
  );

  test(
    'a late online provider cannot replace an explicit LRC import',
    () async {
      final catalog = _Catalog();
      final provider = _Provider();
      app.sources.add(catalog);
      app.sources.add(provider);
      app.setLyricsSourceId(provider.id);
      app.playList([
        Track.of(
          const m.Track(
            id: 'online',
            name: 'Test',
            source: 'catalog',
            duration: 180000,
          ),
        ),
      ]);
      await provider.requested.future.timeout(const Duration(seconds: 3));
      final key = app.lyricImportKey!;
      await app.importCurrentLrc(key, '[00:00.00]Manual'.codeUnits);
      provider.reply.complete(const m.Lyrics(lrc: '[00:00.00]Provider'));
      await _tick();
      expect(app.lyricLines.single.text, 'Manual');
      await app.reloadLyrics();
      expect(app.lyricLines.single.text, 'Manual');
      await app.removeCurrentLrc(key);
      expect(app.lyricLines.single.text, 'Provider');
      app.setLyricsSourceId('');
    },
  );

  test('rescan refreshes cached and currently playing local lyrics', () async {
    final music = await Directory.systemTemp.createTemp('ypm_rescan_');
    addTearDown(() => music.delete(recursive: true));
    final first = wav(p.join(music.path, 'First.wav'), ms: 180000);
    final second = wav(p.join(music.path, 'Second.wav'), ms: 180000);
    final firstLyrics = File(p.join(music.path, 'First.lrc'))
      ..writeAsStringSync('[00:00.00]First before');
    final secondLyrics = File(p.join(music.path, 'Second.lrc'))
      ..writeAsStringSync('[00:00.00]Second before');

    await app.sources.remove('local');
    app.musicFolders = [music.path];
    expect(await app.loadLibrary(), isTrue);
    app.playList([_t(first.path), _t(second.path)]);
    await _tick();
    await waitForLyrics();
    engine.at(30);
    expect(app.lyricLines.single.text, 'First before');
    final secondRequest = DataReq.lyrics('local', second.path);
    expect((await app.getData(secondRequest)).lrc, '[00:00.00]Second before');

    firstLyrics.writeAsStringSync('[00:00.00]First after');
    secondLyrics.writeAsStringSync('[00:00.00]Second after');
    await app.rescanLibrary();

    await waitForLyrics();
    expect(app.lyricLines.single.text, 'First after');
    expect(app.track.key, _key(first.path));
    expect(app.playing, isTrue);
    expect(app.position, 30);
    expect(engine.opened, [_key(first.path)]);
    expect((await app.getData(secondRequest)).lrc, '[00:00.00]Second after');
  });

  test(
    'rescan keeps current lyrics if their folder could not be scanned',
    () async {
      final music = await Directory.systemTemp.createTemp('ypm_rescan_');
      addTearDown(() async {
        await Process.run('chmod', ['700', music.path]);
        await music.delete(recursive: true);
      });
      final song = wav(p.join(music.path, 'Song.wav'));
      final lyrics = File(p.join(music.path, 'Song.lrc'))
        ..writeAsStringSync('[00:00.00]Before');

      await app.sources.remove('local');
      app.musicFolders = [music.path];
      expect(await app.loadLibrary(), isTrue);
      app.playTrack(_t(song.path));
      await _tick();
      await waitForLyrics();
      expect(app.lyricLines.single.text, 'Before');

      lyrics.writeAsStringSync('[00:00.00]After');
      // Allow reading a known file path, but not listing the folder.
      expect((await Process.run('chmod', ['111', music.path])).exitCode, 0);
      await app.rescanLibrary();
      expect(app.unreadableFolders, [music.path]);
      expect(app.lyricLines.single.text, 'Before');
    },
    skip: Platform.isWindows ? 'needs POSIX permissions' : null,
  );

  test(
    'duration reported during open enables seeking without track metadata',
    () async {
      final track = _t('raw-aac', duration: 0);
      engine.durationOnOpen = const Duration(seconds: 30);
      app.playList([track]);
      await _tick();

      expect(nowPlayingSnapshot(app)['duration'], 30);
      expect(app.track.ref!.duration, 0);
      engine.onPosition!(const Duration(seconds: 6));
      expect(app.progress, closeTo(0.2, 1e-9));
      app.scrub(0.5);
      expect(app.position, 15);
      app.seek(0.5);
      expect(engine.sought, const Duration(seconds: 15));

      final tools = buildCoreTools();
      await tools
          .singleWhere((tool) => tool.name == 'control_playback')
          .handler(
            {'action': 'seek', 'value': 12},
            McpCallContext(
              app: app,
              config: const McpConfig(),
              session: McpSession('test'),
              registry: McpToolRegistry(tools),
            ),
          );
      expect(engine.sought, const Duration(seconds: 12));

      engine.durationOnOpen = Duration.zero;
      app.playList([_t('unknown', duration: 0)]);
      expect(nowPlayingSnapshot(app)['duration'], 0);
      await _tick();
      expect(nowPlayingSnapshot(app)['duration'], 0);

      engine.durationOnOpen = const Duration(seconds: 31);
      app.playList([_t('wav', duration: 30000)]);
      await _tick();
      expect(nowPlayingSnapshot(app)['duration'], 30);
    },
  );

  test('playing the album again restarts the loaded song and listen', () async {
    final local = app.sources['local'] as _Local;
    final album = app.putAlbum(
      'local',
      const m.AlbumPage(
        album: m.Album(id: 'album', name: 'Album'),
        tracks: [
          m.Track(id: 'a', name: 'Song a', source: 'local', duration: 180000),
          m.Track(id: 'b', name: 'Song b', source: 'local', duration: 180000),
        ],
      ),
    );
    app.playAlbum(album, shuffled: false);
    await _tick();
    for (var second = 0; second <= 90; second++) {
      engine.at(second.toDouble());
    }
    expect(local.listens, ['a']);
    expect(app.position, 90);

    app.playAlbum(album, shuffled: false);

    expect(app.index, 0);
    expect(app.playing, isTrue);
    expect(app.position, 0);
    expect(engine.sought, Duration.zero);
    expect(engine.opened, [_key('a')]);
    await _tick();
    for (var second = 0; second < 90; second++) {
      engine.at(second.toDouble());
    }
    expect(local.listens, ['a']);
    engine.at(90);
    expect(local.listens, ['a', 'a']);
  });

  test('selecting a queued copy restarts the loaded song', () async {
    await start(['a', 'b', 'a']);
    engine.at(20);
    expect(app.index, 0);
    expect(app.position, 20);

    app.playQueueAt(2);

    expect(app.index, 2);
    expect(app.playing, isTrue);
    expect(app.position, 0);
    expect(engine.sought, Duration.zero);
    expect(engine.opened, [_key('a')]);
  });

  test('selecting a queued copy counts as a new listen', () async {
    final local = app.sources['local'] as _Local;
    await start(['a', 'b', 'a']);
    for (var second = 0; second <= 90; second++) {
      engine.at(second.toDouble());
    }
    expect(local.listens, ['a']);

    app.playQueueAt(2);
    await _tick();
    for (var second = 0; second < 90; second++) {
      engine.at(second.toDouble());
    }
    expect(local.listens, ['a']);
    engine.at(90);
    expect(local.listens, ['a', 'a']);
  });

  test('Next from pause restarts a queued copy of the loaded song', () async {
    await start(['a', 'b']);
    app.addNext(app.track);
    engine.at(20);
    app.pause();

    app.next();

    expect(app.index, 1);
    expect(app.playing, isTrue);
    expect(app.position, 0);
    expect(engine.sought, Duration.zero);
    expect(engine.opened, [_key('a')]);
  });

  test('Next opens a different song without seeking the old one', () async {
    await start(['a', 'b']);
    engine.at(20);
    app.pause();

    app.next();
    await _tick();

    expect(app.index, 1);
    expect(app.playing, isTrue);
    expect(app.position, 0);
    expect(engine.sought, isNull);
    expect(engine.opened, [_key('a'), _key('b')]);
  });

  test('removing the current entry restarts its queued copy', () async {
    await start(['a', 'b']);
    app.addNext(app.track);
    engine.at(20);
    app.pause();

    app.removeQueueAt(0);

    expect(app.index, 0);
    expect(app.track.key, _key('a'));
    expect(app.playing, isFalse);
    expect(app.position, 0);
    expect(engine.sought, Duration.zero);
    expect(engine.opened, [_key('a')]);
  });

  test('gapless checks read only the current and next queue entries', () async {
    await start(['a', 'b']);
    final original = app.queue;
    final visited = <int>{};
    app.queue = UnmodifiableListView(
      Iterable<Track>.generate(10000, (i) {
        visited.add(i);
        return original[i % original.length];
      }),
    );
    try {
      engine.onPosition!(const Duration(seconds: 160));
    } finally {
      app.queue = original;
    }
    expect(visited, unorderedEquals([0, 1]));
    await _tick();
    expect(engine.queuedKey, _key('b'));
  });

  test('快放完时才排下一首，接上后不重新打开', () async {
    await start(['a', 'b', 'c']);
    engine.at(100);
    await _tick();
    expect(engine.queuedKey, isNull); // 80 seconds left

    engine.at(160);
    await _tick();
    expect(engine.queuedKey, _key('b'));

    engine.finish();
    await _tick();
    expect(app.track.key, _key('b'));
    expect(app.index, 1);
    expect(app.position, 0);
    expect(app.playing, isTrue);
    expect(engine.opened, [_key('a')]); // not opened again
  });

  test('gapless refreshes duration when the stream emits no update', () async {
    app.playList([_t('a'), _t('b', duration: 0), _t('c', duration: 0)]);
    await _tick();
    engine.at(160);
    await _tick();
    expect(engine.queuedKey, _key('b'));

    engine.finish();
    engine.loadedDuration = const Duration(seconds: 180);
    engine.onPosition!(const Duration(seconds: 1));
    await _tick();
    expect(app.playbackDuration, 180);
    app.seekTo(12);
    expect(engine.sought, const Duration(seconds: 12));

    await _tick();
    engine.onPosition!(const Duration(seconds: 160));
    await _tick();
    expect(engine.queuedKey, _key('c'));
    engine.finish();
    engine.loadedDuration = Duration.zero;
    engine.onPosition!(const Duration(seconds: 1));
    await _tick();
    expect(app.playbackDuration, 0);
    expect(engine.opened, [_key('a')]);
  });

  test('排好以后插队：撤掉重排成新的下一首', () async {
    await start(['a', 'b', 'c']);
    engine.at(160);
    await _tick();
    expect(engine.queuedKey, _key('b'));

    app.addNext(_t('x'));
    engine.at(161);
    await _tick();
    expect(engine.queuedKey, _key('x'));

    engine.finish();
    await _tick();
    expect(app.track.key, _key('x'));
    expect(engine.opened, [_key('a')]);
  });

  test('删掉排好的下一首：撤掉，改排后面那首', () async {
    await start(['a', 'b', 'c']);
    engine.at(160);
    await _tick();
    app.removeQueueAt(1);
    engine.at(161);
    await _tick();
    engine.at(162);
    await _tick();
    expect(engine.queuedKey, _key('c'));
  });

  test('Next on the paused last track rewinds with repeat off', () async {
    app.setLoopMode(LoopMode.off);
    await start(['a']);
    engine.at(20);
    app.pause();
    expect(app.playing, isFalse);
    expect(app.position, 20);

    app.next();

    expect(app.index, 0);
    expect(app.playing, isFalse);
    expect(app.position, 0);
    expect(engine.sought, Duration.zero);

    app.play();
    expect(app.playing, isTrue);
    expect(engine.opened, [_key('a')]);
  });

  test('最后一首、不循环：不排，放完就停', () async {
    app.setLoopMode(LoopMode.off);
    await start(['a', 'b']);
    app.playQueueAt(1);
    await _tick();
    engine.at(170);
    await _tick();
    expect(engine.queuedKey, isNull);
    engine.finish();
    await _tick();
    expect(app.playing, isFalse);
    expect(engine.sought, isNull);
  });

  test('单曲循环：不排下一首，自然播完重播当前曲目，手动切歌仍正常前进/后退', () async {
    await start(['a', 'b', 'c']);
    engine.at(160);
    await _tick();
    expect(engine.queuedKey, _key('b'));

    // Switching to repeat-one drops any already-queued gapless track
    app.setLoopMode(LoopMode.one);
    await _tick();
    expect(engine.queuedKey, isNull);

    // Natural completion replays the current track from the start
    engine.finish();
    await _tick();
    expect(app.index, 0);
    expect(app.track.ref!.id, 'a');
    expect(app.playing, isTrue);
    expect(app.position, 0);
    expect(engine.opened, [_key('a'), _key('a')]);

    // Manual next / prev still switch tracks normally
    app.next();
    await _tick();
    expect(app.index, 1);
    expect(app.track.ref!.id, 'b');
    app.prev();
    await _tick();
    expect(app.index, 0);
    expect(app.track.ref!.id, 'a');
  });

  test('循环：最后一首接回第一首', () async {
    await start(['a', 'b']);
    app.playQueueAt(1);
    await _tick();
    engine.at(170);
    await _tick();
    expect(engine.queuedKey, _key('a'));
    engine.finish();
    await _tick();
    expect(app.index, 0);
  });

  test('睡眠定时「放完这首」：撤掉排好的，放完停在下一首开头', () async {
    await start(['a', 'b', 'c']);
    engine.at(160);
    await _tick();
    expect(engine.queuedKey, _key('b'));

    app.setSleepAfterTrack();
    expect(engine.queuedKey, isNull);
    engine.at(161);
    await _tick();
    expect(engine.queuedKey, isNull); // not queued again

    engine.finish();
    await _tick();
    expect(app.playing, isFalse);
    expect(app.index, 1);
    expect(app.sleepOn, isFalse);
  });

  test('智能音量均衡：专辑顺序用专辑增益；开了随机，下一首改用单曲增益', () async {
    app.setGainMode(GainMode.smart);
    await start(['a', 'b', 'c'], from: 'album:al1');
    expect(engine.openedRg.last, 'album');
    engine.at(160);
    await _tick();
    expect(engine.queuedRg, 'album');

    app.toggleShuffle();
    engine.at(161);
    await _tick();
    engine.at(162);
    await _tick();
    expect(engine.queuedRg, 'track');
  });

  test('sleep timer leaves mpv alone until the fade window', () async {
    await start(['a']);
    app.setSleepTimer(const Duration(minutes: 30));
    final calls = engine.fadeCalls;
    await Future<void>.delayed(const Duration(milliseconds: 550));
    expect(engine.fadeCalls, calls);
    app.setSleepTimer(null);
    expect(engine.fade, 1);
  });

  test('睡眠定时：最后 20 秒渐弱，到点暂停并还原音量', () async {
    await start(['a']);
    app.setSleepTimer(const Duration(seconds: 10));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(engine.fade, lessThan(0.3)); // already fading
    app.setSleepTimer(const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(app.playing, isFalse);
    expect(engine.fade, 1);
  });
}
