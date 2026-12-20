// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/extensions/connect_controller.dart';
import 'package:yesplaymusic/music/eq.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/music/player.dart';
import 'package:yesplaymusic/music/source.dart';
import 'package:yesplaymusic/pages/lyrics_geometry.dart';
import 'package:yesplaymusic/state.dart';

class _NoopEngine implements PlaybackEngine {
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
  @override
  String? get queuedKey => null;
  @override
  Duration get duration => Duration.zero;
  @override
  Future<Duration> readDuration() async => Duration.zero;
  @override
  Future<void> open(m.AudioStream s, {required String key, bool play = true, Duration? start, String rg = 'no', double gainDb = 0}) async {}
  @override
  Future<void> queueNext(m.AudioStream s, {required String key, String rg = 'no', double gainDb = 0}) async {}
  @override
  Future<void> dropQueued() async {}
  @override
  Future<void> setReplayGain(String rg, double gainDb) async {}
  @override
  Future<void> setEq(EqSettings s) async {}
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> seek(Duration d) async {}
  @override
  Future<void> setVolume(double v) async {}
  @override
  Future<void> setFade(double f) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

class _FakePluginSource extends Source {
  @override
  m.SourceInfo get info => const m.SourceInfo(id: 'plugin.test', name: 'Test Plugin');

  @override
  Set<String> get ops => const {Op.stream};

  @override
  Future<m.AudioStream> stream(String id, {String quality = 'high'}) async =>
      const m.AudioStream(url: 'https://example.invalid/a.mp3', type: 'mp3');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('LyricsGeometrySpec invalidates cache and scales height for lineHeight/fontFamily', () {
    final lines = const [
      LyricLine('First line of lyric', '', 0),
      LyricLine('Second line of lyric', '', 3000),
    ];
    final base = LyricsGeometrySpec(
      lines: lines,
      mode: LyricMode.original,
      maxWidth: 600,
      textScaler: TextScaler.noScaling,
      lineHeight: 1.1,
    );
    final taller = LyricsGeometrySpec(
      lines: lines,
      mode: LyricMode.original,
      maxWidth: 600,
      textScaler: TextScaler.noScaling,
      lineHeight: 1.8,
    );
    final fontChanged = LyricsGeometrySpec(
      lines: lines,
      mode: LyricMode.original,
      maxWidth: 600,
      textScaler: TextScaler.noScaling,
      lineHeight: 1.1,
      fontFamily: 'CustomLyricsFont',
    );

    expect(base == taller, isFalse);
    expect(base == fontChanged, isFalse);
    expect(base.hashCode == taller.hashCode, isFalse);
    expect(base.hashCode == fontChanged.hashCode, isFalse);

    final baseGeom = LyricsGeometry.measure(base);
    final tallerGeom = LyricsGeometry.measure(taller);
    expect(tallerGeom.mainHeight(0), greaterThan(baseGeom.mainHeight(0)));
  });

