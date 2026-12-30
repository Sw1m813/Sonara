// Playback engine: hands the AudioStream from a Source to libmpv (media_kit).
//
// Local files are file://, plugins give http(s), possibly with headers (Referer, Cookie…);
// to the engine it makes no difference.
//
// Gapless: mpv's playlist holds at most two entries, [current, next]. [queueNext]
// appends the next one shortly before the end and mpv moves on by itself
// (gapless-audio defaults to weak: seamless when the formats match), then tells
// the app through [onAdvanced]. Only local files (library, audio cache) are
// appended, so headers and expiring URLs don't matter.

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show debugPrint, kDebugMode, visibleForTesting;
import 'package:media_kit/media_kit.dart' as mk;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../net/proxy.dart';
import 'eq.dart';
import 'models.dart';

/// The playback engine the app uses; tests swap in a fake without libmpv.
abstract interface class PlaybackEngine {
  abstract void Function(Duration)? onPosition, onDuration;
  abstract void Function(bool)? onPlaying;
  abstract void Function()? onCompleted;
  abstract void Function(String)? onError;
  abstract void Function(String key)? onAdvanced;
  String? get queuedKey;
  Duration get duration;
  Future<Duration> readDuration();
  Future<void> open(
    AudioStream s, {
    required String key,
    bool play = true,
    Duration? start,
    String rg = 'no',
    double gainDb = 0,
  });
  Future<void> queueNext(
    AudioStream s, {
    required String key,
    String rg = 'no',
    double gainDb = 0,
  });
  Future<void> dropQueued();
  Future<void> setReplayGain(String rg, double gainDb);
  Future<void> setEq(EqSettings s);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration d);
  Future<void> setVolume(double v);
  Future<void> setFade(double f);
  Future<void> stop();
  Future<void> dispose();
}

/// Optional pro-audio capability interface implemented by [AudioEngine].
/// Kept separate from [PlaybackEngine] so existing playback test fakes stay untouched.
abstract interface class ProAudioEngine {
  Future<List<AudioDeviceInfo>> listAudioDevices();
  Future<void> setAudioDevice(String deviceId);
  Future<bool> setExclusiveMode(bool enabled);
  Future<void> setBitPerfect(bool enabled);
  Future<void> setParametricEq(ParametricEqSettings s);
  Future<void> setUseParametricEq(bool enabled);
  Future<void> setVolumeCeiling(double ceiling);
  Future<SignalPathInfo> readSignalPath({
    required String sourceLabel,
    required String codecFallback,
    required bool replayGainActive,
  });
}

/// Optional Room Acoustics DSP interface implemented by [AudioEngine].
/// Kept separate from [PlaybackEngine] and [ProAudioEngine] so existing test fakes stay untouched.
abstract interface class RoomAcousticsAudioEngine {
  Future<void> setRoomAcoustics({
    required ParametricEqSettings roomPeq,
    required List<PeqBand> loudnessBands,
    required String activeRoomName,
    required bool adaptiveLoudnessActive,
    double spatialAmbience = 0.0,
  });
  Future<void> updateAdaptiveLoudness(List<PeqBand> loudnessBands);
  Future<void> setCalibrationBypass(bool bypass);
}

