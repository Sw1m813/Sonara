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

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:media_kit/media_kit.dart' as mk;
import 'package:path/path.dart' as p;
import 'package:ypm_extensions_core/music/local/local_entry.dart'
    show audioTypes;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../net/proxy.dart';
import 'eq.dart';
import 'live_spectrum.dart';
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
  AudioEngine() {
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
      // Network audio uses the system proxy (local files are unaffected).
      final proxy = systemProxy();
      if (proxy != null) n.setProperty('http-proxy', proxy.url);
      n.setProperty('prefetch-playlist', 'yes');
      // Lyrics are loaded by the app; stop mpv auto-loading sidecar .lrc files as subtitles.
      n.setProperty('sub-auto', 'no');
      n.onLoadHooks.add(_onLoad);
      // Before anything plays: mpv starts its audio unit on the first play
      if (LiveSpectrum.supported) {
        LiveSpectrum.instance.install();
        if (LiveSpectrum.instance.linuxFilter != null) _setAf();
      }
    }
  }

  mk.NativePlayer? get _native =>
      _p.platform is mk.NativePlayer ? _p.platform as mk.NativePlayer : null;

  /// Called once per process to load libmpv.
  static void init() {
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

  final mk.Player _p = mk.Player(
    configuration: const mk.PlayerConfiguration(title: 'Sonara'),
  );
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
  int _openGen = 0;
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
    final gen = ++_openGen;
    _currentKey = key;
    _queuedKey = null;
    if (LiveSpectrum.supported) LiveSpectrum.instance.reset(hold: true);
    await _p.open(
      _media(s, key: key, start: start, rg: rg, gainDb: gainDb),
      play: play,
    );
    if (LiveSpectrum.supported && gen == _openGen && play) {
      LiveSpectrum.instance.resume();
    }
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

  void _onPlaylist(mk.Playlist pl) {
    // The index is 0 after opening or dropping the finished track; it's 1 only when mpv moved on by itself
    if (pl.index <= 0 || pl.index >= pl.medias.length) return;
    final key = pl.medias[pl.index].extras?['key'];
    if (key is! String || key == _currentKey) return;
    _currentKey = key;
    if (_queuedKey == key) _queuedKey = null;
    onAdvanced?.call(key);
  }

  /// mpv waits for on_load and restores file-local-options at the end of each
  /// entry. Read its actual path, even if a playlist change is in flight.
  Future<void> _onLoad() async {
    final n = _native;
    if (n == null) return;
    if (Platform.isMacOS) {
      try {
        final options = await localBufferOptions(await n.getProperty('path'));
        for (final option in options.entries) {
          await n.setProperty(option.key, option.value);
        }
      } catch (_) {
        // A missing file or unavailable option must not skip ReplayGain.
      }
    }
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

  /// A short seekable packet cache suffices on the Mac's startup volume.
  /// Keep media_kit's larger defaults for streams, other mounts and playlists.
  @visibleForTesting
  static Future<Map<String, String>> localBufferOptions(String path) async {
    if (!Platform.isMacOS || !_localAudioPath(path)) return const {};
    try {
      final resolved = await File(path).resolveSymbolicLinks();
      if (!_localAudioPath(resolved) || !_onStartupVolume(resolved)) {
        return const {};
      }
    } on FileSystemException {
      return const {};
    }
    return const {
      'file-local-options/cache-on-disk': 'no',
      'file-local-options/cache-secs': '4',
      'file-local-options/demuxer-readahead-secs': '4',
      'file-local-options/demuxer-max-bytes': '4194304',
      'file-local-options/demuxer-max-back-bytes': '1048576',
    };
  }

  static bool _localAudioPath(String path) =>
      path.startsWith('/') &&
      !path.startsWith('//') &&
      !path.startsWith('/Volumes/') &&
      !path.startsWith('/Network/') &&
      !path.startsWith('/net/') &&
      audioTypes.containsKey(p.extension(path).toLowerCase());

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

  /// Filters confirmed supported by the bundled ffmpeg inside libmpv.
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

  /// Single-writer queue preventing concurrent `af` / `af-command` mutations.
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
      // Remove boost filters and ReplayGain before raising preamp back to 0 dB.
      await _enqueueAf((_) => _setAf());
      await setReplayGain(_lastRgMode, _lastRgGainDb);
      await _applyVolume();
    } else {
      // Lower preamp first before re-introducing boost filters.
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
    final n = _native;
    if (n == null || (!Platform.isWindows && !Platform.isMacOS)) {
      _exclusiveMode = false;
      return false;
    }
    if (!enabled) {
      _exclusiveMode = false;
      try {
        await n.setProperty('audio-exclusive', 'no');
      } catch (_) {}
      return false;
    }
    try {
      await n.setProperty('audio-exclusive', 'yes');
      final confirmed = (await n.getProperty(
        'audio-exclusive',
        waitForInitialization: false,
      )).trim().toLowerCase();
      if (confirmed == 'yes' || confirmed == 'true') {
        _exclusiveMode = true;
        return true;
      }
    } catch (_) {}
    _exclusiveMode = false;
    try {
      await n.setProperty('audio-exclusive', 'no');
    } catch (_) {}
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
    String prop(String name) => '';
    Future<String> safeGet(String name) async {
      if (n == null) return prop(name);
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
  /// Adaptive Loudness (`@ypmloud*`), then on Linux the visualizer's band meter.
  /// Automatically falls back to `equalizer`-only approximation if bundled ffmpeg
  /// rejects shelf/pass filters, preventing broken audio chains.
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
    final viz = (_bitPerfect || !Platform.isLinux)
        ? null
        : LiveSpectrum.instance.linuxFilter;
    final full = [
      if (eq.isNotEmpty) eq,
      if (room.isNotEmpty) room,
      if (loud.isNotEmpty) loud,
      if (spatial.isNotEmpty) spatial,
      ?viz,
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
            ?viz,
          ].join(',');
          await n.setProperty('af', fallbackFull);
        }
      }
    }

    if (viz != null) {
      if ((await n.getProperty('af')).contains(vizLabel)) {
        LiveSpectrum.instance.attachFilter(n.getProperty);
      } else {
        LiveSpectrum.instance.attachFilter(null);
        final noViz = [
          if (eq.isNotEmpty) eq,
          if (room.isNotEmpty) room,
          if (loud.isNotEmpty) loud,
          if (spatial.isNotEmpty) spatial,
        ].join(',');
        await n.setProperty('af', noViz);
      }
    }
  }

  // ───── Volume ─────
  // Output volume = slider × equalizer preamp × fade, all folded into mpv's volume.
  double _volume = 0, _preampDb = 0, _fade = 1;

  @override
  Future<void> play() {
    if (LiveSpectrum.supported) LiveSpectrum.instance.resume();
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
    if (LiveSpectrum.supported) {
      final amp = math.pow(mpvVolume(eff, gainDb: _preampDb) / 100, 3);
      LiveSpectrum.instance.gain = amp > 1e-3 ? 1 / amp : 0;
    }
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
    _openGen++;
    _currentKey = null;
    _queuedKey = null;
    if (LiveSpectrum.supported) LiveSpectrum.instance.reset(hold: true);
    return _p.stop();
  }

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await _p.dispose();
  }
}

