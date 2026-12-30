// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../music/eq.dart';
import '../music/player.dart';
import '../state.dart';

/// Manages per-device saved profiles, volume protection ceiling, and live
/// Signal Path telemetry on Android.
class AudioProController extends ChangeNotifier {
  AudioProController(this.app);

  final AppState app;

  bool _initialized = false;
  bool _disposed = false;
  bool? _lastEqActive;
  Future<void> _saveChain = Future<void>.value();

  List<AudioDeviceInfo> devices = const [AudioDeviceInfo.systemDefault];
  String selectedDeviceId = 'auto';
  AudioProfileStore profiles = AudioProfileStore();
  SignalPathInfo signalPath = const SignalPathInfo();
  String? exclusiveFallbackNotice;

  bool get supportsExclusiveMode => false;
  bool get supportsDevicePicker => false;

  DeviceAudioProfile get activeProfile => profiles.forDevice(selectedDeviceId);
  bool get exclusiveEnabled => false;
  bool get bitPerfectEnabled => activeProfile.bitPerfect;
  double get volumeCeiling =>
      app.usesSystemVolume ? 1.0 : activeProfile.maxVolume;
  double get localOutputVolume => app.effectiveVolume.clamp(0.0, volumeCeiling);

  File get _storeFile => File(p.join(AppState.supportDir(), 'pro_audio.json'));

  ProAudioEngine? get _proEngine => app.proAudioEngine;

  Future<void> init() async {
    if (_initialized || _disposed) return;
    _initialized = true;
    await _load();
    await _applyActiveProfile(notify: false);
    await refreshSignalPath();
  }

  Future<void> _load() async {
    try {
      final f = _storeFile;
      if (!await f.exists()) return;
      final raw = await f.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final devId = decoded['selectedDeviceId']?.toString().trim() ?? 'auto';
      selectedDeviceId = devId.isEmpty ? 'auto' : devId;
      profiles = AudioProfileStore.fromJson(decoded['profiles']);
    } catch (_) {}
  }

  Future<void> _persist() {
    final payload = jsonEncode({
      'selectedDeviceId': selectedDeviceId,
      'profiles': profiles.toJson(),
    });
    final next = _saveChain.then((_) async {
      final f = _storeFile;
      await f.parent.create(recursive: true);
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(payload, flush: true);
      if (await tmp.exists()) {
        await tmp.rename(f.path);
      }
    });
    _saveChain = next.catchError((Object _) {});
    return next;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> refreshDevices() async {
    devices = const [AudioDeviceInfo.systemDefault];
    _notify();
  }

  Future<void> selectDevice(String deviceId) async {
    selectedDeviceId = 'auto';
    await refreshSignalPath();
    _notify();
  }

  Future<void> _applyActiveProfile({bool notify = true}) async {
    final prof = activeProfile;
    final eng = _proEngine;
    if (eng != null) {
      await eng.setVolumeCeiling(volumeCeiling);
      await eng.setBitPerfect(prof.bitPerfect);
      // Built-in 10-band graphic EQ is the sole EQ; ensure legacy PEQ profiles cannot override it.
      await eng.setUseParametricEq(false);
    }
    if (prof.graphicEqJson != null) {
      try {
        app.setEq(
          EqSettings.fromJson(prof.graphicEqJson),
          persistDeviceProfile: false,
        );
      } catch (_) {}
    }
    if (notify) _notify();
  }

  Future<void> setExclusiveMode(bool enabled) async {
    exclusiveFallbackNotice = null;
    _notify();
  }

  Future<void> setBitPerfect(bool enabled) async {
    final prof = activeProfile;
    profiles.put(prof.copyWith(bitPerfect: enabled));
    await _proEngine?.setBitPerfect(enabled);
    await app.roomAcoustics.onBitPerfectChanged();
    unawaited(_persist());
    await refreshSignalPath();
    _notify();
  }

  Future<void> setVolumeCeiling(double ceiling) async {
    if (app.usesSystemVolume) return;
    final clamped = clampVolumeCeiling(ceiling);
    final prof = activeProfile;
    profiles.put(prof.copyWith(maxVolume: clamped));
    await _proEngine?.setVolumeCeiling(clamped);
    unawaited(_persist());
    await refreshSignalPath();
    _notify();
  }

  void recordGraphicEqForCurrentDevice(EqSettings eq) {
    final prof = activeProfile;
    profiles.put(prof.copyWith(graphicEqJson: eq.toJson()));
    unawaited(_persist());
    if (_lastEqActive != eq.active) {
      _lastEqActive = eq.active;
      unawaited(refreshSignalPath());
    }
  }

  Future<void> toggleActiveEq() async {
    app.setEq(app.eq.copyWith(enabled: !app.eq.enabled));
    await refreshSignalPath();
    _notify();
  }

  void clearExclusiveFallbackNotice() {
    if (exclusiveFallbackNotice == null) return;
    exclusiveFallbackNotice = null;
    _notify();
  }

  Future<void> refreshSignalPath() async {
    final eng = _proEngine;
    final src = app.track.ref?.source ?? '';
    final sourceLabel = src.isEmpty
        ? '—'
        : (src == 'local'
              ? 'Local'
              : (src == 'connect_l3' ? 'Connect L3' : src));
    final fallbackCodec = app.currentStreamType;
    final rgActive = app.replayGainModeName != 'no' && !bitPerfectEnabled;
    if (eng == null) {
      final ra = app.roomAcoustics;
      final roomActive = ra.isEffectivelyActive && ra.previewRoomPeq.active;
      final loudActive =
          ra.isEffectivelyActive && (ra.activeRoom?.adaptiveLoudnessEnabled ?? false);
      signalPath = SignalPathInfo(
        sourceLabel: sourceLabel,
        codec: fallbackCodec,
        deviceId: selectedDeviceId,
        exclusiveActive: false,
        bitPerfectRequested: bitPerfectEnabled,
        replayGainActive: rgActive,
        eqActive: !bitPerfectEnabled && app.eq.active,
        peqActive: false,
        roomProfileName: ra.activeRoom?.name ?? '',
        roomCalibrationActive: roomActive,
        adaptiveLoudnessActive: loudActive,
        volumeCeilingActive: volumeCeiling < 0.999,
        volumePercent: (localOutputVolume * 100).round(),
      );
      _notify();
      return;
    }
    try {
      signalPath = await eng.readSignalPath(
        sourceLabel: sourceLabel,
        codecFallback: fallbackCodec,
        replayGainActive: rgActive,
      );
    } catch (_) {}
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
