import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/connect_controller.dart';
import 'package:sonara/ios/mac_calibration.dart';
import 'package:sonara/state.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

NegotiatedSession _mac() => NegotiatedSession(
  protocolVersion: 1,
  capabilities: const {ConnectCapability.roomCalibration},
  peerDeviceId: 'desk',
  peerDeviceName: 'Test Mac',
);

class _Connection extends ChangeNotifier implements ConnectController {
  @override
  final calibrationPeers = {_mac(): 'Test Mac'};
  @override
  void Function(NegotiatedSession, ConnectMessage)? onCalibrationMessage;
  final sent = <ConnectMessage>[];
  @override
  bool sendCalibration(NegotiatedSession session, ConnectMessage msg) {
    if (!calibrationPeers.containsKey(session)) return false;
    sent.add(msg);
    return true;
  }

  void receive(ConnectMessageType type, {String id = 'a'}) =>
      onCalibrationMessage!(
        calibrationPeers.keys.first,
        ConnectMessage(type: type, id: id),
      );
  void reconnect() {
    calibrationPeers.clear();
    calibrationPeers[_mac()] = 'Test Mac';
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Phone extends AppState {
  @override
  _Connection get connect => _testConnection;
  final _testConnection = _Connection();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('sonara/room_capture');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _Phone app;
  late MacCalibration mic;
  late _Connection link;
  late List<String> calls;

  setUp(() {
    app = _Phone()..playing = false;
    link = app.connect;
    calls = [];
    mic = MacCalibration(app, () {})..init();
    link.receive(ConnectMessageType.roomCalPrepare);
    expect(mic.state['macPhase'], 'pending');
    expect(mic.state['macName'], 'Test Mac');
  });
  test('an old tap does not authorize a replacement request', () async {
    final old = mic.state['macRequest'] as int;
    link.receive(ConnectMessageType.roomCalCancel);
    link.receive(ConnectMessageType.roomCalPrepare, id: 'b');
    await mic.accept(old);
    expect(mic.state['macPhase'], 'pending');
    expect(app.roomAcoustics.remoteMeasuring, isFalse);
    expect(link.sent, isEmpty);
  });

  tearDown(() async {
    await mic.cancel();
    app.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('no microphone access before acceptance and no capture on permission denial', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return false;
    });
    expect(calls, isEmpty);
    link.receive(ConnectMessageType.roomCalCancel, id: 'unrelated');
    expect(mic.busy, isTrue);
    await mic.accept(mic.state['macRequest'] as int);
    expect(calls, ['requestPermission']);
    expect(mic.state['macError'], 'permission_denied');
    expect(link.sent.single.type, ConnectMessageType.roomCalCancel);
    expect(app.roomAcoustics.remoteMeasuring, isFalse);
  });

  test(
    'a disconnect while waiting for permission invalidates the consent',
    () async {
      final permission = Completer<bool>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return permission.future;
      });
      final recording = mic.accept(mic.state['macRequest'] as int);
      link.reconnect();
      permission.complete(true);
      await recording;
      expect(calls, ['requestPermission']);
      expect(link.sent, isEmpty);
      expect(mic.busy, isFalse);
    },
  );

  test('a cancelled capture cannot return data to the Mac', () async {
    final capture = Completer<void>();
    final started = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'requestPermission') return true;
      if (call.method == 'recordRawPcm') {
        started.complete();
        await capture.future;
      }
      return null;
    });
    final recording = mic.accept(mic.state['macRequest'] as int);
    await started.future;
    await mic.cancel();
    capture.complete();
    await recording;
    expect(calls, ['requestPermission', 'recordRawPcm', 'cancel']);
    expect(link.sent.single.type, ConnectMessageType.roomCalCancel);
    expect(mic.busy, isFalse);
    expect(app.roomAcoustics.remoteMeasuring, isFalse);
  });

  test(
    'one accepted request yields only a curve with no raw samples',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'requestPermission') return true;
        if (call.method != 'recordRawPcm') return null;
        final args = call.arguments as Map;
        expect(args['durationMs'], 8000);
        expect(args.containsKey('sweep'), isFalse);
        final ready = channel.codec.encodeMethodCall(
          MethodCall('captureReady', args['requestId']),
        );
        for (var i = 0; i < 2; i++) {
          await messenger.handlePlatformMessage(channel.name, ready, (_) {});
        }
        expect(link.sent.single.type, ConnectMessageType.roomCalReady);
        final pcm = Float32List(48000 * 8)
          ..setAll(10000, generateCalibrationSweep().samples);
        return {
          'ok': true,
          'sampleRateHz': 48000,
          'samples': pcm.buffer.asUint8List(),
        };
      });
      await mic.accept(mic.state['macRequest'] as int);
      expect(calls, ['requestPermission', 'recordRawPcm']);
      expect(mic.state['macPhase'], 'sent', reason: mic.state.toString());
      expect(link.sent, hasLength(2));
      final response = link.sent.last;
      expect(response.type, ConnectMessageType.roomCalSweepDone);
      expect(response.id, 'a');
      expect(response.payload.keys, unorderedEquals(['curve', 'agc', 'snr']));
      final parsed = ConnectMessage.tryDecode(response.encode())!;
      final fitted = fitPhoneRoomResponse(parsed.payload);
      expect(fitted?.metadata.measuredCurveDb, hasLength(64));
      expect(fitted?.metadata.isLosslessRaw, isFalse);
      expect(fitted?.metadata.captureSource, 'connect_iphone');
      expect(mic.busy, isFalse);
    },
  );
}
