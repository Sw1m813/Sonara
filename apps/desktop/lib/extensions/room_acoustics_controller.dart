// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:path/path.dart' as p;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../l10n/l10n.dart';
import '../music/player.dart';
import '../state.dart';
import 'iphone_sweep.dart';
import 'mac_room_capture.dart';
import '../ui/misc.dart' show showToast;

/// Live operational state of Room Acoustics.
enum RoomAcousticsStatus {
  disabled,
  active,
  bypassedBitPerfect,
  bypassedHeadphones,
  bypassedAb,
}

/// Native lossless microphone capability snapshot from `sonara/room_capture`.
class RoomMicProbeInfo {
  const RoomMicProbeInfo({
    this.available = false,
    this.isLosslessRaw = false,
    this.sampleRateHz = 48000,
    this.bitDepth = 32,
    this.deviceName = '',
    this.error = '',
  });

  final bool available;
  final bool isLosslessRaw;
  final int sampleRateHz;
  final int bitDepth;
  final String deviceName;
  final String error;
}

/// Manages Experimental feature gating, Room Acoustic Profiles, Adaptive
/// Loudness volume tracking, automatic device switching / headphone bypass,
/// and local lossless raw microphone sweep calibration on Desktop.
class RoomAcousticsController extends ChangeNotifier {
  RoomAcousticsController(this.app);

  static const _channel = MethodChannel('sonara/room_capture');

  final AppState app;
  final _mac = MacRoomCapture(_channel);
  Map<String, String> macInputs = {};
  String macInputId = '';
  bool _macAutoConsent = false;
  bool get isMac => Platform.isMacOS;
  bool get autoSenseEnabled =>
      (activeRoom?.autoRoomSensing ?? false) && (!isMac || _macAutoConsent);
  IPhoneSweep? _phoneSweep;
  Completer<void>? _nextPoint;
  String? _pendingRoom;
  bool _autoSensing = false;
  bool _wizardOpen = false;
  void setWizardOpen(bool open) {
    _wizardOpen = open;
    _autoSenseTimer?.cancel();
    if (!open) {
      pendingResult = null;
      if (calibrating) unawaited(cancelCalibration());
    }
  }

  Future<void> _refreshDefaultOutput() async {
    if (!isMac || _disposed) return;
    final id = app.audioPro.selectedDeviceId;
    if (id.isNotEmpty && id != 'auto') return;
    try {
      final headphones = await _channel.invokeMethod<bool>('headphones');
      if (!_disposed &&
          app.audioPro.selectedDeviceId == id &&
          headphones != null &&
          headphones != _headphoneDetected) {
        _headphoneDetected = headphones;
        await _applyToEngine();
        await app.audioPro.refreshSignalPath();
        _notify();
      }
    } catch (_) {
      // The next microphone probe also checks the actual default route.
    }
  }

  Future<void> _onPlaybackStarted() async {
    if (isMac && experimentalEnabled && roomAcousticsEnabled) {
      await _refreshDefaultOutput();
    }
    if (!_disposed) _scheduleAutoRoomSensingIfEligible();
  }

  bool _resumeMusic = false;
  int _probeVersion = 0;

  bool get _localPlayback =>
      app.playing &&
      app.effectiveVolume > 0 &&
      !app.connect.isControllingRemote;
  bool get _canSense => _localPlayback && isEffectivelyActive && !_disposed;

  Future<void> refreshMacInputs() async {
    if (!isMac || _disposed || calibrating || sensingMusic) return;
    try {
      macInputs = await _mac.inputs();
    } catch (_) {
      macInputs = {};
    }
    await probeMicrophone();
  }

  Future<void> selectMacInput(String id) async {
    if (_disposed || calibrating || sensingMusic) return;
    if (id.isNotEmpty && !macInputs.containsKey(id)) return;
    macInputId = id;
    lastCalibrationError = null;
    pendingResult = null;
    _autoSensedRoomIds.remove(activeRoom?.id);
    unawaited(_persist());
    await probeMicrophone();
    if (_canSense) _scheduleAutoRoomSensingIfEligible();
  }

  bool _initialized = false;
  bool _disposed = false;
  Future<void> _saveChain = Future<void>.value();
  Timer? _loudnessDebounce;
  Timer? _autoSenseTimer;
  Timer? _crossfadeTimer;
  bool _wasPlaying = false;
  double _lockFadeFactor = 1.0;
  final Set<String> _autoSensedRoomIds = {};

  RoomAcousticsStore _store = RoomAcousticsStore.fromJson(null);
  bool _abBypassPreview = false;
  bool _headphoneDetected = false;

  RoomMicProbeInfo micProbe = const RoomMicProbeInfo();
  bool calibrating = false;
  bool sensingMusic = false;
  bool _cancelRequested = false;
  int currentPointIndex = 0;
  int totalPoints = 1;
  String calibrationPhase = '';
  String? lastCalibrationError;
  RoomCalibrationResult? pendingResult;
  MusicSensingResult? lastMusicSensingResult;

