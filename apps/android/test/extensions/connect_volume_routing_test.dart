import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/connect_controller.dart';
import 'package:sonara/shortcut_config.dart';
import 'package:sonara/state.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../helpers/fakes.dart' show fakeTrack;

class _VolumeApp extends AppState {
  late final _controller = _RecordingConnect(this);

  @override
  bool get usesSystemVolume => true;

  @override
  _RecordingConnect get connect => _controller;
}

class _RecordingConnect extends ConnectController {
  _RecordingConnect(super.app);

  final commands = <(ConnectCommandAction, Object?)>[];

  @override
  void sendRemoteCommand(
    ConnectCommandAction action, {
    Map<String, Object?> extra = const {},
  }) {
    commands.add((action, extra['value']));
  }
}

PairedDeviceRecord _peer(String id) => PairedDeviceRecord(
  deviceId: id,
  deviceName: id,
  hosts: const [],
  port: 0,
  fingerprintSha256: '',
  token: '',
  pairedAtMs: 0,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/sonara/connect/volume');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final desktop = _peer('desktop');
  final phone = _peer('phone');
  late _VolumeApp app;
  late _RecordingConnect connect;
  late List<Map> modes;

  setUp(() {
    app = _VolumeApp()
      ..playing = false
      ..volume = 0.72
      ..muted = true;
    connect = app.connect;
    connect.setAppBackgrounded(true);
    modes = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'setRemoteVolumeMode');
      modes.add(call.arguments as Map);
      return null;
    });
    connect.attachAndroidVolumeChannel(channel);
    connect.debugSetClientConnection(true, desktop);
  });

  tearDown(() {
    app.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  Future<void> native(String method, Object value, {String? peerId}) async {
    final data = const StandardMethodCodec().encodeMethodCall(
      MethodCall(method, {
        'peerId': peerId ?? connect.connectedPeerId,
        'value': value,
      }),
    );
    await messenger.handlePlatformMessage(channel.name, data, (_) {});
  }

  Future<void> snapshot(
    PairedDeviceRecord peer, {
    double volume = 0.25,
    bool muted = false,
    bool playing = true,
    bool empty = false,
    int revision = 1,
  }) {
    final state = PlaybackSnapshot(
      originDeviceId: peer.deviceId,
      revision: revision,
      timestampMs: revision,
      playing: playing,
      positionMs: 0,
      positionCapturedAtMs: revision,
      durationMs: 180000,
      volume: volume,
      muted: muted,
      shuffle: false,
      repeatMode: ConnectRepeatMode.off,
      currentTrack: empty
          ? null
          : const ConnectTrackRef(title: 'Song', artist: 'Artist'),
    );
    return connect.debugReceiveMessage(
      ConnectMessage(
        type: revision == 1
            ? ConnectMessageType.helloAck
            : ConnectMessageType.stateUpdate,
        id: 'state-$revision',
        payload: {'snapshot': state.toJson()},
      ),
      fromPeer: peer,
    );
  }

  Future<void> receive(ConnectCommandAction action, Object value) =>
      connect.debugReceiveMessage(
        ConnectMessage(
          type: ConnectMessageType.command,
          id: action.name,
          payload: {'action': action.name, 'value': value},
        ),
        fromPeer: desktop,
      );

  test('returning to the phone leaves peer volume alone', () async {
    await snapshot(desktop, volume: .35);
    app.setVolume(.5);
    expect(connect.remoteEffectiveVolume, .5);
    expect(connect.commands, [(ConnectCommandAction.setVolume, .5)]);
    await receive(ConnectCommandAction.setVolume, .42);
    expect(app.effectiveVolume, .42);
    connect.switchOutputToThisDevice();
    expect(app.effectiveVolume, 1);
    expect(connect.remoteEffectiveVolume, .5);
    expect(connect.commands.last.$1, ConnectCommandAction.requestHandoff);
    app.setVolume(.25);
    app.toggleMute();
    expect(app.effectiveVolume, 1);
    expect(connect.remoteEffectiveVolume, .5);
  });

  test('losing the controller does not boost the playing receiver', () async {
    app.playing = true;
    await receive(ConnectCommandAction.setVolume, .2);
    connect.debugSetClientConnection(false, null);
    expect(app.effectiveVolume, .2);
    app.pause();
    app.play();
    expect(app.effectiveVolume, 1);
    await pumpEventQueue();
  });

  test(
    'shortcut repeats stay relative despite a delayed volume echo',
    () async {
      await snapshot(desktop);
      app.runShortcutAction(ShortcutAction.volumeUp);
      app.runShortcutAction(ShortcutAction.volumeUp);
      expect(connect.remoteVolume, closeTo(0.45, 1e-9));
      await snapshot(desktop, volume: 0.35, revision: 2);
      app.runShortcutAction(ShortcutAction.volumeUp);
      expect(
        connect.commands,
        List.filled(3, (ConnectCommandAction.volumeDelta, 0.1)),
      );
      await snapshot(desktop, volume: 0.55, revision: 3);
      expect(connect.remoteVolume, 0.55);
      expect((app.volume, app.muted), (0.72, true));
    },
  );

  test(
    'Android distinguishes absolute, relative, and target mute commands',
    () async {
      await snapshot(desktop, volume: 0.64, muted: true);
      expect(modes.last, {
        'enabled': true,
        'peerId': desktop.deviceId,
        'volume': 64,
        'muted': true,
        'maxVolume': 100,
      });
      await native('onRemoteVolumeDelta', -5);
      expect(connect.commands, isEmpty);
      expect(connect.remoteEffectiveVolume, 0.0);
      expect((connect.remoteVolume, connect.remoteMuted), (0.64, true));
      await native('onRemoteMuteChanged', false);
      expect((connect.remoteVolume, connect.remoteMuted), (0.64, false));
      expect(modes.last['muted'], false);
      await native('onRemoteMuteChanged', true);
      final afterMute = connect.commands.length;
      await native('onRemoteMuteChanged', true);
      expect(connect.commands, hasLength(afterMute));
      expect(connect.remoteMuted, isTrue);
      expect(connect.commands.last, (ConnectCommandAction.setMute, true));
      await native('onRemoteVolumeDelta', 5);
      expect((connect.remoteVolume, connect.remoteMuted), (0.05, false));
      expect(connect.commands.last, (ConnectCommandAction.setVolume, 0.05));
      await native('onRemoteVolumeDelta', 5);
      expect(connect.commands.last, (ConnectCommandAction.volumeDelta, 0.05));
      expect(connect.remoteEffectiveVolume, .1);
      await native('onRemoteVolumeChanged', 40);
      expect(connect.commands.last, (ConnectCommandAction.setVolume, 0.4));
      await native('onRemoteVolumeChanged', 0);
      expect((connect.remoteVolume, connect.remoteMuted), (0.0, true));
      connect.remoteToggleMute();
      expect((connect.remoteVolume, connect.remoteMuted), (0.1, false));
      expect(connect.commands.last, (ConnectCommandAction.setVolume, .1));
      expect((app.volume, app.muted), (0.72, true));
    },
  );

  test(
    'incoming deltas affect only this player and reject invalid values',
    () async {
      await snapshot(desktop);
      await receive(ConnectCommandAction.volumeDelta, -0.05);
      expect((app.volume, app.muted), (0.72, true));
      await receive(ConnectCommandAction.volumeDelta, 0.05);
      expect((app.volume, app.muted), (0.05, false));
      await receive(ConnectCommandAction.volumeDelta, double.nan);
      await receive(ConnectCommandAction.setVolume, double.infinity);
      await receive(ConnectCommandAction.volumeDelta, 'invalid');
      connect.remoteVolumeBy(double.negativeInfinity);
      connect.remoteSetVolume(double.nan);
      expect((app.volume, app.muted), (0.05, false));
      expect(connect.remoteVolume, 0.25);
      expect(connect.commands, isEmpty);
    },
  );

  test(
    'two controllers converge after held keys and delayed replies',
    () async {
      final output = _VolumeApp()
        ..queue = [fakeTrack('peer')]
        ..index = 0
        ..playing = true
        ..volume = .25
        ..muted = false;
      addTearDown(output.dispose);
      final receiver = output.connect;
      receiver.config = receiver.config.copyWith(deviceId: desktop.deviceId);
      receiver.setAppBackgrounded(true);
      receiver.debugSetClientConnection(true, phone);

      // Use both real controllers and the JSON codec. Only the transport is
      // replaced so replies can be delayed and reordered deterministically.
      ConnectMessage packet(
        ConnectMessageType type,
        Map<String, Object?> data,
      ) {
        final message = ConnectMessage(
          type: type,
          id: type.name,
          payload: data,
        );
        return ConnectMessage.tryDecode(message.encode())!;
      }

      ConnectMessage state(ConnectMessageType type) =>
          packet(type, {'snapshot': receiver.buildLocalSnapshot().toJson()});

      Future<ConnectMessage> deliver() async {
        final (action, value) = connect.commands.removeAt(0);
        await receiver.debugReceiveMessage(
          packet(ConnectMessageType.command, {
            'action': action.name,
            'value': value,
          }),
          fromPeer: phone,
        );
        return state(ConnectMessageType.stateUpdate);
      }

      await connect.debugReceiveMessage(
        state(ConnectMessageType.helloAck),
        fromPeer: desktop,
      );
      await native('onRemoteVolumeDelta', 5);
      await native('onRemoteVolumeDelta', 5);
      final delayed = await deliver();
      final latest = await deliver();
      await connect.debugReceiveMessage(latest, fromPeer: desktop);
      await connect.debugReceiveMessage(delayed, fromPeer: desktop);
      expect(output.volume, closeTo(.35, 1e-9));
      expect(connect.remoteEffectiveVolume, output.effectiveVolume);
      expect(modes.last['volume'], 35);

      app.runShortcutAction(ShortcutAction.mute);
      await connect.debugReceiveMessage(await deliver(), fromPeer: desktop);
      expect(output.muted, isTrue);
      await native('onRemoteVolumeDelta', -5);
      expect(connect.commands, isEmpty);
      await native('onRemoteVolumeDelta', 5);
      app.runShortcutAction(ShortcutAction.volumeUp);
      await connect.debugReceiveMessage(await deliver(), fromPeer: desktop);
      await connect.debugReceiveMessage(await deliver(), fromPeer: desktop);
      expect(output.effectiveVolume, closeTo(.15, 1e-9));
      expect(connect.remoteEffectiveVolume, output.effectiveVolume);
      expect((app.volume, app.muted), (.72, true));
      expect(receiver.commands, isEmpty);
      expect(connect.commands, isEmpty);
    },
  );

  test(
    'pausing retains remote keys, clearing the queue releases them',
    () async {
      await snapshot(desktop);
      await snapshot(desktop, revision: 2, playing: false);
      expect(connect.shouldInterceptAndroidVolume, isTrue);
      await native('onRemoteVolumeDelta', 5);
      expect(connect.commands.single, (ConnectCommandAction.volumeDelta, .05));
      connect.commands.clear();
      await snapshot(desktop, revision: 3, playing: false, empty: true);
      expect(connect.shouldInterceptAndroidVolume, isFalse);
      expect(modes.last['enabled'], false);
      await native('onRemoteVolumeDelta', 5);
      expect(connect.commands, isEmpty);
      await snapshot(desktop, revision: 4);
      expect(modes.last['peerId'], desktop.deviceId);
      await native('onRemoteVolumeDelta', -5);
      expect(connect.commands.single, (ConnectCommandAction.volumeDelta, -.05));
    },
  );

  test(
    'an old device cannot take over volume after switching or disconnecting',
    () async {
      await snapshot(desktop);
      connect.debugSetClientConnection(true, phone);
      expect(connect.remoteSnapshot, isNull);
      expect(modes.last['enabled'], false);
      await snapshot(desktop, revision: 2);
      await native('onRemoteVolumeDelta', 5);
      expect(connect.remoteSnapshot, isNull);
      await snapshot(phone, playing: false);
      expect(connect.shouldInterceptAndroidVolume, isFalse);
      await snapshot(phone, revision: 2);
      expect(modes.last['peerId'], phone.deviceId);
      await native('onRemoteVolumeDelta', 5, peerId: desktop.deviceId);
      await native('onRemoteVolumeChanged', 90, peerId: desktop.deviceId);
      await native('onRemoteMuteChanged', true, peerId: desktop.deviceId);
      expect(connect.commands, isEmpty);
      expect(connect.remoteEffectiveVolume, .25);
      await native('onRemoteVolumeDelta', 5);
      expect(connect.commands.single, (ConnectCommandAction.volumeDelta, .05));
      connect.commands.clear();
      connect.debugSetClientConnection(false, phone);
      await native('onRemoteVolumeChanged', 90);
      await native('onRemoteMuteChanged', false);
      expect(modes.last['peerId'], isNull);
      expect(connect.commands, isEmpty);
    },
  );

  test(
    'rapid output switches ignore late volume events from the previous peer',
    () async {
      const handoffs = bool.fromEnvironment('SONARA_STRESS') ? 200 : 4;
      await snapshot(desktop);
      for (var i = 0; i < handoffs; i++) {
        final stale = i.isEven ? desktop : phone;
        final active = i.isEven ? phone : desktop;
        connect.debugSetClientConnection(true, active);
        await snapshot(stale, volume: .9, revision: i + 2);
        expect(connect.shouldInterceptAndroidVolume, isFalse);
        await snapshot(active, volume: .4);
        expect(modes.last['peerId'], active.deviceId);
        await native('onRemoteVolumeDelta', -5, peerId: stale.deviceId);
        await native('onRemoteMuteChanged', true, peerId: stale.deviceId);
        expect(connect.commands, hasLength(i));
        expect(connect.remoteEffectiveVolume, .4);
        await native('onRemoteVolumeDelta', 5, peerId: active.deviceId);
        expect(connect.commands, hasLength(i + 1));
        expect(connect.commands.last, (ConnectCommandAction.volumeDelta, .05));
        // The idle phone drops the previous session's gain on peer change.
        expect((app.volume, app.muted), (1.0, false));
      }
      connect.debugSetClientConnection(false, null);
      await native('onRemoteVolumeChanged', 99, peerId: desktop.deviceId);
      expect(connect.commands, hasLength(handoffs));
      expect(modes.last['enabled'], false);
    },
  );

  test(
    'switching back immediately notifies listeners and releases the keys',
    () async {
      await snapshot(desktop);
      final outputs = <bool>[];
      connect.addListener(() => outputs.add(connect.isControllingRemote));
      connect.switchOutputToThisDevice();
      expect(outputs.last, false);
      expect(modes.last['enabled'], false);
      final count = connect.commands.length;
      await native('onRemoteVolumeDelta', 5);
      expect(connect.commands, hasLength(count));
    },
  );

  test(
    'replacing a socket releases its route before the next handshake',
    () async {
      await snapshot(desktop);
      await connect.connectToPeer(phone);
      await native('onRemoteVolumeDelta', 5);
      expect(connect.shouldInterceptAndroidVolume, isFalse);
      expect(connect.remoteSnapshot, isNull);
      expect(connect.commands, isEmpty);
    },
  );

  test(
    'a failed Android volume update retries the current mode once',
    () async {
      final retried = Completer<Map>();
      var attempts = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final mode = call.arguments as Map;
        if (mode['enabled'] == true) {
          attempts++;
          if (attempts == 1) {
            throw PlatformException(code: 'temporarily_unavailable');
          }
          if (!retried.isCompleted) retried.complete(mode);
        }
        return null;
      });
      await snapshot(desktop);
      final mode = await retried.future.timeout(const Duration(seconds: 2));
      expect(attempts, 2);
      expect(mode['volume'], 25);
      expect(mode['peerId'], desktop.deviceId);
    },
  );
}
