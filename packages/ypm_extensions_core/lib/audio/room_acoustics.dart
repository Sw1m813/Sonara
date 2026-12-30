// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'pro_audio.dart';

/// Subjective listening curve stacked on top of the neutral Room House Curve.
enum RoomTonePreference {
  natural,
  vocal,
  cinema,
  night;

  static RoomTonePreference fromWire(Object? raw) {
    final s = raw?.toString().trim().toLowerCase() ?? '';
    for (final v in values) {
      if (v.name == s) return v;
    }
    return RoomTonePreference.natural;
  }
}

/// Speaker placement preset used both as a zero-mic fallback and to guide
/// room acoustics calibration bounds.
enum SpeakerPlacement {
  unknown,
  freeStanding,
  nearWall,
  corner,
  tvBuiltIn;

  static SpeakerPlacement fromWire(Object? raw) {
    final s = raw?.toString().trim().toLowerCase() ?? '';
    for (final v in values) {
      if (v.name.toLowerCase() == s) return v;
    }
    return SpeakerPlacement.unknown;
  }
}

/// Log-spaced frequency grid (20 Hz -> 20 kHz) used for curve previews & DSP.
List<double> roomLogFrequencyGrid({
  int points = 64,
  double minHz = 20.0,
  double maxHz = 20000.0,
}) {
  final n = points.clamp(8, 256);
  final lo = math.log(minHz);
  final hi = math.log(maxHz);
  return List<double>.generate(
    n,
    (i) => math.exp(lo + (hi - lo) * (i / (n - 1))),
    growable: false,
  );
}

/// Diagnostic metadata recorded when a room profile is calibrated.
class RoomCalibrationMetadata {
  const RoomCalibrationMetadata({
    required this.calibratedAt,
    required this.captureSource,
    required this.isLosslessRaw,
    required this.sampleRateHz,
    required this.bitDepth,
    required this.measuredSnrDb,
    required this.detectedRolloffHz,
    this.agcDriftDetected = false,
    this.measurementPoints = 1,
    this.coherenceScore = 0.0,
    this.measuredCurveDb = const [],
    this.predictedCurveDb = const [],
    this.warnings = const [],
  });

  final DateTime calibratedAt;

  /// `'local_mic' | 'music_sensing' | 'ambient_music' | 'connect_phone' | 'wizard_preset'`
  final String captureSource;
  final bool isLosslessRaw;
  final int sampleRateHz;
  final int bitDepth;
  final double measuredSnrDb;
  final double detectedRolloffHz;
  final bool agcDriftDetected;
  final int measurementPoints;

  /// Dual-channel music sensing coherence score (`0.0 .. 1.0`), 0 for sweeps.
  final double coherenceScore;
  final List<double> measuredCurveDb;
  final List<double> predictedCurveDb;
  final List<String> warnings;

  RoomCalibrationMetadata copyWith({
    DateTime? calibratedAt,
    String? captureSource,
    bool? isLosslessRaw,
    int? sampleRateHz,
    int? bitDepth,
    double? measuredSnrDb,
    double? detectedRolloffHz,
    bool? agcDriftDetected,
    int? measurementPoints,
    double? coherenceScore,
    List<double> measuredCurveDb = const [],
    bool keepMeasuredCurve = true,
    List<double> predictedCurveDb = const [],
    bool keepPredictedCurve = true,
    List<String>? warnings,
  }) => RoomCalibrationMetadata(
    calibratedAt: calibratedAt ?? this.calibratedAt,
    captureSource: captureSource ?? this.captureSource,
    isLosslessRaw: isLosslessRaw ?? this.isLosslessRaw,
    sampleRateHz: sampleRateHz ?? this.sampleRateHz,
    bitDepth: bitDepth ?? this.bitDepth,
    measuredSnrDb: measuredSnrDb ?? this.measuredSnrDb,
    detectedRolloffHz: detectedRolloffHz ?? this.detectedRolloffHz,
    agcDriftDetected: agcDriftDetected ?? this.agcDriftDetected,
    measurementPoints: measurementPoints ?? this.measurementPoints,
    coherenceScore: coherenceScore ?? this.coherenceScore,
    measuredCurveDb: keepMeasuredCurve
        ? this.measuredCurveDb
        : measuredCurveDb,
    predictedCurveDb: keepPredictedCurve
        ? this.predictedCurveDb
        : predictedCurveDb,
    warnings: warnings ?? this.warnings,
  );

  Map<String, Object?> toJson() => {
    'calibratedAt': calibratedAt.toUtc().toIso8601String(),
    'captureSource': captureSource,
    'isLosslessRaw': isLosslessRaw,
    'sampleRateHz': sampleRateHz,
    'bitDepth': bitDepth,
    'measuredSnrDb': double.parse(measuredSnrDb.toStringAsFixed(2)),
    'detectedRolloffHz': double.parse(detectedRolloffHz.toStringAsFixed(1)),
    'agcDriftDetected': agcDriftDetected,
    'measurementPoints': measurementPoints,
    'coherenceScore': double.parse(coherenceScore.toStringAsFixed(3)),
    'measuredCurveDb': [
      for (final v in measuredCurveDb) double.parse(v.toStringAsFixed(2)),
    ],
    'predictedCurveDb': [
      for (final v in predictedCurveDb) double.parse(v.toStringAsFixed(2)),
    ],
    if (warnings.isNotEmpty) 'warnings': warnings,
  };

