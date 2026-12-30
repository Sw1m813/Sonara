// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

/// Describes an audio output device reported by libmpv or the platform.
class AudioDeviceInfo {
  const AudioDeviceInfo({
    required this.id,
    required this.description,
    this.isDefault = false,
  });

  final String id;
  final String description;
  final bool isDefault;

  static const AudioDeviceInfo systemDefault = AudioDeviceInfo(
    id: 'auto',
    description: 'System Default',
    isDefault: true,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'description': description,
    'isDefault': isDefault,
  };

  factory AudioDeviceInfo.fromJson(Object? json) {
    if (json is! Map) return systemDefault;
    final id = (json['id'] ?? json['name'] ?? 'auto').toString().trim();
    final desc = (json['description'] ?? id).toString().trim();
    return AudioDeviceInfo(
      id: id.isEmpty ? 'auto' : id,
      description: desc.isEmpty ? (id.isEmpty ? 'System Default' : id) : desc,
      isDefault: json['isDefault'] == true || id == 'auto' || id.isEmpty,
    );
  }

  /// Parses libmpv's `audio-device-list` JSON list into [AudioDeviceInfo] entries.
  static List<AudioDeviceInfo> parseMpvDeviceList(Object? raw) {
    final result = <AudioDeviceInfo>[];
    final seen = <String>{};
    if (raw is List) {
      for (final item in raw) {
        if (item is! Map) continue;
        final id = (item['name'] ?? item['id'] ?? '').toString().trim();
        if (id.isEmpty || !seen.add(id)) continue;
        final desc = (item['description'] ?? id).toString().trim();
        result.add(
          AudioDeviceInfo(
            id: id,
            description: desc.isEmpty ? id : desc,
            isDefault: id == 'auto',
          ),
        );
      }
    }
    if (!seen.contains('auto')) {
      result.insert(0, systemDefault);
    }
    return result;
  }

  @override
  bool operator ==(Object other) =>
      other is AudioDeviceInfo &&
      other.id == id &&
      other.description == description &&
      other.isDefault == isDefault;

  @override
  int get hashCode => Object.hash(id, description, isDefault);
}

/// Supported parametric EQ filter types.
enum PeqFilterType { peaking, lowshelf, highshelf, lowpass, highpass }

double clampPeqFreq(double hz) {
  if (!hz.isFinite) return 1000.0;
  return hz.clamp(20.0, 20000.0).toDouble();
}

double clampPeqGainDb(double db) {
  if (!db.isFinite) return 0.0;
  return db.clamp(-24.0, 24.0).toDouble();
}

double clampPeqQ(double q) {
  if (!q.isFinite) return 1.41;
  return q.clamp(0.1, 20.0).toDouble();
}

double clampVolumeCeiling(double ceiling) {
  if (!ceiling.isFinite) return 1.0;
  return ceiling.clamp(0.1, 1.0).toDouble();
}

/// Single band of a parametric equalizer.
class PeqBand {
  const PeqBand({
    this.enabled = true,
    this.type = PeqFilterType.peaking,
    required this.freqHz,
    this.gainDb = 0.0,
    this.q = 1.41,
  });

  final bool enabled;
  final PeqFilterType type;
  final double freqHz;
  final double gainDb;
  final double q;

  bool get isEffective {
    if (!enabled) return false;
    return switch (type) {
      PeqFilterType.lowpass || PeqFilterType.highpass => true,
      _ => gainDb.abs() >= 0.05,
    };
  }

  PeqBand copyWith({
    bool? enabled,
    PeqFilterType? type,
    double? freqHz,
    double? gainDb,
    double? q,
  }) => PeqBand(
    enabled: enabled ?? this.enabled,
    type: type ?? this.type,
    freqHz: clampPeqFreq(freqHz ?? this.freqHz),
    gainDb: clampPeqGainDb(gainDb ?? this.gainDb),
    q: clampPeqQ(q ?? this.q),
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'type': type.name,
    'freqHz': clampPeqFreq(freqHz),
    'gainDb': clampPeqGainDb(gainDb),
    'q': clampPeqQ(q),
  };

