// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:test/test.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  group('Pro Audio & PEQ', () {
    test('clamps band parameters safely including non-finite values', () {
      const b = PeqBand(freqHz: double.nan, gainDb: 50, q: -1);
      final clamped = b.copyWith(freqHz: 5, gainDb: 40, q: 100);
      expect(clamped.freqHz, 20.0);
      expect(clamped.gainDb, 24.0);
      expect(clamped.q, 20.0);
      expect(clampPeqFreq(double.infinity), 1000.0);
      expect(clampVolumeCeiling(double.nan), 1.0);
      expect(clampVolumeCeiling(0.01), 0.1);
    });

    test('computes auto preamp and clipping protection', () {
      const peq = ParametricEqSettings(
        enabled: true,
        preampDb: 0,
        autoPreamp: true,
        clipProtection: true,
        bands: [
          PeqBand(
            type: PeqFilterType.peaking,
            freqHz: 1000,
            gainDb: 5.5,
            q: 1.4,
          ),
          PeqBand(
            type: PeqFilterType.highshelf,
            freqHz: 8000,
            gainDb: -2,
            q: 0.7,
          ),
        ],
      );
      expect(peq.active, isTrue);
      expect(peq.effectivePreampDb, closeTo(-5.5, 0.001));
      expect(peq.peakBoostDb, closeTo(5.5, 0.001));
    });

    test(
      'builds full filter chain and falls back cleanly to equalizer-only',
      () {
        const peq = ParametricEqSettings(
          enabled: true,
          bands: [
            PeqBand(
              type: PeqFilterType.lowshelf,
              freqHz: 105,
              gainDb: 3.5,
              q: 0.71,
            ),
            PeqBand(
              type: PeqFilterType.peaking,
              freqHz: 1000,
              gainDb: -2.0,
              q: 1.5,
            ),
            PeqBand(
              type: PeqFilterType.lowpass,
              freqHz: 12000,
              gainDb: 0,
              q: 0.71,
            ),
          ],
        );
        final full = buildMpvPeqFilterChain(peq);
        expect(full, contains('lavfi-lowshelf'));
        expect(full, contains('lavfi-equalizer'));
        expect(full, contains('lavfi-lowpass'));
        expect(peqUsesExtendedFilters(peq), isTrue);

        final fallback = buildMpvPeqFilterChain(
          peq,
          supportedFilters: const {'equalizer'},
        );
        expect(fallback, isNot(contains('lavfi-lowshelf')));
        expect(fallback, isNot(contains('lavfi-lowpass')));
        expect(fallback, contains('lavfi-equalizer'));
      },
    );

    test('parses AutoEQ profile text with comments and filters', () {
      const raw = '''
# Headphones AutoEQ preset
Preamp: -6.2 dB
Filter 1: ON LSC Fc 105 Hz Gain 5.5 dB Q 0.70
Filter 2: ON PK Fc 2500 Hz Gain -3.1 dB Q 2.40
Filter 3: OFF PK Fc 6000 Hz Gain 2.0 dB Q 1.00
Filter 4: ON HSC Fc 10000 Hz Gain 1.5 dB Q 0.70
Invalid line here
''';
      final res = AutoEqParser.parse(raw, profileName: 'HD600');
      expect(res.ok, isTrue);
      expect(res.importedBands, 4);
      expect(res.skippedLines, 1);
      expect(res.settings!.preampDb, closeTo(-6.2, 0.001));
      expect(res.settings!.profileName, 'HD600');
      expect(res.settings!.bands[0].type, PeqFilterType.lowshelf);
      expect(res.settings!.bands[2].enabled, isFalse);
      expect(res.settings!.bands[3].type, PeqFilterType.highshelf);

      expect(AutoEqParser.parse('   ').ok, isFalse);
      expect(AutoEqParser.parse('hello world').ok, isFalse);
    });

    test('round-trips DeviceAudioProfile and AudioProfileStore', () {
      final store = AudioProfileStore();
      store.put(
        const DeviceAudioProfile(
          deviceId: 'wasapi/dac',
          exclusive: true,
          bitPerfect: true,
          maxVolume: 0.75,
          useParametricEq: true,
          parametricEq: ParametricEqSettings(
            enabled: true,
            profileName: 'Studio',
            bands: [PeqBand(freqHz: 500, gainDb: 2.0, q: 1.2)],
          ),
        ),
      );
      final restored = AudioProfileStore.fromJson(store.toJson());
      final prof = restored.forDevice('wasapi/dac');
      expect(prof.exclusive, isTrue);
      expect(prof.bitPerfect, isTrue);
      expect(prof.maxVolume, closeTo(0.75, 0.001));
      expect(prof.useParametricEq, isTrue);
      expect(prof.parametricEq.profileName, 'Studio');
    });

    test('evaluates SignalPathInfo bit-perfect and format badges', () {
      const bp = SignalPathInfo(
        sourceLabel: 'Local',
        codec: 'flac',
        inputSampleRate: 96000,
        inputBitDepth: 24,
        channels: 2,
        bitrateKbps: 2800,
        outputSampleRate: 96000,
        aoDriver: 'wasapi',
        exclusiveActive: true,
        bitPerfectRequested: true,
      );
      expect(bp.isBitPerfect, isTrue);
      expect(bp.overallQuality, SignalPathQuality.bitPerfect);
      expect(bp.formatBadge, 'FLAC 24bit/96kHz');
      expect(bp.buildStages().length, 5);

      const resampled = SignalPathInfo(
        codec: 'flac',
        inputSampleRate: 44100,
        outputSampleRate: 48000,
        exclusiveActive: true,
        bitPerfectRequested: true,
      );
      expect(resampled.isResampled, isTrue);
      expect(resampled.isBitPerfect, isFalse);

      // P2-25: unknown sample rate or attenuated software volume cannot claim bit-perfect.
      const unknownOut = SignalPathInfo(
        codec: 'flac',
        inputSampleRate: 44100,
        outputSampleRate: 0,
        exclusiveActive: true,
        bitPerfectRequested: true,
      );
      expect(unknownOut.isBitPerfect, isFalse);

      const attenuated = SignalPathInfo(
        codec: 'flac',
        inputSampleRate: 96000,
        outputSampleRate: 96000,
        exclusiveActive: true,
        bitPerfectRequested: true,
        volumePercent: 50,
      );
      expect(attenuated.isBitPerfect, isFalse);
    });
  });

  group('ImageSet & ImageVariants', () {
    test('selects tier by pixel width and falls back cleanly', () {
      const set = ImageSet(
        small: 'https://img/s.jpg',
        medium: 'https://img/m.jpg',
        large: 'https://img/l.jpg',
      );
      expect(set.pick(120), 'https://img/s.jpg');
      expect(set.pick(400), 'https://img/m.jpg');
      expect(set.pick(900), 'https://img/l.jpg');
      expect(
        set.pick(null, original: 'https://img/o.jpg'),
        'https://img/o.jpg',
      );

      ImageVariants.clear();
      ImageVariants.register('https://img/o.jpg', set);
      expect(
        ImageVariants.resolve('https://img/o.jpg', 200),
        'https://img/s.jpg',
      );
      expect(
        ImageVariants.resolve('https://img/o.jpg', 600),
        'https://img/l.jpg',
      );
      ImageVariants.clear();
    });
  });

  group('Connect ClockSyncEstimator', () {
    test('computes clock skew and rejects high-RTT outliers', () {
      final est = ClockSyncEstimator();
      // Server is 500ms ahead of local clock, RTT = 40ms.
      final ok = est.recordPong(
        clientSentAtMs: 1000,
        serverAtMs: 1520,
        clientReceivedAtMs: 1040,
      );
      expect(ok, isTrue);
      expect(est.clockOffsetMs, 500);
      expect(est.toLocalTimestampMs(2500), 2000);

      // Huge RTT spike (3000ms) must be ignored.
      final rejected = est.recordPong(
        clientSentAtMs: 5000,
        serverAtMs: 12000,
        clientReceivedAtMs: 8000,
      );
      expect(rejected, isFalse);
      expect(est.clockOffsetMs, 500);

      est.reset();
      expect(est.clockOffsetMs, 0);
      expect(est.sampleCount, 0);
    });
  });

  group('Plugin permissionsGrowCheck', () {
    test('detects ui and theme escalation and normalizes casing', () {
      expect(
        permissionsGrowCheck(
          currentNetwork: ['Api.Example.com '],
          nextNetwork: ['api.example.com'],
          currentProcess: [],
          nextProcess: [],
          currentIpc: [],
          nextIpc: [],
          currentPlayer: ['state'],
          nextPlayer: [' STATE '],
          currentUi: ['home_card'],
          nextUi: ['home_card'],
          currentTheme: ['read'],
          nextTheme: ['read'],
        ),
        isFalse,
      );
      expect(
        permissionsGrowCheck(
          currentNetwork: [],
          nextNetwork: [],
          currentProcess: [],
          nextProcess: [],
          currentIpc: [],
          nextIpc: [],
          currentPlayer: [],
          nextPlayer: [],
          currentUi: ['home_card'],
          nextUi: ['home_card', 'menu_action'],
        ),
        isTrue,
      );
      expect(
        permissionsGrowCheck(
          currentNetwork: [],
          nextNetwork: [],
          currentProcess: [],
          nextProcess: [],
          currentIpc: [],
          nextIpc: [],
          currentPlayer: [],
          nextPlayer: [],
          currentTheme: ['read'],
          nextTheme: ['read', 'override'],
        ),
        isTrue,
      );
    });

    test(
      'validates plugin URLs against runtime allowNetwork and host allowlist',
      () {
        final https = Uri.parse('https://example.com/auth');
        expect(
          isUrlAllowedForPlugin(https, allowNetwork: false, hostAllowed: true),
          isFalse,
        );
        expect(
          isUrlAllowedForPlugin(https, allowNetwork: true, hostAllowed: false),
          isFalse,
        );
        expect(
          isUrlAllowedForPlugin(https, allowNetwork: true, hostAllowed: true),
          isTrue,
        );
        expect(
          isUrlAllowedForPlugin(
            Uri.parse('file:///etc/passwd'),
            allowNetwork: true,
            hostAllowed: true,
          ),
          isFalse,
        );
      },
    );
  });
}
