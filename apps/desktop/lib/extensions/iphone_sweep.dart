import 'dart:async';
import 'dart:math';

import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import 'connect_controller.dart';

/// One foreground measurement, bound to a single authenticated WebSocket.
/// The Mac plays only after the user has accepted on the phone and its
/// microphone has started. No unsolicited messages can apply a profile.
class IPhoneSweep {
  IPhoneSweep(this.connect, this.session);
  final ConnectController connect;
  final NegotiatedSession session;
  final _id =
      'sweep-${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}';
  final _ready = Completer<bool>();
  final _result = Completer<RoomCalibrationResult?>();
  String error = '';
  bool _playing = false;
  bool get connected => connect.calibrationPeers.containsKey(session);

  void _checkConnection() {
    if (!connected) cancel('disconnected');
  }

  void _receive(NegotiatedSession from, ConnectMessage message) {
    if (!identical(from, session) ||
        message.id != _id ||
        !connected ||
        _result.isCompleted) {
      return;
    }
    if (message.type == ConnectMessageType.roomCalCancel) {
      final code = message.payload['error'];
      cancel(code is String && code.length <= 48 ? code : 'cancelled', false);
    } else if (message.type == ConnectMessageType.roomCalReady &&
        !_ready.isCompleted) {
      _ready.complete(true);
    } else if (message.type == ConnectMessageType.roomCalSweepDone &&
        _playing) {
      final result = fitPhoneRoomResponse(message.payload);
      if (result == null) error = 'capture_failed';
      _result.complete(result);
    }
  }

  void cancel([String reason = 'cancelled', bool send = true]) {
    if (_result.isCompleted) return;
    error = reason;
    if (!_ready.isCompleted) _ready.complete(false);
    _result.complete(null);
    if (send && connected) {
      connect.sendCalibration(
        session,
        ConnectMessage(type: ConnectMessageType.roomCalCancel, id: _id),
      );
    }
  }

  Future<RoomCalibrationResult?> run(Future<void> Function() play) async {
    connect.onCalibrationMessage = _receive;
    connect.addListener(_checkConnection);
    try {
      if (!connected ||
          !connect.sendCalibration(
            session,
            ConnectMessage(type: ConnectMessageType.roomCalPrepare, id: _id),
          )) {
        cancel('disconnected');
        return null;
      }
      final granted = await _ready.future.timeout(
        const Duration(seconds: 65),
        onTimeout: () {
          cancel('timeout');
          return false;
        },
      );
      if (!granted || _result.isCompleted || !connected) return null;
      _playing = true;
      await play();
      return await _result.future.timeout(
        const Duration(seconds: 18),
        onTimeout: () {
          cancel('timeout');
          return null;
        },
      );
    } finally {
      if (!_result.isCompleted) cancel();
      connect.removeListener(_checkConnection);
      if (connect.onCalibrationMessage == _receive) {
        connect.onCalibrationMessage = null;
      }
    }
  }
}