  factory PeqBand.fromJson(Object? json) {
    if (json is! Map) {
      return const PeqBand(freqHz: 1000.0);
    }
    final typeName = json['type']?.toString() ?? 'peaking';
    final type = PeqFilterType.values.firstWhere(
      (t) => t.name == typeName,
      orElse: () => PeqFilterType.peaking,
    );
    final freq = (json['freqHz'] is num)
        ? (json['freqHz'] as num).toDouble()
        : 1000.0;
    final gain = (json['gainDb'] is num)
        ? (json['gainDb'] as num).toDouble()
        : 0.0;
    final qVal = (json['q'] is num) ? (json['q'] as num).toDouble() : 1.41;
    return PeqBand(
      enabled: json['enabled'] != false,
      type: type,
      freqHz: clampPeqFreq(freq),
      gainDb: clampPeqGainDb(gain),
      q: clampPeqQ(qVal),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PeqBand &&
      other.enabled == enabled &&
      other.type == type &&
      other.freqHz == freqHz &&
      other.gainDb == gainDb &&
      other.q == q;

  @override
  int get hashCode => Object.hash(enabled, type, freqHz, gainDb, q);
}

/// Complete parametric EQ configuration including AutoEQ preamp & clipping protection.
class ParametricEqSettings {
  const ParametricEqSettings({
    this.enabled = false,
    this.preampDb = 0.0,
    this.autoPreamp = true,
    this.clipProtection = true,
    this.profileName = '',
    this.bands = defaultBands,
  });

  static const List<PeqBand> defaultBands = [
    PeqBand(type: PeqFilterType.lowshelf, freqHz: 105, gainDb: 0, q: 0.71),
    PeqBand(type: PeqFilterType.peaking, freqHz: 250, gainDb: 0, q: 1.0),
    PeqBand(type: PeqFilterType.peaking, freqHz: 1000, gainDb: 0, q: 1.41),
    PeqBand(type: PeqFilterType.peaking, freqHz: 4000, gainDb: 0, q: 1.41),
    PeqBand(type: PeqFilterType.highshelf, freqHz: 10000, gainDb: 0, q: 0.71),
  ];

  final bool enabled;
  final double preampDb;
  final bool autoPreamp;
  final bool clipProtection;
  final String profileName;
  final List<PeqBand> bands;

  /// True when PEQ is enabled and at least one band actually modifies the signal.
  bool get active => enabled && bands.any((b) => b.isEffective);

  /// Computes the negative attenuation (dB <= 0) needed to prevent digital clipping.
  double get effectivePreampDb {
    if (!active) return 0.0;
    var preamp = clampPeqGainDb(preampDb);
    if (autoPreamp || clipProtection) {
      var maxBoost = 0.0;
      for (final b in bands) {
        if (!b.enabled) continue;
        if (b.type == PeqFilterType.lowpass ||
            b.type == PeqFilterType.highpass) {
          continue;
        }
        if (b.gainDb > maxBoost) maxBoost = b.gainDb;
      }
      if (autoPreamp && maxBoost > 0 && preamp > -maxBoost) {
        preamp = -maxBoost;
      }
      if (clipProtection && maxBoost + preamp > 0) {
        preamp = -maxBoost;
      }
    }
    if (!preamp.isFinite) return 0.0;
    return math.min(preamp, 0.0);
  }

  /// Rough peak positive gain across enabled bands (used for clip-warning display).
  double get peakBoostDb {
    var peak = 0.0;
    for (final b in bands) {
      if (!b.enabled) continue;
      if (b.type == PeqFilterType.lowpass || b.type == PeqFilterType.highpass) {
        continue;
      }
      if (b.gainDb > peak) peak = b.gainDb;
    }
    return peak;
  }

  ParametricEqSettings copyWith({
    bool? enabled,
    double? preampDb,
    bool? autoPreamp,
    bool? clipProtection,
    String? profileName,
    List<PeqBand>? bands,
  }) => ParametricEqSettings(
    enabled: enabled ?? this.enabled,
    preampDb: clampPeqGainDb(preampDb ?? this.preampDb),
    autoPreamp: autoPreamp ?? this.autoPreamp,
    clipProtection: clipProtection ?? this.clipProtection,
    profileName: profileName ?? this.profileName,
    bands: bands != null ? List.unmodifiable(bands) : this.bands,
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'preampDb': clampPeqGainDb(preampDb),
    'autoPreamp': autoPreamp,
    'clipProtection': clipProtection,
    'profileName': profileName,
    'bands': [for (final b in bands) b.toJson()],
  };

  factory ParametricEqSettings.fromJson(Object? json) {
    if (json is! Map) return const ParametricEqSettings();
    final rawBands = json['bands'];
    final parsedBands = rawBands is List && rawBands.isNotEmpty
        ? [for (final b in rawBands.take(32)) PeqBand.fromJson(b)]
        : defaultBands;
    final preamp = json['preampDb'] is num
        ? (json['preampDb'] as num).toDouble()
        : 0.0;
    return ParametricEqSettings(
      enabled: json['enabled'] == true,
      preampDb: clampPeqGainDb(preamp),
      autoPreamp: json['autoPreamp'] != false,
      clipProtection: json['clipProtection'] != false,
      profileName: json['profileName']?.toString() ?? '',
      bands: List.unmodifiable(parsedBands),
    );
  }
}

/// Result of parsing an AutoEQ / EqualizerAPO text preset.
class AutoEqParseResult {
  const AutoEqParseResult({
    required this.settings,
    required this.importedBands,
    required this.skippedLines,
    this.error,
  });

  final ParametricEqSettings? settings;
  final int importedBands;
  final int skippedLines;
  final String? error;

  bool get ok => settings != null && error == null;
}

/// Parser for standard AutoEQ / EqualizerAPO ParametricEQ.txt profiles.
class AutoEqParser {
  static final RegExp _preampRe = RegExp(
    r'^\s*Preamp\s*:\s*([+-]?\d+(?:\.\d+)?)\s*dB',
    caseSensitive: false,
  );
  static final RegExp _filterRe = RegExp(
    r'^\s*Filter\s+\d+\s*:\s*(ON|OFF)\s+([A-Z]+)\s+Fc\s+(\d+(?:\.\d+)?)\s*Hz(?:\s+Gain\s+([+-]?\d+(?:\.\d+)?)\s*dB)?(?:\s+Q\s+(\d+(?:\.\d+)?))?',
    caseSensitive: false,
  );

  static AutoEqParseResult parse(String text, {String profileName = 'AutoEQ'}) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return const AutoEqParseResult(
        settings: null,
        importedBands: 0,
        skippedLines: 0,
        error: 'Empty AutoEQ profile text',
      );
    }

    double preampDb = 0.0;
    final bands = <PeqBand>[];
    var skipped = 0;

    for (final rawLine in trimmed.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) {
        continue;
      }
      final pm = _preampRe.firstMatch(line);
      if (pm != null) {
        final v = double.tryParse(pm.group(1)!);
        if (v != null && v.isFinite) {
          preampDb = clampPeqGainDb(v);
        }
        continue;
      }
      final fm = _filterRe.firstMatch(line);
      if (fm == null) {
        skipped++;
        continue;
      }
      final on = fm.group(1)!.toUpperCase() == 'ON';
      final code = fm.group(2)!.toUpperCase();
      final freq = double.tryParse(fm.group(3)!);
      final gain = fm.group(4) != null ? double.tryParse(fm.group(4)!) : 0.0;
      final q = fm.group(5) != null ? double.tryParse(fm.group(5)!) : null;
      if (freq == null || !freq.isFinite) {
        skipped++;
        continue;
      }
      final type = switch (code) {
        'PK' || 'PEAKING' => PeqFilterType.peaking,
        'LS' || 'LSC' || 'LOWSHELF' => PeqFilterType.lowshelf,
        'HS' || 'HSC' || 'HIGHSHELF' => PeqFilterType.highshelf,
        'LP' || 'LPQ' || 'LOWPASS' => PeqFilterType.lowpass,
        'HP' || 'HPQ' || 'HIGHPASS' => PeqFilterType.highpass,
        _ => null,
      };
      if (type == null) {
        skipped++;
        continue;
      }
      final defaultQ =
          (type == PeqFilterType.lowshelf ||
              type == PeqFilterType.highshelf ||
              type == PeqFilterType.lowpass ||
              type == PeqFilterType.highpass)
          ? 0.71
          : 1.41;
      bands.add(
        PeqBand(
          enabled: on,
          type: type,
          freqHz: clampPeqFreq(freq),
          gainDb: clampPeqGainDb(gain ?? 0.0),
          q: clampPeqQ(q ?? defaultQ),
        ),
      );
      if (bands.length >= 32) break;
    }