  RoomAcousticsStore get store => _store;
  bool get experimentalEnabled => _store.experimentalEnabled;
  bool get roomAcousticsEnabled => _store.roomAcousticsEnabled;
  bool get autoSwitchByDevice => _store.autoSwitchByDevice;
  bool get autoBypassHeadphones => _store.autoBypassHeadphones;
  List<RoomAcousticProfile> get rooms => _store.rooms;
  RoomAcousticProfile? get activeRoom => _store.activeRoom;
  bool get abBypassPreview => _abBypassPreview;
  bool get headphoneDetected => _headphoneDetected;

  File get _storeFile =>
      File(p.join(AppState.supportDir(), 'room_acoustics.json'));

  RoomAcousticsAudioEngine? get _roomEngine => app.roomAcousticsEngine;

  bool get isBitPerfectBypassed => app.audioPro.bitPerfectEnabled;

  RoomAcousticsStatus get status {
    if (!experimentalEnabled || !roomAcousticsEnabled || activeRoom == null) {
      return RoomAcousticsStatus.disabled;
    }
    if (!activeRoom!.enabled) return RoomAcousticsStatus.disabled;
    if (isBitPerfectBypassed) return RoomAcousticsStatus.bypassedBitPerfect;
    if (autoBypassHeadphones && _headphoneDetected) {
      return RoomAcousticsStatus.bypassedHeadphones;
    }
    if (_abBypassPreview) return RoomAcousticsStatus.bypassedAb;
    return RoomAcousticsStatus.active;
  }

  bool get isEffectivelyActive => status == RoomAcousticsStatus.active;

  /// Current synthesized Room PEQ (even if bypassed, for UI curve preview).
  ParametricEqSettings get previewRoomPeq {
    final room = activeRoom;
    if (room == null) return const ParametricEqSettings();
    return synthesizeRoomPeq(room);
  }

  /// Current Adaptive Loudness 3-band gains for the current volume.
  List<PeqBand> get currentLoudnessBands {
    final room = activeRoom;
    if (room == null) return const [];
    return computeAdaptiveLoudnessBands(
      volume: app.effectiveVolume,
      rolloffHz: room.effectiveRolloffHz,
      nightMode: room.tonePreference == RoomTonePreference.night,
      reduceBass: room.reduceBass,
      enabled: room.adaptiveLoudnessEnabled,
    );
  }

  /// Combined negative headroom (dB) reserved for Room PEQ + Adaptive Loudness.
  double get currentHeadroomDb {
    final room = activeRoom;
    if (room == null || !isEffectivelyActive) return 0.0;
    return computeCombinedRoomHeadroomDb(
      roomPeq: previewRoomPeq,
      loudnessBands: currentLoudnessBands,
      loudnessActive: room.adaptiveLoudnessEnabled,
    );
  }

  Future<void> init() async {
    if (_initialized || _disposed) return;
    _initialized = true;
    await _load();
    if (_disposed) return;
    _detectHeadphoneFromAudioPro();
    _wasPlaying = _localPlayback;
    app.addListener(_onAppStateChanged);
    if (_canSense) _scheduleAutoRoomSensingIfEligible();
    await _applyToEngine();
    _notify();
  }

  void _onAppStateChanged() {
    if (_disposed) return;
    final nowPlaying = _localPlayback;
    if (isMac &&
        !_cancelRequested &&
        ((sensingMusic && !nowPlaying) ||
            (calibrating &&
                ((app.playing &&
                        (calibrationPhase == 'capturing' ||
                            calibrationPhase == 'next_point')) ||
                    app.connect.isControllingRemote ||
                    app.effectiveVolume == 0)))) {
      _resumeMusic = false;
      unawaited(cancelCalibration());
    }
    final started = nowPlaying && !_wasPlaying;
    _wasPlaying = nowPlaying;
    if (started) {
      unawaited(_onPlaybackStarted());
    } else if (!nowPlaying) {
      _autoSenseTimer?.cancel();
    }
  }

  void _scheduleAutoRoomSensingIfEligible() {
    _autoSenseTimer?.cancel();
    if ((!Platform.isWindows && !isMac) ||
        !_canSense ||
        _wizardOpen ||
        pendingResult != null) {
      return;
    }
    final room = activeRoom;
    if (room == null || !autoSenseEnabled) return;
    if (room.hasMeasuredCalibration || _autoSensedRoomIds.contains(room.id)) {
      return;
    }
    if (calibrating || sensingMusic) return;
    _autoSenseTimer = Timer(const Duration(milliseconds: 3500), () async {
      if (!_canSense ||
          calibrating ||
          sensingMusic ||
          _wizardOpen ||
          pendingResult != null) {
        return;
      }
      final cur = activeRoom;
      if (cur == null ||
          !autoSenseEnabled ||
          cur.hasMeasuredCalibration ||
          _autoSensedRoomIds.contains(cur.id)) {
        return;
      }
      _autoSensedRoomIds.add(cur.id);
      final result = await runMusicSensing(silentAuto: true);
      if (result?.ok != true) _autoSensedRoomIds.remove(cur.id);
    });
  }

