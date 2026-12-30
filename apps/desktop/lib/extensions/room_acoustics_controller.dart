// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:path/path.dart' as p;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../l10n/l10n.dart';
import '../music/player.dart';
import '../state.dart';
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
    _detectHeadphoneFromAudioPro();
    _wasPlaying = app.playing;
    app.addListener(_onAppStateChanged);
    await _applyToEngine();
    _notify();
  }

  void _onAppStateChanged() {
    if (_disposed) return;
    final nowPlaying = app.playing;
    final started = nowPlaying && !_wasPlaying;
    _wasPlaying = nowPlaying;
    if (started) {
      _scheduleAutoRoomSensingIfEligible();
    } else if (!nowPlaying) {
      _autoSenseTimer?.cancel();
    }
  }

  void _scheduleAutoRoomSensingIfEligible() {
    _autoSenseTimer?.cancel();
    if (!Platform.isWindows || !isEffectivelyActive) return;
    final room = activeRoom;
    if (room == null || !room.autoRoomSensing) return;
    if (room.hasMeasuredCalibration || _autoSensedRoomIds.contains(room.id)) {
      return;
    }
    if (calibrating || sensingMusic) return;
    _autoSenseTimer = Timer(const Duration(milliseconds: 3500), () {
      if (_disposed || !app.playing || !isEffectivelyActive) return;
      final cur = activeRoom;
      if (cur == null ||
          !cur.autoRoomSensing ||
          cur.hasMeasuredCalibration ||
          _autoSensedRoomIds.contains(cur.id)) {
        return;
      }
      _autoSensedRoomIds.add(cur.id);
      unawaited(runMusicSensing(silentAuto: true));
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
      _store = RoomAcousticsStore.fromJson(jsonDecode(raw), isZh: isZh);
    } catch (_) {
      _store = RoomAcousticsStore.fromJson(null, isZh: isZh);
    }
  }

  Future<void> _persist() {
    final payload = jsonEncode(_store.toJson());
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
    if (!enabled) _abBypassPreview = false;
    unawaited(_persist());
    await _applyToEngine();
    await app.audioPro.refreshSignalPath();
    _notify();
  }

  Future<void> setRoomAcousticsEnabled(bool enabled) async {
    if (_store.roomAcousticsEnabled == enabled) return;
    _store = _store.copyWith(roomAcousticsEnabled: enabled);
    if (!enabled) _abBypassPreview = false;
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
    _store = _store.copyWith(activeRoomId: roomId);
    _abBypassPreview = false;
    unawaited(_persist());
    await _applyToEngine();
    await app.audioPro.refreshSignalPath();
    _notify();
  }

  Future<void> addRoom(String name, {String iconKey = 'speaker'}) async {
    final trimmed = name.trim();
    final id = 'room_${DateTime.now().millisecondsSinceEpoch}';
    final profile = RoomAcousticProfile(
      id: id,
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

  Future<void> clearActiveCalibration() => _updateActiveRoom(
    (r) => r.copyWith(
      calibrationPeq: const ParametricEqSettings(),
      clearMetadata: true,
    ),
  );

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

  /// HomePod-style "I moved the speaker" action: re-senses immediately while
  /// music is playing, or arms auto-sensing for the next playback start.
  Future<MusicSensingResult?> speakerMovedResense() async {
    final cur = activeRoom;
    if (cur == null) return null;
    _autoSensedRoomIds.remove(cur.id);
    if (app.playing) {
      return runMusicSensing(silentAuto: false);
    }
    await clearActiveCalibration();
    return null;
  }

  /// HomePod-style music-driven room sensing on Windows: captures WASAPI render
  /// loopback (reference) + RAW mic simultaneously while your song keeps playing
  /// uninterrupted, computes Welch H1(f) + coherence gamma^2(f), and smoothly locks in.
  Future<MusicSensingResult?> runMusicSensing({bool silentAuto = false}) async {
    if (calibrating || sensingMusic) return null;
    if (!Platform.isWindows) {
      if (!silentAuto) {
        lastCalibrationError = 'platform_unsupported';
        _notify();
      }
      return null;
    }
    if (!app.playing) {
      if (!silentAuto) {
        lastCalibrationError = 'no_music_signal';
        _notify();
      }
      return null;
    }

    sensingMusic = true;
    _cancelRequested = false;
    if (!silentAuto) lastCalibrationError = null;
    calibrationPhase = 'sensing_music';
    _notify();

    try {
      final recMap = await _channel.invokeMapMethod<String, Object?>(
        'recordDualMusicPcm',
        {'durationMs': 5500},
      );
      if (_cancelRequested || _disposed) return null;
      if (recMap == null || recMap['ok'] != true) {
        if (!silentAuto) {
          lastCalibrationError =
              recMap?['error']?.toString() ?? 'capture_failed';
        }
        return null;
      }

      final micRaw = recMap['samples'];
      final refRaw = recMap['refSamples'];
      if (micRaw is! Uint8List ||
          refRaw is! Uint8List ||
          micRaw.lengthInBytes < 32768 ||
          refRaw.lengthInBytes < 32768) {
        if (!silentAuto) lastCalibrationError = 'empty_capture';
        return null;
      }

      final micAligned = Uint8List.fromList(micRaw);
      final refAligned = Uint8List.fromList(refRaw);
      final micFloats = Float32List.fromList(
        micAligned.buffer.asFloat32List(0, micAligned.lengthInBytes ~/ 4),
      );
      final refFloats = Float32List.fromList(
        refAligned.buffer.asFloat32List(0, refAligned.lengthInBytes ~/ 4),
      );

      final result = analyzeMusicSensingCapture(
        reference: refFloats,
        microphone: micFloats,
        isLosslessRaw: recMap['isLosslessRaw'] == true,
        sampleRate: (recMap['sampleRateHz'] as num?)?.toInt() ?? 48000,
        bitDepth: (recMap['bitDepth'] as num?)?.toInt() ?? 32,
      );
      lastMusicSensingResult = result;

      if (!result.ok) {
        if (!silentAuto) {
          lastCalibrationError = result.errorCode ?? 'low_coherence';
        }
        return result;
      }

      final cur = activeRoom;
      if (cur != null) {
        _store = _store.copyWith(
          experimentalEnabled: true,
          roomAcousticsEnabled: true,
          rooms: [
            for (final r in _store.rooms)
              r.id == cur.id
                  ? r.copyWith(
                      enabled: true,
                      calibrationPeq: result.fittedPeq,
                      metadata: result.metadata,
                    )
                  : r,
          ],
        );
        _abBypassPreview = false;
        unawaited(_persist());
        _startSmoothLockFade();
        final s = ExtStrings.of(currentLocale.languageCode);
        showToast(s.roomHomePodLockedToast);
      }
      return result;
    } catch (e) {
      if (!silentAuto) lastCalibrationError = e.toString();
      return null;
    } finally {
      sensingMusic = false;
      calibrationPhase = '';
      _notify();
    }
  }

  // ───── Native Lossless Raw Capture & Calibration Wizard ─────

  Future<RoomMicProbeInfo> probeMicrophone() async {
    if (!Platform.isWindows) {
      micProbe = const RoomMicProbeInfo(
        available: false,
        error: 'platform_unsupported',
      );
      _notify();
      return micProbe;
    }
    try {
      final res = await _channel.invokeMapMethod<String, Object?>('probe');
      if (res != null) {
        micProbe = RoomMicProbeInfo(
          available: res['available'] == true,
          isLosslessRaw: res['isLosslessRaw'] == true,
          sampleRateHz: (res['sampleRateHz'] as num?)?.toInt() ?? 48000,
          bitDepth: (res['bitDepth'] as num?)?.toInt() ?? 32,
          deviceName: res['deviceName']?.toString() ?? '',
          error: res['error']?.toString() ?? '',
        );
      }
    } catch (e) {
      micProbe = RoomMicProbeInfo(available: false, error: e.toString());
    }
    _notify();
    return micProbe;
  }

  Future<void> cancelCalibration() async {
    _cancelRequested = true;
    try {
      await _channel.invokeMethod('cancel');
    } catch (_) {}
    calibrating = false;
    calibrationPhase = '';
    _notify();
  }

  /// Runs a 1-point or 3-point lossless 48 kHz Farina ESS sweep measurement
  /// through the active output device without touching the user's music queue.
  Future<RoomCalibrationResult?> runLocalSweepCalibration({
    int points = 1,
  }) async {
    if (calibrating) return null;
    calibrating = true;
    _cancelRequested = false;
    lastCalibrationError = null;
    pendingResult = null;
    totalPoints = points.clamp(1, 3);
    currentPointIndex = 0;
    calibrationPhase = 'preparing';
    _notify();

    // Pause active music playback so only the clean test sweep plays.
    final wasPlaying = app.playing;
    if (wasPlaying) {
      app.pause();
      await Future<void>.delayed(const Duration(milliseconds: 220));
    }

    final stim = generateCalibrationSweep(sampleRate: 48000);
    final wavBytes = encodeMonoWav16(stim.samples, sampleRate: stim.sampleRate);
    final tmpDir = Directory(p.join(AppState.supportDir(), 'tmp'));
    await tmpDir.create(recursive: true);
    final wavFile = File(p.join(tmpDir.path, 'sonara_room_sweep.wav'));
    await wavFile.writeAsBytes(wavBytes, flush: true);

    final recordings = <Float32List>[];
    var isLosslessRaw = false;
    var bitDepth = 32;

    mk.Player? sweepPlayer;
    try {
      final permOk = await _channel.invokeMethod<bool>('requestPermission');
      if (permOk != true) {
        lastCalibrationError = 'permission_denied';
        return null;
      }

      sweepPlayer = mk.Player(
        configuration: const mk.PlayerConfiguration(
          title: 'Sonara Calibration Sweep',
        ),
      );
      final native = sweepPlayer.platform is mk.NativePlayer
          ? sweepPlayer.platform as mk.NativePlayer
          : null;
      if (native != null) {
        final dev = app.audioPro.selectedDeviceId;
        if (dev.isNotEmpty && dev != 'auto') {
          await native.setProperty('audio-device', dev);
        }
        await native.setProperty('af', '');
      }
      // Play sweep at a safe, clear listening level (~80% slider).
      final sweepVol = (app.volume.clamp(0.45, 0.85) * 100.0);
      await sweepPlayer.setVolume(sweepVol);

      for (var pt = 0; pt < totalPoints; pt++) {
        if (_cancelRequested || _disposed) return null;
        currentPointIndex = pt + 1;
        calibrationPhase = 'capturing';
        _notify();

        final captureFuture = _channel.invokeMapMethod<String, Object?>(
          'recordRawPcm',
          {'durationMs': 7100},
        );
        // Start playback ~150 ms after capture starts so initial silence is cleanly captured.
        await Future<void>.delayed(const Duration(milliseconds: 150));
        if (_cancelRequested || _disposed) return null;
        await sweepPlayer.open(mk.Media(wavFile.path), play: true);

        final recMap = await captureFuture;
        await sweepPlayer.stop();

        if (_cancelRequested || _disposed) return null;
        if (recMap == null || recMap['ok'] != true) {
          lastCalibrationError =
              recMap?['error']?.toString() ?? 'capture_failed';
          return null;
        }
        isLosslessRaw = recMap['isLosslessRaw'] == true;
        bitDepth = (recMap['bitDepth'] as num?)?.toInt() ?? 32;
        final rawBytes = recMap['samples'];
        if (rawBytes is! Uint8List || rawBytes.lengthInBytes < 4096) {
          lastCalibrationError = 'empty_capture';
          return null;
        }
        final aligned = Uint8List.fromList(rawBytes);
        final floatView = aligned.buffer.asFloat32List(
          0,
          aligned.lengthInBytes ~/ 4,
        );
        recordings.add(Float32List.fromList(floatView));

        if (pt + 1 < totalPoints) {
          calibrationPhase = 'next_point';
          _notify();
          await Future<void>.delayed(const Duration(milliseconds: 900));
        }
      }

      calibrationPhase = 'analyzing';
      _notify();

      final result = analyzeRoomCapture(
        recordings: recordings,
        stimulus: stim,
        captureSource: 'local_mic',
        isLosslessRaw: isLosslessRaw,
        bitDepth: bitDepth,
      );
      if (!result.ok) {
        lastCalibrationError = result.errorCode ?? 'analyze_failed';
        return result;
      }
      pendingResult = result;
      return result;
    } catch (e) {
      lastCalibrationError = e.toString();
      return null;
    } finally {
      calibrating = false;
      calibrationPhase = '';
      try {
        await sweepPlayer?.dispose();
      } catch (_) {}
      try {
        if (await wavFile.exists()) await wavFile.delete();
      } catch (_) {}
      _notify();
    }
  }

  /// Applies a completed [RoomCalibrationResult] to the active room and enables it.
  Future<void> applyCalibrationResult(RoomCalibrationResult result) async {
    final cur = activeRoom;
    if (cur == null) return;
    _store = _store.copyWith(
      experimentalEnabled: true,
      roomAcousticsEnabled: true,
      rooms: [
        for (final r in _store.rooms)
          r.id == cur.id
              ? r.copyWith(
                  enabled: true,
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
    app.removeListener(_onAppStateChanged);
    _loudnessDebounce?.cancel();
    _autoSenseTimer?.cancel();
    _crossfadeTimer?.cancel();
    super.dispose();
  }
}