    if (bands.isEmpty) {
      return AutoEqParseResult(
        settings: null,
        importedBands: 0,
        skippedLines: skipped,
        error: 'No valid AutoEQ filter lines found',
      );
    }

    return AutoEqParseResult(
      settings: ParametricEqSettings(
        enabled: true,
        preampDb: preampDb,
        autoPreamp: preampDb == 0.0,
        clipProtection: true,
        profileName: profileName.trim().isEmpty ? 'AutoEQ' : profileName.trim(),
        bands: List.unmodifiable(bands),
      ),
      importedBands: bands.length,
      skippedLines: skipped,
    );
  }
}

/// Label of parametric EQ band [i] for libmpv `af-command`.
String peqLabel(int i) => 'ypmpeq$i';

/// Builds an mpv `af` filter chain for [s].
///
/// Bundled trimmed ffmpeg builds on Windows/macOS may only include `equalizer`.
/// Pass the detected [supportedFilters] set so shelf/pass filters fall back to
/// safe `lavfi-equalizer` approximations instead of causing mpv to drop the
/// entire `af` chain.
String buildMpvPeqFilterChain(
  ParametricEqSettings s, {
  Set<String> supportedFilters = const {
    'equalizer',
    'lowshelf',
    'highshelf',
    'lowpass',
    'highpass',
  },
  String labelPrefix = 'ypmpeq',
}) {
  if (!s.active) return '';
  final parts = <String>[];
  for (var i = 0; i < s.bands.length; i++) {
    final b = s.bands[i];
    if (!b.isEffective) continue;
    final label = '$labelPrefix$i';
    final f = clampPeqFreq(b.freqHz).toStringAsFixed(1);
    final q = clampPeqQ(b.q).toStringAsFixed(3);
    final g = clampPeqGainDb(b.gainDb).toStringAsFixed(2);
    switch (b.type) {
      case PeqFilterType.peaking:
        parts.add('@$label:lavfi-equalizer=f=$f:t=q:w=$q:g=$g');
      case PeqFilterType.lowshelf:
        if (supportedFilters.contains('lowshelf')) {
          parts.add('@$label:lavfi-lowshelf=f=$f:t=q:w=$q:g=$g');
        } else {
          final safeQ = math.min(clampPeqQ(b.q), 0.7).toStringAsFixed(3);
          parts.add('@$label:lavfi-equalizer=f=$f:t=q:w=$safeQ:g=$g');
        }
      case PeqFilterType.highshelf:
        if (supportedFilters.contains('highshelf')) {
          parts.add('@$label:lavfi-highshelf=f=$f:t=q:w=$q:g=$g');
        } else {
          final safeQ = math.min(clampPeqQ(b.q), 0.7).toStringAsFixed(3);
          parts.add('@$label:lavfi-equalizer=f=$f:t=q:w=$safeQ:g=$g');
        }
      case PeqFilterType.lowpass:
        if (supportedFilters.contains('lowpass')) {
          parts.add('@$label:lavfi-lowpass=f=$f:t=q:w=$q');
        } else {
          final rollF = clampPeqFreq(b.freqHz * 1.6).toStringAsFixed(1);
          parts.add('@$label:lavfi-equalizer=f=$rollF:t=o:w=1.5:g=-12.00');
        }
      case PeqFilterType.highpass:
        if (supportedFilters.contains('highpass')) {
          parts.add('@$label:lavfi-highpass=f=$f:t=q:w=$q');
        } else {
          final rollF = clampPeqFreq(b.freqHz * 0.6).toStringAsFixed(1);
          parts.add('@$label:lavfi-equalizer=f=$rollF:t=o:w=1.5:g=-12.00');
        }
    }
  }
  return parts.join(',');
}