  Future<void> _load() async {
    final isZh = currentLocale.languageCode.toLowerCase().startsWith('zh');
    try {
      final f = _storeFile;
      if (!await f.exists()) {
        _store = RoomAcousticsStore.fromJson(null, isZh: isZh);
        return;
      }
      final raw = await f.readAsString();
      final json = jsonDecode(raw);
      _store = RoomAcousticsStore.fromJson(json, isZh: isZh);
      if (isMac && json is Map) {
        macInputId = json['macInputId'] is String
            ? json['macInputId'] as String
            : '';
        _macAutoConsent = json['macAutoConsent'] == true;
      }
    } catch (_) {
      _store = RoomAcousticsStore.fromJson(null, isZh: isZh);
    }
  }

  Future<void> _persist() {
    final payload = jsonEncode({
      ..._store.toJson(),
      if (isMac) 'macInputId': macInputId,
      if (isMac) 'macAutoConsent': _macAutoConsent,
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

  // ───── Experimental & Global Switches ─────

  Future<void> setExperimentalEnabled(bool enabled) async {
    if (_store.experimentalEnabled == enabled) return;
    _store = _store.copyWith(experimentalEnabled: enabled);
    if (!enabled) {
      _abBypassPreview = false;
      if (calibrating || sensingMusic) await cancelCalibration();
    } else if (_canSense) {
      _scheduleAutoRoomSensingIfEligible();
    }
    unawaited(_persist());
    await _applyToEngine();
    await app.audioPro.refreshSignalPath();
    _notify();
  }

  Future<void> setRoomAcousticsEnabled(bool enabled) async {
    if (_store.roomAcousticsEnabled == enabled) return;
    _store = _store.copyWith(roomAcousticsEnabled: enabled);
    if (!enabled) {
      _abBypassPreview = false;
      if (calibrating || sensingMusic) await cancelCalibration();
    } else if (_canSense) {
      _scheduleAutoRoomSensingIfEligible();
    }
    unawaited(_persist());
    await _applyToEngine();
    await app.audioPro.refreshSignalPath();
    _notify();
  }

  Future<void> setAutoSwitchByDevice(bool enabled) async {
    if (_store.autoSwitchByDevice == enabled) return;
    _store = _store.copyWith(autoSwitchByDevice: enabled);
    unawaited(_persist());
    if (enabled) {
      await onOutputDeviceChanged(app.audioPro.selectedDeviceId);
    }
    _notify();
  }

  Future<void> setAutoBypassHeadphones(bool enabled) async {
    if (_store.autoBypassHeadphones == enabled) return;
    _store = _store.copyWith(autoBypassHeadphones: enabled);
    unawaited(_persist());
    await _applyToEngine();
    await app.audioPro.refreshSignalPath();
    _notify();
  }

  Future<void> setAbBypassPreview(bool originalBypass) async {
    if (_abBypassPreview == originalBypass) return;
    _abBypassPreview = originalBypass;
    await _applyToEngine();
    await app.audioPro.refreshSignalPath();
    _notify();
  }

  Future<void> toggleAbBypassPreview() => setAbBypassPreview(!_abBypassPreview);

  // ───── Room Profile Management ─────

  Future<void> selectRoom(String roomId) async {
    if (_store.activeRoomId == roomId) return;
    if (!_store.rooms.any((r) => r.id == roomId)) return;
    if (calibrating || sensingMusic) await cancelCalibration();
    pendingResult = null;
    _store = _store.copyWith(activeRoomId: roomId);
    _abBypassPreview = false;
    unawaited(_persist());
    await _applyToEngine();
    await app.audioPro.refreshSignalPath();
    _notify();
  }

  Future<void> addRoom(String name, {String iconKey = 'speaker'}) async {
    if (calibrating || sensingMusic) await cancelCalibration();
    pendingResult = null;
    final trimmed = name.trim();
    final id = 'room_${DateTime.now().millisecondsSinceEpoch}';
    final profile = RoomAcousticProfile(
      id: id,
      autoRoomSensing: !isMac,
      name: trimmed.isEmpty
          ? ExtStrings.of(currentLocale.languageCode).roomDefaultNewName
          : trimmed,
      iconKey: iconKey,
      placement: SpeakerPlacement.freeStanding,
      tonePreference: RoomTonePreference.natural,
      adaptiveLoudnessEnabled: true,
    );
    _store = _store.copyWith(
      rooms: [..._store.rooms, profile],
      activeRoomId: id,
    );
    unawaited(_persist());
    await _applyToEngine();
    await app.audioPro.refreshSignalPath();
    _notify();
  }

  Future<void> renameRoom(String roomId, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    await _updateRoom(roomId, (r) => r.copyWith(name: trimmed));
  }

  Future<void> deleteRoom(String roomId) async {
    if (_store.rooms.length <= 1) return;
    if (calibrating || sensingMusic) await cancelCalibration();
    pendingResult = null;
    final nextRooms = _store.rooms.where((r) => r.id != roomId).toList();
    final nextActive = _store.activeRoomId == roomId
        ? nextRooms.first.id
        : _store.activeRoomId;
    _store = _store.copyWith(rooms: nextRooms, activeRoomId: nextActive);
    unawaited(_persist());
    await _applyToEngine();
    await app.audioPro.refreshSignalPath();
    _notify();
  }

  Future<void> toggleBoundDevice(String roomId, String deviceId) async {
    final id = deviceId.trim();
    if (id.isEmpty || id == 'auto') return;
    final nextRooms = <RoomAcousticProfile>[];
    for (final r in _store.rooms) {
      if (r.id == roomId) {
        final next = List<String>.from(r.boundDeviceIds);
        if (next.contains(id)) {
          next.remove(id);
        } else {
          next.add(id);
        }
        nextRooms.add(r.copyWith(boundDeviceIds: next));
      } else if (r.boundDeviceIds.contains(id)) {
        // Keep device binding 1-to-1 so auto-switch is unambiguous.
        nextRooms.add(
          r.copyWith(
            boundDeviceIds: r.boundDeviceIds.where((d) => d != id).toList(),
          ),
        );
      } else {
        nextRooms.add(r);
      }
    }
    _store = _store.copyWith(rooms: nextRooms);
    unawaited(_persist());
    _notify();
  }

  // ───── Active Room Tuning Controls ─────

  Future<void> setCalibrationStrength(double value) =>
      _updateActiveRoom((r) => r.copyWith(calibrationStrength: value));

  Future<void> setTonePreference(RoomTonePreference pref) =>
      _updateActiveRoom((r) => r.copyWith(tonePreference: pref));

  Future<void> setPlacement(SpeakerPlacement placement) =>
      _updateActiveRoom((r) => r.copyWith(placement: placement));

  Future<void> setAdaptiveLoudness(bool enabled) =>
      _updateActiveRoom((r) => r.copyWith(adaptiveLoudnessEnabled: enabled));

  Future<void> setAutoRoomSensing(bool enabled) async {
    if (isMac) {
      final room = activeRoom?.id;
      if (enabled && !await _requestPermission()) return;
      if (_disposed || activeRoom?.id != room) return;
      if (enabled && !_macAutoConsent) {
        // Old profiles used to default to auto-sensing, before Mac capture
        // existed. Only opt in the room the user explicitly selected.
        _store = _store.copyWith(
          rooms: [for (final r in rooms) r.copyWith(autoRoomSensing: false)],
        );
        _macAutoConsent = true;
      }
      if (!enabled && _autoSensing) await cancelCalibration();
      _autoSensedRoomIds.remove(room);
    }
    await _updateActiveRoom((r) => r.copyWith(autoRoomSensing: enabled));
    if (enabled && app.playing) {
      _scheduleAutoRoomSensingIfEligible();
    }
  }

  Future<void> setReduceBass(bool enabled) =>
      _updateActiveRoom((r) => r.copyWith(reduceBass: enabled));

  Future<void> setEnhanceDialogue(bool enabled) =>
      _updateActiveRoom((r) => r.copyWith(enhanceDialogue: enabled));

  Future<void> setSpatialAmbience(double amount) =>
      _updateActiveRoom((r) => r.copyWith(spatialAmbience: amount));

  Future<void> setWallBassTrim(double db) =>
      _updateActiveRoom((r) => r.copyWith(wallBassTrimDb: db));

  Future<void> setVocalClarity(double db) =>
      _updateActiveRoom((r) => r.copyWith(vocalClarityDb: db));

  Future<void> clearActiveCalibration() async {
    _autoSensedRoomIds.remove(activeRoom?.id);
    await _updateActiveRoom(
      (r) => r.copyWith(
        calibrationPeq: const ParametricEqSettings(),
        clearMetadata: true,
      ),
    );
  }

  Future<void> _updateActiveRoom(
    RoomAcousticProfile Function(RoomAcousticProfile) transform,
  ) async {
    final cur = activeRoom;
    if (cur == null) return;
    await _updateRoom(cur.id, transform);
  }

  Future<void> _updateRoom(
    String roomId,
    RoomAcousticProfile Function(RoomAcousticProfile) transform,
  ) async {
    final nextRooms = [
      for (final r in _store.rooms) r.id == roomId ? transform(r) : r,
    ];
    _store = _store.copyWith(rooms: nextRooms);
    unawaited(_persist());
    await _applyToEngine();
    await app.audioPro.refreshSignalPath();
    _notify();
  }

  // ───── Hooks from AppState & AudioProController ─────

  Future<void> onOutputDeviceChanged(String deviceId) async {
    if (calibrating || sensingMusic) {
      _resumeMusic = false;
      await cancelCalibration();
    }
    pendingResult = null;
    _detectHeadphoneFromAudioPro();
    if (experimentalEnabled && autoSwitchByDevice) {
      final matched = _store.findRoomForDevice(deviceId);
      if (matched != null && matched.id != _store.activeRoomId) {
        _store = _store.copyWith(activeRoomId: matched.id);
        unawaited(_persist());
      }
    }
    await _applyToEngine();
    _notify();
  }

  Future<void> onBitPerfectChanged() async {
    if (isBitPerfectBypassed && (sensingMusic || calibrating)) {
      await cancelCalibration();
    }
    await _applyToEngine();
    _notify();
  }

  void onVolumeChanged(double volume) {
    if (!isEffectivelyActive) return;
    final room = activeRoom;
    if (room == null || !room.adaptiveLoudnessEnabled) return;
    _loudnessDebounce?.cancel();
    _loudnessDebounce = Timer(const Duration(milliseconds: 45), () {
      if (_disposed || !isEffectivelyActive) return;
      final bands = currentLoudnessBands;
      unawaited(_roomEngine?.updateAdaptiveLoudness(bands));
      _notify();
    });
  }

  void _detectHeadphoneFromAudioPro() {
    final selId = app.audioPro.selectedDeviceId;
    AudioDeviceInfo? match;
    for (final d in app.audioPro.devices) {
      if (d.id == selId) {
        match = d;
        break;
      }
    }
    _headphoneDetected = match != null && isLikelyHeadphoneDevice(match);
  }

  Future<void> _applyToEngine() async {
    final eng = _roomEngine;
    if (eng == null) return;
    if (!isEffectivelyActive) {
      await eng.setRoomAcoustics(
        roomPeq: const ParametricEqSettings(enabled: false),
        loudnessBands: const [],
        activeRoomName: '',
        adaptiveLoudnessActive: false,
        spatialAmbience: 0.0,
      );
      return;
    }
    final room = activeRoom!;
    final fadedRoom = _lockFadeFactor >= 0.999
        ? room
        : room.copyWith(
            calibrationStrength: room.calibrationStrength * _lockFadeFactor,
          );
    final peq = synthesizeRoomPeq(fadedRoom);
    final loudBands = currentLoudnessBands;
    await eng.setRoomAcoustics(
      roomPeq: peq,
      loudnessBands: loudBands,
      activeRoomName: room.name,
      adaptiveLoudnessActive: room.adaptiveLoudnessEnabled,
      spatialAmbience: room.spatialAmbience * _lockFadeFactor,
    );
  }

  /// Smoothly crossfades newly sensed room acoustics into live playback over ~850 ms
  /// so the sound snaps into focus organically like a HomePod with zero clicks.
  void _startSmoothLockFade() {
    _crossfadeTimer?.cancel();
    _lockFadeFactor = 0.2;
    unawaited(_applyToEngine());
    var step = 1;
    const totalSteps = 6;
    _crossfadeTimer = Timer.periodic(const Duration(milliseconds: 140), (t) {
      if (_disposed) {
        t.cancel();
        return;
      }
      step++;
      _lockFadeFactor = (step / totalSteps).clamp(0.0, 1.0);
      unawaited(_applyToEngine());
      if (step >= totalSteps) {
        t.cancel();
        _lockFadeFactor = 1.0;
        unawaited(app.audioPro.refreshSignalPath());
      }
    });
  }

  Future<bool> _requestPermission() async {
    try {
      if (await _channel.invokeMethod<bool>('requestPermission') == true) {
        lastCalibrationError = null;
        return true;
      }
    } catch (_) {}
    lastCalibrationError = 'permission_denied';
    _notify();
    return false;
  }

  Future<MusicSensingResult?> speakerMovedResense() async {
    _autoSensedRoomIds.remove(activeRoom?.id);
    await _refreshDefaultOutput();
    return runMusicSensing();
  }

  /// Windows uses a loopback reference. macOS uses the existing conservative
  /// single-mic estimator, without requiring permission to capture system audio.
  Future<MusicSensingResult?> runMusicSensing({bool silentAuto = false}) async {
    if (calibrating ||
        sensingMusic ||
        _disposed ||
        _wizardOpen ||
        (silentAuto && !autoSenseEnabled)) {
      return null;
    }
    if ((!Platform.isWindows && !isMac) || !_canSense) {
      if (!silentAuto) {
        lastCalibrationError = 'no_music_signal';
        _notify();
      }
      return null;
    }
    final roomId = activeRoom!.id;
    final engine = _roomEngine;
    _autoSensing = silentAuto;
    sensingMusic = true;
    _cancelRequested = false;
    lastCalibrationError = null;
    calibrationPhase = 'sensing_music';
    _notify();
    bool valid() =>
        !_cancelRequested &&
        _canSense &&
        activeRoom?.id == roomId &&
        (!silentAuto || autoSenseEnabled);

    try {
      if (isMac) {
        final probe = await probeMicrophone();
        if (!probe.available || _headphoneDetected) {
          lastCalibrationError = probe.available
              ? 'speaker_required'
              : probe.error;
          return null;
        }
        if (!valid() || (!silentAuto && !await _requestPermission())) {
          return null;
        }
        if (!valid()) return null;
        await engine?.setCalibrationBypass(true);
        if (!valid()) return null;
      }
      final data = isMac
          ? await _mac.record(deviceId: macInputId, durationMs: 5500)
          : await _channel.invokeMapMethod<String, Object?>(
              'recordDualMusicPcm',
              {'durationMs': 5500},
            );
      if (!valid()) return null;
      if (data == null || data['ok'] != true) {
        lastCalibrationError = data?['error']?.toString() ?? 'capture_failed';
        return null;
      }
      final mic = _pcm(data['samples']);
      final ref = _pcm(data['refSamples']);
      if (mic == null || (!isMac && ref == null)) {
        lastCalibrationError = 'empty_capture';
        return null;
      }
      final result = isMac
          ? await _ambient(mic)
          : analyzeMusicSensingCapture(
              reference: ref!,
              microphone: mic,
              isLosslessRaw: data['isLosslessRaw'] == true,
              sampleRate: (data['sampleRateHz'] as num?)?.toInt() ?? 48000,
              bitDepth: (data['bitDepth'] as num?)?.toInt() ?? 32,
            );
      if (!valid()) return null;
      lastMusicSensingResult = result;
      if (!result.ok) {
        lastCalibrationError = result.errorCode ?? 'low_coherence';
        return result;
      }
      _store = _store.copyWith(
        rooms: [
          for (final r in _store.rooms)
            r.id == roomId
                ? r.copyWith(
                    calibrationPeq: result.fittedPeq,
                    metadata: result.metadata,
                  )
                : r,
        ],
      );
      pendingResult = null;
      unawaited(_persist());
      _startSmoothLockFade();
      showToast(
        ExtStrings.of(currentLocale.languageCode).roomHomePodLockedToast,
      );
      return result;
    } catch (_) {
      if (!_cancelRequested) lastCalibrationError = 'capture_failed';
      return null;
    } finally {
      if (isMac && !_disposed) {
        try {
          await engine?.setCalibrationBypass(false);
        } catch (_) {
          lastCalibrationError = 'capture_failed';
        }
      }
      sensingMusic = false;
      _autoSensing = false;
      calibrationPhase = '';
      _notify();
    }
  }

  static Float32List? _pcm(Object? data) {
    if (data is! Uint8List || data.length < 32768 || data.length % 4 != 0) {
      return null;
    }
    return Uint8List.fromList(data).buffer.asFloat32List();
  }

  static Future<MusicSensingResult> _ambient(Float32List samples) =>
      Isolate.run(
        () => analyzeAmbientMusicCapture(
          microphone: samples,
          isLosslessRaw: false,
        ),
      );

  Future<RoomMicProbeInfo> probeMicrophone() async {
    final version = ++_probeVersion;
    if (!Platform.isWindows && !isMac) {
      micProbe = const RoomMicProbeInfo(error: 'platform_unsupported');
      _notify();
      return micProbe;
    }
    try {
      final res = await _channel.invokeMapMethod<String, Object?>(
        'probe',
        isMac ? {'deviceId': macInputId} : null,
      );
      if (version != _probeVersion || _disposed) return micProbe;
      final output = app.audioPro.selectedDeviceId;
      if (isMac && (output.isEmpty || output == 'auto')) {
        final headphones = res?['headphones'] == true;
        if (_headphoneDetected != headphones) {
          _headphoneDetected = headphones;
          await _applyToEngine();
          if (!_disposed) await app.audioPro.refreshSignalPath();
        }
      }
      micProbe = RoomMicProbeInfo(
        available: res?['available'] == true,
        isLosslessRaw: res?['isLosslessRaw'] == true,
        sampleRateHz: (res?['sampleRateHz'] as num?)?.toInt() ?? 48000,
        bitDepth: (res?['bitDepth'] as num?)?.toInt() ?? 32,
        deviceName: res?['deviceName']?.toString() ?? '',
        error: res?['error']?.toString() ?? 'input_unavailable',
      );
    } catch (_) {
      if (version != _probeVersion) return micProbe;
      micProbe = const RoomMicProbeInfo(error: 'input_unavailable');
    }
    _notify();
    return micProbe;
  }

  void nextMeasurementPoint() {
    final next = _nextPoint;
    if (next != null && !next.isCompleted) next.complete();
  }

  Future<void> cancelCalibration() async {
    if (_cancelRequested) return;
    _cancelRequested = true;
    nextMeasurementPoint();
    _phoneSweep?.cancel();
    try {
      if (isMac) {
        await _mac.cancel();
      } else {
        await _channel.invokeMethod<void>('cancel');
      }
    } catch (_) {}
    // The operation owns disposal. Do not let a new recording race with it.
    _notify();
  }

  static Future<RoomCalibrationResult> _measure(
    List<Float32List> recordings,
    CalibrationSweepStimulus stimulus,
    bool raw,
    int depth,
  ) => Isolate.run(
    () => analyzeRoomCapture(
      recordings: recordings,
      stimulus: stimulus,
      captureSource: 'local_mic',
      isLosslessRaw: raw,
      bitDepth: depth,
    ),
  );

  Future<RoomCalibrationResult?> runLocalSweepCalibration({
    int points = 1,
    NegotiatedSession? phone,
  }) async {
    if (_disposed || calibrating || sensingMusic || !experimentalEnabled) {
      return null;
    }
    final room = activeRoom?.id;
    String? pausedTrack;
    final output = app.audioPro.selectedDeviceId;
    bool valid() =>
        !_cancelRequested &&
        !_disposed &&
        room == activeRoom?.id &&
        experimentalEnabled &&
        output == app.audioPro.selectedDeviceId;
    calibrating = true;
    _cancelRequested = false;
    _resumeMusic = false;
    lastCalibrationError = null;
    pendingResult = null;
    totalPoints = phone == null && points == 3 ? 3 : 1;
    currentPointIndex = 0;
    calibrationPhase = 'preparing';
    _notify();
    File? wavFile;
    mk.Player? player;
    try {
      if (isMac) {
        await probeMicrophone();
        if (!valid()) return null;
        if (_headphoneDetected ||
            app.connect.isControllingRemote ||
            app.effectiveVolume <= 0 ||
            isBitPerfectBypassed) {
          lastCalibrationError = 'speaker_required';
          return null;
        }
      }
      if (phone == null && !await _requestPermission()) return null;
      if (!valid()) return null;
      final stim = generateCalibrationSweep();
      final tmpDir = Directory(p.join(AppState.supportDir(), 'tmp'));
      await tmpDir.create(recursive: true);
      final wav = wavFile = File(
        p.join(
          tmpDir.path,
          'sonara_room_${DateTime.now().microsecondsSinceEpoch}.wav',
        ),
      );
      await wav.writeAsBytes(encodeMonoWav16(stim.samples), flush: true);
      if (!valid()) return null;
      final sweep = player = mk.Player(
        configuration: const mk.PlayerConfiguration(
          title: 'Sonara Calibration Sweep',
        ),
      );
      if (sweep.platform case final mk.NativePlayer native) {
        if (output.isNotEmpty && output != 'auto') {
          await native.setProperty('audio-device', output);
        }
        await native.setProperty('af', '');
      }

      Future<void> play() async {
        await _refreshDefaultOutput();
        if (!valid() ||
            (isMac && (_headphoneDetected || isBitPerfectBypassed)) ||
            app.connect.isControllingRemote ||
            app.effectiveVolume <= 0) {
          throw StateError('Playback route changed');
        }
        if (app.playing) {
          pausedTrack = app.track.key;
          _resumeMusic = true;
          app.pause();
        }
        calibrationPhase = 'capturing';
        _notify();
        // Keep the user's output ceiling and never raise a muted/quiet slider.
        final volume = app.effectiveVolume
            .clamp(0.0, app.audioPro.volumeCeiling)
            .clamp(0.0, 0.65);
        await sweep.setVolume(volume * 100);
        if (valid()) await sweep.open(mk.Media(wav.path), play: true);
      }

      final recordings = <Float32List>[];
      var raw = true;
      var depth = 32;
      RoomCalibrationResult? result;
      if (!valid()) return null;
      if (phone != null) {
        currentPointIndex = 1;
        calibrationPhase = 'awaiting_phone';
        final request = _phoneSweep = IPhoneSweep(app.connect, phone);
        _notify();
        result = await request.run(play);
        if (!valid()) return null;
        if (result == null) {
          lastCalibrationError = request.error;
          return null;
        }
      } else {
        for (var pt = 0; pt < totalPoints; pt++) {
          if (!valid()) return null;
          currentPointIndex = pt + 1;
          calibrationPhase = 'preparing';
          _notify();
          Map<String, Object?>? data;
          if (isMac) {
            data = await _mac.record(
              deviceId: macInputId,
              durationMs: 8100,
              startSweep: play,
            );
          } else {
            final capture = _channel.invokeMapMethod<String, Object?>(
              'recordRawPcm',
              {'durationMs': 7100},
            );
            await Future<void>.delayed(const Duration(milliseconds: 150));
            if (valid()) await play();
            data = await capture;
          }
          await sweep.stop();
          if (!valid()) return null;
          if (data == null || data['ok'] != true) {
            lastCalibrationError =
                data?['error']?.toString() ?? 'capture_failed';
            return null;
          }
          final pcm = _pcm(data['samples']);
          if (pcm == null) {
            lastCalibrationError = 'empty_capture';
            return null;
          }
          raw = raw && data['isLosslessRaw'] == true;
          depth = (data['bitDepth'] as num?)?.toInt() ?? 32;
          recordings.add(pcm);
          if (pt + 1 < totalPoints) {
            calibrationPhase = 'next_point';
            final next = _nextPoint = Completer<void>();
            _notify();
            await next.future.timeout(const Duration(seconds: 60));
            _nextPoint = null;
          }
        }
        calibrationPhase = 'analyzing';
        _notify();
        result = await _measure(recordings, stim, raw, depth);
      }
      if (!valid()) return null;
      if (!result.ok) {
        lastCalibrationError = result.errorCode ?? 'analyze_failed';
        return result;
      }
      _pendingRoom = room;
      pendingResult = result;
      return result;
    } catch (_) {
      if (!_cancelRequested) lastCalibrationError = 'capture_failed';
      return null;
    } finally {
      _phoneSweep = null;
      try {
        await player?.dispose();
      } catch (_) {}
      try {
        await wavFile?.delete();
      } catch (_) {}
      calibrating = false;
      if (_resumeMusic &&
          !_disposed &&
          app.track.key == pausedTrack &&
          !app.playing &&
          !app.connect.isControllingRemote &&
          output == app.audioPro.selectedDeviceId) {
        app.play();
      }
      _resumeMusic = false;
      calibrationPhase = '';
      _notify();
    }
  }

  /// Applies a completed [RoomCalibrationResult] to the active room and enables it.
  Future<void> applyCalibrationResult(
    RoomCalibrationResult result, {
    SpeakerPlacement? placement,
  }) async {
    final cur = activeRoom;
    if (cur == null ||
        !result.ok ||
        cur.id != _pendingRoom ||
        !identical(pendingResult, result) ||
        !experimentalEnabled) {
      return;
    }
    _store = _store.copyWith(
      experimentalEnabled: true,
      roomAcousticsEnabled: true,
      rooms: [
        for (final r in _store.rooms)
          r.id == cur.id
              ? r.copyWith(
                  enabled: true,
                  placement: placement ?? r.placement,
                  calibrationPeq: result.fittedPeq,
                  metadata: result.metadata,
                )
              : r,
      ],
    );
    _abBypassPreview = false;
    pendingResult = null;
    unawaited(_persist());
    await _applyToEngine();
    await app.audioPro.refreshSignalPath();
    _notify();
  }

  /// Applies a zero-mic placement preset cleanly to the active room.
  Future<void> applyPlacementPreset(SpeakerPlacement placement) async {
    final cur = activeRoom;
    if (cur == null) return;
    final presetPeq = buildPlacementPresetPeq(placement);
    final grid = roomLogFrequencyGrid(points: 64);
    final curve = evaluateBandsCurveDb(presetPeq.bands, frequencies: grid);
    final meta = RoomCalibrationMetadata(
      calibratedAt: DateTime.now().toUtc(),
      captureSource: 'wizard_preset',
      isLosslessRaw: false,
      sampleRateHz: 48000,
      bitDepth: 32,
      measuredSnrDb: 0,
      detectedRolloffHz: cur.copyWith(placement: placement).effectiveRolloffHz,
      measurementPoints: 0,
      measuredCurveDb: const [],
      predictedCurveDb: curve,
    );
    _store = _store.copyWith(
      experimentalEnabled: true,
      roomAcousticsEnabled: true,
      rooms: [
        for (final r in _store.rooms)
          r.id == cur.id
              ? r.copyWith(
                  enabled: true,
                  placement: placement,
                  calibrationPeq: const ParametricEqSettings(),
                  metadata: meta,
                )
              : r,
      ],
    );
    _abBypassPreview = false;
    unawaited(_persist());
    await _applyToEngine();
    await app.audioPro.refreshSignalPath();
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _resumeMusic = false;
    if (sensingMusic || calibrating) unawaited(cancelCalibration());
    app.removeListener(_onAppStateChanged);
    _loudnessDebounce?.cancel();
    _autoSenseTimer?.cancel();
    _crossfadeTimer?.cancel();
    super.dispose();
  }
}
