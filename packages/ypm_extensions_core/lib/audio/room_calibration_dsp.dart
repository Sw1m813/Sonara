// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;
import 'dart:typed_data';

import 'pro_audio.dart';
import 'room_acoustics.dart';

/// Generated Farina Exponential Sine Sweep (ESS) test stimulus with:
/// - 0.0..1.5s: silence for ambient noise floor measurement
/// - 1.5..2.0s: 800->4000 Hz Hann-windowed chirp sync marker
/// - 2.0..2.5s: dual-step 1 kHz reference tone (-18 dBFS -> -6 dBFS, 12 dB step)
/// - 2.5..6.0s: 20 Hz -> 20 kHz logarithmic sweep at -6 dBFS
/// - 6.0..6.5s: tail silence for room decay capture
class CalibrationSweepStimulus {
  const CalibrationSweepStimulus({
    required this.sampleRate,
    required this.samples,
    required this.noiseStart,
    required this.noiseLength,
    required this.syncStart,
    required this.syncTemplate,
    required this.agcLowStart,
    required this.agcHighStart,
    required this.agcStepLength,
    required this.sweepStart,
    required this.sweepLength,
    required this.sweepStartHz,
    required this.sweepEndHz,
    required this.inverseSweep,
  });

  final int sampleRate;
  final Float32List samples;
  final int noiseStart;
  final int noiseLength;
  final int syncStart;
  final Float32List syncTemplate;
  final int agcLowStart;
  final int agcHighStart;
  final int agcStepLength;
  final int sweepStart;
  final int sweepLength;
  final double sweepStartHz;
  final double sweepEndHz;
  final Float32List inverseSweep;

  double get durationSeconds => samples.length / sampleRate;
}

/// Output of the 4-point Raw Integrity Guard.
class RawCaptureInspection {
  const RawCaptureInspection({
    required this.peakAmplitude,
    required this.clipped,
    required this.noiseFloorDbfs,
    required this.signalRmsDbfs,
    required this.snrDb,
    required this.lowSnr,
    required this.agcStepDeltaDb,
    required this.agcDriftDetected,
    required this.alignedOffsetSamples,
  });

  final double peakAmplitude;
  final bool clipped;
  final double noiseFloorDbfs;
  final double signalRmsDbfs;
  final double snrDb;
  final bool lowSnr;
  final double agcStepDeltaDb;
  final bool agcDriftDetected;
  final int alignedOffsetSamples;

  bool get ok => !clipped && !lowSnr;
}

/// Full acoustic calibration output ready to apply to a [RoomAcousticProfile].
class RoomCalibrationResult {
  const RoomCalibrationResult({
    required this.ok,
    required this.inspection,
    required this.fittedPeq,
    required this.metadata,
    this.errorCode,
  });

  final bool ok;
  final RawCaptureInspection inspection;
  final ParametricEqSettings fittedPeq;
  final RoomCalibrationMetadata metadata;

  /// `null` on success, or `'clipped' | 'low_snr' | 'empty_capture'`.
  final String? errorCode;
}

/// Generates the standard 6.5 s / 48 kHz lossless calibration sweep stimulus.
CalibrationSweepStimulus generateCalibrationSweep({
  int sampleRate = 48000,
  double startHz = 20.0,
  double endHz = 20000.0,
  double peakAmplitude = 0.501187, // -6 dBFS
}) {
  final noiseLength = (sampleRate * 1.5).round();
  final syncLength = (sampleRate * 0.5).round();
  final agcStepLength = (sampleRate * 0.25).round();
  final sweepLength = (sampleRate * 3.5).round();
  final tailLength = (sampleRate * 0.5).round();

  final noiseStart = 0;
  final syncStart = noiseStart + noiseLength;
  final agcLowStart = syncStart + syncLength;
  final agcHighStart = agcLowStart + agcStepLength;
  final sweepStart = agcHighStart + agcStepLength;
  final totalLength = sweepStart + sweepLength + tailLength;

  final out = Float32List(totalLength);

  // 1. Sync chirp (0.20s active chirp centered inside 0.50s slot)
  final chirpLen = (sampleRate * 0.20).round();
  final syncTemplate = Float32List(chirpLen);
  final chirpOffset = syncStart + (sampleRate * 0.10).round();
  const c0 = 800.0;
  const c1 = 4000.0;
  final chirpDur = chirpLen / sampleRate;
  final chirpK = math.log(c1 / c0);
  for (var i = 0; i < chirpLen; i++) {
    final t = i / sampleRate;
    final win = 0.5 * (1.0 - math.cos(2.0 * math.pi * i / (chirpLen - 1)));
    final phase =
        2.0 *
        math.pi *
        c0 *
        chirpDur /
        chirpK *
        (math.exp(chirpK * t / chirpDur) - 1.0);
    final v = peakAmplitude * 0.85 * win * math.sin(phase);
    syncTemplate[i] = v;
    out[chirpOffset + i] = v;
  }

  // 2. Dual-step 1 kHz reference tone (-18 dBFS then -6 dBFS => exact 12 dB step)
  final lowAmp = peakAmplitude * 0.251189; // -12 dB below peakAmplitude
  final highAmp = peakAmplitude;
  final fadeLen = (sampleRate * 0.015).round();
  void writeTone(int start, int len, double amp) {
    for (var i = 0; i < len; i++) {
      var env = 1.0;
      if (i < fadeLen) {
        env = 0.5 * (1.0 - math.cos(math.pi * i / fadeLen));
      } else if (i > len - fadeLen) {
        env = 0.5 * (1.0 - math.cos(math.pi * (len - i) / fadeLen));
      }
      out[start + i] =
          amp * env * math.sin(2.0 * math.pi * 1000.0 * i / sampleRate);
    }
  }

  writeTone(agcLowStart, agcStepLength, lowAmp);
  writeTone(agcHighStart, agcStepLength, highAmp);

  // 3. Farina Exponential Sine Sweep (20 Hz -> 20 kHz, 3.5 s, 50 ms Hann taper)
  final dur = sweepLength / sampleRate;
  final lnRatio = math.log(endHz / startHz);
  final sweepFade = (sampleRate * 0.05).round();
  final inverseSweep = Float32List(sweepLength);

  for (var i = 0; i < sweepLength; i++) {
    final t = i / sampleRate;
    var env = 1.0;
    if (i < sweepFade) {
      env = 0.5 * (1.0 - math.cos(math.pi * i / sweepFade));
    } else if (i > sweepLength - sweepFade) {
      env = 0.5 * (1.0 - math.cos(math.pi * (sweepLength - i) / sweepFade));
    }
    final phase =
        2.0 *
        math.pi *
        startHz *
        dur /
        lnRatio *
        (math.exp(lnRatio * t / dur) - 1.0);
    final s = peakAmplitude * env * math.sin(phase);
    out[sweepStart + i] = s;
  }

  // Inverse filter: time-reversed sweep weighted proportionally to f(t)
  // (i.e. 1.0 at high frequency i=0 decaying at -6 dB/oct toward low frequency)
  // so deconvolution yields a flat 0 dB Dirac impulse across 20 Hz -> 20 kHz.
  for (var i = 0; i < sweepLength; i++) {
    final srcIdx = sweepLength - 1 - i;
    final decay = math.exp(-lnRatio * (i / sampleRate) / dur);
    inverseSweep[i] = out[sweepStart + srcIdx] * decay;
  }

  return CalibrationSweepStimulus(
    sampleRate: sampleRate,
    samples: out,
    noiseStart: noiseStart,
    noiseLength: noiseLength,
    syncStart: chirpOffset,
    syncTemplate: syncTemplate,
    agcLowStart: agcLowStart,
    agcHighStart: agcHighStart,
    agcStepLength: agcStepLength,
    sweepStart: sweepStart,
    sweepLength: sweepLength,
    sweepStartHz: startHz,
    sweepEndHz: endHz,
    inverseSweep: inverseSweep,
  );
}