  static RoomCalibrationMetadata? fromJson(Object? json) {
    if (json is! Map) return null;
    final tsRaw = json['calibratedAt']?.toString() ?? '';
    final parsedTs = DateTime.tryParse(tsRaw) ?? DateTime.now().toUtc();
    List<double> numList(Object? raw) {
      if (raw is! List) return const [];
      return [
        for (final x in raw)
          if (x is num && x.isFinite) x.toDouble(),
      ];
    }

    final warns = json['warnings'] is List
        ? [for (final w in json['warnings'] as List) w.toString()]
        : const <String>[];
    return RoomCalibrationMetadata(
      calibratedAt: parsedTs,
      captureSource: json['captureSource']?.toString() ?? 'wizard_preset',
      isLosslessRaw: json['isLosslessRaw'] == true,
      sampleRateHz: (json['sampleRateHz'] as num?)?.toInt() ?? 48000,
      bitDepth: (json['bitDepth'] as num?)?.toInt() ?? 32,
      measuredSnrDb: (json['measuredSnrDb'] as num?)?.toDouble() ?? 0.0,
      detectedRolloffHz:
          (json['detectedRolloffHz'] as num?)?.toDouble() ?? 55.0,
      agcDriftDetected: json['agcDriftDetected'] == true,
      measurementPoints: ((json['measurementPoints'] as num?)?.toInt() ?? 1)
          .clamp(1, 9),
      coherenceScore: ((json['coherenceScore'] as num?)?.toDouble() ?? 0.0)
          .clamp(0.0, 1.0),
      measuredCurveDb: numList(json['measuredCurveDb']),
      predictedCurveDb: numList(json['predictedCurveDb']),
      warnings: warns,
    );
  }
}

/// Persisted acoustic profile for a single physical room / speaker setup.
class RoomAcousticProfile {
  const RoomAcousticProfile({
    required this.id,
    required this.name,
    this.iconKey = 'desk',
    this.boundDeviceIds = const [],
    this.enabled = true,
    this.calibrationStrength = 0.85,
    this.tonePreference = RoomTonePreference.natural,
    this.placement = SpeakerPlacement.freeStanding,
    this.adaptiveLoudnessEnabled = true,
    this.autoRoomSensing = true,
    this.reduceBass = false,
    this.enhanceDialogue = false,
    this.spatialAmbience = 0.0,
    this.wallBassTrimDb = 0.0,
    this.vocalClarityDb = 0.0,
    this.calibrationPeq = const ParametricEqSettings(),
    this.metadata,
  });

  final String id;
  final String name;

  /// `'living_room' | 'bedroom' | 'desk' | 'tv' | 'speaker'`
  final String iconKey;
  final List<String> boundDeviceIds;
  final bool enabled;
  final double calibrationStrength;
  final RoomTonePreference tonePreference;
  final SpeakerPlacement placement;
  final bool adaptiveLoudnessEnabled;

  /// HomePod-style automatic music-driven room sensing (listens silently to
  /// playing music and smoothly locks in room acoustics when uncalibrated).
  final bool autoRoomSensing;

  /// HomePod-style "Reduce Bass" toggle (cuts wall-shaking <85 Hz rumble).
  final bool reduceBass;

  /// HomePod / Apple TV-style "Enhance Dialogue" toggle.
  final bool enhanceDialogue;

  /// Gentle near-field soundstage widening (`0.0 .. 1.0`, speaker-only).
  final double spatialAmbience;

  /// Human-friendly bass trim / warmth (`-6.0 .. +3.0 dB`).
  final double wallBassTrimDb;

  /// Human-friendly vocal clarity (`-3.0 .. +4.0 dB`).
  final double vocalClarityDb;

  /// Measured room calibration PEQ bands (independent from user 10-band EQ).
  final ParametricEqSettings calibrationPeq;
  final RoomCalibrationMetadata? metadata;

  bool get hasMeasuredCalibration =>
      calibrationPeq.bands.isNotEmpty &&
      metadata != null &&
      metadata!.captureSource != 'wizard_preset';

  double get effectiveRolloffHz {
    final m = metadata?.detectedRolloffHz;
    if (m != null && m.isFinite && m >= 25.0 && m <= 250.0) return m;
    return switch (placement) {
      SpeakerPlacement.tvBuiltIn => 95.0,
      SpeakerPlacement.freeStanding => 55.0,
      SpeakerPlacement.nearWall => 52.0,
      SpeakerPlacement.corner => 48.0,
      SpeakerPlacement.unknown => 58.0,
    };
  }

