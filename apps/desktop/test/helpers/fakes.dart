import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/data.dart';
import 'package:sonara/music/eq.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/music/player.dart';
import 'package:sonara/music/source.dart';
import 'package:sonara/state.dart';

/// Shared configurable [PlaybackEngine] fake for unit and widget tests.
class FakePlaybackEngine implements PlaybackEngine {
  FakePlaybackEngine({
    this.duration = const Duration(seconds: 180),
    this.durationOnOpen = Duration.zero,
    this.updateDurationOnOpen = false,
    this.clearQueuedOnOpen = true,
    this.clearQueuedOnStop = true,
  });

  final opened = <String>[];
  final opens = <({String key, bool play})>[];
  final openedRg = <String>[];
  final seeks = <Duration>[];
  String? current;
  String queuedRg = '';
  double fade = 1;
  double volume = 1;
  EqSettings eq = const EqSettings();
  Duration durationOnOpen;
  Duration? loadedDuration;
  Duration? sought;
  int playCalls = 0;
  int pauseCalls = 0;
  int stopCalls = 0;
  bool updateDurationOnOpen;
  bool clearQueuedOnOpen;
  bool clearQueuedOnStop;

  @override
  String? queuedKey;
  @override
  Duration duration;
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

  /// Simulates the current track finishing, advancing to [queuedKey] if set.
  void finish() {
    final q = queuedKey;
    if (q == null) return onCompleted!();
    queuedKey = null;
    current = q;
    onAdvanced!(q);
  }

  /// Reports duration and position (in seconds) to engine listeners.
  void at(double pos, {double total = 180}) {
    duration = Duration(milliseconds: (total * 1000).round());
    onDuration?.call(duration);
    onPosition?.call(Duration(milliseconds: (pos * 1000).round()));
  }

  @override
  Future<Duration> readDuration() async => loadedDuration ?? duration;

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
    opens.add((key: key, play: play));
    openedRg.add(rg);
    current = key;
    if (clearQueuedOnOpen) queuedKey = null;
    if (updateDurationOnOpen) {
      duration = durationOnOpen;
      onDuration?.call(duration);
    }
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
  Future<void> play() async => playCalls++;

  @override
  Future<void> pause() async => pauseCalls++;

  @override
  Future<void> seek(Duration d) async {
    sought = d;
    seeks.add(d);
  }

  @override
  Future<void> setVolume(double v) async => volume = v;

  @override
  Future<void> setFade(double f) async => fade = f;

  @override
  Future<void> stop() async {
    stopCalls++;
    if (clearQueuedOnStop) {
      current = null;
      queuedKey = null;
    }
  }

  @override
  Future<void> dispose() async {}
}

/// Shared configurable [Source] stub replacing tiny per-file fake sources.
class StubSource extends Source {
  StubSource({
    String id = 'local',
    String? name,
    this.ops = const {Op.stream},
    this.onStream,
    this.onLyrics,
    this.onPlayed,
    this.onDislike,
    this.onLike,
    this.streamGain = 0,
    this.streamType = 'flac',
  }) : info = m.SourceInfo(id: id, name: name ?? id);

  @override
  final m.SourceInfo info;
  @override
  final Set<String> ops;
  final Future<m.AudioStream> Function(String id, String quality)? onStream;
  final Future<m.Lyrics> Function(String id)? onLyrics;
  final Future<void> Function(m.Track track)? onPlayed;
  final Future<void> Function(String id, String station)? onDislike;
  final Future<void> Function(String id, bool on)? onLike;
  final double streamGain;
  final String streamType;

  @override
  Future<m.AudioStream> stream(String id, {String quality = 'high'}) =>
      onStream?.call(id, quality) ??
      Future.value(
        m.AudioStream(
          url: 'file:///music/$id.$streamType',
          type: streamType,
          gain: streamGain,
        ),
      );