/// Returns true if a PEQ chain uses any filter beyond `equalizer`.
bool peqUsesExtendedFilters(ParametricEqSettings s) {
  if (!s.active) return false;
  return s.bands.any((b) => b.isEffective && b.type != PeqFilterType.peaking);
}

/// Per-output-device persisted audio profile (EQ, exclusive mode, Bit-Perfect, volume cap).
class DeviceAudioProfile {
  const DeviceAudioProfile({
    required this.deviceId,
    this.exclusive = false,
    this.bitPerfect = false,
    this.maxVolume = 1.0,
    this.useParametricEq = false,
    this.graphicEqJson,
    this.parametricEq = const ParametricEqSettings(),
  });

  final String deviceId;
  final bool exclusive;
  final bool bitPerfect;
  final double maxVolume;
  final bool useParametricEq;
  final Map<String, Object?>? graphicEqJson;
  final ParametricEqSettings parametricEq;

  DeviceAudioProfile copyWith({
    String? deviceId,
    bool? exclusive,
    bool? bitPerfect,
    double? maxVolume,
    bool? useParametricEq,
    Map<String, Object?>? graphicEqJson,
    bool clearGraphicEq = false,
    ParametricEqSettings? parametricEq,
  }) => DeviceAudioProfile(
    deviceId: deviceId ?? this.deviceId,
    exclusive: exclusive ?? this.exclusive,
    bitPerfect: bitPerfect ?? this.bitPerfect,
    maxVolume: clampVolumeCeiling(maxVolume ?? this.maxVolume),
    useParametricEq: useParametricEq ?? this.useParametricEq,
    graphicEqJson: clearGraphicEq
        ? null
        : (graphicEqJson ?? this.graphicEqJson),
    parametricEq: parametricEq ?? this.parametricEq,
  );

