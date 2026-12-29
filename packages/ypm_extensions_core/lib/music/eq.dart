// 10-band equalizer: bands, presets, and the audio filter handed to mpv.
//
// Each band is an ffmpeg equalizer (peaking filter, 1 octave wide). The trimmed
// ffmpeg bundled on macOS / Windows only includes this one audio filter, which is
// enough. Each band has its own label (@ypmeq0…) so dragging a slider changes the
// gain with af-command instead of rebuilding the filter chain.

import 'dart:math' as math;

/// Band frequencies (Hz).
const eqBands = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];

/// Gain range of each band (dB).
const eqMaxDb = 12.0;

enum EqPreset {
  flat,
  pop,
  rock,
  vocal,
  bassBoost,
  trebleBoost,
  classical,
  jazz,
  electronic,
  custom,
}

/// Band gains of each preset (dB). custom uses the user's own.
const Map<EqPreset, List<double>> eqPresetGains = {
  EqPreset.flat: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  EqPreset.pop: [-1, 0, 2, 3, 4, 3, 1, 0, 1, 1],
  EqPreset.rock: [4, 3, 2, 0, -1, -1, 1, 3, 4, 4],
  EqPreset.vocal: [-2, -2, -1, 1, 3, 4, 3, 1, 0, -1],
  EqPreset.bassBoost: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0],
  EqPreset.trebleBoost: [0, 0, 0, 0, 0, 1, 2, 4, 5, 6],
  EqPreset.classical: [3, 2, 1, 0, 0, 0, -1, 0, 2, 3],
  EqPreset.jazz: [3, 2, 1, 2, -1, -1, 0, 1, 2, 3],
  EqPreset.electronic: [5, 4, 1, 0, -2, 1, 0, 1, 4, 5],
};

/// A user-saved named equalizer preset (gains + manual preamp trim).
class CustomEqPreset {
  const CustomEqPreset({
    required this.id,
    required this.name,
    required this.gains,
    this.preampDb = 0.0,
  });

  final String id;
  final String name;
  final List<double> gains;
  final double preampDb;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'gains': gains,
    'preampDb': preampDb,
  };

  static CustomEqPreset? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = '${j['id'] ?? ''}'.trim();
    final name = '${j['name'] ?? ''}'.trim();
    final rawGains = j['gains'];
    if (id.isEmpty || name.isEmpty || rawGains is! List) return null;
    if (rawGains.length != eqBands.length) return null;
    return CustomEqPreset(
      id: id,
      name: name,
      gains: [for (final x in rawGains) clampEqDb(x is num ? x.toDouble() : 0)],
      preampDb: clampEqPreampTrim(
        j['preampDb'] is num ? (j['preampDb'] as num).toDouble() : 0.0,
      ),
    );
  }
}

/// Equalizer settings: on/off, selected preset, custom gains, preamp trim, and named presets.
class EqSettings {
  const EqSettings({
    this.enabled = false,
    this.preset = EqPreset.flat,
    this.custom = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.manualPreampDb = 0.0,
    this.customPresetId,
    this.savedPresets = const [],
  });

  final bool enabled;
  final EqPreset preset;

  /// Gains of the custom preset; kept while another preset is selected.
  final List<double> custom;

  /// User preamp trim (dB, `-12.0..0.0` to guarantee zero digital clipping).
  final double manualPreampDb;

  /// Currently selected named custom preset ID (when [preset] is [EqPreset.custom]).
  final String? customPresetId;

  /// User-saved named presets.
  final List<CustomEqPreset> savedPresets;

  /// The band gains in effect.
  List<double> get gains =>
      preset == EqPreset.custom ? custom : eqPresetGains[preset]!;

  /// Actually changes the sound: on, and either a band is non-zero or preamp trim is applied.
  bool get active =>
      enabled && (gains.any((g) => g != 0) || manualPreampDb != 0);

  CustomEqPreset? get activeSavedPreset {
    if (preset != EqPreset.custom || customPresetId == null) return null;
    for (final p in savedPresets) {
      if (p.id == customPresetId) return p;
    }
    return null;
  }

  EqSettings copyWith({
    bool? enabled,
    EqPreset? preset,
    List<double>? custom,
    double? manualPreampDb,
    String? customPresetId,
    bool clearCustomPresetId = false,
    List<CustomEqPreset>? savedPresets,
  }) => EqSettings(
    enabled: enabled ?? this.enabled,
    preset: preset ?? this.preset,
    custom: custom ?? this.custom,
    manualPreampDb: clampEqPreampTrim(manualPreampDb ?? this.manualPreampDb),
    customPresetId: clearCustomPresetId
        ? null
        : (customPresetId ?? this.customPresetId),
    savedPresets: savedPresets ?? this.savedPresets,
  );

  factory EqSettings.fromJson(Object? j) {
    if (j is! Map) return const EqSettings();
    final c = j['custom'];
    final rawSaved = j['savedPresets'];
    final saved = <CustomEqPreset>[
      if (rawSaved is List)
        for (final item in rawSaved)
          if (CustomEqPreset.fromJson(item) != null)
            CustomEqPreset.fromJson(item)!,
    ];
    final cid = j['customPresetId'] is String
        ? (j['customPresetId'] as String).trim()
        : null;
    return EqSettings(
      enabled: j['enabled'] == true,
      preset: EqPreset.values.firstWhere(
        (p) => p.name == j['preset'],
        orElse: () => EqPreset.flat,
      ),
      custom: c is List && c.length == eqBands.length
          ? [for (final x in c) clampEqDb(x is num ? x.toDouble() : 0)]
          : const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
      manualPreampDb: clampEqPreampTrim(
        j['manualPreampDb'] is num
            ? (j['manualPreampDb'] as num).toDouble()
            : 0.0,
      ),
      customPresetId: (cid != null && cid.isNotEmpty) ? cid : null,
      savedPresets: saved,
    );
  }

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'preset': preset.name,
    'custom': custom,
    if (manualPreampDb != 0) 'manualPreampDb': manualPreampDb,
    if (customPresetId != null && customPresetId!.isNotEmpty)
      'customPresetId': customPresetId,
    if (savedPresets.isNotEmpty)
      'savedPresets': [for (final p in savedPresets) p.toJson()],
  };
}

double clampEqDb(double db) => db.clamp(-eqMaxDb, eqMaxDb).toDouble();
double clampEqPreampTrim(double db) => db.clamp(-12.0, 0.0).toDouble();

/// Label of band [i]'s filter, for af-command.
String eqLabel(int i) => 'ypmeq$i';

/// The whole mpv af: 10 labelled equalizers. Empty when not active.
String eqFilter(EqSettings s) {
  if (!s.active) return '';
  final g = s.gains;
  return [
    for (var i = 0; i < eqBands.length; i++)
      '@${eqLabel(i)}:lavfi-equalizer=f=${eqBands[i]}:t=o:w=1:g=${_db(g[i])}',
  ].join(',');
}

/// Automatic anti-clipping preamp attenuation (dB, ≤ 0) from boosted bands.
double eqAutoPreamp(EqSettings s) {
  if (!s.enabled) return 0;
  final top = s.gains.reduce(math.max);
  return top > 0 ? -top : 0;
}

/// Total preamp (dB, ≤ 0): automatic anti-clipping + manual preamp trim.
double eqPreamp(EqSettings s) {
  if (!s.active) return 0;
  return (eqAutoPreamp(s) + s.manualPreampDb).clamp(-24.0, 0.0).toDouble();
}

String _db(double v) => v.toStringAsFixed(1);
