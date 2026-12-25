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

/// Manages output devices, exclusive mode, Bit-Perfect bypass, Parametric EQ
/// (with AutoEQ import), per-device saved profiles, volume protection ceiling,
/// and live Signal Path telemetry.
class AudioProController extends ChangeNotifier {
  AudioProController(this.app);

  final AppState app;

  bool _initialized = false;
  bool _disposed = false;
  Future<void> _saveChain = Future<void>.value();

  List<AudioDeviceInfo> devices = const [AudioDeviceInfo.systemDefault];
  String selectedDeviceId = 'auto';
  AudioProfileStore profiles = AudioProfileStore();
  SignalPathInfo signalPath = const SignalPathInfo();
  String? exclusiveFallbackNotice;

  bool get supportsExclusiveMode => Platform.isWindows || Platform.isMacOS;
  bool get supportsDevicePicker =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  DeviceAudioProfile get activeProfile => profiles.forDevice(selectedDeviceId);
  bool get exclusiveEnabled => activeProfile.exclusive;
  bool get bitPerfectEnabled => activeProfile.bitPerfect;
  double get volumeCeiling => activeProfile.maxVolume;
  bool get useParametricEq => activeProfile.useParametricEq;
  ParametricEqSettings get parametricEq => activeProfile.parametricEq;

  File get _storeFile => File(p.join(AppState.supportDir(), 'pro_audio.json'));

  ProAudioEngine? get _proEngine => app.proAudioEngine;

  Future<void> init() async {
    if (_initialized || _disposed) return;
    _initialized = true;
    await _load();
    await refreshDevices();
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
    } catch (_) {
      // Corrupt profile store falls back safely to defaults.
    }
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
    final eng = _proEngine;
    if (eng == null) {
      devices = const [AudioDeviceInfo.systemDefault];
      _notify();
      return;
    }
    try {
      devices = await eng.listAudioDevices();
    } catch (_) {
      devices = const [AudioDeviceInfo.systemDefault];
    }
    _notify();
  }

  /// Switches the output device and loads/applies its persisted audio profile.
  Future<void> selectDevice(String deviceId) async {
    final nextId = deviceId.trim().isEmpty ? 'auto' : deviceId.trim();
    selectedDeviceId = nextId;
    exclusiveFallbackNotice = null;
    await _applyActiveProfile(notify: false);
    unawaited(_persist());
    await refreshSignalPath();
    _notify();
  }

  Future<void> _applyActiveProfile({bool notify = true}) async {
    final prof = activeProfile;
    final eng = _proEngine;
    if (eng != null) {
      await eng.setAudioDevice(selectedDeviceId);
      await eng.setVolumeCeiling(prof.maxVolume);
      await eng.setBitPerfect(prof.bitPerfect);
      await eng.setUseParametricEq(prof.useParametricEq);
      await eng.setParametricEq(prof.parametricEq);
      if (supportsExclusiveMode) {
        final engaged = await eng.setExclusiveMode(prof.exclusive);
        if (prof.exclusive && !engaged) {
          exclusiveFallbackNotice = 'exclusive_fallback';
          profiles.put(prof.copyWith(exclusive: false));
          unawaited(_persist());
        }
      }
    }
    if (prof.graphicEqJson != null) {
      try {
        final restoredEq = EqSettings.fromJson(prof.graphicEqJson);
        app.setEq(restoredEq, persistDeviceProfile: false);
      } catch (_) {}
    }
    if (notify) _notify();
  }

  Future<void> setExclusiveMode(bool enabled) async {
    final prof = activeProfile;
    exclusiveFallbackNotice = null;
    if (!supportsExclusiveMode) {
      profiles.put(prof.copyWith(exclusive: false));
      unawaited(_persist());
      _notify();
      return;
    }
    final eng = _proEngine;
    var ok = false;
    if (eng != null) {
      ok = await eng.setExclusiveMode(enabled);
    }
    if (enabled && !ok) {
      exclusiveFallbackNotice = 'exclusive_fallback';
      profiles.put(prof.copyWith(exclusive: false));
    } else {
      profiles.put(prof.copyWith(exclusive: enabled));
    }
    unawaited(_persist());
    await refreshSignalPath();
    _notify();
  }

  Future<void> setBitPerfect(bool enabled) async {
    final prof = activeProfile;
    profiles.put(prof.copyWith(bitPerfect: enabled));
    await _proEngine?.setBitPerfect(enabled);
    unawaited(_persist());
    await refreshSignalPath();
    _notify();
  }

  Future<void> setVolumeCeiling(double ceiling) async {
    final clamped = clampVolumeCeiling(ceiling);
    final prof = activeProfile;
    profiles.put(prof.copyWith(maxVolume: clamped));
    await _proEngine?.setVolumeCeiling(clamped);
    unawaited(_persist());
    await refreshSignalPath();
    _notify();
  }

  Future<void> setUseParametricEq(bool enabled) async {
    final prof = activeProfile;
    profiles.put(prof.copyWith(useParametricEq: enabled));
    final eng = _proEngine;
    if (eng != null) {
      await eng.setUseParametricEq(enabled);
      await eng.setParametricEq(prof.parametricEq);
    }
    unawaited(_persist());
    await refreshSignalPath();
    _notify();
  }

  Future<void> setParametricEq(ParametricEqSettings next) async {
    final prof = activeProfile;
    profiles.put(prof.copyWith(parametricEq: next, useParametricEq: true));
    final eng = _proEngine;
    if (eng != null) {
      await eng.setUseParametricEq(true);
      await eng.setParametricEq(next);
    }
    unawaited(_persist());
    await refreshSignalPath();
    _notify();
  }

  /// Called by `AppState.setEq` so the current output device profile remembers graphic EQ.
  void recordGraphicEqForCurrentDevice(EqSettings eq) {
    final prof = activeProfile;
    profiles.put(prof.copyWith(graphicEqJson: eq.toJson()));
    unawaited(_persist());
  }

  /// Toggles whichever EQ engine (Graphic or Parametric) is currently selected.
  Future<void> toggleActiveEq() async {
    if (useParametricEq) {
      await setParametricEq(
        parametricEq.copyWith(enabled: !parametricEq.enabled),
      );
    } else {
      app.setEq(app.eq.copyWith(enabled: !app.eq.enabled));
      await refreshSignalPath();
      _notify();
    }
  }

  AutoEqParseResult importAutoEqText(
    String text, {
    String profileName = 'AutoEQ',
  }) {
    final res = AutoEqParser.parse(text, profileName: profileName);
    if (res.ok && res.settings != null) {
      unawaited(setParametricEq(res.settings!));
    }
    return res;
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
      signalPath = SignalPathInfo(
        sourceLabel: sourceLabel,
        codec: fallbackCodec,
        deviceId: selectedDeviceId,
        exclusiveActive: false,
        bitPerfectRequested: bitPerfectEnabled,
        replayGainActive: rgActive,
        eqActive: !bitPerfectEnabled && !useParametricEq && app.eq.active,
        peqActive: !bitPerfectEnabled && useParametricEq && parametricEq.active,
        volumeCeilingActive: volumeCeiling < 0.999,
        volumePercent: (app.volume.clamp(0.0, volumeCeiling) * 100).round(),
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
