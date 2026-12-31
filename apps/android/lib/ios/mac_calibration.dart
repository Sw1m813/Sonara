// Copyright (c) 2026 Sonara contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../state.dart';

/// Only an explicit tap in the foreground may open the microphone. Keep the
/// recording on this device. The Mac gets a fixed-size response curve.
class MacCalibration {
  MacCalibration(this.app, this.changed);

  final AppState app;
  final void Function() changed;
  static const _channel = MethodChannel('sonara/room_capture');
  NegotiatedSession? _session;
  String _id = '';
  String _name = '';
  String _phase = 'idle';
  String _error = '';
  int _generation = 0;
  bool _recording = false;
  bool _closing = false;
  Timer? _timer;

  bool get busy => _session != null || _closing;
  Map<String, Object?> get state => {
    'macPhase': _phase,
    'macRequest': _generation,
    'macName': _name,
    'macError': _error,
  };

  void init() {
    app.connect.onCalibrationMessage = _receive;
    app.connect.addListener(_checkConnection);
    app.addListener(_checkPlayback);
  }

  void _checkConnection() {
    if (_session != null &&
        !app.connect.calibrationPeers.containsKey(_session)) {
      unawaited(_end('disconnected', notifyPeer: false));
    }
  }

  void _checkPlayback() {
    if (_session != null && _phase == 'capturing' && app.playing) {
      unawaited(_end('busy'));
    }
  }

  void _receive(NegotiatedSession session, ConnectMessage message) {
    final name = app.connect.calibrationPeers[session];
    if (name == null) return;
    if (message.type == ConnectMessageType.roomCalCancel) {
      if (identical(session, _session) && _id == message.id) {
        unawaited(_end('', notifyPeer: false));
      }
      return;
    }
    if (message.type != ConnectMessageType.roomCalPrepare) return;
    if (busy) {
      if (identical(session, _session) && _id == message.id) return;
      app.connect.sendCalibration(
        session,
        ConnectMessage(
          type: ConnectMessageType.roomCalCancel,
          id: message.id,
          payload: const {'error': 'busy'},
        ),
      );
      return;
    }
    ++_generation;
    _session = session;
    _id = message.id;
    _name = name;
    _phase = 'pending';
    _error = '';
    _timer = Timer(
      const Duration(seconds: 60),
      () => unawaited(_end('timeout')),
    );
    changed();
  }

  bool _send(
    ConnectMessageType type, [
    Map<String, Object?> payload = const {},
  ]) {
    final session = _session;
    return session != null &&
        app.connect.sendCalibration(
          session,
          ConnectMessage(type: type, id: _id, payload: payload),
        );
  }

  Future<void> cancel() => _end('');

  Future<void> _end(
    String error, {
    bool notifyPeer = true,
    bool sent = false,
  }) async {
    if (_session == null) return;
    _closing = true;
    ++_generation;
    _timer?.cancel();
    if (notifyPeer) {
      _send(ConnectMessageType.roomCalCancel, {
        'error': error.isEmpty ? 'cancelled' : error,
      });
    }
    _session = null;
    _phase = sent
        ? 'sent'
        : error.isEmpty
        ? 'idle'
        : 'failed';
    _error = error;
    if (_recording) {
      _recording = false;
      _channel.setMethodCallHandler(null);
      try {
        await _channel.invokeMethod<void>('cancel');
      } catch (_) {
        // The native session also cancels itself on background or interruption.
      }
    }
    app.roomAcoustics.remoteMeasuring = false;
    _closing = false;
    changed();
  }

  Future<void> accept(int request) async {
    // Bind the SwiftUI tap to exactly the prompt the user saw.
    if (request != _generation) return;
    if (_phase != 'pending' || _session == null || _closing) return;
    final ra = app.roomAcoustics;
    if (ra.sensingMusic || ra.calibrating || app.playing) return _end('busy');
    ra.remoteMeasuring = true;
    final token = ++_generation;
    _phase = 'capturing';
    _timer?.cancel();
    _timer = Timer(
      const Duration(seconds: 28),
      () => unawaited(_end('timeout')),
    );
    changed();
    try {
      final granted = await _channel.invokeMethod<bool>('requestPermission');
      if (token != _generation) return;
      if (granted != true) return await _end('permission_denied');
      if (app.playing || !app.connect.calibrationPeers.containsKey(_session)) {
        return await _end('disconnected');
      }
      var ready = false;
      _recording = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method != 'captureReady' ||
            call.arguments != token ||
            token != _generation ||
            ready ||
            !_recording) {
          return;
        }
        ready = true;
        if (!_send(ConnectMessageType.roomCalReady)) await _end('disconnected');
      });
      final data = await _channel.invokeMapMethod<String, Object?>(
        'recordRawPcm',
        {'requestId': token, 'durationMs': 8000},
      );
      if (token != _generation) return;
      _recording = false;
      _channel.setMethodCallHandler(null);
      final raw = data?['samples'];
      if (!ready ||
          data?['ok'] != true ||
          data?['sampleRateHz'] != 48000 ||
          raw is! Uint8List ||
          raw.length < 48000 * 7 * 4 ||
          raw.length % 4 != 0) {
        return await _end('capture_failed');
      }
      _phase = 'analyzing';
      changed();
      final result = await _measure(
        Uint8List.fromList(raw).buffer.asFloat32List(),
      );
      if (token != _generation) return;
      if (!result.ok) return await _end(result.errorCode ?? 'capture_failed');
      final sent = _send(
        ConnectMessageType.roomCalSweepDone,
        roomResponsePayload(result),
      );
      return await _end(
        sent ? '' : 'disconnected',
        notifyPeer: false,
        sent: sent,
      );
    } catch (_) {
      if (token == _generation) await _end('capture_failed');
    }
  }
}

Future<RoomCalibrationResult> _measure(Float32List pcm) => Isolate.run(
  () => analyzeRoomCapture(
    recordings: [pcm],
    stimulus: generateCalibrationSweep(),
    captureSource: 'connect_iphone',
    isLosslessRaw: false,
  ),
);
