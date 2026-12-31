// Copyright (c) 2026 Sonara contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/connect_controller.dart';
import 'package:sonara/extensions/iphone_sweep.dart';
import 'package:sonara/state.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

const _timeout = Duration(seconds: 5);
final _response = <String, Object?>{
  'curve': [for (var i = 0; i < 64; i++) i < 15 ? 8.0 : -1.0],
  'snr': 40.0,
  'agc': false,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ConnectController connect;
  late ConnectServer mic;
  late NegotiatedSession session;
  late StreamIterator<ConnectMessage> incoming;
  late Completer<void> left;

  Future<String> next(ConnectMessageType type) async {
    expect(await incoming.moveNext().timeout(_timeout), isTrue);
    expect(incoming.current.type, type);
    return incoming.current.id;
  }

  void reply(
    ConnectMessageType type,
    String id, [
    Map<String, Object?> payload = const {},
  ]) {
    mic.peers.single.socket.add(
      ConnectMessage(type: type, id: id, payload: payload).encode(),
    );
  }

  group('Mac with a paired iPhone over TLS', () {
    setUp(() async {
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previous);
      final identity = SelfSignedTlsIdentity.generate();
      final pairing = PairingManager();
      final stream = StreamController<ConnectMessage>();
      incoming = StreamIterator(stream.stream);
      addTearDown(() async {
        await incoming.cancel();
        await stream.close();
      });
      mic = ConnectServer(
        identity: identity,
        pairingManager: pairing,
        mediaWhitelist: LocalMediaWhitelist(),
        deviceId: 'mic',
        deviceName: 'Test iPhone',
        capabilities: {
          ConnectCapability.roomCalibration,
          ConnectCapability.roomCalibrationMicrophone,
        },
        diagnostics: DiagnosticLog(),
        onMessage: (peer, message) async {
          if (message.type.isCalibration) stream.add(message);
        },
      );
      await mic.start(port: 0, bindAddress: InternetAddress.loopbackIPv4);
      addTearDown(mic.stop);
      final app = AppState();
      addTearDown(app.dispose);
      connect = app.connect;
      // Do not bind a public port or start discovery for this outbound-only test.
      await connect.setEnabled(false);
      await connect.init();
      connect.config = connect.config.copyWith(enabled: true);
      final joined = Completer<NegotiatedSession>();
      left = Completer<void>();
      connect.addListener(() {
        final peers = connect.calibrationPeers;
        if (peers.isNotEmpty && !joined.isCompleted) {
          joined.complete(peers.keys.single);
        } else if (peers.isEmpty && joined.isCompleted && !left.isCompleted) {
          left.complete();
        }
      });
      final peer = await connect.pairManual(
        hosts: ['127.0.0.1'],
        port: mic.port,
        fingerprintSha256: identity.fingerprintSha256,
        code: pairing.rotateCode(),
      );
      expect(peer, isNotNull, reason: connect.statusMessage);
      session = await joined.future.timeout(_timeout);
      expect(connect.calibrationPeers[session], 'Test iPhone');
    });

    test('only matching consent starts playback once and returns the measured curve', () async {
      final sweep = IPhoneSweep(connect, session);
      final started = Completer<void>();
      var plays = 0;
      final result = sweep.run(() async {
        plays++;
        started.complete();
      });
      final id = await next(ConnectMessageType.roomCalPrepare);
      final stale = NegotiatedSession(
        protocolVersion: session.protocolVersion,
        capabilities: session.capabilities,
        peerDeviceId: session.peerDeviceId,
        peerDeviceName: session.peerDeviceName,
      );
      // Even a replaced session for the same paired device cannot consent.
      final deliver = connect.onCalibrationMessage!;
      deliver(
        stale,
        ConnectMessage(type: ConnectMessageType.roomCalReady, id: id),
      );
      deliver(
        session,
        ConnectMessage(type: ConnectMessageType.roomCalReady, id: '${id}_old'),
      );
      deliver(
        session,
        ConnectMessage(
          type: ConnectMessageType.roomCalSweepDone,
          id: id,
          payload: {..._response, 'curve': List.filled(64, 0.0)},
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(plays, 0);
      expect(
        connect.sendCalibration(
          stale,
          ConnectMessage(type: ConnectMessageType.roomCalPrepare, id: id),
        ),
        isFalse,
      );
      reply(ConnectMessageType.roomCalReady, id);
      reply(ConnectMessageType.roomCalReady, id);
      await started.future.timeout(_timeout);
      deliver(
        stale,
        ConnectMessage(type: ConnectMessageType.roomCalCancel, id: id),
      );
      reply(ConnectMessageType.roomCalSweepDone, id, _response);
      final measurement = await result.timeout(_timeout);
      expect(plays, 1);
      expect(measurement!.ok, isTrue);
      expect(measurement.metadata.measuredCurveDb, _response['curve']);
      expect(measurement.metadata.captureSource, 'connect_iphone');
      expect(measurement.fittedPeq.active, isTrue);
      expect(sweep.error, isEmpty);
      expect(connect.onCalibrationMessage, isNull);
    });

    test(
      'a malformed curve after playback cannot generate a profile',
      () async {
        final sweep = IPhoneSweep(connect, session);
        final started = Completer<void>();
        final result = sweep.run(() async => started.complete());
        final id = await next(ConnectMessageType.roomCalPrepare);
        reply(ConnectMessageType.roomCalReady, id);
        await started.future.timeout(_timeout);
        reply(ConnectMessageType.roomCalSweepDone, id, {
          ..._response,
          'curve': List.filled(63, 1.0),
        });
        expect(await result.timeout(_timeout), isNull);
        expect(sweep.error, 'capture_failed');
        expect(connect.onCalibrationMessage, isNull);
      },
    );

    test('the phone can decline before playback', () async {
      final sweep = IPhoneSweep(connect, session);
      final result = sweep.run(() async => fail('played without consent'));
      final id = await next(ConnectMessageType.roomCalPrepare);
      reply(ConnectMessageType.roomCalCancel, id, {
        'error': 'permission_denied',
      });
      expect(await result.timeout(_timeout), isNull);
      expect(sweep.error, 'permission_denied');
      expect(connect.onCalibrationMessage, isNull);
    });

    test('cancelling on the Mac notifies only the pending request', () async {
      final sweep = IPhoneSweep(connect, session);
      final result = sweep.run(() async => fail('played after cancel'));
      final id = await next(ConnectMessageType.roomCalPrepare);
      sweep.cancel();
      expect(await next(ConnectMessageType.roomCalCancel), id);
      expect(await result.timeout(_timeout), isNull);
      expect(sweep.error, 'cancelled');
      expect(connect.onCalibrationMessage, isNull);
    });

    test(
      'disabling or disconnecting retires a pending microphone session',
      () async {
        const request = ConnectMessage(
          type: ConnectMessageType.roomCalPrepare,
          id: 'm1',
        );
        connect.config = connect.config.copyWith(enabled: false);
        expect(connect.calibrationPeers, isEmpty);
        expect(connect.sendCalibration(session, request), isFalse);
        connect.config = connect.config.copyWith(enabled: true);
        final sweep = IPhoneSweep(connect, session);
        final result = sweep.run(() async => fail('played after disconnect'));
        await next(ConnectMessageType.roomCalPrepare);
        await connect.disconnectClient();
        await left.future.timeout(_timeout);
        expect(await result.timeout(_timeout), isNull);
        expect(sweep.error, 'disconnected');
        expect(connect.sendCalibration(session, request), isFalse);
        expect(connect.onCalibrationMessage, isNull);
      },
    );
  }, skip: !Platform.isMacOS);
}
