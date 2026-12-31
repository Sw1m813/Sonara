// Copyright (c) 2026 Sonara contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart';
import 'package:sonara/extensions/room_acoustics_controller.dart';
import 'package:sonara/ios/room.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/state.dart';

class _LocalPlayer extends AppState {
  @override
  void pause() {
    playing = false;
    notifyListeners();
  }

  @override
  void play() {
    playing = true;
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('sonara/room_capture');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _LocalPlayer app;
  late RoomAcousticsController room;
  late bool allowed;
  late bool headphones;
  late List<MethodCall> calls;
  late Future<Map<String, Object?>> Function(Map args) capture;

  setUp(() async {
    allowed = true;
    headphones = false;
    calls = [];
    capture = (args) async => {'ok': false, 'error': 'capture_failed'};
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'requestPermission' || 'hasPermission' => allowed,
        'isHeadphoneConnected' => headphones,
        'recordRawPcm' => await capture(call.arguments as Map),
        'cancel' => null,
        _ => throw MissingPluginException(),
      };
    });
    app = _LocalPlayer();
    app.queue = [
      Track.of(const m.Track(id: '1', name: 'Local', source: 'local')),
    ];
    app.index = 0;
    app.playing = false;
    room = RoomAcousticsController(app, ios: true);
    await room.init();
    await iosRoomCommand(room, 'room.enable', false);
    await iosRoomCommand(room, 'room.enable', true);
    await room.clearActiveCalibration();
    calls.clear();
  });

  tearDown(() async {
    room.dispose();
    app.queue = [];
    app.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    await Future<void>.delayed(const Duration(milliseconds: 45));
  });

  test('local room settings do not grant automatic recording', () async {
    expect(iosRoomState(room)['automatic'], isFalse);
    app.play();
    await room.runMusicSensing(silentAuto: true);
    expect(calls, isEmpty);
    allowed = false;
    await iosRoomCommand(room, 'room.automatic', true);
    expect(iosRoomState(room)['error'], 'permission_denied');
    expect(room.autoSenseEnabled, isFalse);
    await iosRoomCommand(room, 'room.sweep', 1);
    expect(app.playing, isTrue);
    expect(calls.map((c) => c.method), [
      'requestPermission',
      'requestPermission',
    ]);
  });

  test(
    'external output, background and Mac measurement exclude local capture',
    () async {
      headphones = true;
      await room.iosEnvironmentChanged();
      expect(iosRoomState(room)['external'], isTrue);
      await room.runLocalSweepCalibration();
      headphones = false;
      await room.iosEnvironmentChanged(background: true);
      await room.runLocalSweepCalibration();
      await room.iosEnvironmentChanged(background: false);
      room.remoteMeasuring = true;
      await room.runLocalSweepCalibration();
      expect(calls.map((c) => c.method).toSet(), {'isHeadphoneConnected'});
    },
  );

  test('automatic sensing only follows the room that opted in', () async {
    final initial = room.activeRoom!.id;
    await room.setIOSAutomatic(true);
    expect(room.autoSenseEnabled, isTrue);
    await room.selectRoom(room.rooms.firstWhere((r) => r.id != initial).id);
    expect(room.autoSenseEnabled, isFalse);
    await room.selectRoom(initial);
    expect(room.autoSenseEnabled, isTrue);
  });

  test(
    'a complete sweep reaches the DSP, applies and restores playback',
    () async {
      app.play();
      capture = (args) async {
        expect(app.playing, isFalse);
        final reference = args['sweep'] as Uint8List;
        expect(reference.length, 312000 * 4);
        final bytes = Uint8List(7100 * 48 * 4);
        bytes.setAll(150 * 48 * 4, reference);
        return {'ok': true, 'sampleRateHz': 48000, 'samples': bytes};
      };
      final result = await room.runLocalSweepCalibration();
      expect(result?.ok, isTrue, reason: room.lastCalibrationError);
      expect(room.activeRoom?.metadata?.measurementPoints, 1);
      expect(room.activeRoom?.metadata?.isLosslessRaw, isFalse);
      expect(iosRoomState(room)['calibrated'], isTrue);
      expect(room.calibrating, isFalse);
      expect(app.playing, isTrue);
    },
  );

  test('cancel between points does not take another measurement', () async {
    final waiting = Completer<void>();
    room.addListener(() {
      if (room.calibrationPhase == 'next_point' && !waiting.isCompleted) {
        waiting.complete();
      }
    });
    capture = (args) async => {
      'ok': true,
      'sampleRateHz': 48000,
      'samples': args['sweep'],
    };
    final attempt = room.runLocalSweepCalibration(points: 3);
    await waiting.future.timeout(const Duration(seconds: 2));
    await room.cancelCalibration();
    expect(await attempt, isNull);
    expect(calls.where((call) => call.method == 'recordRawPcm'), hasLength(1));
    expect(iosRoomState(room)['calibrated'], isFalse);
  });

  test(
    'an interrupted sweep cannot resume playback or apply a correction',
    () async {
      app.play();
      capture = (_) async => {'ok': false, 'error': 'interrupted'};
      expect(await room.runLocalSweepCalibration(), isNull);
      expect(room.lastCalibrationError, 'interrupted');
      expect(app.playing, isFalse);
      expect(room.calibrating, isFalse);
      expect(room.activeRoom?.hasMeasuredCalibration, isFalse);
    },
  );

  test(
    'opting in while playing triggers a short, permission-checked capture',
    () async {
      app.play();
      final started = Completer<void>();
      capture = (args) async {
        expect(args['durationMs'], 5500);
        expect(args.containsKey('sweep'), isFalse);
        started.complete();
        return {'ok': false, 'error': 'low_coherence'};
      };
      await iosRoomCommand(room, 'room.automatic', true);
      await started.future.timeout(const Duration(seconds: 6));
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(
        calls.where((call) => call.method == 'requestPermission'),
        hasLength(1),
      );
      expect(room.sensingMusic, isFalse);
      expect(room.lastCalibrationError, 'low_coherence');
      expect(app.playing, isTrue);
    },
  );
}