  Map<String, Object?> toJson() => {
    'deviceId': deviceId,
    'exclusive': exclusive,
    'bitPerfect': bitPerfect,
    'maxVolume': clampVolumeCeiling(maxVolume),
    'useParametricEq': useParametricEq,
    if (graphicEqJson != null) 'graphicEq': graphicEqJson,
    'parametricEq': parametricEq.toJson(),
  };

  factory DeviceAudioProfile.fromJson(
    Object? json, {
    String fallbackId = 'auto',
  }) {
    if (json is! Map) {
      return DeviceAudioProfile(deviceId: fallbackId);
    }
    final id = (json['deviceId']?.toString().trim() ?? '');
    final gEq = json['graphicEq'];
    final maxVol = json['maxVolume'] is num
        ? (json['maxVolume'] as num).toDouble()
        : 1.0;
    return DeviceAudioProfile(
      deviceId: id.isEmpty ? fallbackId : id,
      exclusive: json['exclusive'] == true,
      bitPerfect: json['bitPerfect'] == true,
      maxVolume: clampVolumeCeiling(maxVol),
      useParametricEq: json['useParametricEq'] == true,
      graphicEqJson: gEq is Map
          ? {for (final e in gEq.entries) e.key.toString(): e.value}
          : null,
      parametricEq: ParametricEqSettings.fromJson(json['parametricEq']),
    );
  }
}

/// Manages a map of [DeviceAudioProfile] keyed by output device id.
class AudioProfileStore {
  AudioProfileStore({Map<String, DeviceAudioProfile>? initial})
    : _profiles = Map<String, DeviceAudioProfile>.from(initial ?? const {});

  final Map<String, DeviceAudioProfile> _profiles;

  Map<String, DeviceAudioProfile> get all => Map.unmodifiable(_profiles);

  DeviceAudioProfile forDevice(String deviceId) {
    final key = deviceId.trim().isEmpty ? 'auto' : deviceId.trim();
    return _profiles[key] ?? DeviceAudioProfile(deviceId: key);
  }

  void put(DeviceAudioProfile profile) {
    final key = profile.deviceId.trim().isEmpty
        ? 'auto'
        : profile.deviceId.trim();
    _profiles[key] = profile.copyWith(deviceId: key);
  }

  Map<String, Object?> toJson() => {
    for (final e in _profiles.entries) e.key: e.value.toJson(),
  };