/// Encodes mono [samples] (`-1.0..+1.0`) as an uncompressed 16-bit PCM WAV file
/// suitable for universal lossless playback via libmpv.
Uint8List encodeMonoWav16(Float32List samples, {int sampleRate = 48000}) {
  final dataBytes = samples.length * 2;
  final out = ByteData(44 + dataBytes);
  void writeAscii(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      out.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  writeAscii(0, 'RIFF');
  out.setUint32(4, 36 + dataBytes, Endian.little);
  writeAscii(8, 'WAVE');
  writeAscii(12, 'fmt ');
  out.setUint32(16, 16, Endian.little); // PCM header size
  out.setUint16(20, 1, Endian.little); // PCM = 1
  out.setUint16(22, 1, Endian.little); // mono
  out.setUint32(24, sampleRate, Endian.little);
  out.setUint32(28, sampleRate * 2, Endian.little); // byte rate
  out.setUint16(32, 2, Endian.little); // block align
  out.setUint16(34, 16, Endian.little); // bits per sample
  writeAscii(36, 'data');
  out.setUint32(40, dataBytes, Endian.little);

  var off = 44;
  for (var i = 0; i < samples.length; i++) {
    final s = samples[i].clamp(-1.0, 1.0);
    final v = (s * 32767.0).round().clamp(-32768, 32767);
    out.setInt16(off, v, Endian.little);
    off += 2;
  }
  return out.buffer.asUint8List();
}

/// Encodes mono [samples] as uncompressed 32-bit IEEE Float WAV.
Uint8List encodeMonoWavFloat32(Float32List samples, {int sampleRate = 48000}) {
  final dataBytes = samples.length * 4;
  final out = ByteData(44 + dataBytes);
  void writeAscii(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      out.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  writeAscii(0, 'RIFF');
  out.setUint32(4, 36 + dataBytes, Endian.little);
  writeAscii(8, 'WAVE');
  writeAscii(12, 'fmt ');
  out.setUint32(16, 16, Endian.little);
  out.setUint16(20, 3, Endian.little); // IEEE float = 3
  out.setUint16(22, 1, Endian.little);
  out.setUint32(24, sampleRate, Endian.little);
  out.setUint32(28, sampleRate * 4, Endian.little);
  out.setUint16(32, 4, Endian.little);
  out.setUint16(34, 32, Endian.little);
  writeAscii(36, 'data');
  out.setUint32(40, dataBytes, Endian.little);

  var off = 44;
  for (var i = 0; i < samples.length; i++) {
    out.setFloat32(off, samples[i], Endian.little);
    off += 4;
  }
  return out.buffer.asUint8List();
}

/// Performs the 4-point Raw Integrity Guard (clipping, SNR, AGC drift, sync alignment).
RawCaptureInspection inspectRawCapture(
  Float32List recorded,
  CalibrationSweepStimulus stim,
) {
  if (recorded.isEmpty) {
    return const RawCaptureInspection(
      peakAmplitude: 0,
      clipped: false,
      noiseFloorDbfs: -120,
      signalRmsDbfs: -120,
      snrDb: 0,
      lowSnr: true,
      agcStepDeltaDb: 0,
      agcDriftDetected: false,
      alignedOffsetSamples: 0,
    );
  }

  var peak = 0.0;
  for (var i = 0; i < recorded.length; i++) {
    final a = recorded[i].abs();
    if (a > peak) peak = a;
  }
  final clipped = peak >= 0.944; // >= -0.5 dBFS

  // Align recording to stimulus via FFT cross-correlation on the sync chirp.
  final alignedOffset = _findSyncLag(recorded, stim);

  double rmsRange(int start, int length) {
    final s = start.clamp(0, recorded.length);
    final e = (start + length).clamp(0, recorded.length);
    if (e <= s) return 1e-9;
    var sum = 0.0;
    for (var i = s; i < e; i++) {
      final v = recorded[i];
      sum += v * v;
    }
    return math.sqrt(sum / (e - s)).clamp(1e-9, 10.0);
  }

  double toDbfs(double rms) => 20.0 * (math.log(rms) / math.ln10);

  // Measure ambient noise floor in the middle 1.0s of the silence window.
  final noiseStart = (stim.noiseStart + alignedOffset + stim.sampleRate * 0.25)
      .round()
      .clamp(0, math.max(0, recorded.length - 1))
      .toInt();
  final noiseRms = rmsRange(noiseStart, (stim.sampleRate * 0.9).round());

  // Measure active sweep RMS.
  final sweepStart = stim.sweepStart + alignedOffset;
  final sweepRms = rmsRange(sweepStart, stim.sweepLength);

  final noiseDbfs = toDbfs(noiseRms);
  final signalDbfs = toDbfs(sweepRms);
  final snrDb = (signalDbfs - noiseDbfs).clamp(-20.0, 120.0);
  final lowSnr = snrDb < 25.0;

  // Measure dual-step 1 kHz AGC reference ratio (ignore 40ms edge transitions).
  final pad = (stim.sampleRate * 0.04).round();
  final coreLen = math.max(64, stim.agcStepLength - 2 * pad);
  final lowRms = rmsRange(stim.agcLowStart + alignedOffset + pad, coreLen);
  final highRms = rmsRange(stim.agcHighStart + alignedOffset + pad, coreLen);
  final measuredStepDb = toDbfs(highRms) - toDbfs(lowRms);
  final agcDelta = (measuredStepDb - 12.0).abs();
  final agcDrift = agcDelta > 1.5;

  return RawCaptureInspection(
    peakAmplitude: peak,
    clipped: clipped,
    noiseFloorDbfs: noiseDbfs,
    signalRmsDbfs: signalDbfs,
    snrDb: snrDb,
    lowSnr: lowSnr,
    agcStepDeltaDb: agcDelta,
    agcDriftDetected: agcDrift,
    alignedOffsetSamples: alignedOffset,
  );
}

/// Runs full acoustic analysis & safe PEQ fitting on one or more lossless
/// mono recordings (supports 1-point or 3-point RMS power averaging).
RoomCalibrationResult analyzeRoomCapture({
  required List<Float32List> recordings,
  required CalibrationSweepStimulus stimulus,
  required String captureSource,
  required bool isLosslessRaw,
  int bitDepth = 32,
  bool allowBypassIntegrityForTesting = false,
}) {
  if (recordings.isEmpty ||
      recordings.any((r) => r.isEmpty || r.any((v) => !v.isFinite))) {
    return RoomCalibrationResult(
      ok: false,
      errorCode: 'empty_capture',
      inspection: const RawCaptureInspection(
        peakAmplitude: 0,
        clipped: false,
        noiseFloorDbfs: -120,
        signalRmsDbfs: -120,
        snrDb: 0,
        lowSnr: true,
        agcStepDeltaDb: 0,
        agcDriftDetected: false,
        alignedOffsetSamples: 0,
      ),
      fittedPeq: const ParametricEqSettings(),
      metadata: RoomCalibrationMetadata(
        calibratedAt: DateTime.now().toUtc(),
        captureSource: captureSource,
        isLosslessRaw: isLosslessRaw,
        sampleRateHz: stimulus.sampleRate,
        bitDepth: bitDepth,
        measuredSnrDb: 0,
        detectedRolloffHz: 55,
      ),
    );
  }

  final grid = roomLogFrequencyGrid(points: 64);
  final curves = <List<double>>[];
  RawCaptureInspection? bestInspection;
  var anyAgcDrift = false;

  for (final rec in recordings) {
    final insp = inspectRawCapture(rec, stimulus);
    bestInspection ??= insp;
    if (insp.snrDb > bestInspection.snrDb) {
      bestInspection = insp;
    }
    if (insp.agcDriftDetected) anyAgcDrift = true;
    if (!allowBypassIntegrityForTesting && insp.clipped) {
      return RoomCalibrationResult(
        ok: false,
        errorCode: 'clipped',
        inspection: insp,
        fittedPeq: const ParametricEqSettings(),
        metadata: RoomCalibrationMetadata(
          calibratedAt: DateTime.now().toUtc(),
          captureSource: captureSource,
          isLosslessRaw: isLosslessRaw,
          sampleRateHz: stimulus.sampleRate,
          bitDepth: bitDepth,
          measuredSnrDb: insp.snrDb,
          detectedRolloffHz: 55,
          agcDriftDetected: insp.agcDriftDetected,
          warnings: const ['clipped'],
        ),
      );
    }
    // A slow input (for example Continuity) can have good SNR while
    // missing the end of the sweep. Never fit the missing samples as silence.
    final truncated =
        insp.alignedOffsetSamples + stimulus.sweepStart + stimulus.sweepLength >
        rec.length;
    if (!allowBypassIntegrityForTesting && (insp.lowSnr || truncated)) {
      return RoomCalibrationResult(
        ok: false,
        errorCode: insp.lowSnr ? 'low_snr' : 'empty_capture',
        inspection: insp,
        fittedPeq: const ParametricEqSettings(),
        metadata: RoomCalibrationMetadata(
          calibratedAt: DateTime.now().toUtc(),
          captureSource: captureSource,
          isLosslessRaw: isLosslessRaw,
          sampleRateHz: stimulus.sampleRate,
          bitDepth: bitDepth,
          measuredSnrDb: insp.snrDb,
          detectedRolloffHz: 55,
          agcDriftDetected: insp.agcDriftDetected,
          warnings: [if (insp.lowSnr) 'low_snr', if (truncated) 'truncated'],
        ),
      );
    }

    curves.add(_extractSmoothedResponseDb(rec, stimulus, insp, grid));
  }

  final insp = bestInspection!;
  final measuredCurve = averageCurvesPowerDb(curves);

  // Normalize curve around midband (250 Hz .. 1500 Hz) average = 0 dB.
  final refDb = _midbandAverageDb(measuredCurve, grid);
  final normalized = [for (final v in measuredCurve) v - refDb];

  return _fitMeasurement(
    normalized,
    insp,
    captureSource,
    isLosslessRaw,
    anyAgcDrift,
    bitDepth,
    stimulus.sampleRate,
    recordings.length,
  );
}

/// A paired Mac receives only a 64-point frequency response and quality flags.
/// It fits its own filters. The phone cannot send filter commands or audio.
Map<String, Object?> roomResponsePayload(RoomCalibrationResult result) {
  if (!result.ok) throw ArgumentError('Invalid room measurement');
  return {
    'curve': result.metadata.measuredCurveDb,
    'snr': result.inspection.snrDb,
    'agc': result.metadata.agcDriftDetected,
  };
}

RoomCalibrationResult? fitPhoneRoomResponse(Map<String, Object?> payload) {
  final values = payload['curve'];
  final snr = payload['snr'];
  final agc = payload['agc'];
  if (values is! List ||
      values.length != 64 ||
      snr is! num ||
      !snr.isFinite ||
      snr < 25 ||
      snr > 120 ||
      agc is! bool) {
    return null;
  }
  final curve = <double>[];
  for (final v in values) {
    if (v is! num || !v.isFinite || v.abs() > 160) return null;
    curve.add(v.toDouble());
  }
  final inspection = RawCaptureInspection(
    peakAmplitude: 0,
    clipped: false,
    noiseFloorDbfs: 0,
    signalRmsDbfs: 0,
    snrDb: snr.toDouble(),
    lowSnr: false,
    agcStepDeltaDb: 0,
    agcDriftDetected: agc,
    alignedOffsetSamples: 0,
  );
  return _fitMeasurement(
    curve,
    inspection,
    'connect_iphone',
    false,
    agc,
    32,
    48000,
    1,
  );
}

RoomCalibrationResult _fitMeasurement(
  List<double> normalized,
  RawCaptureInspection insp,
  String captureSource,
  bool isLosslessRaw,
  bool anyAgcDrift,
  int bitDepth,
  int sampleRate,
  int pointCount,
) {
  final grid = roomLogFrequencyGrid(points: 64);
  final warnings = <String>[];
  // Detect low-frequency physical rolloff (where smoothed energy falls > 12 dB
  // below midband reference).
  final rolloffHz = detectSpeakerRolloffHz(normalized, grid);

  // Conservative mode if OS forced AGC or capture wasn't raw unprocessed.
  final conservative = anyAgcDrift || !isLosslessRaw;
  if (anyAgcDrift) warnings.add('agc_drift');
  if (!isLosslessRaw) warnings.add('non_raw_capture');

  // Target Room House Curve: gentle -0.7 dB/octave downward tilt anchored at 1 kHz.
  final targetCurve = [
    for (final f in grid)
      (-0.7 * (math.log(f / 1000.0) / math.ln2)).clamp(-3.5, 2.5),
  ];

  // Fit 8..10 PeqBands with strict "cut peaks, don't blindly boost dips" rails.
  final bands = fitRoomPeqBands(
    frequencies: grid,
    measuredDb: normalized,
    targetDb: targetCurve,
    rolloffHz: rolloffHz,
    conservative: conservative,
    sampleRate: sampleRate.toDouble(),
    maxBands: 9,
  );

  final peq = ParametricEqSettings(
    enabled: bands.isNotEmpty,
    bands: bands,
    autoPreamp: true,
    clipProtection: true,
  );

  final correctionCurve = evaluateBandsCurveDb(
    bands,
    frequencies: grid,
    sampleRate: sampleRate.toDouble(),
  );
  final predictedCurve = List<double>.generate(
    grid.length,
    (i) => normalized[i] + correctionCurve[i],
    growable: false,
  );

  return RoomCalibrationResult(
    ok: true,
    inspection: insp,
    fittedPeq: peq,
    metadata: RoomCalibrationMetadata(
      calibratedAt: DateTime.now().toUtc(),
      captureSource: captureSource,
      isLosslessRaw: isLosslessRaw,
      sampleRateHz: sampleRate,
      bitDepth: bitDepth,
      measuredSnrDb: insp.snrDb,
      detectedRolloffHz: rolloffHz,
      agcDriftDetected: anyAgcDrift,
      measurementPoints: pointCount,
      measuredCurveDb: normalized,
      predictedCurveDb: predictedCurve,
      warnings: warnings,
    ),
  );
}

/// RMS power average across multiple listening-position dB curves.
List<double> averageCurvesPowerDb(List<List<double>> curves) {
  if (curves.isEmpty) return const [];
  if (curves.length == 1) return List<double>.from(curves.first);
  final n = curves.first.length;
  final out = List<double>.filled(n, 0.0);
  for (var i = 0; i < n; i++) {
    var sumPow = 0.0;
    for (final c in curves) {
      sumPow += math.pow(10.0, c[i] / 10.0).toDouble();
    }
    out[i] =
        10.0 *
        (math.log((sumPow / curves.length).clamp(1e-12, 1e12)) / math.ln10);
  }
  return out;
}

/// Detects the speaker's physical low-frequency rolloff point (`-12 dB` below
/// midband reference), scanning downward from 250 Hz to 20 Hz.
double detectSpeakerRolloffHz(List<double> normalizedDb, List<double> grid) {
  for (var i = grid.length - 1; i >= 0; i--) {
    if (grid[i] > 250.0) continue;
    if (normalizedDb[i] <= -12.0) {
      return double.parse(grid[i].clamp(30.0, 220.0).toStringAsFixed(1));
    }
  }
  return 35.0;
}

/// Fits up to [maxBands] safe peaking/shelf [PeqBand]s to bring [measuredDb]
/// toward [targetDb] while obeying strict acoustic safety rules:
/// - Peaks: max cut `-9.0 dB` (`Q <= 6.0`)
/// - Dips: max boost `+3.5 dB` (`Q <= 2.0`, never fill deep narrow nulls)
/// - Below [rolloffHz]: zero positive boost
/// - Above 12 kHz: capped to `±2.0 dB`
/// - When [conservative] (AGC drift or non-raw mic): `80 Hz..8 kHz`, `±4.0 dB`
List<PeqBand> fitRoomPeqBands({
  required List<double> frequencies,
  required List<double> measuredDb,
  required List<double> targetDb,
  required double rolloffHz,
  bool conservative = false,
  double sampleRate = 48000.0,
  int maxBands = 9,
}) {
  final n = frequencies.length;
  final residual = List<double>.generate(n, (i) => targetDb[i] - measuredDb[i]);
  final minFitHz = conservative ? 80.0 : math.max(32.0, rolloffHz * 0.9);
  final maxFitHz = conservative ? 8000.0 : 14000.0;
  final maxCut = conservative ? -4.0 : -9.0;
  final maxBoost = conservative ? 3.0 : 3.5;

  final bands = <PeqBand>[];

  for (var iter = 0; iter < maxBands; iter++) {
    // Find the frequency bin with the highest weighted residual error.
    var bestIdx = -1;
    var bestScore = 0.75; // Stop if remaining residual < 0.75 dB
    for (var i = 0; i < n; i++) {
      final f = frequencies[i];
      if (f < minFitHz || f > maxFitHz) continue;
      final err = residual[i];
      if (err > 0 && f < rolloffHz) continue; // Never boost below rolloff
      // Prioritize cutting room resonance peaks over filling dips.
      final weight = err < 0 ? 1.15 : 0.75;
      final score = err.abs() * weight;
      if (score > bestScore) {
        bestScore = score;
        bestIdx = i;
      }
    }
    if (bestIdx < 0) break;

    final f0 = frequencies[bestIdx];
    final err = residual[bestIdx];
    final isCut = err < 0;

    // Estimate bandwidth from neighboring bins with the same error sign.
    var left = bestIdx;
    while (left > 0 &&
        (isCut
            ? residual[left - 1] < err * 0.45
            : residual[left - 1] > err * 0.45)) {
      left--;
    }
    var right = bestIdx;
    while (right < n - 1 &&
        (isCut
            ? residual[right + 1] < err * 0.45
            : residual[right + 1] > err * 0.45)) {
      right++;
    }
    final bwOct = (math.log(frequencies[right] / frequencies[left]) / math.ln2)
        .clamp(0.25, 2.2);
    var q = (1.414 / bwOct).clamp(0.7, isCut ? 6.0 : 2.0);
    if (!isCut) q = math.min(q, 2.0);

    var gain = err;
    if (f0 > 12000.0) {
      gain = gain.clamp(-2.0, 2.0);
    } else {
      gain = gain.clamp(maxCut, maxBoost);
    }
    final roundedF0 = double.parse(f0.toStringAsFixed(1));
    if (gain > 0 && roundedF0 < rolloffHz) continue;
    if (gain.abs() < 0.6) break;

    // Coordinate refinement over (gain, Q) minimizing weighted L2 error.
    var bestBand = PeqBand(
      type: PeqFilterType.peaking,
      freqHz: roundedF0,
      gainDb: double.parse(gain.toStringAsFixed(2)),
      q: double.parse(q.toStringAsFixed(2)),
    );
    var bestCost = _fitCost(
      residual,
      frequencies,
      bestBand,
      minFitHz,
      maxFitHz,
      sampleRate,
    );

    for (final qScale in const [0.7, 1.0, 1.35]) {
      final candQ = (q * qScale).clamp(0.7, isCut ? 6.0 : 2.0);
      for (final gScale in const [0.75, 0.9, 1.0]) {
        var candG = (gain * gScale).clamp(maxCut, maxBoost);
        if (f0 > 12000.0) candG = candG.clamp(-2.0, 2.0);
        final cand = PeqBand(
          type: PeqFilterType.peaking,
          freqHz: double.parse(f0.toStringAsFixed(1)),
          gainDb: double.parse(candG.toStringAsFixed(2)),
          q: double.parse(candQ.toStringAsFixed(2)),
        );
        final cost = _fitCost(
          residual,
          frequencies,
          cand,
          minFitHz,
          maxFitHz,
          sampleRate,
        );
        if (cost < bestCost) {
          bestCost = cost;
          bestBand = cand;
        }
      }
    }

    bands.add(bestBand);
    for (var i = 0; i < n; i++) {
      residual[i] -= evaluateBiquadBandDb(
        bestBand,
        frequencies[i],
        sampleRate: sampleRate,
      );
    }
  }

  bands.sort((a, b) => a.freqHz.compareTo(b.freqHz));
  return bands;
}

double _fitCost(
  List<double> residual,
  List<double> freqs,
  PeqBand cand,
  double minHz,
  double maxHz,
  double sampleRate,
) {
  var cost = 0.0;
  for (var i = 0; i < freqs.length; i++) {
    final f = freqs[i];
    if (f < minHz || f > maxHz) continue;
    final after =
        residual[i] - evaluateBiquadBandDb(cand, f, sampleRate: sampleRate);
    cost += after * after;
  }
  return cost;
}

double _midbandAverageDb(List<double> curve, List<double> grid) {
  var sum = 0.0;
  var count = 0;
  for (var i = 0; i < grid.length; i++) {
    if (grid[i] >= 250.0 && grid[i] <= 1500.0) {
      sum += curve[i];
      count++;
    }
  }
  return count > 0 ? sum / count : 0.0;
}

/// Locates the latency lag between stimulus and recording via FFT cross-correlation
/// against the sync chirp template.
int _findSyncLag(Float32List recorded, CalibrationSweepStimulus stim) {
  // Search in [syncStart - 0.5s, syncStart + 1.5s] so Bluetooth/HDMI/Wi-Fi lag works.
  final sr = stim.sampleRate;
  final searchStart = (stim.syncStart - (sr * 0.5).round())
      .clamp(0, math.max(0, recorded.length - 1))
      .toInt();
  final searchEnd =
      (stim.syncStart + stim.syncTemplate.length + (sr * 1.5).round())
          .clamp(searchStart, recorded.length)
          .toInt();
  final segLen = searchEnd - searchStart;
  if (segLen < stim.syncTemplate.length) return 0;

  final fftSize = _nextPow2(segLen + stim.syncTemplate.length);
  final recRe = Float64List(fftSize);
  final recIm = Float64List(fftSize);
  final tplRe = Float64List(fftSize);
  final tplIm = Float64List(fftSize);

  for (var i = 0; i < segLen; i++) {
    recRe[i] = recorded[searchStart + i];
  }
  for (var i = 0; i < stim.syncTemplate.length; i++) {
    tplRe[i] = stim.syncTemplate[i];
  }

  _fft(recRe, recIm, inverse: false);
  _fft(tplRe, tplIm, inverse: false);

  // Cross-correlation = IFFT(FFT(rec) * conj(FFT(tpl)))
  for (var i = 0; i < fftSize; i++) {
    final a = recRe[i];
    final b = recIm[i];
    final c = tplRe[i];
    final d = -tplIm[i];
    recRe[i] = a * c - b * d;
    recIm[i] = a * d + b * c;
  }
  _fft(recRe, recIm, inverse: true);

  var bestIdx = 0;
  var bestVal = -1.0;
  final maxLag = segLen - stim.syncTemplate.length;
  for (var i = 0; i <= maxLag; i++) {
    final v = recRe[i].abs();
    if (v > bestVal) {
      bestVal = v;
      bestIdx = i;
    }
  }
  final detectedSyncPos = searchStart + bestIdx;
  return detectedSyncPos - stim.syncStart;
}

/// Deconvolves the recorded sweep with [stimulus.inverseSweep], applies
/// Frequency-Dependent Windowing (FDW) + psychoacoustic fractional-octave
/// smoothing, and samples the magnitude response onto [grid].
List<double> _extractSmoothedResponseDb(
  Float32List recorded,
  CalibrationSweepStimulus stimulus,
  RawCaptureInspection insp,
  List<double> grid,
) {
  final sr = stimulus.sampleRate;
  final sweepLen = stimulus.sweepLength;
  final tailLen = (sr * 0.4).round();
  final recLen = sweepLen + tailLen;
  final fftSize = _nextPow2(recLen + sweepLen);

  final recRe = Float64List(fftSize);
  final recIm = Float64List(fftSize);
  final invRe = Float64List(fftSize);
  final invIm = Float64List(fftSize);

  final start = stimulus.sweepStart + insp.alignedOffsetSamples;
  for (var i = 0; i < recLen; i++) {
    final idx = start + i;
    if (idx >= 0 && idx < recorded.length) {
      recRe[i] = recorded[idx];
    }
  }
  for (var i = 0; i < sweepLen; i++) {
    invRe[i] = stimulus.inverseSweep[i];
  }

  _fft(recRe, recIm, inverse: false);
  _fft(invRe, invIm, inverse: false);

  for (var i = 0; i < fftSize; i++) {
    final a = recRe[i];
    final b = recIm[i];
    final c = invRe[i];
    final d = invIm[i];
    recRe[i] = a * c - b * d;
    recIm[i] = a * d + b * c;
  }
  _fft(recRe, recIm, inverse: true);

  // Locate main impulse peak around sweepLen - 1.
  final expectedPeak = sweepLen - 1;
  final peakSearchLo = (expectedPeak - (sr * 0.08).round()).clamp(
    0,
    fftSize - 1,
  );
  final peakSearchHi = (expectedPeak + (sr * 0.15).round()).clamp(
    0,
    fftSize - 1,
  );
  var peakIdx = expectedPeak.clamp(0, fftSize - 1);
  var peakVal = 0.0;
  for (var i = peakSearchLo; i <= peakSearchHi; i++) {
    final v = recRe[i].abs();
    if (v > peakVal) {
      peakVal = v;
      peakIdx = i;
    }
  }

  // Two-window FDW approximation:
  // - Long IR window (180 ms) captures room modes below 300 Hz.
  // - Short IR window (22 ms) isolates direct sound + early reflections > 1 kHz.
  // - Crossfade smoothly between 300 Hz and 1000 Hz.
  const irFftSize = 16384; // ~2.93 Hz bin resolution at 48 kHz
  final longMag = _windowedIrSpectrumDb(
    recRe,
    peakIdx,
    preSamples: (sr * 0.005).round(),
    postSamples: (sr * 0.180).round(),
    fftSize: irFftSize,
  );
  final shortMag = _windowedIrSpectrumDb(
    recRe,
    peakIdx,
    preSamples: (sr * 0.003).round(),
    postSamples: (sr * 0.022).round(),
    fftSize: irFftSize,
  );

  // Blend long & short spectra per frequency bin.
  final halfBins = irFftSize ~/ 2;
  final blendedPow = Float64List(halfBins);
  for (var k = 1; k < halfBins; k++) {
    final f = k * sr / irFftSize;
    final double wShort;
    if (f <= 300.0) {
      wShort = 0.0;
    } else if (f >= 1000.0) {
      wShort = 1.0;
    } else {
      wShort = (math.log(f / 300.0) / math.log(1000.0 / 300.0)).clamp(0.0, 1.0);
    }
    final db = longMag[k] * (1.0 - wShort) + shortMag[k] * wShort;
    blendedPow[k] = math.pow(10.0, db / 10.0).toDouble();
  }

  // Psychoacoustic fractional-octave smoothing onto the 64-point log grid:
  // < 300 Hz: 1/12 oct, 300..2000 Hz: 1/6 oct, > 2000 Hz: 1/3 oct.
  final smoothed = List<double>.filled(grid.length, 0.0);
  for (var i = 0; i < grid.length; i++) {
    final f = grid[i];
    final fracOct = f < 300.0
        ? (1.0 / 12.0)
        : (f < 2000.0 ? (1.0 / 6.0) : (1.0 / 3.0));
    final halfFactor = math.pow(2.0, fracOct / 2.0).toDouble();
    final fLo = f / halfFactor;
    final fHi = f * halfFactor;
    final kLo = (fLo * irFftSize / sr).floor().clamp(1, halfBins - 1);
    final kHi = (fHi * irFftSize / sr).ceil().clamp(kLo, halfBins - 1);
    var sum = 0.0;
    for (var k = kLo; k <= kHi; k++) {
      sum += blendedPow[k];
    }
    final avgPow = (sum / (kHi - kLo + 1)).clamp(1e-18, 1e18);
    smoothed[i] = 10.0 * (math.log(avgPow) / math.ln10);
  }
  return smoothed;
}

Float64List _windowedIrSpectrumDb(
  Float64List ir,
  int peakIdx, {
  required int preSamples,
  required int postSamples,
  required int fftSize,
}) {
  final re = Float64List(fftSize);
  final im = Float64List(fftSize);
  final start = peakIdx - preSamples;
  final total = math.min(preSamples + postSamples, fftSize);
  for (var i = 0; i < total; i++) {
    final src = start + i;
    if (src < 0 || src >= ir.length) continue;
    double w = 1.0;
    if (i < preSamples) {
      // Half-Hann rise before direct arrival
      w = 0.5 * (1.0 - math.cos(math.pi * i / math.max(1, preSamples)));
    } else {
      // Half-Hann decay after direct arrival
      final p = (i - preSamples) / math.max(1, postSamples);
      w = 0.5 * (1.0 + math.cos(math.pi * p.clamp(0.0, 1.0)));
    }
    re[i] = ir[src] * w;
  }
  _fft(re, im, inverse: false);
  final half = fftSize ~/ 2;
  final out = Float64List(half);
  for (var k = 0; k < half; k++) {
    final mag2 = (re[k] * re[k] + im[k] * im[k]).clamp(1e-24, 1e24);
    out[k] = 10.0 * (math.log(mag2) / math.ln10);
  }
  return out;
}

int _nextPow2(int n) {
  var p = 1;
  while (p < n) {
    p <<= 1;
  }
  return p;
}

/// Iterative in-place Radix-2 Cooley-Tukey FFT (`inverse: true` divides by N).
void _fft(Float64List re, Float64List im, {required bool inverse}) {
  final n = re.length;
  // Bit-reversal permutation
  var j = 0;
  for (var i = 1; i < n; i++) {
    var bit = n >> 1;
    while ((j & bit) != 0) {
      j ^= bit;
      bit >>= 1;
    }
    j ^= bit;
    if (i < j) {
      final tr = re[i];
      re[i] = re[j];
      re[j] = tr;
      final ti = im[i];
      im[i] = im[j];
      im[j] = ti;
    }
  }

  final sign = inverse ? 1.0 : -1.0;
  for (var len = 2; len <= n; len <<= 1) {
    final half = len >> 1;
    final ang = sign * 2.0 * math.pi / len;
    final wLenRe = math.cos(ang);
    final wLenIm = math.sin(ang);
    for (var i = 0; i < n; i += len) {
      var wRe = 1.0;
      var wIm = 0.0;
      for (var k = 0; k < half; k++) {
        final uRe = re[i + k];
        final uIm = im[i + k];
        final vRe = re[i + k + half] * wRe - im[i + k + half] * wIm;
        final vIm = re[i + k + half] * wIm + im[i + k + half] * wRe;
        re[i + k] = uRe + vRe;
        im[i + k] = uIm + vIm;
        re[i + k + half] = uRe - vRe;
        im[i + k + half] = uIm - vIm;
        final nextRe = wRe * wLenRe - wIm * wLenIm;
        wIm = wRe * wLenIm + wIm * wLenRe;
        wRe = nextRe;
      }
    }
  }

  if (inverse) {
    final invN = 1.0 / n;
    for (var i = 0; i < n; i++) {
      re[i] *= invN;
      im[i] *= invN;
    }
  }
}

/// Output of HomePod-style music-driven room sensing (no test sweep required).
class MusicSensingResult {
  const MusicSensingResult({
    required this.ok,
    required this.coherenceScore,
    required this.activeFrames,
    required this.alignedLagSamples,
    required this.fittedPeq,
    required this.metadata,
    this.errorCode,
  });

  final bool ok;
  final double coherenceScore;
  final int activeFrames;
  final int alignedLagSamples;
  final ParametricEqSettings fittedPeq;
  final RoomCalibrationMetadata metadata;

  /// `null` on success, or `'clipped' | 'no_music_signal' | 'low_coherence' | 'empty_capture'`.
  final String? errorCode;
}

/// HomePod-style dual-channel transfer-function room sensing using normal music
/// playback: compares digital playback [reference] (WASAPI loopback) against
/// raw room [microphone] capture via Welch cross-spectral estimation:
/// `H1(f) = Sxy(f) / Sxx(f)` with coherence gating `gamma^2(f)`.
///
/// Automatically rejects ambient talking, keyboard clicks, and silence.
MusicSensingResult analyzeMusicSensingCapture({
  required Float32List reference,
  required Float32List microphone,
  required bool isLosslessRaw,
  int sampleRate = 48000,
  int bitDepth = 32,
}) {
  final n = math.min(reference.length, microphone.length);
  if (n < 8192) {
    return MusicSensingResult(
      ok: false,
      errorCode: 'empty_capture',
      coherenceScore: 0,
      activeFrames: 0,
      alignedLagSamples: 0,
      fittedPeq: const ParametricEqSettings(),
      metadata: RoomCalibrationMetadata(
        calibratedAt: DateTime.now().toUtc(),
        captureSource: 'music_sensing',
        isLosslessRaw: isLosslessRaw,
        sampleRateHz: sampleRate,
        bitDepth: bitDepth,
        measuredSnrDb: 0,
        detectedRolloffHz: 55,
      ),
    );
  }

  // Clipping guard on microphone capture
  var micPeak = 0.0;
  for (var i = 0; i < n; i++) {
    final a = microphone[i].abs();
    if (a > micPeak) micPeak = a;
  }
  if (micPeak >= 0.96) {
    return MusicSensingResult(
      ok: false,
      errorCode: 'clipped',
      coherenceScore: 0,
      activeFrames: 0,
      alignedLagSamples: 0,
      fittedPeq: const ParametricEqSettings(),
      metadata: RoomCalibrationMetadata(
        calibratedAt: DateTime.now().toUtc(),
        captureSource: 'music_sensing',
        isLosslessRaw: isLosslessRaw,
        sampleRateHz: sampleRate,
        bitDepth: bitDepth,
        measuredSnrDb: 0,
        detectedRolloffHz: 55,
        warnings: const ['clipped'],
      ),
    );
  }

  // 1. Align acoustic + OS loopback delay between reference and microphone
  // using 4x downsampled FFT cross-correlation over the loudest 2s segment.
  final lag = _estimateMusicLag(reference, microphone, n, sampleRate);

  // 2. Welch 50%-overlap cross-spectral accumulation (4096-sample Hann frames)
  const fftSize = 4096;
  const hop = fftSize ~/ 2;
  const half = fftSize ~/ 2;
  final hann = Float64List(fftSize);
  for (var i = 0; i < fftSize; i++) {
    hann[i] = 0.5 * (1.0 - math.cos(2.0 * math.pi * i / (fftSize - 1)));
  }

  final sxx = Float64List(half);
  final syy = Float64List(half);
  final sxyRe = Float64List(half);
  final sxyIm = Float64List(half);

  final xRe = Float64List(fftSize);
  final xIm = Float64List(fftSize);
  final yRe = Float64List(fftSize);
  final yIm = Float64List(fftSize);

  var activeFrames = 0;
  final startOff = math.max(0, -lag);
  final endOff = math.min(n, n - lag) - fftSize;
  for (var pos = startOff; pos <= endOff; pos += hop) {
    var refSq = 0.0;
    var micSq = 0.0;
    for (var i = 0; i < fftSize; i++) {
      final xr = reference[pos + i];
      final yr = microphone[pos + lag + i];
      refSq += xr * xr;
      micSq += yr * yr;
    }
    final refRms = math.sqrt(refSq / fftSize);
    final micRms = math.sqrt(micSq / fftSize);
    // Skip silent / paused music frames
    if (refRms < 0.005 || micRms < 0.0005) continue;

    activeFrames++;
    for (var i = 0; i < fftSize; i++) {
      final w = hann[i];
      xRe[i] = reference[pos + i] * w;
      xIm[i] = 0.0;
      yRe[i] = microphone[pos + lag + i] * w;
      yIm[i] = 0.0;
    }
    _fft(xRe, xIm, inverse: false);
    _fft(yRe, yIm, inverse: false);

    for (var k = 1; k < half; k++) {
      final xr = xRe[k];
      final xi = xIm[k];
      final yr = yRe[k];
      final yi = yIm[k];
      sxx[k] += xr * xr + xi * xi;
      syy[k] += yr * yr + yi * yi;
      // conj(X) * Y = (xr - j xi)(yr + j yi)
      sxyRe[k] += xr * yr + xi * yi;
      sxyIm[k] += xr * yi - xi * yr;
    }
  }

  if (activeFrames < 6) {
    return MusicSensingResult(
      ok: false,
      errorCode: 'no_music_signal',
      coherenceScore: 0,
      activeFrames: activeFrames,
      alignedLagSamples: lag,
      fittedPeq: const ParametricEqSettings(),
      metadata: RoomCalibrationMetadata(
        calibratedAt: DateTime.now().toUtc(),
        captureSource: 'music_sensing',
        isLosslessRaw: isLosslessRaw,
        sampleRateHz: sampleRate,
        bitDepth: bitDepth,
        measuredSnrDb: 0,
        detectedRolloffHz: 55,
      ),
    );
  }

  // 3. Compute coherence gamma^2(k) and H1 magnitude |Sxy| / Sxx
  final coh = Float64List(half);
  final h1Mag2 = Float64List(half);
  var cohWeightedSum = 0.0;
  var cohWeightTotal = 0.0;

  for (var k = 1; k < half; k++) {
    final denom = sxx[k] * syy[k];
    if (denom <= 1e-18 || sxx[k] <= 1e-12) continue;
    final magSxy2 = sxyRe[k] * sxyRe[k] + sxyIm[k] * sxyIm[k];
    final g2 = (magSxy2 / denom).clamp(0.0, 1.0);
    coh[k] = g2;
    h1Mag2[k] = magSxy2 / (sxx[k] * sxx[k]);

    final f = k * sampleRate / fftSize;
    if (f >= 80.0 && f <= 8000.0) {
      final w = math.log(1.0 + sxx[k] * 100.0);
      cohWeightedSum += g2 * w;
      cohWeightTotal += w;
    }
  }

  final overallCoherence = cohWeightTotal > 0
      ? (cohWeightedSum / cohWeightTotal).clamp(0.0, 1.0)
      : 0.0;

  if (overallCoherence < 0.22) {
    return MusicSensingResult(
      ok: false,
      errorCode: 'low_coherence',
      coherenceScore: overallCoherence,
      activeFrames: activeFrames,
      alignedLagSamples: lag,
      fittedPeq: const ParametricEqSettings(),
      metadata: RoomCalibrationMetadata(
        calibratedAt: DateTime.now().toUtc(),
        captureSource: 'music_sensing',
        isLosslessRaw: isLosslessRaw,
        sampleRateHz: sampleRate,
        bitDepth: bitDepth,
        measuredSnrDb: 0,
        detectedRolloffHz: 55,
        coherenceScore: overallCoherence,
      ),
    );
  }

  // 4. Coherence-weighted psychoacoustic fractional-octave smoothing onto 64-pt log grid
  final grid = roomLogFrequencyGrid(points: 64);
  final rawCurveDb = List<double>.filled(grid.length, 0.0);
  final binConf = List<double>.filled(grid.length, 0.0);

  for (var i = 0; i < grid.length; i++) {
    final f = grid[i];
    final fracOct = f < 300.0
        ? (1.0 / 8.0)
        : (f < 2000.0 ? (1.0 / 6.0) : (1.0 / 3.0));
    final halfFactor = math.pow(2.0, fracOct / 2.0).toDouble();
    final kLo = (f / halfFactor * fftSize / sampleRate).floor().clamp(
      1,
      half - 1,
    );
    final kHi = (f * halfFactor * fftSize / sampleRate).ceil().clamp(
      kLo,
      half - 1,
    );

    var wSum = 0.0;
    var pSum = 0.0;
    var cSum = 0.0;
    var cCnt = 0;
    for (var k = kLo; k <= kHi; k++) {
      final c = coh[k];
      cSum += c;
      cCnt++;
      if (c < 0.22 || h1Mag2[k] <= 1e-18) continue;
      final w = c * c;
      pSum += h1Mag2[k] * w;
      wSum += w;
    }
    binConf[i] = cCnt > 0 ? (cSum / cCnt).clamp(0.0, 1.0) : 0.0;
    if (wSum > 1e-9) {
      rawCurveDb[i] =
          10.0 * (math.log((pSum / wSum).clamp(1e-18, 1e18)) / math.ln10);
    } else {
      rawCurveDb[i] = 0.0;
    }
  }

  // Normalize around midband (250..1500 Hz) high-coherence reference
  var refSum = 0.0;
  var refW = 0.0;
  for (var i = 0; i < grid.length; i++) {
    if (grid[i] >= 250.0 && grid[i] <= 1500.0 && binConf[i] >= 0.25) {
      refSum += rawCurveDb[i] * binConf[i];
      refW += binConf[i];
    }
  }
  final midRef = refW > 0 ? refSum / refW : 0.0;

  // Target Room House Curve (-0.7 dB/oct anchored at 1 kHz)
  final targetCurve = [
    for (final f in grid)
      (-0.7 * (math.log(f / 1000.0) / math.ln2)).clamp(-3.5, 2.5),
  ];

  // Confidence-shrink unexcited frequency bands smoothly toward target so we
  // never invent boosts/cuts where the song had no energy.
  final measuredNorm = List<double>.generate(grid.length, (i) {
    final c = ((binConf[i] - 0.18) / 0.45).clamp(0.0, 1.0);
    final raw = (rawCurveDb[i] - midRef).clamp(-18.0, 18.0);
    return targetCurve[i] * (1.0 - c) + raw * c;
  });

  final rolloffHz = detectSpeakerRolloffHz(measuredNorm, grid);
  final estimatedSnrDb = overallCoherence >= 0.995
      ? 46.0
      : (10.0 *
                    (math.log(overallCoherence / (1.0 - overallCoherence)) /
                        math.ln10) +
                18.0)
            .clamp(15.0, 52.0);

  final bands = fitRoomPeqBands(
    frequencies: grid,
    measuredDb: measuredNorm,
    targetDb: targetCurve,
    rolloffHz: rolloffHz,
    conservative: !isLosslessRaw || overallCoherence < 0.45,
    sampleRate: sampleRate.toDouble(),
    maxBands: 8,
  );
  final peq = ParametricEqSettings(
    enabled: bands.isNotEmpty,
    bands: bands,
    autoPreamp: true,
    clipProtection: true,
  );
  final corr = evaluateBandsCurveDb(
    bands,
    frequencies: grid,
    sampleRate: sampleRate.toDouble(),
  );
  final predicted = List<double>.generate(
    grid.length,
    (i) => measuredNorm[i] + corr[i],
    growable: false,
  );

  return MusicSensingResult(
    ok: true,
    coherenceScore: overallCoherence,
    activeFrames: activeFrames,
    alignedLagSamples: lag,
    fittedPeq: peq,
    metadata: RoomCalibrationMetadata(
      calibratedAt: DateTime.now().toUtc(),
      captureSource: 'music_sensing',
      isLosslessRaw: isLosslessRaw,
      sampleRateHz: sampleRate,
      bitDepth: bitDepth,
      measuredSnrDb: estimatedSnrDb,
      detectedRolloffHz: rolloffHz,
      measurementPoints: 1,
      coherenceScore: overallCoherence,
      measuredCurveDb: measuredNorm,
      predictedCurveDb: predicted,
      warnings: isLosslessRaw ? const [] : const ['non_raw_capture'],
    ),
  );
}

/// Single-microphone ambient music room sensing (used on Android when OS does
/// not provide background loopback): rejects transient spikes (talking/claps),
/// compares long-term playing music spectrum against the universal -3 dB/oct
/// pink music tilt, and conservatively tames room boom & boxy peaks.
MusicSensingResult analyzeAmbientMusicCapture({
  required Float32List microphone,
  required bool isLosslessRaw,
  int sampleRate = 48000,
  int bitDepth = 32,
}) {
  if (microphone.length < 8192 || microphone.any((v) => !v.isFinite)) {
    return MusicSensingResult(
      ok: false,
      errorCode: 'empty_capture',
      coherenceScore: 0,
      activeFrames: 0,
      alignedLagSamples: 0,
      fittedPeq: const ParametricEqSettings(),
      metadata: RoomCalibrationMetadata(
        calibratedAt: DateTime.now().toUtc(),
        captureSource: 'ambient_music',
        isLosslessRaw: isLosslessRaw,
        sampleRateHz: sampleRate,
        bitDepth: bitDepth,
        measuredSnrDb: 0,
        detectedRolloffHz: 60,
      ),
    );
  }

  const fftSize = 4096;
  const hop = fftSize ~/ 2;
  const half = fftSize ~/ 2;
  final frameRms = <double>[];
  final frameStarts = <int>[];
  var peak = 0.0;

  for (var pos = 0; pos + fftSize <= microphone.length; pos += hop) {
    var sq = 0.0;
    for (var i = 0; i < fftSize; i++) {
      final v = microphone[pos + i];
      final a = v.abs();
      if (a > peak) peak = a;
      sq += v * v;
    }
    final rms = math.sqrt(sq / fftSize);
    if (rms >= 0.002) {
      frameRms.add(rms);
      frameStarts.add(pos);
    }
  }
  if (peak >= 0.96) {
    return MusicSensingResult(
      ok: false,
      errorCode: 'clipped',
      coherenceScore: 0,
      activeFrames: 0,
      alignedLagSamples: 0,
      fittedPeq: const ParametricEqSettings(),
      metadata: RoomCalibrationMetadata(
        calibratedAt: DateTime.now().toUtc(),
        captureSource: 'ambient_music',
        isLosslessRaw: isLosslessRaw,
        sampleRateHz: sampleRate,
        bitDepth: bitDepth,
        measuredSnrDb: 0,
        detectedRolloffHz: 60,
        warnings: const ['clipped'],
      ),
    );
  }
  // Reject a few isolated sounds in a mostly silent capture.
  if (frameRms.length < 8 || frameRms.length * hop < microphone.length ~/ 3) {
    return MusicSensingResult(
      ok: false,
      errorCode: 'no_music_signal',
      coherenceScore: 0,
      activeFrames: frameRms.length,
      alignedLagSamples: 0,
      fittedPeq: const ParametricEqSettings(),
      metadata: RoomCalibrationMetadata(
        calibratedAt: DateTime.now().toUtc(),
        captureSource: 'ambient_music',
        isLosslessRaw: isLosslessRaw,
        sampleRateHz: sampleRate,
        bitDepth: bitDepth,
        measuredSnrDb: 0,
        detectedRolloffHz: 60,
      ),
    );
  }

  final sortedRms = List<double>.from(frameRms)..sort();
  final medianRms = sortedRms[sortedRms.length ~/ 2];
  final hann = Float64List(fftSize);
  for (var i = 0; i < fftSize; i++) {
    hann[i] = 0.5 * (1.0 - math.cos(2.0 * math.pi * i / (fftSize - 1)));
  }

  final avgPow = Float64List(half);
  final re = Float64List(fftSize);
  final im = Float64List(fftSize);
  var kept = 0;
  for (var idx = 0; idx < frameStarts.length; idx++) {
    // Reject loud transient outliers (claps, sudden voices)
    if (frameRms[idx] > medianRms * 2.4) continue;
    final pos = frameStarts[idx];
    for (var i = 0; i < fftSize; i++) {
      re[i] = microphone[pos + i] * hann[i];
      im[i] = 0.0;
    }
    _fft(re, im, inverse: false);
    for (var k = 1; k < half; k++) {
      avgPow[k] += re[k] * re[k] + im[k] * im[k];
    }
    kept++;
  }

  if (kept < 6) {
    return MusicSensingResult(
      ok: false,
      errorCode: 'low_coherence',
      coherenceScore: 0.2,
      activeFrames: kept,
      alignedLagSamples: 0,
      fittedPeq: const ParametricEqSettings(),
      metadata: RoomCalibrationMetadata(
        calibratedAt: DateTime.now().toUtc(),
        captureSource: 'ambient_music',
        isLosslessRaw: isLosslessRaw,
        sampleRateHz: sampleRate,
        bitDepth: bitDepth,
        measuredSnrDb: 0,
        detectedRolloffHz: 60,
      ),
    );
  }

  final grid = roomLogFrequencyGrid(points: 64);
  final measured = List<double>.filled(grid.length, 0.0);
  for (var i = 0; i < grid.length; i++) {
    final f = grid[i];
    final halfFactor = math.pow(2.0, 1.0 / 6.0).toDouble();
    final kLo = (f / halfFactor * fftSize / sampleRate).floor().clamp(
      1,
      half - 1,
    );
    final kHi = (f * halfFactor * fftSize / sampleRate).ceil().clamp(
      kLo,
      half - 1,
    );
    var sum = 0.0;
    for (var k = kLo; k <= kHi; k++) {
      sum += avgPow[k] / kept;
    }
    final avg = (sum / (kHi - kLo + 1)).clamp(1e-18, 1e18);
    // Remove standard -3.0 dB/oct music pink tilt so flat room reads ~0 dB
    final pinkCompDb = 3.0 * (math.log(f / 1000.0) / math.ln2);
    measured[i] = 10.0 * (math.log(avg) / math.ln10) + pinkCompDb;
  }

  final refDb = _midbandAverageDb(measured, grid);
  final normalized = [for (final v in measured) (v - refDb).clamp(-15.0, 15.0)];
  final rolloffHz = detectSpeakerRolloffHz(normalized, grid);
  final targetCurve = [
    for (final f in grid)
      (-0.7 * (math.log(f / 1000.0) / math.ln2)).clamp(-3.5, 2.5),
  ];

  // Always conservative for single-mic music sensing so song genre doesn't over-EQ
  final bands = fitRoomPeqBands(
    frequencies: grid,
    measuredDb: normalized,
    targetDb: targetCurve,
    rolloffHz: rolloffHz,
    conservative: true,
    sampleRate: sampleRate.toDouble(),
    maxBands: 6,
  );
  final peq = ParametricEqSettings(
    enabled: bands.isNotEmpty,
    bands: bands,
    autoPreamp: true,
    clipProtection: true,
  );
  final corr = evaluateBandsCurveDb(
    bands,
    frequencies: grid,
    sampleRate: sampleRate.toDouble(),
  );
  final predicted = List<double>.generate(
    grid.length,
    (i) => normalized[i] + corr[i],
    growable: false,
  );

  final confidence = (kept / math.max(12, frameStarts.length)).clamp(
    0.45,
    0.78,
  );
  return MusicSensingResult(
    ok: true,
    coherenceScore: confidence,
    activeFrames: kept,
    alignedLagSamples: 0,
    fittedPeq: peq,
    metadata: RoomCalibrationMetadata(
      calibratedAt: DateTime.now().toUtc(),
      captureSource: 'ambient_music',
      isLosslessRaw: isLosslessRaw,
      sampleRateHz: sampleRate,
      bitDepth: bitDepth,
      measuredSnrDb: 0, // A single ambient track has no noise-only reference.
      detectedRolloffHz: rolloffHz,
      measurementPoints: 1,
      coherenceScore: confidence,
      measuredCurveDb: normalized,
      predictedCurveDb: predicted,
      warnings: isLosslessRaw ? const [] : const ['non_raw_capture'],
    ),
  );
}

/// Estimates sample lag (microphone behind reference) in `[0 .. 180 ms]` using
/// FFT cross-correlation on an energetic 1.5s music segment.
int _estimateMusicLag(
  Float32List reference,
  Float32List microphone,
  int length,
  int sampleRate,
) {
  final segLen = math.min((sampleRate * 1.5).round(), length);
  if (segLen < 2048) return 0;

  // Pick the most energetic 1.5s slice of reference music for sharp correlation.
  var bestStart = 0;
  var bestEnergy = -1.0;
  final step = math.max(1, (sampleRate * 0.5).round());
  for (var s = 0; s + segLen <= length; s += step) {
    var e = 0.0;
    for (var i = 0; i < segLen; i += 8) {
      final v = reference[s + i];
      e += v * v;
    }
    if (e > bestEnergy) {
      bestEnergy = e;
      bestStart = s;
    }
  }

  final fftSize = _nextPow2(segLen * 2);
  final refRe = Float64List(fftSize);
  final refIm = Float64List(fftSize);
  final micRe = Float64List(fftSize);
  final micIm = Float64List(fftSize);

  for (var i = 0; i < segLen; i++) {
    refRe[i] = reference[bestStart + i];
    micRe[i] = microphone[bestStart + i];
  }

  _fft(refRe, refIm, inverse: false);
  _fft(micRe, micIm, inverse: false);

  // GCC-PHAT normalized cross-correlation (sharp acoustic direct-arrival peak!)
  for (var i = 0; i < fftSize; i++) {
    final a = micRe[i];
    final b = micIm[i];
    final c = refRe[i];
    final d = -refIm[i]; // conj(Ref)
    final re = a * c - b * d;
    final im = a * d + b * c;
    final mag = math.sqrt(re * re + im * im) + 1e-6;
    micRe[i] = re / mag;
    micIm[i] = im / mag;
  }
  _fft(micRe, micIm, inverse: true);

  final maxLag = math.min((sampleRate * 0.18).round(), segLen ~/ 2);
  var bestLag = 0;
  var bestPeak = -1.0;
  // Check positive lags (mic after ref: 0..maxLag) and small negative buffer skew (-20ms..0)
  for (var lag = 0; lag <= maxLag; lag++) {
    final v = micRe[lag].abs();
    if (v > bestPeak) {
      bestPeak = v;
      bestLag = lag;
    }
  }
  final maxNegLag = math.min((sampleRate * 0.02).round(), fftSize ~/ 4);
  for (var neg = 1; neg <= maxNegLag; neg++) {
    final v = micRe[fftSize - neg].abs();
    if (v > bestPeak) {
      bestPeak = v;
      bestLag = -neg;
    }
  }
  return bestLag;
}
