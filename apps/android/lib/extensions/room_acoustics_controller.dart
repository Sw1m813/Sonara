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
import '../ui/misc.dart' show showToast;

part 'room_capture_ios.dart';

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
/// Loudness volume tracking, automatic headphone bypass and mobile capture.
class RoomAcousticsController extends ChangeNotifier {
  RoomAcousticsController(this.app, {bool? ios}) : _ios = ios ?? Platform.isIOS;

  final bool _ios;
  bool remoteMeasuring = false;
  bool _background = false;
  bool _resumeAfterSweep = false;
  bool _iosAutoConsent = false;
  Completer<void>? _nextPoint;

  bool get autoSenseEnabled =>
      (activeRoom?.autoRoomSensing ?? false) && (!_ios || _iosAutoConsent);
  bool get _eligibleForCapture =>
      !_disposed &&
      !_background &&
      !remoteMeasuring &&
      isEffectivelyActive &&
      !app.connect.isControllingRemote;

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

  ParametricEqSettings get previewRoomPeq {
    final room = activeRoom;
    if (room == null) return const ParametricEqSettings();
    return synthesizeRoomPeq(room);
  }

  List<PeqBand> get currentLoudnessBands {
    final room = activeRoom;
    if (room == null) return const [];
    final vol = app.usesSystemVolume ? 0.55 : app.audioPro.localOutputVolume;
    return computeAdaptiveLoudnessBands(
      volume: vol,
      rolloffHz: room.effectiveRolloffHz,
      nightMode: room.tonePreference == RoomTonePreference.night,
      reduceBass: room.reduceBass,
      enabled: room.adaptiveLoudnessEnabled,
    );
  }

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
    await refreshHeadphoneState();
    _wasPlaying = app.playing;
    app.addListener(_onAppStateChanged);
    await _applyToEngine();
    if (_ios && app.playing) _scheduleAutoRoomSensingIfEligible();
    _notify();
  }

  void _onAppStateChanged() {
    if (_disposed) return;
    final nowPlaying = app.playing;
    final started = nowPlaying && !_wasPlaying;
    _wasPlaying = nowPlaying;
    if (_ios && ((sensingMusic && !nowPlaying) || (calibrating && started))) {
      _resumeAfterSweep = false;
      unawaited(cancelCalibration());
    }
    if (started) {
      _scheduleAutoRoomSensingIfEligible();
    } else if (!nowPlaying) {
      _autoSenseTimer?.cancel();
    }
  }

  void _scheduleAutoRoomSensingIfEligible() {
    _autoSenseTimer?.cancel();
    if ((!Platform.isAndroid && !_ios) || !_eligibleForCapture) return;
    final room = activeRoom;
    if (room == null || !autoSenseEnabled) return;
    if (room.hasMeasuredCalibration || _autoSensedRoomIds.contains(room.id)) {
      return;
    }
    if (calibrating || sensingMusic) return;
    _autoSenseTimer = Timer(const Duration(milliseconds: 3500), () async {
      if (!_eligibleForCapture || !app.playing) return;
      try {
        if (await _channel.invokeMethod<bool>('hasPermission') != true) return;
      } on PlatformException {
        return;
      } on MissingPluginException {
        return;
      }
      if (!_eligibleForCapture || !app.playing || calibrating || sensingMusic) {
        return;
      }
      final cur = activeRoom;
      if (cur == null ||
          cur.id != room.id ||
          !autoSenseEnabled ||
          cur.hasMeasuredCalibration ||
          _autoSensedRoomIds.contains(cur.id)) {
        return;
      }
      _autoSensedRoomIds.add(cur.id);
      final result = await runMusicSensing(silentAuto: true);
      if (_ios && result?.ok != true) _autoSensedRoomIds.remove(room.id);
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
      _iosAutoConsent =
          _ios && json is Map && json['iosAutoSenseOptIn'] == true;
      _store = RoomAcousticsStore.fromJson(json, isZh: isZh);
    } catch (_) {
      _store = RoomAcousticsStore.fromJson(null, isZh: isZh);
    }
  }

  Future<void> _persist() {
    final payload = jsonEncode({
      ..._store.toJson(),
      if (_ios) 'iosAutoSenseOptIn': _iosAutoConsent,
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
    if (_ios && !enabled) {
      _iosAutoConsent = false;
      _autoSenseTimer?.cancel();
      if (calibrating || sensingMusic) await cancelCalibration();
    }
    _store = _store.copyWith(roomAcousticsEnabled: enabled);
    if (!enabled) _abBypassPreview = false;
    if (enabled) await refreshHeadphoneState();
    unawaited(_persist());
    await _applyToEngine();
    await app.audioPro.refreshSignalPath();
    _notify();
  }

  Future<void> setAutoSwitchByDevice(bool enabled) async {
    if (_store.autoSwitchByDevice == enabled) return;
    _store = _store.copyWith(autoSwitchByDevice: enabled);
    unawaited(_persist());
    _notify();
  }

  Future<void> setAutoBypassHeadphones(bool enabled) async {
    if (_store.autoBypassHeadphones == enabled) return;
    _store = _store.copyWith(autoBypassHeadphones: enabled);
    unawaited(_persist());
    await refreshHeadphoneState();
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

  Future<void> selectRoom(String roomId) async {
    if (_store.activeRoomId == roomId ||
        (_ios && (calibrating || sensingMusic))) {
      return;
    }
    if (_ios) lastCalibrationError = null;
    if (!_store.rooms.any((r) => r.id == roomId)) return;
    _store = _store.copyWith(activeRoomId: roomId);
    _abBypassPreview = false;
    if (_ios && app.playing) _scheduleAutoRoomSensingIfEligible();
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
      autoRoomSensing: !_ios,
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

  Future<void> toggleBoundDevice(String roomId, String deviceId) async {}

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

  Future<void> refreshHeadphoneState() async {
    if (!Platform.isAndroid && !_ios) {
      _headphoneDetected = false;
      return;
    }
    try {
      final hp = await _channel.invokeMethod<bool>('isHeadphoneConnected');
      _headphoneDetected = hp == true;
    } catch (_) {
      _headphoneDetected = false;
    }
  }

  Future<void> onOutputDeviceChanged(String deviceId) async {
    await refreshHeadphoneState();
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

  /// Measure the room while music plays, then fade in the fitted correction.
  Future<MusicSensingResult?> runMusicSensing({bool silentAuto = false}) async {
    if (calibrating || sensingMusic) return null;
    if (!Platform.isAndroid && !_ios) {
      if (!silentAuto) {
        lastCalibrationError = 'platform_unsupported';
        _notify();
      }
      return null;
    }
    if (_ios && (!_eligibleForCapture || (silentAuto && !autoSenseEnabled))) {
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
    if (!silentAuto || _ios) lastCalibrationError = null;
    calibrationPhase = 'sensing_music';
    _notify();

    try {
      final permOk = await _channel.invokeMethod<bool>(
        silentAuto ? 'hasPermission' : 'requestPermission',
      );
      if (permOk != true) {
        if (!silentAuto) lastCalibrationError = 'permission_denied';
        return null;
      }

      if (_cancelRequested ||
          _disposed ||
          (_ios && (!_eligibleForCapture || !app.playing))) {
        return null;
      }
      // Briefly bypass room EQ so single-mic sensing observes raw room acoustics.
      await _roomEngine?.setCalibrationBypass(true);
      Map<String, Object?>? recMap;
      try {
        if (_cancelRequested || _disposed) return null;
        recMap = await _channel.invokeMapMethod<String, Object?>(
          'recordRawPcm',
          {'durationMs': 5500},
        );
      } finally {
        await _roomEngine?.setCalibrationBypass(false);
      }

      if (_cancelRequested || _disposed) return null;
      if (recMap == null || recMap['ok'] != true) {
        if (!silentAuto || _ios) {
          lastCalibrationError =
              recMap?['error']?.toString() ?? 'capture_failed';
        }
        return null;
      }
      final micRaw = recMap['samples'];
      if (micRaw is! Uint8List || micRaw.lengthInBytes < 32768) {
        if (!silentAuto) lastCalibrationError = 'empty_capture';
        return null;
      }
      final aligned = Uint8List.fromList(micRaw);
      final micFloats = Float32List.fromList(
        aligned.buffer.asFloat32List(0, aligned.lengthInBytes ~/ 4),
      );

      final result = _ios
          ? await _analyzeIOSMusic(micFloats)
          : analyzeAmbientMusicCapture(
              microphone: micFloats,
              isLosslessRaw: recMap['isLosslessRaw'] == true,
              sampleRate: (recMap['sampleRateHz'] as num?)?.toInt() ?? 48000,
              bitDepth: (recMap['bitDepth'] as num?)?.toInt() ?? 32,
            );
      if (_cancelRequested ||
          _disposed ||
          (_ios && (!_eligibleForCapture || !app.playing))) {
        return null;
      }
      lastMusicSensingResult = result;

      if (!result.ok) {
        if (!silentAuto || _ios) {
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
      if (!silentAuto || _ios) lastCalibrationError = e.toString();
      return null;
    } finally {
      sensingMusic = false;
      calibrationPhase = '';
      _notify();
    }
  }

  Future<RoomMicProbeInfo> probeMicrophone() async {
    if (!Platform.isAndroid && !_ios) {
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
        _headphoneDetected = res['headphoneConnected'] == true;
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
    advanceIOSPoint();
    try {
      await _channel.invokeMethod('cancel');
    } catch (_) {}
    if (_ios) return; // Finish restoring the audio session before re-entry.
    calibrating = false;
    calibrationPhase = '';
    _notify();
  }

  Future<RoomCalibrationResult?> runLocalSweepCalibration({
    int points = 1,
  }) async {
    if (calibrating || sensingMusic) return null;
    if (_ios) return _runIOSSweep(points);
    calibrating = true;
    _cancelRequested = false;
    lastCalibrationError = null;
    pendingResult = null;
    totalPoints = points.clamp(1, 3);
    currentPointIndex = 0;
    calibrationPhase = 'preparing';
    _notify();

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
        await native.setProperty('af', '');
      }
      await sweepPlayer.setVolume(80.0);

      for (var pt = 0; pt < totalPoints; pt++) {
        if (_cancelRequested || _disposed) return null;
        currentPointIndex = pt + 1;
        calibrationPhase = 'capturing';
        _notify();

        final captureFuture = _channel.invokeMapMethod<String, Object?>(
          'recordRawPcm',
          {'durationMs': 7100},
        );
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
    if (_ios && (calibrating || sensingMusic)) unawaited(cancelCalibration());
    app.removeListener(_onAppStateChanged);
    _loudnessDebounce?.cancel();
    _autoSenseTimer?.cancel();
    _crossfadeTimer?.cancel();
    super.dispose();
  }
}