  factory AudioProfileStore.fromJson(Object? json) {
    if (json is! Map) return AudioProfileStore();
    final map = <String, DeviceAudioProfile>{};
    for (final e in json.entries) {
      final k = e.key.toString().trim();
      if (k.isEmpty) continue;
      map[k] = DeviceAudioProfile.fromJson(e.value, fallbackId: k);
    }
    return AudioProfileStore(initial: map);
  }
}

/// Stage state inside a transparent [SignalPathInfo] readout.
enum SignalPathStageKind { source, decode, dsp, resample, output }

enum SignalPathQuality { bitPerfect, lossless, enhanced, standard }

class SignalPathStage {
  const SignalPathStage({
    required this.kind,
    required this.detail,
    required this.quality,
  });

  final SignalPathStageKind kind;
  final String detail;
  final SignalPathQuality quality;
}

/// Real-time audio signal chain snapshot collected from libmpv and app state.
class SignalPathInfo {
  const SignalPathInfo({
    this.sourceLabel = '',
    this.codec = '',
    this.inputSampleRate = 0,
    this.inputBitDepth = 0,
    this.channels = 0,
    this.bitrateKbps = 0,
    this.outputSampleRate = 0,
    this.outputFormat = '',
    this.aoDriver = '',
    this.deviceId = 'auto',
    this.exclusiveActive = false,
    this.bitPerfectRequested = false,
    this.replayGainActive = false,
    this.eqActive = false,
    this.peqActive = false,
    this.roomProfileName = '',
    this.roomCalibrationActive = false,
    this.adaptiveLoudnessActive = false,
    this.volumeCeilingActive = false,
    this.volumePercent = 100,
  });

  final String sourceLabel;
  final String codec;
  final int inputSampleRate;
  final int inputBitDepth;
  final int channels;
  final int bitrateKbps;
  final int outputSampleRate;
  final String outputFormat;
  final String aoDriver;
  final String deviceId;
  final bool exclusiveActive;
  final bool bitPerfectRequested;
  final bool replayGainActive;
  final bool eqActive;
  final bool peqActive;
  final String roomProfileName;
  final bool roomCalibrationActive;
  final bool adaptiveLoudnessActive;
  final bool volumeCeilingActive;
  final int volumePercent;

  bool get hasVerifiedSampleRates =>
      inputSampleRate > 0 && outputSampleRate > 0;

  bool get isResampled =>
      hasVerifiedSampleRates && inputSampleRate != outputSampleRate;

  bool get isBitPerfect =>
      bitPerfectRequested &&
      exclusiveActive &&
      hasVerifiedSampleRates &&
      !isResampled &&
      volumePercent == 100 &&
      !replayGainActive &&
      !eqActive &&
      !peqActive &&
      !roomCalibrationActive &&
      !adaptiveLoudnessActive;

  bool get isLosslessCodec {
    final c = codec.toLowerCase();
    return c.contains('flac') ||
        c.contains('alac') ||
        c.contains('wav') ||
        c.contains('pcm') ||
        c.contains('aiff') ||
        c.contains('dsd') ||
        c.contains('ape') ||
        c.contains('wv');
  }

  SignalPathQuality get overallQuality {
    if (isBitPerfect) return SignalPathQuality.bitPerfect;
    if (isLosslessCodec && !isResampled) return SignalPathQuality.lossless;
    if (eqActive ||
        peqActive ||
        roomCalibrationActive ||
        adaptiveLoudnessActive ||
        replayGainActive) {
      return SignalPathQuality.enhanced;
    }
    return SignalPathQuality.standard;
  }

  /// Derives bit depth from an mpv sample format string such as `s24`, `s16`, `floatp`.
  static int bitDepthFromMpvFormat(String fmt) {
    final f = fmt.toLowerCase().trim();
    if (f.startsWith('s16') || f.startsWith('u16')) return 16;
    if (f.startsWith('s24') || f.startsWith('u24')) return 24;
    if (f.startsWith('s32') ||
        f.startsWith('u32') ||
        f.startsWith('flt') ||
        f.startsWith('float')) {
      return 32;
    }
    if (f.startsWith('dbl') || f.startsWith('double')) return 64;
    if (f.startsWith('u8') || f.startsWith('s8')) return 8;
    return 0;
  }