class AudioEngine
    implements PlaybackEngine, ProAudioEngine, RoomAcousticsAudioEngine {
  AudioEngine()
    : this.withPlayer(
        mk.Player(configuration: const mk.PlayerConfiguration(title: 'Sonara')),
        android: Platform.isAndroid,
      );

  @visibleForTesting
  AudioEngine.withPlayer(this._p, {required bool android}) {
    _subs = [
      _p.stream.position.listen((d) => onPosition?.call(d)),
      _p.stream.duration.listen((d) => onDuration?.call(d)),
      _p.stream.playing.listen((v) => onPlaying?.call(v)),
      // mpv reports eof-reached at the end of every file, even with another queued;
      // when the next one is queued mpv continues by itself, so it isn't the end
      _p.stream.completed.listen((done) {
        if (!done || _queuedKey != null) return;
        // media_kit restarts at playlist index 0 after EOF.
        _prunePlayedTracks().ignore();
        onCompleted?.call();
      }),
      _p.stream.error.listen((e) => onError?.call(e)),
      _p.stream.playlist.listen(_onPlaylist),
    ];
    final n = _native;
    if (n != null) {
      if (android) _driverReady = _prepareAndroidOutput(n);
      // Network audio uses the system proxy (local files are unaffected).
      final proxy = systemProxy();
      if (proxy != null) n.setProperty('http-proxy', proxy.url);
      n.setProperty('prefetch-playlist', 'yes');
      // Lyrics are loaded by the app; stop mpv auto-loading sidecar .lrc files as subtitles.
      n.setProperty('sub-auto', 'no');
      if (Platform.isIOS) {
        // The simulator launcher opts into mpv's clocked null output only
        // when macOS reports no default audio device. Otherwise RemoteIO
        // can fail continuously and immediately advance to the next track.
        if (kDebugMode && _silentSimulator) {
          n.setProperty('options/ao', 'null');
        }
        // Swift owns AVAudioSession and handles interruptions and route changes.
        // Keep the demuxer in memory. Sonara already manages its own disk cache.
        n.setProperty('audiounit-skip-session-management', 'yes');
        n.setProperty('cache-on-disk', 'no');
        n.setProperty('vid', 'no');
      }
      n.onLoadHooks.add(_onLoad);
    }
  }

  mk.NativePlayer? get _native =>
      _p.platform is mk.NativePlayer ? _p.platform as mk.NativePlayer : null;

  static bool _silentSimulator = false;

  /// Called once per process to load libmpv.
  static void init({bool silentSimulator = false}) {
    _silentSimulator = kDebugMode && Platform.isIOS && silentSimulator;
    if (_silentSimulator) debugPrint('Sonara Simulator: silent playback clock');
    mk.MediaKit.ensureInitialized();
    if (kDebugMode) _detachStalePlayers();
  }

  /// Hot restart guard. mpv's wakeup callback points into the isolate that created it; on hot restart the old isolate
  /// is destroyed, and the next event from mpv's core thread (several per second while playing) jumps into a dangling pointer and crashes
  /// (SIGSEGV/SIGBUS, with the stack in mpv send_event / mp_client_send_property_changes).
  ///
  /// 1. Attach a NativeFinalizer: when the isolate is destroyed the Dart VM runs finalizers before freeing
  ///    callback trampolines, and the C code (packages/sonara_native/mpv_guard.c) synchronously clears the callbacks of every mpv instance,
  ///    leaving no gap.
  /// 2. Clear again when the new isolate starts, covering cases where the finalizer didn't run.
  static void _detachStalePlayers() {
    try {
      final file = File(
        '${Directory.systemTemp.path}/'
        'com.alexmercerind.media_kit.NativeReferenceHolder.$pid',
      );
      if (!file.existsSync()) return;
      final address = int.tryParse(file.readAsStringSync().trim());
      if (address == null || address == 0) return;
      final buffer = Pointer<Void>.fromAddress(address);
      _mpvDetachAll(buffer);
      _mpvGuard.attach(_mpvGuardToken, buffer);
    } catch (_) {
      // Only a development-time guard; if it can't be found, never mind
    }
  }

  static final _mpvGuard = NativeFinalizer(
    Native.addressOf<NativeFunction<Void Function(Pointer<Void>)>>(
      _mpvDetachAll,
    ),
  );

  /// Never released; its finalizer only fires when the isolate is destroyed.
  static final _mpvGuardToken = _MpvGuardToken();

  final mk.Player _p;
  Future<void>? _driverReady;
  late final List<StreamSubscription<Object?>> _subs;

  @override
  void Function(Duration)? onPosition, onDuration;
  @override
  void Function(bool)? onPlaying;

  /// The whole mpv list finished (nothing queued next).
  @override
  void Function()? onCompleted;
  @override
  void Function(String)? onError;

  /// mpv moved on to the track queued by [queueNext]; the argument is its key.
  @override
  void Function(String key)? onAdvanced;

  /// Keys of the playing and queued tracks (as given to open / queueNext).
  String? _currentKey, _queuedKey;
  @override
  String? get queuedKey => _queuedKey;
  @override
  Duration get duration => _p.state.duration;

  @override
  Future<Duration> readDuration() async {
    final n = _native;
    if (n == null) return Duration.zero;
    final value = await n.getProperty('duration', waitForInitialization: false);
    final seconds = double.tryParse(value);
    if (seconds == null || !seconds.isFinite || seconds <= 0) {
      return Duration.zero;
    }
    return Duration(microseconds: (seconds * 1000000).round());
  }

  /// Opens and (by default) starts playing, replacing mpv's whole list. [start]
  /// restores the previous position. [rg] and [gainDb] are this track's ReplayGain,
  /// see replay_gain.dart.
  @override
  Future<void> open(
    AudioStream s, {
    required String key,
    bool play = true,
    Duration? start,
    String rg = 'no',
    double gainDb = 0,
  }) async {
    _currentKey = key;
    _queuedKey = null;
    final ready = _driverReady;
    if (ready != null) {
      await ready;
      _driverReady = null;
      if (_currentKey != key) return; // Stopped or superseded during setup.
    }
    await _p.open(
      _media(s, key: key, start: start, rg: rg, gainDb: gainDb),
      play: play,
    );
  }

  /// Queues the next track in mpv to follow the current one without a gap. Replaces any track already queued.
  @override
  Future<void> queueNext(
    AudioStream s, {
    required String key,
    String rg = 'no',
    double gainDb = 0,
  }) async {
    await dropQueued();
    await _prunePlayedTracks();
    _queuedKey = key;
    await _p.add(_media(s, key: key, rg: rg, gainDb: gainDb));
  }

  Future<void> _prunePlayedTracks() async {
    for (var i = _p.state.playlist.index - 1; i >= 0; i--) {
      await _p.remove(i);
    }
  }

  /// Removes the queued track (the queue changed, the sleep timer stops after this one…).
  @override
  Future<void> dropQueued() async {
    if (_queuedKey == null) return;
    _queuedKey = null;
    final pl = _p.state.playlist;
    for (var i = pl.medias.length - 1; i > pl.index; i--) {
      await _p.remove(i);
    }
  }

  mk.Media _media(
    AudioStream s, {
    required String key,
    Duration? start,
    required String rg,
    required double gainDb,
  }) {
    final uri = Uri.parse(s.url);
    // mpv handles escaping of CJK, spaces etc. in file:// inconsistently; passing the local path directly is safest.
    final target = uri.scheme == 'file' ? uri.toFilePath() : s.url;
    return mk.Media(
      target,
      httpHeaders: s.headers.isEmpty ? null : s.headers,
      start: start,
      extras: {'key': key, 'rg': rg, 'gain': gainDb},
    );
  }

  /// Reads an mpv property, so tests can check a setting took effect.
  @visibleForTesting
  Future<String> mpvProperty(String name) =>
      _native?.getProperty(name) ?? Future.value('');

  // media_kit selects OpenSL ES during initialization. Prefer AudioTrack
  // once per player, keeping OpenSL ES available if the device rejects it.
  static Future<void> _prepareAndroidOutput(mk.NativePlayer native) async {
    try {
      // Preserve media_kit's silent backend on old emulators and in tests.
      if (await native.getProperty('options/ao') == 'null') return;
      await native.setProperty('options/ao', 'audiotrack,opensles');
    } catch (_) {
      // A preference failure must not block playback with the existing output.
    }
  }

  void _onPlaylist(mk.Playlist pl) {
    // The index is 0 after opening or dropping the finished track; it's 1 only when mpv moved on by itself
    if (pl.index <= 0 || pl.index >= pl.medias.length) return;
    final key = pl.medias[pl.index].extras?['key'];
    if (key is! String || key == _currentKey) return;
    _currentKey = key;
    if (_queuedKey == key) _queuedKey = null;
    onAdvanced?.call(key);
  }

  /// Before each file loads (mpv's on_load hook, which mpv waits for): apply this
  /// track's ReplayGain through file-local-options, which reset when it ends.
  Future<void> _onLoad() async {
    final n = _native;
    if (n == null) return;
    try {
      final pos = int.tryParse(await n.getProperty('playlist-pos')) ?? -1;
      final ms = _p.state.playlist.medias;
      if (pos < 0 || pos >= ms.length) return;
      final x = ms[pos].extras;
      await n.setProperty(
        'file-local-options/replaygain',
        '${x?['rg'] ?? 'no'}',
      );
      final gain = (x?['gain'] as num?)?.toDouble() ?? 0;
      await n.setProperty(
        'file-local-options/replaygain-fallback',
        gain.toStringAsFixed(2),
      );
    } catch (_) {
      // If it can't be found, play with the global settings
    }
  }

  /// Changes the ReplayGain of the playing track (when the setting changes); later tracks use what they were opened with.
  @override
  Future<void> setReplayGain(String rg, double gainDb) async {
    _lastRgMode = rg;
    _lastRgGainDb = gainDb;
    final n = _native;
    if (n == null) return;
    final effectiveRg = _bitPerfect ? 'no' : rg;
    await n.setProperty('replaygain', effectiveRg);
    await n.setProperty('file-local-options/replaygain', effectiveRg);
    await n.setProperty(
      'file-local-options/replaygain-fallback',
      (_bitPerfect ? 0.0 : gainDb).toStringAsFixed(2),
    );
  }

  // ───── Equalizer, PEQ, Exclusive, Bit-Perfect & Device Output ─────
  EqSettings _eq = const EqSettings();
  ParametricEqSettings _peq = const ParametricEqSettings();
  bool _useParametricEq = false;
  bool _bitPerfect = false;
  bool _exclusiveMode = false;
  String _audioDeviceId = 'auto';
  String _lastRgMode = 'no';
  double _lastRgGainDb = 0.0;
  double _volumeCeiling = 1.0;

  Set<String> _supportedPeqFilters = const {
    'equalizer',
    'lowshelf',
    'highshelf',
    'lowpass',
    'highpass',
    'extrastereo',
  };
  final Set<String> _probedPeqFilterTypes = {};
  bool _afHasGraphicEq = false;
  bool _afHasLoudness = false;
  ParametricEqSettings _roomPeq = const ParametricEqSettings();
  List<PeqBand> _loudnessBands = const [];
  String _roomProfileName = '';
  bool _adaptiveLoudnessActive = false;
  double _spatialAmbience = 0.0;
  bool _calibrationBypass = false;

  Future<void> _afTail = Future<void>.value();
  int _afGen = 0;

  Future<void> _enqueueAf(Future<void> Function(int gen) action) {
    final gen = ++_afGen;
    final run = _afTail.then((_) => action(gen));
    _afTail = run.catchError((Object _) {});
    return run;
  }

  @override
  Future<void> setEq(EqSettings s) {
    final prev = _eq;
    _eq = s;
    _recomputePreamp();
    final volFuture = _applyVolume();
    final n = _native;
    if (n == null || _bitPerfect || _useParametricEq) return volFuture;
    final afFuture = _enqueueAf((gen) async {
      if (gen != _afGen || _bitPerfect || _useParametricEq) return;
      if (_afHasGraphicEq && prev.active && s.active) {
        final a = prev.gains, b = s.gains;
        for (var i = 0; i < eqBands.length; i++) {
          if (gen != _afGen) return;
          if (a[i] == b[i]) continue;
          await n.command([
            'af-command',
            eqLabel(i),
            'g',
            b[i].toStringAsFixed(1),
          ]);
        }
      } else if (!_afHasGraphicEq || prev.active != s.active || s.active) {
        await _setAf();
      }
    });
    return Future.wait([volFuture, afFuture]);
  }

  @override
  Future<void> setParametricEq(ParametricEqSettings s) {
    _peq = s;
    _recomputePreamp();
    final volFuture = _applyVolume();
    if (_bitPerfect || !_useParametricEq) return volFuture;
    final afFuture = _enqueueAf((gen) async {
      if (gen != _afGen || _bitPerfect || !_useParametricEq) return;
      await _setAf();
    });
    return Future.wait([volFuture, afFuture]);
  }

  @override
  Future<void> setUseParametricEq(bool enabled) {
    if (_useParametricEq == enabled) return Future.value();
    _useParametricEq = enabled;
    _recomputePreamp();
    return Future.wait([_applyVolume(), _enqueueAf((_) => _setAf())]);
  }

  @override
  Future<void> setBitPerfect(bool enabled) async {
    _bitPerfect = enabled;
    _recomputePreamp();
    if (enabled) {
      await _enqueueAf((_) => _setAf());
      await setReplayGain(_lastRgMode, _lastRgGainDb);
      await _applyVolume();
    } else {
      await _applyVolume();
      await setReplayGain(_lastRgMode, _lastRgGainDb);
      await _enqueueAf((_) => _setAf());
    }
  }

  @override
  Future<void> setVolumeCeiling(double ceiling) {
    _volumeCeiling = clampVolumeCeiling(ceiling);
    return _applyVolume();
  }

  @override
  Future<List<AudioDeviceInfo>> listAudioDevices() async {
    final n = _native;
    if (n == null) return const [AudioDeviceInfo.systemDefault];
    try {
      final raw = await n.getProperty(
        'audio-device-list',
        waitForInitialization: false,
      );
      if (raw.trim().isEmpty) return const [AudioDeviceInfo.systemDefault];
      return AudioDeviceInfo.parseMpvDeviceList(jsonDecode(raw));
    } catch (_) {
      return const [AudioDeviceInfo.systemDefault];
    }
  }

  @override
  Future<void> setAudioDevice(String deviceId) async {
    final target = deviceId.trim().isEmpty ? 'auto' : deviceId.trim();
    _audioDeviceId = target;
    final n = _native;
    if (n == null) return;
    try {
      await n.setProperty('audio-device', target);
    } catch (_) {}
  }

  @override
  Future<bool> setExclusiveMode(bool enabled) async {
    _exclusiveMode = false;
    return false;
  }

  @override
  Future<void> setRoomAcoustics({
    required ParametricEqSettings roomPeq,
    required List<PeqBand> loudnessBands,
    required String activeRoomName,
    required bool adaptiveLoudnessActive,
    double spatialAmbience = 0.0,
  }) {
    _roomPeq = roomPeq;
    _loudnessBands = List<PeqBand>.from(loudnessBands);
    _roomProfileName = activeRoomName;
    _adaptiveLoudnessActive = adaptiveLoudnessActive;
    _spatialAmbience = spatialAmbience.clamp(0.0, 1.0);
    _recomputePreamp();
    final volFuture = _applyVolume();
    final afFuture = _enqueueAf((gen) async {
      if (gen != _afGen) return;
      await _setAf();
    });
    return Future.wait([volFuture, afFuture]);
  }

  @override
  Future<void> updateAdaptiveLoudness(List<PeqBand> loudnessBands) {
    final prev = _loudnessBands;
    _loudnessBands = List<PeqBand>.from(loudnessBands);
    _recomputePreamp();
    final volFuture = _applyVolume();
    final n = _native;
    if (n == null ||
        _bitPerfect ||
        _calibrationBypass ||
        !_adaptiveLoudnessActive) {
      return volFuture;
    }
    final afFuture = _enqueueAf((gen) async {
      if (gen != _afGen ||
          _bitPerfect ||
          _calibrationBypass ||
          !_adaptiveLoudnessActive) {
        return;
      }
      if (_afHasLoudness && prev.length == _loudnessBands.length) {
        for (var i = 0; i < _loudnessBands.length; i++) {
          if (gen != _afGen) return;
          if (prev[i].gainDb == _loudnessBands[i].gainDb) continue;
          await n.command([
            'af-command',
            loudnessBandLabel(i),
            'g',
            clampPeqGainDb(_loudnessBands[i].gainDb).toStringAsFixed(2),
          ]);
        }
      } else {
        await _setAf();
      }
    });
    return Future.wait([volFuture, afFuture]);
  }

  @override
  Future<void> setCalibrationBypass(bool bypass) async {
    if (_calibrationBypass == bypass) return;
    _calibrationBypass = bypass;
    _recomputePreamp();
    await _applyVolume();
    await _enqueueAf((_) => _setAf());
  }

  void _recomputePreamp() {
    if (_bitPerfect || _calibrationBypass) {
      _preampDb = 0.0;
      return;
    }
    var db = _useParametricEq ? _peq.effectivePreampDb : eqPreamp(_eq);
    db += computeCombinedRoomHeadroomDb(
      roomPeq: _roomPeq,
      loudnessBands: _loudnessBands,
      loudnessActive: _adaptiveLoudnessActive,
    );
    _preampDb = db.clamp(-24.0, 0.0);
  }

  @override
  Future<SignalPathInfo> readSignalPath({
    required String sourceLabel,
    required String codecFallback,
    required bool replayGainActive,
  }) async {
    final n = _native;
    Future<String> safeGet(String name) async {
      if (n == null) return '';
      try {
        return (await n.getProperty(name, waitForInitialization: false)).trim();
      } catch (_) {
        return '';
      }
    }

    final codecRaw = await safeGet('audio-codec-name');
    final codec = codecRaw.isNotEmpty ? codecRaw : codecFallback;
    final inRate = int.tryParse(await safeGet('audio-params/samplerate')) ?? 0;
    final inFmt = await safeGet('audio-params/format');
    final channels =
        int.tryParse(await safeGet('audio-params/channel-count')) ?? 0;
    final rawBitrate = double.tryParse(await safeGet('audio-bitrate')) ?? 0;
    final outRate =
        int.tryParse(await safeGet('audio-out-params/samplerate')) ?? 0;
    final outFmt = await safeGet('audio-out-params/format');
    final aoDriver = await safeGet('current-ao');
    final devRaw = await safeGet('audio-device');
    final deviceId = devRaw.isNotEmpty ? devRaw : _audioDeviceId;

    return SignalPathInfo(
      sourceLabel: sourceLabel,
      codec: codec,
      inputSampleRate: inRate,
      inputBitDepth: SignalPathInfo.bitDepthFromMpvFormat(inFmt),
      channels: channels,
      bitrateKbps: rawBitrate > 0 ? (rawBitrate / 1000).round() : 0,
      outputSampleRate: outRate,
      outputFormat: outFmt,
      aoDriver: aoDriver,
      deviceId: deviceId,
      exclusiveActive: _exclusiveMode,
      bitPerfectRequested: _bitPerfect,
      replayGainActive: !_bitPerfect && replayGainActive,
      eqActive: !_bitPerfect && !_calibrationBypass && !_useParametricEq && _eq.active,
      peqActive: !_bitPerfect && !_calibrationBypass && _useParametricEq && _peq.active,
      roomProfileName: _roomProfileName,
      roomCalibrationActive: !_bitPerfect && !_calibrationBypass && _roomPeq.active,
      adaptiveLoudnessActive: !_bitPerfect && !_calibrationBypass && _adaptiveLoudnessActive,
      volumeCeilingActive: _volumeCeiling < 0.999,
      volumePercent: (_effectiveVolumeSlider * 100).round(),
    );
  }

  /// Sets mpv's whole af: user EQ/PEQ chain, Room Acoustics PEQ (`@ypmroom*`),
  /// and Adaptive Loudness (`@ypmloud*`). Falls back to `equalizer`-only
  /// approximation if bundled ffmpeg lacks shelf/pass filters.
  Future<void> _setAf() async {
    final n = _native;
    if (n == null) return;
    final bypassAll = _bitPerfect || _calibrationBypass;
    String eq = '';
    String room = '';
    String loud = '';
    String spatial = '';
    if (!bypassAll) {
      if (_useParametricEq) {
        eq = buildMpvPeqFilterChain(
          _peq,
          supportedFilters: _supportedPeqFilters,
        );
      } else {
        eq = eqFilter(_eq);
      }
      if (_roomPeq.active) {
        room = buildMpvRoomFilterChain(
          _roomPeq,
          supportedFilters: _supportedPeqFilters,
        );
      }
      if (_adaptiveLoudnessActive && _loudnessBands.isNotEmpty) {
        loud = buildMpvLoudnessFilterChain(_loudnessBands, enabled: true);
      }
      if (_spatialAmbience >= 0.05) {
        spatial = buildMpvSpatialFilter(
          _spatialAmbience,
          supportedFilters: _supportedPeqFilters,
        );
      }
    }
    final full = [
      if (eq.isNotEmpty) eq,
      if (room.isNotEmpty) room,
      if (loud.isNotEmpty) loud,
      if (spatial.isNotEmpty) spatial,
    ].join(',');
    await n.setProperty('af', full);
    _afHasGraphicEq = !bypassAll && !_useParametricEq && eq.isNotEmpty;
    _afHasLoudness = !bypassAll && loud.isNotEmpty;

    final usesExtPeq = _useParametricEq && peqUsesExtendedFilters(_peq);
    final usesExtRoom = _roomPeq.active && peqUsesExtendedFilters(_roomPeq);
    final usesSpatial = spatial.isNotEmpty;
    if (!bypassAll && (usesExtPeq || usesExtRoom || usesSpatial)) {
      final usedExtended = <String>{
        if (usesExtPeq)
          for (final b in _peq.bands)
            if (b.isEffective && b.type != PeqFilterType.peaking) b.type.name,
        if (usesExtRoom)
          for (final b in _roomPeq.bands)
            if (b.isEffective && b.type != PeqFilterType.peaking) b.type.name,
        if (usesSpatial) 'extrastereo',
      };
      final unprobed = usedExtended.difference(_probedPeqFilterTypes);
      if (unprobed.isNotEmpty) {
        _probedPeqFilterTypes.addAll(unprobed);
        final applied = await n.getProperty('af', waitForInitialization: false);
        final missing = unprobed.any(
          (f) => applied.isEmpty || !applied.contains(f),
        );
        if (missing) {
          _supportedPeqFilters = Set.unmodifiable(
            Set<String>.from(_supportedPeqFilters)..removeAll(
              unprobed.where((f) => applied.isEmpty || !applied.contains(f)),
            ),
          );
          if (_useParametricEq) {
            eq = buildMpvPeqFilterChain(
              _peq,
              supportedFilters: _supportedPeqFilters,
            );
          }
          if (_roomPeq.active) {
            room = buildMpvRoomFilterChain(
              _roomPeq,
              supportedFilters: _supportedPeqFilters,
            );
          }
          spatial = _spatialAmbience >= 0.05
              ? buildMpvSpatialFilter(
                  _spatialAmbience,
                  supportedFilters: _supportedPeqFilters,
                )
              : '';
          final fallbackFull = [
            if (eq.isNotEmpty) eq,
            if (room.isNotEmpty) room,
            if (loud.isNotEmpty) loud,
            if (spatial.isNotEmpty) spatial,
          ].join(',');
          await n.setProperty('af', fallbackFull);
        }
      }
    }
  }

  // ───── Volume ─────
  // Output volume = slider × equalizer preamp × fade, all folded into mpv's volume.
  double _volume = 0, _preampDb = 0, _fade = 1;

  @override
  Future<void> play() {
    return _p.play();
  }

  @override
  Future<void> pause() => _p.pause();
  @override
  Future<void> seek(Duration d) => _p.seek(d);

  /// 0–1, slider position.
  @override
  Future<void> setVolume(double v) {
    _volume = v;
    return _applyVolume();
  }

  /// Fade factor (0–1, amplitude) for the sleep timer; doesn't change the saved volume.
  @override
  Future<void> setFade(double f) {
    _fade = f.clamp(0.0, 1.0);
    return _applyVolume();
  }

  double get _effectiveVolumeSlider {
    final v = _volume.isFinite ? _volume.clamp(0.0, 1.0).toDouble() : 0.0;
    return math.min(v, _volumeCeiling);
  }

  Future<void> _applyVolume() {
    // The visualizer taps mpv's output after its software volume; undo the
    // slider and preamp (not the sleep fade) so the bars don't follow volume.
    final eff = _effectiveVolumeSlider;
    return _p.setVolume(mpvVolume(eff, gainDb: _preampDb, fade: _fade));
  }

  /// Slider position → mpv volume (0–100).
  ///
  /// An exponential curve even in decibels (https://dr-lex.be/info-stuff/volumecontrols.html):
  /// amplitude = 10^(−[_rangeDb]·(1−p)/20), so every 10% of the slider changes loudness by the same amount;
  /// the bottom 10% goes linearly to 0, so all the way down is true silence.
  /// The range isn't the 60 dB the article recommends: system volume already lowers things a lot, and at 60 dB the lower half
  /// is all below −30 dB, sounding equally quiet and useless.
  /// mpv itself cubes volume/100 (audio_get_gain in player/audio.c),
  /// so take the cube root here to cancel it out.
  /// [gainDb] (≤ 0) and [fade] multiply the amplitude.
  static double mpvVolume(double p, {double gainDb = 0, double fade = 1}) {
    p = p.clamp(0.0, 1.0);
    double amp(double x) => math.pow(10, -_rangeDb * (1 - x) / 20).toDouble();
    var a = p < 0.1 ? p * 10 * amp(0.1) : amp(p);
    a *= math.pow(10, math.min(gainDb, 0) / 20) * fade.clamp(0.0, 1.0);
    return 100 * math.pow(a.clamp(0.0, 1.0), 1 / 3).toDouble();
  }

  /// Loudness range (dB) from the bottom to the top of the slider.
  static const _rangeDb = 40.0;

  @override
  Future<void> stop() {
    _currentKey = null;
    _queuedKey = null;
    return _p.stop();
  }

  @override
  Future<void> dispose() async {
    _currentKey = null;
    for (final s in _subs) {
      await s.cancel();
    }
    await _p.dispose();
  }
}

final class _MpvGuardToken implements Finalizable {}

@Native<Void Function(Pointer<Void>)>(
  symbol: 'ypm_mpv_detach_all',
  assetId: 'package:sonara/qjs',
)
external void _mpvDetachAll(Pointer<Void> buffer);