  @override
  Future<m.Lyrics> lyrics(String id) =>
      onLyrics?.call(id) ?? Future.value(const m.Lyrics());

  @override
  Future<void> played(m.Track track) => onPlayed?.call(track) ?? Future.value();

  @override
  Future<void> dislike(String id, {String station = ''}) =>
      onDislike?.call(id, station) ?? Future.value();

  @override
  Future<void> like(String id, bool on) =>
      onLike?.call(id, on) ?? Future.value();
}

/// Builds a model [m.Track] with sensible defaults for tests.
m.Track modelTrack(
  String id, {
  String? name,
  String source = 'local',
  int duration = 180000,
  String artist = 'Artist',
  String album = 'Album',
  String cover = '',
  String url = '',
}) => m.Track(
  id: id,
  name: name ?? 'Song $id',
  source: source,
  duration: duration,
  artists: artist.isEmpty ? const [] : [m.Artist(id: 'a1', name: artist)],
  album: m.Album(id: 'al1', name: album, imageUrl: cover),
  url: url,
);

/// Builds a UI [Track] wrapping [modelTrack].
Track fakeTrack(
  String id, {
  String? title,
  String source = 'local',
  int duration = 180000,
  String artist = 'Artist',
  String album = 'Album',
  String cover = '',
  String url = '',
}) => Track.of(
  modelTrack(
    id,
    name: title,
    source: source,
    duration: duration,
    artist: artist,
    album: album,
    cover: cover,
    url: url,
  ),
);

/// Deletes common persisted state files from [AppState.supportDir].
void clearSupportFiles([List<String> files = const ['prefs.json']]) {
  for (final name in files) {
    final f = File(p.join(AppState.supportDir(), name));
    if (f.existsSync()) f.deleteSync();
  }
}

/// Reads [AppState.supportDir]/prefs.json as a decoded map (empty if missing).
Map<String, Object?> readPrefsJson() {
  final f = File(p.join(AppState.supportDir(), 'prefs.json'));
  if (!f.existsSync()) return const {};
  return (jsonDecode(f.readAsStringSync()) as Map).cast<String, Object?>();
}

/// Merges [patch] into [AppState.supportDir]/prefs.json.
void writePrefsJson(Map<String, Object?> patch) {
  final f = File(p.join(AppState.supportDir(), 'prefs.json'));
  f.parent.createSync(recursive: true);
  final existing = readPrefsJson();
  f.writeAsStringSync(jsonEncode({...existing, ...patch}));
}

/// Creates an [AppState] registered with `addTearDown(app.dispose)`.
AppState createTestApp({List<Source> sources = const []}) {
  final app = AppState();
  for (final s in sources) {
    app.sources.add(s);
  }
  addTearDown(app.dispose);
  return app;
}

/// Installs [engine] via [AppState.engineFactory] and restores on teardown.
T useFakeEngine<T extends PlaybackEngine>(T engine) {
  final prev = AppState.engineFactory;
  AppState.engineFactory = () => engine;
  addTearDown(() => AppState.engineFactory = prev);
  return engine;
}

/// Sets the test viewport size and DPR=1, resetting on teardown.
void setTestViewport(WidgetTester t, double width, double height) {
  t.view.physicalSize = Size(width, height);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

/// Pumps a fixed number of frames for pages with ongoing animations/spinners.
Future<void> pumpFrames(
  WidgetTester t, {
  int count = 10,
  Duration step = const Duration(milliseconds: 100),
}) async {
  for (var i = 0; i < count; i++) {
    await t.pump(step);
  }
}

/// Registers a mock handler on [channel] and records outgoing calls.
List<MethodCall> mockMethodChannel(
  WidgetTester t,
  MethodChannel channel, {
  Future<Object?>? Function(MethodCall call)? onCall,
}) {
  final calls = <MethodCall>[];
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
    call,
  ) async {
    calls.add(call);
    return onCall?.call(call);
  });
  addTearDown(
    () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    ),
  );
  return calls;
}