  String get formatBadge {
    if (inputSampleRate <= 0 && codec.isEmpty) return '';
    final khz = inputSampleRate > 0
        ? '${(inputSampleRate / 1000).toStringAsFixed(inputSampleRate % 1000 == 0 ? 0 : 1)}kHz'
        : '';
    final bits = inputBitDepth > 0 ? '${inputBitDepth}bit' : '';
    final parts = <String>[
      if (codec.isNotEmpty) codec.toUpperCase(),
      if (bits.isNotEmpty && khz.isNotEmpty)
        '$bits/$khz'
      else if (khz.isNotEmpty)
        khz
      else if (bits.isNotEmpty)
        bits,
    ];
    return parts.join(' ');
  }

  List<SignalPathStage> buildStages() {
    final srcText = [
      if (sourceLabel.isNotEmpty) sourceLabel,
      if (bitrateKbps > 0) '${bitrateKbps} kbps',
    ].join(' · ');

    final decodeParts = <String>[
      if (codec.isNotEmpty) codec.toUpperCase(),
      if (inputSampleRate > 0)
        '${(inputSampleRate / 1000).toStringAsFixed(inputSampleRate % 1000 == 0 ? 0 : 1)} kHz',
      if (inputBitDepth > 0) '$inputBitDepth-bit',
      if (channels > 0) '${channels}ch',
    ];

    final dspParts = <String>[
      if (peqActive) 'PEQ',
      if (eqActive && !peqActive) '10-Band EQ',
      if (roomCalibrationActive)
        roomProfileName.isNotEmpty
            ? 'Room Acoustics ($roomProfileName)'
            : 'Room Acoustics',
      if (adaptiveLoudnessActive) 'Adaptive Loudness',
      if (replayGainActive) 'ReplayGain',
      if (volumeCeilingActive) 'Volume Cap',
    ];
    final dspDetail = dspParts.isEmpty ? 'Bypass' : dspParts.join(' + ');

    final resampleDetail = inputSampleRate > 0 && outputSampleRate > 0
        ? (isResampled
              ? '${(inputSampleRate / 1000).toStringAsFixed(1)} → ${(outputSampleRate / 1000).toStringAsFixed(1)} kHz'
              : 'Match (${(outputSampleRate / 1000).toStringAsFixed(outputSampleRate % 1000 == 0 ? 0 : 1)} kHz)')
        : '—';

    final outParts = <String>[
      if (aoDriver.isNotEmpty) aoDriver.toUpperCase(),
      exclusiveActive ? 'Exclusive' : 'Shared',
      if (outputFormat.isNotEmpty) outputFormat,
    ];

    return [
      SignalPathStage(
        kind: SignalPathStageKind.source,
        detail: srcText.isEmpty ? '—' : srcText,
        quality: isLosslessCodec
            ? SignalPathQuality.lossless
            : SignalPathQuality.standard,
      ),
      SignalPathStage(
        kind: SignalPathStageKind.decode,
        detail: decodeParts.isEmpty ? '—' : decodeParts.join(' · '),
        quality: isLosslessCodec
            ? SignalPathQuality.lossless
            : SignalPathQuality.standard,
      ),
      SignalPathStage(
        kind: SignalPathStageKind.dsp,
        detail: dspDetail,
        quality: dspParts.isEmpty
            ? SignalPathQuality.bitPerfect
            : SignalPathQuality.enhanced,
      ),
      SignalPathStage(
        kind: SignalPathStageKind.resample,
        detail: resampleDetail,
        quality: !hasVerifiedSampleRates || isResampled
            ? SignalPathQuality.standard
            : SignalPathQuality.bitPerfect,
      ),
      SignalPathStage(
        kind: SignalPathStageKind.output,
        detail: outParts.join(' · '),
        quality: isBitPerfect
            ? SignalPathQuality.bitPerfect
            : (exclusiveActive
                  ? SignalPathQuality.lossless
                  : SignalPathQuality.standard),
      ),
    ];
  }
}