  RoomAcousticProfile copyWith({
    String? id,
    String? name,
    String? iconKey,
    List<String>? boundDeviceIds,
    bool? enabled,
    double? calibrationStrength,
    RoomTonePreference? tonePreference,
    SpeakerPlacement? placement,
    bool? adaptiveLoudnessEnabled,
    bool? autoRoomSensing,
    bool? reduceBass,
    bool? enhanceDialogue,
    double? spatialAmbience,
    double? wallBassTrimDb,
    double? vocalClarityDb,
    ParametricEqSettings? calibrationPeq,
    RoomCalibrationMetadata? metadata,
    bool clearMetadata = false,
  }) => RoomAcousticProfile(
    id: id ?? this.id,
    name: name ?? this.name,
    iconKey: iconKey ?? this.iconKey,
    boundDeviceIds: boundDeviceIds ?? this.boundDeviceIds,
    enabled: enabled ?? this.enabled,
    calibrationStrength: (calibrationStrength ?? this.calibrationStrength)
        .clamp(0.0, 1.0),
    tonePreference: tonePreference ?? this.tonePreference,
    placement: placement ?? this.placement,
    adaptiveLoudnessEnabled:
        adaptiveLoudnessEnabled ?? this.adaptiveLoudnessEnabled,
    autoRoomSensing: autoRoomSensing ?? this.autoRoomSensing,
    reduceBass: reduceBass ?? this.reduceBass,
    enhanceDialogue: enhanceDialogue ?? this.enhanceDialogue,
    spatialAmbience: (spatialAmbience ?? this.spatialAmbience).clamp(0.0, 1.0),
    wallBassTrimDb: (wallBassTrimDb ?? this.wallBassTrimDb).clamp(-6.0, 3.0),
    vocalClarityDb: (vocalClarityDb ?? this.vocalClarityDb).clamp(-3.0, 4.0),
    calibrationPeq: calibrationPeq ?? this.calibrationPeq,
    metadata: clearMetadata ? null : (metadata ?? this.metadata),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'iconKey': iconKey,
    'boundDeviceIds': boundDeviceIds,
    'enabled': enabled,
    'calibrationStrength': double.parse(calibrationStrength.toStringAsFixed(3)),
    'tonePreference': tonePreference.name,
    'placement': placement.name,
    'adaptiveLoudnessEnabled': adaptiveLoudnessEnabled,
    'autoRoomSensing': autoRoomSensing,
    'reduceBass': reduceBass,
    'enhanceDialogue': enhanceDialogue,
    'spatialAmbience': double.parse(spatialAmbience.toStringAsFixed(3)),
    'wallBassTrimDb': double.parse(wallBassTrimDb.toStringAsFixed(2)),
    'vocalClarityDb': double.parse(vocalClarityDb.toStringAsFixed(2)),
    'calibrationPeq': calibrationPeq.toJson(),
    if (metadata != null) 'metadata': metadata!.toJson(),
  };

  factory RoomAcousticProfile.fromJson(Object? json) {
    if (json is! Map) {
      return const RoomAcousticProfile(id: 'desk', name: '书房桌面');
    }
    final id = (json['id']?.toString().trim() ?? '');
    final name = (json['name']?.toString().trim() ?? '');
    final iconKey = (json['iconKey']?.toString().trim() ?? 'desk');
    final devs = json['boundDeviceIds'] is List
        ? [
            for (final d in json['boundDeviceIds'] as List)
              if (d.toString().trim().isNotEmpty) d.toString().trim(),
          ]
        : const <String>[];
    return RoomAcousticProfile(
      id: id.isEmpty ? 'room_${DateTime.now().millisecondsSinceEpoch}' : id,
      name: name.isEmpty ? 'Room' : name,
      iconKey: iconKey.isEmpty ? 'desk' : iconKey,
      boundDeviceIds: devs,
      enabled: json['enabled'] != false,
      calibrationStrength:
          ((json['calibrationStrength'] as num?)?.toDouble() ?? 0.85).clamp(
            0.0,
            1.0,
          ),
      tonePreference: RoomTonePreference.fromWire(json['tonePreference']),
      placement: SpeakerPlacement.fromWire(json['placement']),
      adaptiveLoudnessEnabled: json['adaptiveLoudnessEnabled'] != false,
      autoRoomSensing: json['autoRoomSensing'] != false,
      reduceBass: json['reduceBass'] == true,
      enhanceDialogue: json['enhanceDialogue'] == true,
      spatialAmbience: ((json['spatialAmbience'] as num?)?.toDouble() ?? 0.0)
          .clamp(0.0, 1.0),
      wallBassTrimDb: ((json['wallBassTrimDb'] as num?)?.toDouble() ?? 0.0)
          .clamp(-6.0, 3.0),
      vocalClarityDb: ((json['vocalClarityDb'] as num?)?.toDouble() ?? 0.0)
          .clamp(-3.0, 4.0),
      calibrationPeq: ParametricEqSettings.fromJson(json['calibrationPeq']),
      metadata: RoomCalibrationMetadata.fromJson(json['metadata']),
    );
  }
}

/// Top-level persisted store for Experimental toggle & Room Acoustics profiles.
class RoomAcousticsStore {
  const RoomAcousticsStore({
    this.experimentalEnabled = false,
    this.roomAcousticsEnabled = false,
    this.autoSwitchByDevice = true,
    this.autoBypassHeadphones = true,
    this.activeRoomId,
    this.rooms = const [],
  });

