import 'dart:async';

import 'package:flutter/services.dart';

/// The Mac exposes Continuity microphones alongside local audio inputs.
/// The device UID is passed to the capture session, never to the system mixer.
class MacRoomCapture {
  MacRoomCapture(this.channel);

  final MethodChannel channel;
  static int _nextRequest = 0;
  Future<void> Function()? _cancel;

  Future<Map<String, String>> inputs() async {
    final devices = await channel
        .invokeListMethod<Object?>('listInputs')
        .timeout(const Duration(seconds: 5));
    return {
      for (final item in devices ?? const [])
        if (item case {'id': final String id, 'name': final String name})
          if (id.isNotEmpty && name.isNotEmpty) id: name,
    };
  }

  /// Arm playback only after the first real PCM buffer. A wireless mic can
  /// take several seconds to connect. Ignore stale callbacks after cancel.
  Future<Map<String, Object?>?> record({
    required String deviceId,
    required int durationMs,
    Future<void> Function()? startSweep,
  }) async {
    if (_cancel != null) throw StateError('Capture already in progress');
    final id = ++_nextRequest;
    final done = Completer<Map<String, Object?>?>();
    final released = Completer<void>();
    Future<void>? sweep;
    Future<void>? stopping;
    Timer? deadline;

    void abort(String code, [Object? cause, StackTrace? stack]) {
      if (done.isCompleted) return;
      if (cause == null) {
        done.complete({'ok': false, 'error': code});
      } else {
        done.completeError(cause, stack);
      }
      stopping = _stopNative(id);
    }

    Future<void> readPcm() async {
      try {
        final response = await channel.invokeMapMethod<String, Object?>(
          'recordRawPcm',
          {'requestId': id, 'deviceId': deviceId, 'durationMs': durationMs},
        );
        if (done.isCompleted) return;
        if (response?['ok'] == true && startSweep != null) {
          if (sweep == null) {
            abort('capture_failed');
            return;
          }
          await sweep;
        }
        if (!done.isCompleted) done.complete(response);
      } catch (_) {
        abort('capture_failed');
      }
    }

    _cancel = () {
      abort('cancelled');
      // A caller can retry immediately after awaiting cancel(). Wait until
      // the previous handler has been detached and its owner released.
      return released.future;
    };
    try {
      // The native startup deadline is eight seconds. Keep our own watchdog
      // in case the channel dies before acknowledging startup or completion.
      deadline = Timer(
        const Duration(seconds: 9),
        () => abort('capture_timeout'),
      );
      channel.setMethodCallHandler((call) async {
        if (call.method != 'captureReady' ||
            call.arguments != id ||
            done.isCompleted ||
            sweep != null) {
          return;
        }
        deadline?.cancel();
        deadline = Timer(
          Duration(milliseconds: durationMs + 3000),
          () => abort('capture_timeout'),
        );
        sweep = Future<void>.sync(() => startSweep?.call()).catchError(
          (Object error, StackTrace stack) =>
              abort('capture_failed', error, stack),
        );
      });
      unawaited(readPcm());
      return await done.future;
    } finally {
      deadline?.cancel();
      try {
        channel.setMethodCallHandler(null);
        await stopping;
      } finally {
        _cancel = null;
        released.complete();
      }
    }
  }

  Future<void> cancel() async => _cancel?.call();

  Future<void> _stopNative(int id) async {
    try {
      await channel
          .invokeMethod<void>('cancel', {'requestId': id})
          .timeout(const Duration(seconds: 1));
    } catch (_) {
      // Even if the engine detached we must release the Dart request.
    }
  }
}
