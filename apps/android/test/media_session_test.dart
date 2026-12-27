import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart';
import 'package:sonara/media_session.dart';
import 'package:sonara/music/player.dart' show PlaybackEngine;
import 'package:sonara/shortcut_config.dart';
import 'package:sonara/state.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import 'helpers/fakes.dart';

Track _track(String id, {String cover = ''}) => fakeTrack(id, cover: cover);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppState app;
  late MediaSession session;
  late MethodChannel channel;
  late List<MethodCall> outgoing;
  late PlaybackEngine Function() prevFactory;

  setUp(() {
    prevFactory = AppState.engineFactory;
    AppState.engineFactory = FakePlaybackEngine.new;
    app = AppState();
    app.sources.add(StubSource());
    app.clearQueue();
    if (app.shuffle) app.toggleShuffle();
    app.setLoopMode(LoopMode.all);

    outgoing = [];
    channel = const MethodChannel('yesplaymusic/media_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          outgoing.add(call);
          return null;
        });
    session = MediaSession(
      app,
      channel: channel,
      isWindows: true,
      isMacOS: false,
      isLinux: false,
    );
  });

  tearDown(() {
    session.detach();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    app.dispose();
    AppState.engineFactory = prevFactory;
  });

  Future<void> dispatch(String method, [Object? arguments]) async {
    final data = const StandardMethodCodec().encodeMethodCall(
      MethodCall(method, arguments),
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(channel.name, data, (_) {});
  }

  void useLinuxSession() {
    session = MediaSession(
      app,
      channel: channel,
      isWindows: false,
      isMacOS: false,
      isLinux: true,
    );
  }

  const peer = PairedDeviceRecord(
    deviceId: 'volume-peer',
    deviceName: 'Speaker',
    hosts: ['127.0.0.1'],
    port: 37421,
    fingerprintSha256: 'test',
    token: 'test',
    pairedAtMs: 1,
  );

  Future<void> remoteUpdate(
    int revision, {
    bool playing = true,
    bool empty = false,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final snapshot = PlaybackSnapshot(
      originDeviceId: peer.deviceId,
      revision: revision,
      timestampMs: now,
      playing: playing,
      positionMs: 12000,
      positionCapturedAtMs: now,
      durationMs: 200000,
      volume: .25,
      muted: false,
      shuffle: true,
      repeatMode: ConnectRepeatMode.one,
      currentTrack: empty
          ? null
          : const ConnectTrackRef(
              sourceId: 'test',
              trackId: 'remote-id',
              title: 'Remote title',
              artist: 'Remote artist',
              album: 'Remote album',
              durationMs: 200000,
            ),
    );
    await app.connect.debugReceiveMessage(
      ConnectMessage(
        type: ConnectMessageType.stateUpdate,
        id: 'state-$revision',
        payload: {'snapshot': snapshot.toJson()},
      ),
      fromPeer: peer,
    );
    await pumpEventQueue();
  }

  for (final android in [true, false]) {
    test('system session follows active output, Android = $android', () async {
      session = MediaSession(
        app,
        channel: channel,
        isAndroid: android,
        isWindows: !android,
        isMacOS: false,
        isLinux: false,
      );
      session.attach();
      if (!android) {
        app.playList([_track('local')]);
        app.pause();
        await pumpEventQueue();
      }
      outgoing.clear();
      app.connect.debugSetClientConnection(true, peer);
      await remoteUpdate(1);
      expect(app.connect.shouldShowRemotePlayer, isTrue);
      Map lastUpdate() =>
          outgoing.lastWhere((c) => c.method == 'update').arguments as Map;
      expect(lastUpdate()['title'], 'Remote title');
      expect(lastUpdate()['artist'], 'Remote artist');
      expect(lastUpdate()['playing'], isTrue);
      expect(lastUpdate()['position'], closeTo(12, 1));
      expect(lastUpdate()['duration'], 200);
      expect(lastUpdate()['shuffle'], isTrue);
      expect(lastUpdate()['repeatMode'], 'one');
      if (android) expect(lastUpdate()['remote'], isTrue);
      outgoing.clear();
      await remoteUpdate(2);
      expect(outgoing, isEmpty);
      await remoteUpdate(3, playing: false);
      expect(lastUpdate()['playing'], isFalse);
      expect(lastUpdate()['title'], 'Remote title');
      await remoteUpdate(4, playing: false, empty: true);
      expect(outgoing.last.method, 'clear');
      app.connect.debugSetClientConnection(false, null);
      await pumpEventQueue();
      if (android) {
        expect(outgoing.last.method, 'clear');
      } else {
        expect(lastUpdate()['title'], 'Song local');
        expect(lastUpdate()['playing'], isFalse);
      }
      session.detach();
      outgoing.clear();
      app.connect.debugSetClientConnection(true, peer);
      await remoteUpdate(5);
      expect(outgoing, isEmpty);
    });
  }

  test(
    'volume shortcuts step the selected peer and leave local mute intact',
    () async {
      app.setVolume(.72);
      app.toggleMute();
      app.connect.debugSetClientConnection(true, peer);
      await remoteUpdate(1);
      app.runShortcutAction(ShortcutAction.volumeUp);
      expect(app.connect.remoteVolume, closeTo(.35, .0001));
      app.runShortcutAction(ShortcutAction.volumeUp);
      expect(app.connect.remoteVolume, closeTo(.45, .0001));
      app.runShortcutAction(ShortcutAction.volumeDown);
      expect(app.connect.remoteVolume, closeTo(.35, .0001));
      expect(app.muted, isTrue);
      expect(app.volume, .72);
      app.connect.debugSetClientConnection(false, null);
      expect(app.effectiveVolume, 0);
      app.runShortcutAction(ShortcutAction.mute);
      expect(app.effectiveVolume, .72);
    },
  );

  test('muted shortcuts do not jump to an old loud setting or skip a step', () {
    app.setVolume(.91);
    app.toggleMute();
    app.runShortcutAction(ShortcutAction.volumeDown);
    expect(app.effectiveVolume, 0);
    expect(app.volume, .91);
    app.runShortcutAction(ShortcutAction.mute);
    expect(app.effectiveVolume, .91);
    app.setVolume(0);
    app.runShortcutAction(ShortcutAction.volumeUp);
    expect(app.effectiveVolume, closeTo(.1, .0001));
    app.runShortcutAction(ShortcutAction.volumeDown);
    expect(app.muted, isTrue);
    app.runShortcutAction(ShortcutAction.mute);
    expect(app.effectiveVolume, closeTo(.1, .0001));
    app.setVolume(.5);
    for (var i = 0; i < 5; i++) {
      app.runShortcutAction(ShortcutAction.volumeDown);
    }
    expect(app.muted, isTrue);
    expect(app.volume, 0);
  });

  test(
    'ducking received before engine startup survives the first play',
    () async {
      final engine = FakePlaybackEngine();
      AppState.engineFactory = () => engine;
      session.attach();
      app.setVolume(.62);
      await dispatch('audioDuck', .25);
      app.playList([_track('duck')]);
      await pumpEventQueue();
      expect(engine.fade, .25);
      expect(engine.volume, .62);
      await dispatch('audioDuck', 1);
      expect(engine.fade, 1);
      expect(app.volume, .62);
    },
  );

  test('setting media volume does not briefly restore muted volume', () async {
    session.attach();
    app.setVolume(.92);
    app.toggleMute();
    final heard = <double>[];
    app.addListener(() => heard.add(app.effectiveVolume));
    await dispatch('volume', .12);
    expect(heard, [.12]);
    await dispatch('volume', double.nan);
    expect(app.effectiveVolume, .12);
  });

  test('syncs shuffle, repeat, liked, and clear state changes', () async {
    session.attach();
    outgoing.clear();

    app.playList([_track('1'), _track('2')]);
    await pumpEventQueue();

    final updates = outgoing.where((c) => c.method == 'update').toList();
    expect(updates, isNotEmpty);
    final initial = Map<Object?, Object?>.from(updates.last.arguments as Map);
    expect(initial['title'], 'Song 1');
    expect(initial['artist'], 'Artist');
    expect(initial['album'], 'Album');
    expect(initial['playing'], isTrue);
    expect(initial['shuffle'], isFalse);
    expect(initial['repeat'], isTrue);
    expect(initial['repeatMode'], 'all');
    expect(initial['liked'], isFalse);

    outgoing.clear();
    app.toggleShuffle();
    expect(outgoing.single.method, 'update');
    expect((outgoing.single.arguments as Map)['shuffle'], isTrue);

    outgoing.clear();
    app.setLoopMode(LoopMode.one);
    expect(outgoing.single.method, 'update');
    expect((outgoing.single.arguments as Map)['repeat'], isTrue);
    expect((outgoing.single.arguments as Map)['repeatMode'], 'one');

    outgoing.clear();
    app.setLoopMode(LoopMode.off);
    expect(outgoing.single.method, 'update');
    expect((outgoing.single.arguments as Map)['repeat'], isFalse);
    expect((outgoing.single.arguments as Map)['repeatMode'], 'off');

    outgoing.clear();
    app.toggleLike();
    expect(outgoing.single.method, 'update');
    expect((outgoing.single.arguments as Map)['liked'], isTrue);

    outgoing.clear();
    app.clearQueue();
    expect(outgoing.single.method, 'clear');
  });

  test(
    'dock art preference syncs immediately in every update payload',
    () async {
      session.attach();
      app.playList([_track('1', cover: 'https://img/cover.jpg')]);
      await pumpEventQueue();

      final updates = outgoing.where((c) => c.method == 'update').toList();
      expect(updates, isNotEmpty);
      expect(
        (updates.last.arguments as Map)['dockArt'],
        isTrue,
        reason: 'default on',
      );

      outgoing.clear();
      app.setDockArt(false);
      await pumpEventQueue();
      expect(outgoing.single.method, 'update');
      expect((outgoing.single.arguments as Map)['dockArt'], isFalse);

      outgoing.clear();
      app.setDockArt(true);
      await pumpEventQueue();
      expect(outgoing.single.method, 'update');
      expect((outgoing.single.arguments as Map)['dockArt'], isTrue);
    },
  );

  test('handles playback, shuffle, repeat, stop, and like commands', () async {
    session.attach();
    app.playList([_track('1'), _track('2')]);
    await pumpEventQueue();
    app.seekTo(42);

    await dispatch('pause');
    expect(app.playing, isFalse);

    await dispatch('play');
    expect(app.playing, isTrue);

    await dispatch('stop');
    expect(app.playing, isFalse);
    expect(app.position, 0);
    expect(app.queue, hasLength(2));

    await dispatch('shuffle', true);
    expect(app.shuffle, isTrue);
    await dispatch('shuffle', true);
    expect(app.shuffle, isTrue);
    await dispatch('shuffle');
    expect(app.shuffle, isFalse);

    await dispatch('repeat', false);
    expect(app.repeatMode, LoopMode.off);
    await dispatch('repeat', true);
    expect(app.repeatMode, LoopMode.all);
    await dispatch('repeat', 'one');
    expect(app.repeatMode, LoopMode.one);
    await dispatch('repeat', true);
    expect(app.repeatMode, LoopMode.one);
    await dispatch('repeat', 'all');
    expect(app.repeatMode, LoopMode.all);
    await dispatch('repeat');
    expect(app.repeatMode, LoopMode.one);
    await dispatch('repeat', 'off');
    expect(app.repeatMode, LoopMode.off);

    await dispatch('like');
    expect(app.isLiked, isTrue);
    await dispatch('like');
    expect(app.isLiked, isFalse);

    await dispatch('seek', 25.5);
    expect(app.position, 25.5);

    await dispatch('next');
    expect(app.track.ref?.id, '2');

    app.seekTo(0);
    await dispatch('previous');
    expect(app.track.ref?.id, '1');

    await dispatch('openNowPlaying');
    expect(app.npOpen, isTrue);
  });

  test('ignores like command when queue is empty', () async {
    session.attach();
    await dispatch('like');
    expect(app.liked, isEmpty);
  });

  test(
    'linux sync exposes MPRIS metadata, loop, volume, and artwork',
    () async {
      useLinuxSession();
      session.attach();
      app.playList([
        _track('1', cover: 'https://example.com/cover.jpg'),
        _track('2'),
      ]);
      await pumpEventQueue();

      final updates = outgoing.where((c) => c.method == 'update').toList();
      expect(updates, isNotEmpty);
      final initial = Map<Object?, Object?>.from(updates.last.arguments as Map);
      expect(initial['key'], 'local:1');
      expect(initial['repeatMode'], 'all');
      expect(initial['volume'], app.effectiveVolume);
      expect(initial['art'], 'https://example.com/cover.jpg');

      outgoing.clear();
      app.setLoopMode(LoopMode.one);
      expect(outgoing.single.method, 'update');
      expect((outgoing.single.arguments as Map)['repeatMode'], 'one');

      outgoing.clear();
      app.setVolume(0.4);
      expect(outgoing.single.method, 'update');
      expect((outgoing.single.arguments as Map)['volume'], 0.4);

      outgoing.clear();
      app.clearQueue();
      expect(outgoing.single.method, 'clear');
    },
  );

  test('linux commands map MPRIS loop status and volume', () async {
    useLinuxSession();
    session.attach();
    app.playList([_track('1'), _track('2')]);
    await pumpEventQueue();

    app.pause();
    await dispatch('next', false);
    expect(app.track.ref?.id, '2');
    expect(app.playing, isFalse);
    await dispatch('previous', false);
    expect(app.track.ref?.id, '1');
    expect(app.playing, isFalse);
    await dispatch('next');
    expect(app.track.ref?.id, '2');
    expect(app.playing, isTrue);

    await dispatch('repeat', 'Track');
    expect(app.repeatMode, LoopMode.one);
    await dispatch('repeat', 'None');
    expect(app.repeatMode, LoopMode.off);
    await dispatch('repeat', 'Playlist');
    expect(app.repeatMode, LoopMode.all);
    await dispatch('repeat', 'invalid');
    expect(app.repeatMode, LoopMode.all);

    await dispatch('volume', 0);
    expect(app.volume, 0);
    expect(app.muted, isTrue);
    await dispatch('volume', 0.5);
    expect(app.volume, 0.5);
    expect(app.muted, isFalse);
  });
  test('macOS clears Now Playing and preserves paused remote skips', () async {
    session = MediaSession(
      app,
      channel: channel,
      isWindows: false,
      isMacOS: true,
      isLinux: false,
    );
    session.attach();
    session.attach();
    app.playList([_track('1'), _track('2')]);
    await pumpEventQueue();
    expect((outgoing.last.arguments as Map)['key'], app.track.key);
    app.pause();
    await dispatch('next', false);
    expect(app.track.ref?.id, '2');
    expect(app.playing, isFalse);
    await dispatch('play');
    expect(app.playing, isTrue);
    await dispatch('pause');
    expect(app.playing, isFalse);
    outgoing.clear();
    app.clearQueue();
    await pumpEventQueue();
    expect(outgoing.where((c) => c.method == 'clear'), hasLength(1));
    outgoing.clear();
    session.detach();
    expect(outgoing.single.method, 'clear');
  });
}