  final bool experimentalEnabled;
  final bool roomAcousticsEnabled;
  final bool autoSwitchByDevice;
  final bool autoBypassHeadphones;
  final String? activeRoomId;
  final List<RoomAcousticProfile> rooms;

  static List<RoomAcousticProfile> defaultRooms({bool isZh = true}) => [
    RoomAcousticProfile(
      id: 'room_desk',
      name: isZh ? '书房桌面' : 'Desk Speakers',
      iconKey: 'desk',
      placement: SpeakerPlacement.nearWall,
      tonePreference: RoomTonePreference.natural,
      adaptiveLoudnessEnabled: true,
    ),
    RoomAcousticProfile(
      id: 'room_living',
      name: isZh ? '客厅外放' : 'Living Room',
      iconKey: 'living_room',
      placement: SpeakerPlacement.freeStanding,
      tonePreference: RoomTonePreference.cinema,
      adaptiveLoudnessEnabled: true,
    ),
    RoomAcousticProfile(
      id: 'room_bedroom',
      name: isZh ? '卧室音箱' : 'Bedroom',
      iconKey: 'bedroom',
      placement: SpeakerPlacement.corner,
      tonePreference: RoomTonePreference.night,
      adaptiveLoudnessEnabled: true,
    ),
  ];

  RoomAcousticProfile? get activeRoom {
    if (rooms.isEmpty) return null;
    if (activeRoomId != null) {
      for (final r in rooms) {
        if (r.id == activeRoomId) return r;
      }
    }
    return rooms.first;
  }

  /// Finds a room explicitly bound to [deviceId], or null if none is bound.
  RoomAcousticProfile? findRoomForDevice(String deviceId) {
    final target = deviceId.trim();
    if (target.isEmpty || target == 'auto') return null;
    for (final r in rooms) {
      if (r.boundDeviceIds.contains(target)) return r;
    }
    return null;
  }

  RoomAcousticsStore copyWith({
    bool? experimentalEnabled,
    bool? roomAcousticsEnabled,
    bool? autoSwitchByDevice,
    bool? autoBypassHeadphones,
    String? activeRoomId,
    bool clearActiveRoom = false,
    List<RoomAcousticProfile>? rooms,
  }) => RoomAcousticsStore(
    experimentalEnabled: experimentalEnabled ?? this.experimentalEnabled,
    roomAcousticsEnabled: roomAcousticsEnabled ?? this.roomAcousticsEnabled,
    autoSwitchByDevice: autoSwitchByDevice ?? this.autoSwitchByDevice,
    autoBypassHeadphones: autoBypassHeadphones ?? this.autoBypassHeadphones,
    activeRoomId: clearActiveRoom ? null : (activeRoomId ?? this.activeRoomId),
    rooms: rooms ?? this.rooms,
  );

  Map<String, Object?> toJson() => {
    'experimentalEnabled': experimentalEnabled,
    'roomAcousticsEnabled': roomAcousticsEnabled,
    'autoSwitchByDevice': autoSwitchByDevice,
    'autoBypassHeadphones': autoBypassHeadphones,
    'activeRoomId': activeRoomId,
    'rooms': [for (final r in rooms) r.toJson()],
  };

  factory RoomAcousticsStore.fromJson(Object? json, {bool isZh = true}) {
    if (json is! Map) {
      final defaults = defaultRooms(isZh: isZh);
      return RoomAcousticsStore(
        activeRoomId: defaults.first.id,
        rooms: defaults,
      );
    }
    final rawRooms = json['rooms'];
    final parsed = <RoomAcousticProfile>[
      if (rawRooms is List)
        for (final item in rawRooms) RoomAcousticProfile.fromJson(item),
    ];
    final effectiveRooms = parsed.isEmpty ? defaultRooms(isZh: isZh) : parsed;
    final rawActive = json['activeRoomId']?.toString().trim();
    final activeId =
        rawActive != null && effectiveRooms.any((r) => r.id == rawActive)
        ? rawActive
        : effectiveRooms.first.id;
    return RoomAcousticsStore(
      experimentalEnabled: json['experimentalEnabled'] == true,
      roomAcousticsEnabled: json['roomAcousticsEnabled'] == true,
      autoSwitchByDevice: json['autoSwitchByDevice'] != false,
      autoBypassHeadphones: json['autoBypassHeadphones'] != false,
      activeRoomId: activeId,
      rooms: effectiveRooms,
    );
  }
}

/// Heuristic to detect headphones/headsets/earbuds so Room Acoustics auto-bypasses
/// and never applies speaker room compensation to in-ear/over-ear headphones.
bool isLikelyHeadphoneDevice(AudioDeviceInfo device) {
  final text = '${device.id} ${device.description}'.toLowerCase();
  const keywords = <String>[
    'headphone',
    'headset',
    'earphone',
    'earbud',
    'airpods',
    'freebuds',
    'galaxy buds',
    'buds',
    'beats',
    'wh-1000',
    'wf-1000',
    'quietcomfort',
    'bose qc',
    'hd 600',
    'hd 650',
    'hd 800',
    'dt 770',
    'dt 990',
    'ath-m',
    'iem',
    'tws',
    'hands-free',
    '耳机',
    '耳麦',
    '头戴',
  ];
  for (final k in keywords) {
    if (text.contains(k)) return true;
  }
  return false;
}

