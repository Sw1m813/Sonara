// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

/// Applies a single biquad filter in the time domain to simulate a real room/speaker.
Float32List _applyBiquadTimeDomain(
  Float32List input,
  PeqBand band, {
  double sampleRate = 48000.0,
}) {
  final f0 = band.freqHz;
  final q = band.q;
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
    case PeqFilterType.highpass:
      b0 = (1.0 + cosW0) / 2.0;
      b1 = -(1.0 + cosW0);
      b2 = (1.0 + cosW0) / 2.0;
      a0 = 1.0 + alpha;
      a1 = -2.0 * cosW0;
      a2 = 1.0 - alpha;
    default:
      return Float32List.fromList(input);
  }
  b0 /= a0;
  b1 /= a0;
  b2 /= a0;
  a1 /= a0;
  a2 /= a0;

  final out = Float32List(input.length);
  var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0;
  for (var i = 0; i < input.length; i++) {
    final x0 = input[i];
    final y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
    out[i] = y0;
    x2 = x1;
    x1 = x0;
    y2 = y1;
    y1 = y0;
  }
  return out;
}

void main() {
  group('RoomAcoustics models & filter chains', () {
    test('JSON serialization round-trips store and profiles accurately', () {
      final store = RoomAcousticsStore(
        experimentalEnabled: true,
        roomAcousticsEnabled: true,
        autoSwitchByDevice: true,
        autoBypassHeadphones: true,
        activeRoomId: 'living',
        rooms: [
          RoomAcousticProfile(
            id: 'living',
            name: '客厅电视',
            iconKey: 'tv',
            boundDeviceIds: const ['wasapi/{speaker-1}'],
            calibrationStrength: 0.9,
            tonePreference: RoomTonePreference.cinema,
            placement: SpeakerPlacement.nearWall,
            adaptiveLoudnessEnabled: true,
            wallBassTrimDb: -2.0,
            vocalClarityDb: 1.5,
            calibrationPeq: const ParametricEqSettings(
              enabled: true,
              bands: [
                PeqBand(freqHz: 115, gainDb: -5.5, q: 2.8),
                PeqBand(freqHz: 320, gainDb: -3.2, q: 2.1),
              ],
            ),
            metadata: RoomCalibrationMetadata(
              calibratedAt: DateTime.utc(2026, 12, 30, 4, 0, 0),
              captureSource: 'local_mic',
              isLosslessRaw: true,
              sampleRateHz: 48000,
              bitDepth: 32,
              measuredSnrDb: 46.2,
              detectedRolloffHz: 62.0,
              measurementPoints: 3,
              measuredCurveDb: const [0.0, 2.5, -1.0],
              predictedCurveDb: const [0.0, 0.3, -0.4],
            ),
          ),
        ],
      );

      final restored = RoomAcousticsStore.fromJson(store.toJson());
      expect(restored.experimentalEnabled, isTrue);
      expect(restored.roomAcousticsEnabled, isTrue);
      expect(restored.activeRoom?.id, 'living');
      expect(restored.activeRoom?.name, '客厅电视');
      expect(restored.activeRoom?.boundDeviceIds, ['wasapi/{speaker-1}']);
      expect(restored.activeRoom?.tonePreference, RoomTonePreference.cinema);
      expect(restored.activeRoom?.placement, SpeakerPlacement.nearWall);
      expect(restored.activeRoom?.wallBassTrimDb, closeTo(-2.0, 0.01));
      expect(restored.activeRoom?.vocalClarityDb, closeTo(1.5, 0.01));
      expect(restored.activeRoom?.calibrationPeq.bands.length, 2);
      expect(restored.activeRoom?.metadata?.isLosslessRaw, isTrue);
      expect(restored.activeRoom?.metadata?.measurementPoints, 3);
      expect(restored.findRoomForDevice('wasapi/{speaker-1}')?.id, 'living');
    });

    test('room and loudness filter chains use isolated labels and stripped FFmpeg fallback', () {
      const profile = RoomAcousticProfile(
        id: 'tv',
        name: 'TV',
        placement: SpeakerPlacement.tvBuiltIn,
        tonePreference: RoomTonePreference.cinema,
        calibrationStrength: 1.0,
      );
      final peq = synthesizeRoomPeq(profile);
      final roomFull = buildMpvRoomFilterChain(peq);
      expect(roomFull, contains('@ypmroom0:'));
      expect(roomFull, isNot(contains('@ypmeq')));
      expect(roomFull, isNot(contains('@ypmpeq')));

      // Stripped FFmpeg (equalizer only) must never emit highpass/highshelf
      final roomStripped = buildMpvRoomFilterChain(
        peq,
        supportedFilters: const {'equalizer'},
      );
      expect(roomStripped, contains('@ypmroom'));
      expect(roomStripped, isNot(contains('lavfi-highpass')));
      expect(roomStripped, isNot(contains('lavfi-highshelf')));

      final loudBands = computeAdaptiveLoudnessBands(
        volume: 0.35,
        rolloffHz: 60.0,
      );
      expect(loudBands.length, 3);
      final loudChain = buildMpvLoudnessFilterChain(loudBands, enabled: true);
      expect(loudChain, contains('@ypmloud0:lavfi-equalizer='));
      expect(loudChain, contains('@ypmloud1:lavfi-equalizer='));
      expect(loudChain, contains('@ypmloud2:lavfi-equalizer='));
    });

    test('adaptive loudness is flat >= 75%, boosts smoothly at low volume, caps in night mode', () {
      final highVol = computeAdaptiveLoudnessBands(volume: 0.80);
      expect(highVol.every((b) => b.gainDb == 0.0), isTrue);

      final midVol = computeAdaptiveLoudnessBands(volume: 0.45);
      final lowVol = computeAdaptiveLoudnessBands(volume: 0.22);
      expect(midVol[0].gainDb, greaterThan(0.5));
      expect(lowVol[0].gainDb, greaterThan(midVol[0].gainDb));
      expect(lowVol[0].gainDb, lessThanOrEqualTo(5.5));
      expect(lowVol[2].gainDb, lessThanOrEqualTo(2.0));

      final nightLow = computeAdaptiveLoudnessBands(
        volume: 0.22,
        nightMode: true,
      );
      expect(nightLow[0].gainDb, lessThanOrEqualTo(1.5));

      final headroom = computeCombinedRoomHeadroomDb(
        roomPeq: const ParametricEqSettings(enabled: false),
        loudnessBands: lowVol,
        loudnessActive: true,
      );
      expect(headroom, lessThan(-4.0));
    });

    test('headphone heuristic identifies headphones without false positives on speakers', () {
      expect(
        isLikelyHeadphoneDevice(
          const AudioDeviceInfo(id: 'bt/1', description: 'AirPods Pro'),
        ),
        isTrue,
      );
      expect(
        isLikelyHeadphoneDevice(
          const AudioDeviceInfo(id: 'wasapi/2', description: 'Sony WH-1000XM5 耳机'),
        ),
        isTrue,
      );
      expect(
        isLikelyHeadphoneDevice(
          const AudioDeviceInfo(
            id: 'wasapi/3',
            description: 'Speakers (Realtek Audio)',
          ),
        ),
        isFalse,
      );
    });

    test('SignalPathInfo reflects room acoustics and disables bit-perfect', () {
      const info = SignalPathInfo(
        sourceLabel: 'Local',
        codec: 'flac',
        inputSampleRate: 48000,
        outputSampleRate: 48000,
        exclusiveActive: true,
        bitPerfectRequested: true,
        roomProfileName: '书房桌面',
        roomCalibrationActive: true,
        adaptiveLoudnessActive: true,
      );
      expect(info.isBitPerfect, isFalse);
      final dsp = info.buildStages().firstWhere(
        (s) => s.kind == SignalPathStageKind.dsp,
      );
      expect(dsp.detail, contains('Room Acoustics (书房桌面)'));
      expect(dsp.detail, contains('Adaptive Loudness'));
    });
  });

  group('Room Calibration DSP engine', () {
    test('loopback simulation aligns lag, detects peaks, and converges residual', () {
      final stim = generateCalibrationSweep(sampleRate: 48000);
      expect(stim.durationSeconds, closeTo(6.5, 0.05));

      // Simulate a real room + desktop speaker:
      // 1) Highpass rolloff at 75 Hz (speaker physics)
      // 2) +6.5 dB room resonance mode at 140 Hz (Q=3.0)
      // 3) +5.0 dB desk bounce peak at 360 Hz (Q=2.2)
      var sim = _applyBiquadTimeDomain(
        stim.samples,
        const PeqBand(type: PeqFilterType.highpass, freqHz: 75, gainDb: 0, q: 0.707),
      );
      sim = _applyBiquadTimeDomain(
        sim,
        const PeqBand(type: PeqFilterType.peaking, freqHz: 140, gainDb: 6.5, q: 3.0),
      );
      sim = _applyBiquadTimeDomain(
        sim,
        const PeqBand(type: PeqFilterType.peaking, freqHz: 360, gainDb: 5.0, q: 2.2),
      );

      // Add realistic latency lag (1440 samples = 30 ms) + -65 dBFS white noise
      const lag = 1440;
      final rng = math.Random(42);
      final recorded = Float32List(sim.length + lag + 2400);
      for (var i = 0; i < recorded.length; i++) {
        recorded[i] = (rng.nextDouble() * 2.0 - 1.0) * 0.0004;
      }
      for (var i = 0; i < sim.length; i++) {
        recorded[i + lag] += sim[i] * 0.55;
      }

      final result = analyzeRoomCapture(
        recordings: [recorded],
        stimulus: stim,
        captureSource: 'local_mic',
        isLosslessRaw: true,
        bitDepth: 32,
      );

      expect(result.ok, isTrue);
      expect(result.inspection.clipped, isFalse);
      expect(result.inspection.lowSnr, isFalse);
      expect(result.inspection.agcDriftDetected, isFalse);
      expect((result.inspection.alignedOffsetSamples - lag).abs(), lessThanOrEqualTo(4));
      expect(result.fittedPeq.bands, isNotEmpty);

      // Verify safety rails: no positive boost below rolloff, cuts <= 0, boosts <= +3.5 dB
      for (final b in result.fittedPeq.bands) {
        if (b.gainDb > 0) {
          expect(b.freqHz, greaterThanOrEqualTo(result.metadata.detectedRolloffHz));
          expect(b.gainDb, lessThanOrEqualTo(3.55));
          expect(b.q, lessThanOrEqualTo(2.05));
        } else {
          expect(b.gainDb, greaterThanOrEqualTo(-9.05));
          expect(b.q, lessThanOrEqualTo(6.05));
        }
      }

      // Verify fitted correction meaningfully flattens the simulated peaks in 80..2000 Hz
      final grid = roomLogFrequencyGrid(points: 64);
      final target = [
        for (final f in grid)
          (-0.7 * (math.log(f / 1000.0) / math.ln2)).clamp(-3.5, 2.5),
      ];
      double rmsErr(List<double> curve) {
        var s = 0.0;
        var c = 0;
        for (var i = 0; i < grid.length; i++) {
          if (grid[i] >= 90 && grid[i] <= 2000) {
            final d = curve[i] - target[i];
            s += d * d;
            c++;
          }
        }
        return math.sqrt(s / c);
      }

      final beforeRms = rmsErr(result.metadata.measuredCurveDb);
      final afterRms = rmsErr(result.metadata.predictedCurveDb);
      expect(afterRms, lessThan(beforeRms * 0.65));
      expect(afterRms, lessThan(1.2));
      expect(
        result.fittedPeq.bands.any(
          (b) => b.freqHz > 105 && b.freqHz < 185 && b.gainDb < -2.0,
        ),
        isTrue,
      );
    });

    test('Raw Integrity Guard flags clipping, low SNR, and AGC drift', () {
      final stim = generateCalibrationSweep(sampleRate: 48000);

      // 1. Clipping
      final clipped = Float32List.fromList(stim.samples);
      for (var i = 0; i < clipped.length; i++) {
        clipped[i] = (clipped[i] * 2.5).clamp(-1.0, 1.0);
      }
      final clipRes = analyzeRoomCapture(
        recordings: [clipped],
        stimulus: stim,
        captureSource: 'local_mic',
        isLosslessRaw: true,
      );
      expect(clipRes.ok, isFalse);
      expect(clipRes.errorCode, 'clipped');

      // 2. Low SNR (loud noise floor)
      final rng = math.Random(7);
      final noisy = Float32List(stim.samples.length);
      for (var i = 0; i < noisy.length; i++) {
        noisy[i] = stim.samples[i] * 0.1 + (rng.nextDouble() * 2.0 - 1.0) * 0.08;
      }
      final snrRes = analyzeRoomCapture(
        recordings: [noisy],
        stimulus: stim,
        captureSource: 'local_mic',
        isLosslessRaw: true,
      );
      expect(snrRes.ok, isFalse);
      expect(snrRes.errorCode, 'low_snr');

      // 3. AGC drift (compresses the 12 dB reference step down to ~4 dB)
      final agc = Float32List.fromList(stim.samples);
      for (var i = stim.agcHighStart; i < stim.agcHighStart + stim.agcStepLength; i++) {
        agc[i] *= 0.4; // Compresses high step by ~8 dB
      }
      final agcRes = analyzeRoomCapture(
        recordings: [agc],
        stimulus: stim,
        captureSource: 'local_mic',
        isLosslessRaw: true,
      );
      expect(agcRes.ok, isTrue);
      expect(agcRes.inspection.agcDriftDetected, isTrue);
      expect(agcRes.metadata.warnings, contains('agc_drift'));
    });

    test('HomePod dual-channel music sensing aligns lag, rejects noise via coherence, and fits room peaks', () {
      // Synthesize 5 seconds of pink-tilted music-like broadband signal at 48 kHz
      const sr = 48000;
      const len = sr * 5;
      final rng = math.Random(123);
      final ref = Float32List(len);
      // Voss-McCartney / simple 1-pole pinking filter for realistic music spectrum
      var b0 = 0.0, b1 = 0.0, b2 = 0.0;
      for (var i = 0; i < len; i++) {
        final w = (rng.nextDouble() * 2.0 - 1.0) * 0.25;
        b0 = 0.997 * b0 + w * 0.099;
        b1 = 0.985 * b1 + w * 0.296;
        b2 = 0.950 * b2 + w * 0.570;
        // Add musical bass + mid harmonic body
        final t = i / sr;
        final beat = 0.14 * math.sin(2.0 * math.pi * 110.0 * t) +
            0.10 * math.sin(2.0 * math.pi * 330.0 * t) +
            0.08 * math.sin(2.0 * math.pi * 1200.0 * t);
        ref[i] = (b0 + b1 + b2 + w * 0.15 + beat).clamp(-0.85, 0.85);
      }

      // Pass reference music through a simulated room: +7 dB boom @ 135 Hz + +5 dB @ 380 Hz
      var roomOut = _applyBiquadTimeDomain(
        ref,
        const PeqBand(type: PeqFilterType.peaking, freqHz: 135, gainDb: 7.0, q: 2.8),
      );
      roomOut = _applyBiquadTimeDomain(
        roomOut,
        const PeqBand(type: PeqFilterType.peaking, freqHz: 380, gainDb: 5.0, q: 2.4),
      );

      // Delay by 2016 samples (42 ms acoustic + buffer lag) and add uncorrelated ambient noise
      const lag = 2016;
      final mic = Float32List(len);
      for (var i = 0; i < len; i++) {
        final noise = (rng.nextDouble() * 2.0 - 1.0) * 0.015;
        final sig = i >= lag ? roomOut[i - lag] * 0.55 : 0.0;
        mic[i] = (sig + noise).clamp(-0.9, 0.9);
      }

      final res = analyzeMusicSensingCapture(
        reference: ref,
        microphone: mic,
        isLosslessRaw: true,
        sampleRate: sr,
      );

      expect(res.ok, isTrue);
      expect(res.coherenceScore, greaterThan(0.7));
      expect((res.alignedLagSamples - lag).abs(), lessThanOrEqualTo(3));
      expect(res.fittedPeq.bands, isNotEmpty);
      expect(
        res.fittedPeq.bands.any(
          (b) => b.freqHz > 105 && b.freqHz < 175 && b.gainDb < -2.0,
        ),
        isTrue,
      );
    });

    test('HomePod Excursion Guard, Reduce Bass, Enhance Dialogue, and Spatial Ambience', () {
      // High volume (>84%) triggers protective sub-bass excursion cut
      final highVol = computeAdaptiveLoudnessBands(volume: 0.96, rolloffHz: 55);
      expect(highVol[0].gainDb, lessThan(-1.5));

      // Reduce Bass caps low-volume bass boost and injects 85 Hz cut in synthesized room PEQ
      final rbLoud = computeAdaptiveLoudnessBands(
        volume: 0.25,
        reduceBass: true,
      );
      expect(rbLoud[0].gainDb, lessThanOrEqualTo(0.8));

      const prof = RoomAcousticProfile(
        id: 'hp',
        name: 'HomePod Desk',
        reduceBass: true,
        enhanceDialogue: true,
        spatialAmbience: 0.6,
      );
      final peq = synthesizeRoomPeq(prof);
      expect(peq.bands.any((b) => b.freqHz == 85 && b.gainDb < -4.0), isTrue);
      expect(peq.bands.any((b) => b.freqHz == 2250 && b.gainDb > 1.5), isTrue);

      // Spatial filter respects trimmed FFmpeg supportedFilters
      expect(
        buildMpvSpatialFilter(0.6, supportedFilters: const {'extrastereo'}),
        contains('@ypmspace:lavfi-extrastereo='),
      );
      expect(
        buildMpvSpatialFilter(0.6, supportedFilters: const {'equalizer'}),
        isEmpty,
      );
    });
  });
}
