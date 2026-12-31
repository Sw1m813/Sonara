// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

part of 'room_acoustics_controller.dart';

// Keep the DSP off the host isolate so SwiftUI can cancel during analysis.
Future<MusicSensingResult> _analyzeIOSMusic(Float32List samples) => Isolate.run(
  () => analyzeAmbientMusicCapture(
    microphone: samples,
    sampleRate: 48000,
    bitDepth: 32,
    isLosslessRaw: false,
  ),
);

Future<RoomCalibrationResult> _analyzeIOSSweep(
  List<Float32List> recordings,
  CalibrationSweepStimulus stimulus,
) => Isolate.run(
  () => analyzeRoomCapture(
    recordings: recordings,
    stimulus: stimulus,
    captureSource: 'local_mic',
    isLosslessRaw: false,
    bitDepth: 32,
  ),
);

extension IOSRoomCapture on RoomAcousticsController {
  Future<void> setIOSAutomatic(bool enabled) async {
    if (!_ios || calibrating || sensingMusic) return;
    lastCalibrationError = null;
    _autoSenseTimer?.cancel();
    if (enabled) {
      final target = activeRoom?.id;
      if (!_eligibleForCapture || target == null) return;
      final allowed = await RoomAcousticsController._channel.invokeMethod<bool>(
        'requestPermission',
      );
      if (!_eligibleForCapture || target != activeRoom?.id) return;
      if (allowed != true) {
        lastCalibrationError = 'permission_denied';
        _notify();
        return;
      }
    }
    if (enabled && !_iosAutoConsent) {
      // Shared Android profiles default to automatic sensing. On iOS only
      // the room that the user explicitly selected may start the microphone.
      _store = _store.copyWith(
        rooms: [
          for (final profile in rooms) profile.copyWith(autoRoomSensing: false),
        ],
      );
      _iosAutoConsent = true;
    }
    _autoSensedRoomIds.remove(activeRoom?.id);
    await setAutoRoomSensing(enabled);
  }

  Future<void> iosEnvironmentChanged({bool? background}) async {
    if (!_ios || _disposed) return;
    if (background != null) _background = background;
    final old = _headphoneDetected;
    await refreshHeadphoneState();
    if (_disposed) return;
    if (!_eligibleForCapture) {
      _autoSenseTimer?.cancel();
      _resumeAfterSweep = false;
      if (calibrating || sensingMusic) await cancelCalibration();
    }
    if (old != _headphoneDetected) {
      await _applyToEngine();
      _notify();
    }
    if ((background == false || old != _headphoneDetected) && app.playing) {
      _scheduleAutoRoomSensingIfEligible();
    }
  }

  void advanceIOSPoint() {
    final ready = _nextPoint;
    if (ready != null && !ready.isCompleted) ready.complete();
  }

  Future<RoomCalibrationResult?> _runIOSSweep(int points) async {
    if (!_eligibleForCapture) return null;
    calibrating = true;
    _cancelRequested = false;
    _resumeAfterSweep = false;
    lastCalibrationError = null;
    pendingResult = null;
    totalPoints = points == 3 ? 3 : 1;
    currentPointIndex = 0;
    calibrationPhase = 'preparing';
    _notify();
    final original = app.track.key;
    bool valid() =>
        !_cancelRequested && _eligibleForCapture && original == app.track.key;
    try {
      final permission = await RoomAcousticsController._channel
          .invokeMethod<bool>('requestPermission');
      if (!valid()) return null;
      if (permission != true) {
        lastCalibrationError = 'permission_denied';
        return null;
      }
      if (app.playing) {
        _resumeAfterSweep = true;
        app.pause();
        await Future<void>.delayed(const Duration(milliseconds: 220));
      }
      final stimulus = generateCalibrationSweep(sampleRate: 48000);
      final recordings = <Float32List>[];
      for (var point = 1; point <= totalPoints; point++) {
        if (!valid()) return null;
        currentPointIndex = point;
        if (point > 1) {
          _nextPoint = Completer<void>();
          calibrationPhase = 'next_point';
          _notify();
          await _nextPoint!.future.timeout(const Duration(seconds: 60));
          _nextPoint = null;
          if (!valid()) return null;
        }
        calibrationPhase = 'capturing';
        _notify();
        // One native engine starts the input before playing the exact reference.
        final captured = await RoomAcousticsController._channel
            .invokeMapMethod<String, Object?>('recordRawPcm', {
              'durationMs': 7100,
              'sweep': Uint8List.view(stimulus.samples.buffer),
            });
        final error = captured?['error'];
        if (error == 'interrupted' ||
            error == 'background' ||
            error == 'speaker_required') {
          _resumeAfterSweep = false;
        }
        if (!valid()) return null;
        final raw = captured?['samples'];
        if (captured?['ok'] != true ||
            captured?['sampleRateHz'] != 48000 ||
            raw is! Uint8List ||
            raw.length < stimulus.samples.length * 4 ||
            raw.length % 4 != 0) {
          lastCalibrationError = error?.toString() ?? 'empty_capture';
          return null;
        }
        recordings.add(Uint8List.fromList(raw).buffer.asFloat32List());
      }
      calibrationPhase = 'analyzing';
      _notify();
      final result = await _analyzeIOSSweep(recordings, stimulus);
      if (!valid()) return null;
      if (result.ok) {
        await applyCalibrationResult(result);
      } else {
        lastCalibrationError = result.errorCode ?? 'analyze_failed';
      }
      return result;
    } catch (_) {
      if (!_cancelRequested) lastCalibrationError = 'capture_failed';
      return null;
    } finally {
      _nextPoint = null;
      calibrating = false;
      calibrationPhase = '';
      if (_resumeAfterSweep &&
          !_disposed &&
          !_background &&
          !app.playing &&
          !app.connect.isControllingRemote &&
          app.hasQueue &&
          app.track.key == original) {
        app.play();
      }
      _resumeAfterSweep = false;
      _notify();
    }
  }
}