/// Placement-based fallback acoustic shaping when the user skips microphone
/// measurement or hasn't measured the room yet.
ParametricEqSettings buildPlacementPresetPeq(SpeakerPlacement placement) {
  final bands = switch (placement) {
    SpeakerPlacement.freeStanding => const <PeqBand>[
      PeqBand(type: PeqFilterType.peaking, freqHz: 80, gainDb: 0.6, q: 1.0),
      PeqBand(type: PeqFilterType.highshelf, freqHz: 9000, gainDb: -0.5, q: 0.7),
    ],
    SpeakerPlacement.nearWall => const <PeqBand>[
      PeqBand(type: PeqFilterType.peaking, freqHz: 110, gainDb: -2.8, q: 1.0),
      PeqBand(type: PeqFilterType.peaking, freqHz: 220, gainDb: -1.2, q: 1.2),
      PeqBand(type: PeqFilterType.peaking, freqHz: 2800, gainDb: 0.8, q: 1.1),
    ],
    SpeakerPlacement.corner => const <PeqBand>[
      PeqBand(type: PeqFilterType.peaking, freqHz: 85, gainDb: -5.2, q: 1.1),
      PeqBand(type: PeqFilterType.peaking, freqHz: 175, gainDb: -2.6, q: 1.2),
      PeqBand(type: PeqFilterType.peaking, freqHz: 340, gainDb: -1.0, q: 1.3),
      PeqBand(type: PeqFilterType.peaking, freqHz: 2600, gainDb: 1.0, q: 1.1),
    ],
    SpeakerPlacement.tvBuiltIn => const <PeqBand>[
      PeqBand(type: PeqFilterType.highpass, freqHz: 70, gainDb: 0.0, q: 0.707),
      PeqBand(type: PeqFilterType.peaking, freqHz: 125, gainDb: 1.6, q: 1.1),
      PeqBand(type: PeqFilterType.peaking, freqHz: 290, gainDb: -2.4, q: 1.3),
      PeqBand(type: PeqFilterType.peaking, freqHz: 2400, gainDb: 2.2, q: 1.1),
      PeqBand(type: PeqFilterType.highshelf, freqHz: 8500, gainDb: -1.2, q: 0.7),
    ],
    SpeakerPlacement.unknown => const <PeqBand>[],
  };
  return ParametricEqSettings(
    enabled: bands.isNotEmpty,
    bands: bands,
    autoPreamp: true,
    clipProtection: true,
  );
}

/// Synthesizes the complete real-time room PEQ chain for [profile]:
/// 1. Measured calibration PEQ (or placement preset fallback), scaled by
///    `calibrationStrength`
/// 2. Tone preference shaping (`natural` / `vocal` / `cinema` / `night`)
/// 3. Human-friendly sliders (`wallBassTrimDb`, `vocalClarityDb`)
/// Respects speaker physical rolloff (`effectiveRolloffHz`) so sub-bass below
/// rolloff is never positively boosted.
ParametricEqSettings synthesizeRoomPeq(RoomAcousticProfile profile) {
  if (!profile.enabled) {
    return const ParametricEqSettings(enabled: false);
  }
  final strength = profile.calibrationStrength.clamp(0.0, 1.0);
  final rolloffHz = profile.effectiveRolloffHz;
  final out = <PeqBand>[];

  // 1. Base calibration (measured PEQ or placement preset)
  final base = profile.hasMeasuredCalibration
      ? profile.calibrationPeq.bands
      : buildPlacementPresetPeq(profile.placement).bands;

  for (final b in base) {
    if (!b.enabled) continue;
    if (b.type == PeqFilterType.highpass || b.type == PeqFilterType.lowpass) {
      if (strength >= 0.25) out.add(b);
      continue;
    }
    var g = b.gainDb * strength;
    if (g > 0 && b.freqHz < rolloffHz) {
      g = 0.0;
    }
    if (g.abs() < 0.08) continue;
    out.add(b.copyWith(gainDb: g.clamp(-10.0, 4.5)));
  }

  // 2. Tone preference
  switch (profile.tonePreference) {
    case RoomTonePreference.natural:
      break;
    case RoomTonePreference.vocal:
      out.add(
        const PeqBand(
          type: PeqFilterType.peaking,
          freqHz: 210,
          gainDb: -1.6,
          q: 1.1,
        ),
      );
      out.add(
        const PeqBand(
          type: PeqFilterType.peaking,
          freqHz: 2200,
          gainDb: 2.0,
          q: 1.1,
        ),
      );
    case RoomTonePreference.cinema:
      final cinemaBassHz = math.max(65.0, rolloffHz * 1.1);
      out.add(
        PeqBand(
          type: PeqFilterType.peaking,
          freqHz: cinemaBassHz,
          gainDb: 2.0,
          q: 0.9,
        ),
      );
      out.add(
        const PeqBand(
          type: PeqFilterType.highshelf,
          freqHz: 9500,
          gainDb: 1.2,
          q: 0.7,
        ),
      );
    case RoomTonePreference.night:
      // Trim sub-bass to avoid shaking walls while keeping dialogue articulate.
      out.add(
        const PeqBand(
          type: PeqFilterType.peaking,
          freqHz: 52,
          gainDb: -4.5,
          q: 0.85,
        ),
      );
      out.add(
        const PeqBand(
          type: PeqFilterType.peaking,
          freqHz: 2500,
          gainDb: 1.6,
          q: 1.1,
        ),
      );
  }

  // 3. HomePod signature quick toggles: Reduce Bass & Enhance Dialogue
  if (profile.reduceBass) {
    out.add(
      const PeqBand(
        type: PeqFilterType.lowshelf,
        freqHz: 85,
        gainDb: -5.5,
        q: 0.72,
      ),
    );
  }
  if (profile.enhanceDialogue) {
    out.add(
      const PeqBand(
        type: PeqFilterType.peaking,
        freqHz: 240,
        gainDb: -1.4,
        q: 1.2,
      ),
    );
    out.add(
      const PeqBand(
        type: PeqFilterType.peaking,
        freqHz: 2250,
        gainDb: 2.2,
        q: 1.05,
      ),
    );
  }

  // 4. Human-friendly macro controls
  if (profile.wallBassTrimDb.abs() >= 0.08) {
    final bassFreq = math.max(95.0, rolloffHz * 1.25);
    var g = profile.wallBassTrimDb;
    if (g > 0 && bassFreq < rolloffHz) g = 0;
    if (g.abs() >= 0.08) {
      out.add(
        PeqBand(
          type: PeqFilterType.peaking,
          freqHz: bassFreq,
          gainDb: g,
          q: 0.95,
        ),
      );
    }
  }
  if (profile.vocalClarityDb.abs() >= 0.08) {
    out.add(
      PeqBand(
        type: PeqFilterType.peaking,
        freqHz: 2400,
        gainDb: profile.vocalClarityDb,
        q: 1.1,
      ),
    );
  }

  return ParametricEqSettings(
    enabled: out.isNotEmpty,
    bands: out,
    autoPreamp: true,
    clipProtection: true,
  );
}

