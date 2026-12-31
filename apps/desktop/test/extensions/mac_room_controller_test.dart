import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/ext_settings_widgets.dart';
import 'package:sonara/extensions/room_acoustics_ui.dart';
import 'package:sonara/l10n/l10n.dart';
import 'package:sonara/pages/settings.dart';
import 'package:sonara/state.dart';

import '../helpers/fakes.dart';
import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('sonara/room_capture');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUpAll(prepareEnv);

  group('Mac room acoustics', () {
    late AppState app;
    late bool allowed;
    late bool headphones;
    late List<MethodCall> calls;
    late Future<Map<String, Object?>> Function(Map args) record;
    setUp(() async {
      calls = [];
      allowed = false;
      headphones = false;
      record = (_) async => {'ok': false, 'error': 'input_unavailable'};
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'requestPermission' => allowed,
          'headphones' => headphones,
          'listInputs' => [
            {'id': 'phone', 'name': 'Test iPhone'},
          ],
          'probe' => {
            'available': true,
            'headphones': headphones,
            'deviceName': 'Test iPhone',
          },
          'recordRawPcm' => await record(call.arguments as Map),
          'cancel' => null,
          _ => throw MissingPluginException(),
        };
      });
      app = AppState()
        ..playing = false
        ..muted = false
        ..volume = 0.3;
      final room = app.roomAcoustics;
      await room.init();
      await room.setExperimentalEnabled(true);
      await room.setRoomAcousticsEnabled(true);
      await room.setAutoRoomSensing(false);
      await room.clearActiveCalibration();
    });
    tearDown(() async {
      app.dispose();
      messenger.setMockMethodCallHandler(channel, null);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });

    test(
      'a denied mic never records and reselecting a room needs its own opt-in',
      () async {
        final room = app.roomAcoustics;
        await room.setAutoRoomSensing(true);
        expect(room.autoSenseEnabled, isFalse);
        expect(room.lastCalibrationError, 'permission_denied');
        expect(calls.where((c) => c.method == 'recordRawPcm'), isEmpty);
        allowed = true;
        await room.setAutoRoomSensing(true);
        expect(room.autoSenseEnabled, isTrue);
        await room.addRoom('Listening room');
        expect(room.autoSenseEnabled, isFalse);
      },
    );

    test(
      'selecting Continuity records only on the chosen input and fits a curve',
      () async {
        final room = app.roomAcoustics;
        await room.refreshMacInputs();
        await room.selectMacInput('phone');
        allowed = true;
        app.playing = true;
        final rng = Random(21);
        final samples = Float32List(48000 * 5);
        for (var i = 0; i < samples.length; i++) {
          samples[i] = (rng.nextDouble() - .5) * .1;
        }
        record = (args) async {
          expect(args['deviceId'], 'phone');
          return {'ok': true, 'samples': samples.buffer.asUint8List()};
        };
        final result = await room.runMusicSensing();
        expect(result?.ok, isTrue, reason: room.lastCalibrationError);
        expect(room.activeRoom?.metadata?.captureSource, 'ambient_music');
        expect(room.activeRoom?.metadata?.isLosslessRaw, isFalse);
        expect(room.activeRoom?.metadata?.measuredCurveDb, hasLength(64));
        expect(app.playing, isTrue);
      },
    );

    test('headphones and cancellation preserve the current room', () async {
      final room = app.roomAcoustics;
      allowed = true;
      headphones = true;
      app.playing = true;
      await room.runMusicSensing();
      expect(calls.where((c) => c.method == 'recordRawPcm'), isEmpty);
      headphones = false;
      final started = Completer<void>();
      final finished = Completer<Map<String, Object?>>();
      record = (_) {
        started.complete();
        return finished.future;
      };
      final attempt = room.speakerMovedResense();
      await started.future.timeout(const Duration(seconds: 2));
      await room.cancelCalibration();
      finished.complete({'ok': false});
      expect(await attempt, isNull);
      expect(room.activeRoom?.hasMeasuredCalibration, isFalse);
      expect(room.sensingMusic, isFalse);
    });

    testWidgets(
      'calibration picker and scrollable wizard expose iPhone options',
      (t) async {
        setTestViewport(t, 1180, 770);
        openSettings(app, SettingsTab.experimental);
        await t.pumpWidget(appFor(app, child: const SettingsPage()));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('room-input-phone')), findsOneWidget);
        final wizard = find.byWidgetPredicate(
          (w) => w is ExtActionChip && w.label == L.roomSweepButton,
        );
        await t.ensureVisible(wizard);
        await t.pumpAndSettle();
        await t.tap(wizard);
        await t.pumpAndSettle();
        expect(find.byType(ExperimentalSettingsSection), findsOneWidget);
        expect(
          find.byKey(const ValueKey('room-input-phone')),
          findsNWidgets(2),
        );
        expect(find.text(L.roomPhoneHelp, findRichText: true), findsWidgets);
        expect(t.takeException(), isNull);
        await t.tapAt(const Offset(20, 20));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('room-input-phone')), findsOneWidget);
      },
    );
  }, skip: !Platform.isMacOS);
}