  test('ConnectController pull handoff, queue restore, and seek suppression', () async {
    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    final tmpDir = await Directory.systemTemp.createTemp('ypm_reg_desk_');
    final peerIdentity = await SelfSignedTlsIdentity.loadOrCreate(tmpDir);
    final peerPm = PairingManager();
    peerPm.rotateCode();
    final received = <ConnectMessage>[];
    final pullCompleter = Completer<ConnectMessage>();
    final ackCompleter = Completer<ConnectMessage>();
    final peerServer = ConnectServer(
      identity: peerIdentity,
      pairingManager: peerPm,
      mediaWhitelist: LocalMediaWhitelist(),
      deviceId: 'peer-srv',
      deviceName: 'Peer Server',
      capabilities: const {ConnectCapability.pluginDirect},
      diagnostics: DiagnosticLog(capacity: 20),
      onSnapshotRequested: () => PlaybackSnapshot(
        originDeviceId: 'peer-srv',
        revision: 1,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        playing: false,
        positionMs: 0,
        positionCapturedAtMs: DateTime.now().millisecondsSinceEpoch,
        durationMs: 180000,
        volume: 0.8,
        muted: false,
        shuffle: false,
        repeatMode: ConnectRepeatMode.off,
        queueVersion: 1,
        queueTotal: 2,
      ),
      onMessage: (peer, msg) async {
        received.add(msg);
        if (msg.type == ConnectMessageType.command &&
            msg.payload['action'] == ConnectCommandAction.requestHandoff.name &&
            !pullCompleter.isCompleted) {
          pullCompleter.complete(msg);
        }
        if (msg.type == ConnectMessageType.handoffAck &&
            !ackCompleter.isCompleted) {
          ackCompleter.complete(msg);
        }
      },
      onPeersChanged: (_) {},
    );

    final prevFactory = AppState.engineFactory;
    AppState.engineFactory = _NoopEngine.new;
    final app = AppState();
    app.sources.add(_FakePluginSource());
    try {
      await peerServer.start(port: 0);
      await app.connect.init();
      await app.connect.setPort(0);
      final discovered = DiscoveredPeer(
        deviceId: 'peer-srv',
        deviceName: 'Peer Server',
        host: '127.0.0.1',
        port: peerServer.port,
        fingerprintSha256: peerIdentity.fingerprintSha256,
        protocolVersion: 1,
        lastSeenMs: DateTime.now().millisecondsSinceEpoch,
      );
      final pinReqErr = await app.connect.requestPairWithDiscovered(discovered);
      expect(pinReqErr, isNull);
      final paired = await app.connect.pairWithDiscoveredPin(
        discovered,
        peerPm.activeCode,
      );
      expect(paired, isNotNull);

      // Wait for WS client connection.
      for (var i = 0; i < 40 && !app.connect.clientConnected; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(app.connect.clientConnected, isTrue);

      // Bug #2: requestRemotePullHandoff sends requestHandoff command, never fake ack.
      received.clear();
      app.connect.requestRemotePullHandoff();
      final pullMsg = await pullCompleter.future.timeout(const Duration(seconds: 5));
      expect(pullMsg.type, ConnectMessageType.command);
      expect(pullMsg.payload['action'], 'requestHandoff');
      expect(received.where((m) => m.type == ConnectMessageType.handoffAck), isEmpty);

      // Bug #3: incoming handoffRequest preserves full queue and queueIndex.
      final now = DateTime.now().millisecondsSinceEpoch;
      final q0 = const ConnectTrackRef(
        sourceId: 'plugin.test',
        trackId: 't0',
        title: 'Track Zero',
        artist: 'Artist A',
        durationMs: 180000,
      );
      final q1 = const ConnectTrackRef(
        sourceId: 'plugin.test',
        trackId: 't1',
        title: 'Track One',
        artist: 'Artist B',
        durationMs: 200000,
      );
      final req = HandoffRequestPayload(
        handoffId: 'ho-queue-1',
        snapshot: PlaybackSnapshot(
          originDeviceId: 'peer-srv',
          revision: 2,
          timestampMs: now,
          playing: false,
          positionMs: 1000,
          positionCapturedAtMs: now,
          durationMs: 200000,
          volume: 0.7,
          muted: false,
          shuffle: false,
          repeatMode: ConnectRepeatMode.one,
          currentTrack: q1,
          queueIndex: 1,
          queueVersion: 3,
          queueTotal: 2,
          queue: [q0, q1],
        ),
      );
      peerServer.broadcast(
        ConnectMessage(
          type: ConnectMessageType.handoffRequest,
          id: req.handoffId,
          payload: req.toJson(),
        ),
      );
      final ackMsg = await ackCompleter.future.timeout(const Duration(seconds: 5));
      final ack = HandoffAckPayload.fromJson(ackMsg.payload);
      expect(ack.accepted, isTrue);
      expect(app.queue.length, 2);
      expect(app.index, 1);
      expect(app.queue[0].title, 'Track Zero');
      expect(app.queue[1].title, 'Track One');
      expect(app.repeatMode, LoopMode.one);

      // Bug #4: normal playback advance does NOT trigger seek broadcast; >=1.5s jump DOES.
      await Future<void>.delayed(const Duration(milliseconds: 120));
      app.connect.emitLocalState(force: true);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      received.clear();
      app.playing = true;
      app.position = 1.0;
      app.emitChangeForTest();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final stateUpdatesAfterSigChange = received.where((m) => m.type == ConnectMessageType.stateUpdate).length;
      expect(stateUpdatesAfterSigChange, 1);

      received.clear();
      // Normal small forward progress (0.4s) should NOT emit seek update.
      app.position = 1.4;
      app.emitChangeForTest();
      await Future<void>.delayed(const Duration(milliseconds: 220));
      expect(received.where((m) => m.type == ConnectMessageType.stateUpdate), isEmpty);

      // Large jump (+12s) MUST emit throttled seek update.
      app.position = 13.4;
      app.emitChangeForTest();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(received.where((m) => m.type == ConnectMessageType.stateUpdate).length, 1);

      await app.connect.disconnectClient();
    } finally {
      app.dispose();
      AppState.engineFactory = prevFactory;
      await peerServer.stop();
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
      HttpOverrides.global = prevOverrides;
    }
  });

  test('ConnectConfig defaults enabled=true and migrates untouched RC1 config', () {
    final fresh = ConnectConfig.fromJson(
      const {},
      fallbackId: 'd1',
      fallbackName: 'PC',
    );
    expect(fresh.enabled, isTrue);

    final rc1Untouched = ConnectConfig.fromJson(
      const {'enabled': false, 'pairedDevices': []},
      fallbackId: 'd1',
      fallbackName: 'PC',
    );
    expect(rc1Untouched.enabled, isTrue);

    final userTurnedOff = ConnectConfig.fromJson(
      const {'enabled': false, 'pairedDevices': [], 'v2AutoEnabled': true},
      fallbackId: 'd1',
      fallbackName: 'PC',
    );
    expect(userTurnedOff.enabled, isFalse);
  });
}

extension _AppStateTestNotify on AppState {
  // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
  void emitChangeForTest() => notifyListeners();
}