/// Computes ISO 226:2003-inspired 3-band Adaptive Loudness + High-Volume
/// Excursion Guard bands (HomePod-style rich low-volume bass + clean max volume).
///
/// Always returns exactly 3 peaking bands (at low bass, upper bass, and air)
/// so mpv can update their gains lock-free via `af-command` on `@ypmloud0..2`
/// without tearing down or rebuilding the audio filter graph while dragging
/// the volume slider.
List<PeqBand> computeAdaptiveLoudnessBands({
  required double volume,
  double rolloffHz = 55.0,
  bool nightMode = false,
  bool reduceBass = false,
  bool enabled = true,
}) {
  final safeRolloff = rolloffHz.clamp(30.0, 220.0);
  final lowFreq = math.max(60.0, safeRolloff * 1.12).clamp(60.0, 140.0);
  const midBassFreq = 125.0;
  const airFreq = 11500.0;

  if (!enabled) {
    return [
      PeqBand(freqHz: lowFreq, gainDb: 0.0, q: 0.85),
      const PeqBand(freqHz: midBassFreq, gainDb: 0.0, q: 0.95),
      const PeqBand(freqHz: airFreq, gainDb: 0.0, q: 0.75),
    ];
  }

  final v = volume.isFinite ? volume.clamp(0.0, 1.0) : 0.75;

  // High-volume excursion guard (> 84%): smoothly pull back deep sub-bass
  // so compact speakers stay punchy without rattling or clipping.
  if (v > 0.84) {
    final over = ((v - 0.84) / 0.16).clamp(0.0, 1.0);
    final cut = -2.8 * over;
    return [
      PeqBand(
        freqHz: lowFreq,
        gainDb: double.parse(cut.toStringAsFixed(2)),
        q: 0.85,
      ),
      const PeqBand(freqHz: midBassFreq, gainDb: 0.0, q: 0.95),
      const PeqBand(freqHz: airFreq, gainDb: 0.0, q: 0.75),
    ];
  }

  // 75%..84% volume -> 0 dB neutral sweet spot.
  // 18%..75% -> smooth perceptual compensation ramp.
  final double factor;
  if (v >= 0.75) {
    factor = 0.0;
  } else {
    final norm = ((0.75 - v.clamp(0.18, 0.75)) / (0.75 - 0.18)).clamp(0.0, 1.0);
    factor = math.pow(norm, 0.85).toDouble();
  }

  // Respect small-speaker low-frequency limits so we don't overload tiny drivers.
  final driverScale = safeRolloff <= 80.0
      ? 1.0
      : (1.0 - ((safeRolloff - 80.0) / 140.0)).clamp(0.25, 1.0);

  final lowCap = reduceBass ? 0.8 : (nightMode ? 1.5 : 5.5);
  final maxLow = lowCap * driverScale;
  final maxMidBass =
      (reduceBass ? 0.6 : (nightMode ? 0.8 : 2.6)) * (0.5 + 0.5 * driverScale);
  final maxAir = nightMode ? 1.2 : 2.0;

  return [
    PeqBand(
      freqHz: lowFreq,
      gainDb: double.parse((maxLow * factor).toStringAsFixed(2)),
      q: 0.85,
    ),
    PeqBand(
      freqHz: midBassFreq,
      gainDb: double.parse((maxMidBass * factor).toStringAsFixed(2)),
      q: 0.95,
    ),
    PeqBand(
      freqHz: airFreq,
      gainDb: double.parse((maxAir * factor).toStringAsFixed(2)),
      q: 0.75,
    ),
  ];
}