final class _MpvGuardToken implements Finalizable {}

// Darwin's getattrlist returns the device and vnode type without opening the
// audio file. Comparing with /private (the startup Data volume) also excludes
// network and removable disks mounted outside /Volumes.
final _getAttrList = DynamicLibrary.process()
    .lookupFunction<
      Int32 Function(
        Pointer<Utf8>,
        Pointer<Uint32>,
        Pointer<Uint32>,
        Size,
        Uint32,
      ),
      int Function(Pointer<Utf8>, Pointer<Uint32>, Pointer<Uint32>, int, int)
    >('getattrlist');

bool _onStartupVolume(String path) => using((arena) {
  // <sys/attr.h>: struct attrlist, zero-initialized by Arena.
  final request = arena<Uint32>(6);
  request.cast<Uint16>().value = 5; // ATTR_BIT_MAP_COUNT
  request[1] = 0x02 | 0x08; // ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE
  final result = arena<Uint32>(3); // length, dev_t, enum vtype
  int? device(String name, int type) {
    final file = name.toNativeUtf8(allocator: arena);
    final status = _getAttrList(file, request, result, 12, 0);
    return status == 0 && result[0] == 12 && result[2] == type
        ? result[1]
        : null;
  }

  final disk = device('/private', 2); // VDIR
  return disk != null && device(path, 1) == disk; // VREG
});

@Native<Void Function(Pointer<Void>)>(
  symbol: 'ypm_mpv_detach_all',
  assetId: 'package:sonara/qjs',
)
external void _mpvDetachAll(Pointer<Void> buffer);
