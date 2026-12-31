import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/mac_room_capture.dart';

void main() {
  const channel = MethodChannel('sonara/room_capture');
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const uid = 'iPhone / Continuity:1';
  late MacRoomCapture capture;
  late Completer<Object?> native;
  late Map<dynamic, dynamic> request;
  late List<int> cancellations;
  late int plays;

  Future<void> ready(int id) => messenger.handlePlatformMessage(
    channel.name,
    channel.codec.encodeMethodCall(MethodCall('captureReady', id)),
    (_) {},
  );

  Future<Map<String, Object?>?> record() => capture.record(
    deviceId: uid,
    durationMs: 7100,
    startSweep: () async {
      plays++;
    },
  );

  setUp(() {
    capture = MacRoomCapture(channel);
    native = Completer<Object?>();
    plays = 0;
    cancellations = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'listInputs':
          return [
            {'id': uid, 'name': 'iPhone'},
            {'id': 'built-in', 'name': 'Mac'},
            {'id': '', 'name': 'Empty UID'},
            null,
          ];
        case 'recordRawPcm':
          request = call.arguments as Map;
          return native.future;
        case 'cancel':
          cancellations.add(call.arguments['requestId'] as int);
          return null;
        default:
          throw MissingPluginException();
      }
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'uses the exact Continuity UID and starts only on its first PCM buffer',
    () async {
      expect(await capture.inputs(), {uid: 'iPhone', 'built-in': 'Mac'});
      final pending = record();
      expect(request['deviceId'], uid);
      expect(request['durationMs'], 7100);
      final id = request['requestId'] as int;
      expect(plays, 0);
      await ready(id - 1);
      expect(plays, 0);
      await ready(id);
      await ready(id);
      expect(plays, 1);
      native.complete({'ok': true, 'samples': Uint8List(4)});
      expect((await pending)?['samples'], Uint8List(4));
      expect(cancellations, isEmpty);
    },
  );

  test(
    'permission failure and missing readiness never start a sweep',
    () async {
      final denied = record();
      native.complete({'ok': false, 'error': 'permission_denied'});
      expect((await denied)?['error'], 'permission_denied');
      await ready(request['requestId'] as int);
      native = Completer<Object?>();
      final empty = record();
      native.complete({'ok': true});
      expect((await empty)?['error'], 'capture_failed');
      expect(plays, 0);
    },
  );

  test(
    'cancel releases a stalled call and prevents late callbacks on retry',
    () async {
      final first = record();
      final oldId = request['requestId'] as int;
      final stalled = native;
      await expectLater(record(), throwsStateError);
      await capture.cancel();
      native = Completer<Object?>();
      final second = record();
      expect((await first)?['error'], 'cancelled');
      expect(cancellations, [oldId]);
      stalled.complete({'ok': true});
      await ready(oldId);
      expect(plays, 0);
      await ready(request['requestId'] as int);
      expect(plays, 1);
      native.complete({'ok': true});
      expect((await second)?['ok'], isTrue);
      expect(cancellations, [oldId]);
    },
  );

  testWidgets(
    'a startup timeout cancels the device even without a native reply',
    (t) async {
      final pending = record();
      final id = request['requestId'] as int;
      await t.pump(const Duration(seconds: 10));
      expect((await pending)?['error'], 'capture_timeout');
      await ready(id);
      native.complete({'ok': true});
      expect(cancellations, [id]);
      expect(plays, 0);
    },
  );

  testWidgets('a stalled live measurement times out after startup', (t) async {
    final pending = capture.record(deviceId: '', durationMs: 5500);
    final id = request['requestId'] as int;
    expect(request['deviceId'], '');
    await t.pump(const Duration(seconds: 6));
    await ready(id);
    await t.pump(const Duration(seconds: 6));
    expect(cancellations, isEmpty);
    await t.pump(const Duration(seconds: 3));
    expect((await pending)?['error'], 'capture_timeout');
    expect(cancellations, [id]);
    native.complete({'ok': false});
  });

  test(
    'cancellation wins over a late playback error and native success',
    () async {
      final opening = Completer<void>();
      final pending = capture.record(
        deviceId: uid,
        durationMs: 7100,
        startSweep: () => opening.future,
      );
      final id = request['requestId'] as int;
      await ready(id);
      native.complete({'ok': true});
      await capture.cancel();
      opening.completeError(StateError('Player was disposed'));
      expect((await pending)?['error'], 'cancelled');
      expect(cancellations, [id]);
    },
  );

  test(
    'a sweep exception stops the recording and preserves the cause',
    () async {
      final pending = capture.record(
        deviceId: '',
        durationMs: 7100,
        startSweep: () async => throw StateError('Playback failed'),
      );
      final failed = expectLater(pending, throwsStateError);
      final id = request['requestId'] as int;
      await ready(id);
      await failed;
      expect(cancellations, [id]);
      native.complete({'ok': false, 'error': 'cancelled'});
    },
  );

  test(
    'channel failure during recording and cancel still releases the owner',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'offline'),
      );
      expect((await record())?['error'], 'capture_failed');
      expect((await record())?['error'], 'capture_failed');
      expect(plays, 0);
    },
  );
}