/// Label of spatial ambience filter for libmpv `af`.
const String spatialAmbienceLabel = 'ypmspace';

/// Builds an optional gentle stereo soundstage widening filter (`@ypmspace`)
/// for near-field speakers (amount `0.0..1.0` maps to `extrastereo` m=`1.0..1.35`).
/// Returns empty when disabled or when trimmed FFmpeg lacks `extrastereo`.
String buildMpvSpatialFilter(
  double amount, {
  Set<String> supportedFilters = const {'extrastereo'},
}) {
  final clamped = amount.isFinite ? amount.clamp(0.0, 1.0) : 0.0;
  if (clamped < 0.05 || !supportedFilters.contains('extrastereo')) return '';
  final m = (1.0 + clamped * 0.35).toStringAsFixed(3);
  return '@$spatialAmbienceLabel:lavfi-extrastereo=m=$m:c=1';
}

/// Label of room PEQ band [i] for libmpv `af`.
String roomBandLabel(int i) => 'ypmroom$i';

/// Label of adaptive loudness band [i] (`0..2`) for libmpv `af-command`.
String loudnessBandLabel(int i) => 'ypmloud$i';

/// Builds the mpv `af` chain for Room Acoustics PEQ (`@ypmroom0..N`).
String buildMpvRoomFilterChain(
  ParametricEqSettings s, {
  Set<String> supportedFilters = const {
    'equalizer',
    'lowshelf',
    'highshelf',
    'lowpass',
    'highpass',
  },
}) => buildMpvPeqFilterChain(
  s,
  supportedFilters: supportedFilters,
  labelPrefix: 'ypmroom',
);

/// Builds the fixed 3-band mpv `af` chain for Adaptive Loudness (`@ypmloud0..2`).
/// Always uses `lavfi-equalizer` so every trimmed FFmpeg build supports it and
/// `af-command ypmloud<i> g <gain>` can update gains seamlessly with zero glitches.
String buildMpvLoudnessFilterChain(
  List<PeqBand> bands, {
  required bool enabled,
}) {
  if (!enabled || bands.isEmpty) return '';
  final parts = <String>[];
  for (var i = 0; i < bands.length; i++) {
    final b = bands[i];
    final label = loudnessBandLabel(i);
    final f = clampPeqFreq(b.freqHz).toStringAsFixed(1);
    final q = clampPeqQ(b.q).toStringAsFixed(3);
    final g = clampPeqGainDb(b.gainDb).toStringAsFixed(2);
    parts.add('@$label:lavfi-equalizer=f=$f:t=q:w=$q:g=$g');
  }
  return parts.join(',');
}

/// Computes worst-case positive gain headroom (negative dB) across Room PEQ
/// and Adaptive Loudness bands so digital clipping never occurs at 0 dBFS.
double computeCombinedRoomHeadroomDb({
  required ParametricEqSettings roomPeq,
  required List<PeqBand> loudnessBands,
  required bool loudnessActive,
}) {
  final combinedBands = <PeqBand>[
    if (roomPeq.active) ...roomPeq.bands.where((b) => b.enabled),
    if (loudnessActive) ...loudnessBands.where((b) => b.isEffective),
  ];
  if (combinedBands.isEmpty) return 0.0;
  final grid = roomLogFrequencyGrid(points: 96);
  final curve = evaluateBandsCurveDb(combinedBands, frequencies: grid);
  var peak = 0.0;
  for (final db in curve) {
    if (db > peak) peak = db;
  }
  if (peak <= 0.05) return 0.0;
  // Reserve peak + 0.5 dB safety margin for inter-sample peaks.
  return -(peak + 0.5).clamp(0.0, 18.0);
}

/// Evaluates the exact Audio EQ Cookbook biquad magnitude response (in dB) of
/// [band] at [freqHz] (for a 48 kHz reference sample rate).
double evaluateBiquadBandDb(
  PeqBand band,
  double freqHz, {
  double sampleRate = 48000.0,
}) {
  if (!band.enabled) return 0.0;
  if (band.type != PeqFilterType.lowpass &&
      band.type != PeqFilterType.highpass &&
      band.gainDb.abs() < 0.01) {
    return 0.0;
  }
  final f0 = clampPeqFreq(band.freqHz).clamp(10.0, sampleRate * 0.45);
  final q = clampPeqQ(band.q);
  final w0 = 2.0 * math.pi * f0 / sampleRate;
  final cosW0 = math.cos(w0);
  final sinW0 = math.sin(w0);
  final a = math.pow(10.0, band.gainDb / 40.0).toDouble();
  final alpha = sinW0 / (2.0 * q);

  double b0, b1, b2, a0, a1, a2;
  switch (band.type) {
    case PeqFilterType.peaking:
      b0 = 1.0 + alpha * a;
      b1 = -2.0 * cosW0;
      b2 = 1.0 - alpha * a;
      a0 = 1.0 + alpha / a;
      a1 = -2.0 * cosW0;
      a2 = 1.0 - alpha / a;
    case PeqFilterType.lowshelf:
      final twoSqrtAAlpha = 2.0 * math.sqrt(a) * alpha;
      b0 = a * ((a + 1.0) - (a - 1.0) * cosW0 + twoSqrtAAlpha);
      b1 = 2.0 * a * ((a - 1.0) - (a + 1.0) * cosW0);
      b2 = a * ((a + 1.0) - (a - 1.0) * cosW0 - twoSqrtAAlpha);
      a0 = (a + 1.0) + (a - 1.0) * cosW0 + twoSqrtAAlpha;
      a1 = -2.0 * ((a - 1.0) + (a + 1.0) * cosW0);
      a2 = (a + 1.0) + (a - 1.0) * cosW0 - twoSqrtAAlpha;
    case PeqFilterType.highshelf:
      final twoSqrtAAlpha = 2.0 * math.sqrt(a) * alpha;
      b0 = a * ((a + 1.0) + (a - 1.0) * cosW0 + twoSqrtAAlpha);
      b1 = -2.0 * a * ((a - 1.0) + (a + 1.0) * cosW0);
      b2 = a * ((a + 1.0) + (a - 1.0) * cosW0 - twoSqrtAAlpha);
      a0 = (a + 1.0) - (a - 1.0) * cosW0 + twoSqrtAAlpha;
      a1 = 2.0 * ((a - 1.0) - (a + 1.0) * cosW0);
      a2 = (a + 1.0) - (a - 1.0) * cosW0 - twoSqrtAAlpha;
    case PeqFilterType.highpass:
      b0 = (1.0 + cosW0) / 2.0;
      b1 = -(1.0 + cosW0);
      b2 = (1.0 + cosW0) / 2.0;
      a0 = 1.0 + alpha;
      a1 = -2.0 * cosW0;
      a2 = 1.0 - alpha;
    case PeqFilterType.lowpass:
      b0 = (1.0 - cosW0) / 2.0;
      b1 = 1.0 - cosW0;
      b2 = (1.0 - cosW0) / 2.0;
      a0 = 1.0 + alpha;
      a1 = -2.0 * cosW0;
      a2 = 1.0 - alpha;
  }

  final w = 2.0 * math.pi * freqHz.clamp(10.0, sampleRate * 0.49) / sampleRate;
  final cos1 = math.cos(w);
  final sin1 = math.sin(w);
  final cos2 = math.cos(2.0 * w);
  final sin2 = math.sin(2.0 * w);

  final numRe = b0 + b1 * cos1 + b2 * cos2;
  final numIm = -(b1 * sin1 + b2 * sin2);
  final denRe = a0 + a1 * cos1 + a2 * cos2;
  final denIm = -(a1 * sin1 + a2 * sin2);

  final numMag2 = numRe * numRe + numIm * numIm;
  final denMag2 = denRe * denRe + denIm * denIm;
  if (denMag2 <= 1e-24 || numMag2 <= 1e-24) return -60.0;
  return 10.0 * (math.log(numMag2 / denMag2) / math.ln10);
}

/// Evaluates the summed dB response of [bands] across [frequencies].
List<double> evaluateBandsCurveDb(
  List<PeqBand> bands, {
  List<double>? frequencies,
  double sampleRate = 48000.0,
}) {
  final freqs = frequencies ?? roomLogFrequencyGrid();
  final out = List<double>.filled(freqs.length, 0.0);
  for (final b in bands) {
    if (!b.enabled) continue;
    for (var i = 0; i < freqs.length; i++) {
      out[i] += evaluateBiquadBandDb(b, freqs[i], sampleRate: sampleRate);
    }
  }
  return out;
}

/// Exports a room's effective PEQ in standard AutoEQ / EqualizerAPO text format.
String exportRoomPeqAsAutoEq(RoomAcousticProfile profile) {
  final peq = synthesizeRoomPeq(profile);
  final buf = StringBuffer()
    ..writeln('# Sonara Room Acoustics — ${profile.name}')
    ..writeln('Preamp: ${peq.effectivePreampDb.toStringAsFixed(1)} dB');
  for (var i = 0; i < peq.bands.length; i++) {
    final b = peq.bands[i];
    if (!b.enabled) continue;
    final typeCode = switch (b.type) {
      PeqFilterType.peaking => 'PK',
      PeqFilterType.lowshelf => 'LSC',
      PeqFilterType.highshelf => 'HSC',
      PeqFilterType.lowpass => 'LPQ',
      PeqFilterType.highpass => 'HPQ',
    };
    buf.writeln(
      'Filter ${i + 1}: ON $typeCode Fc ${b.freqHz.toStringAsFixed(1)} Hz '
      'Gain ${b.gainDb.toStringAsFixed(2)} dB Q ${b.q.toStringAsFixed(2)}',
    );
  }
  return buf.toString().trimRight();
}
