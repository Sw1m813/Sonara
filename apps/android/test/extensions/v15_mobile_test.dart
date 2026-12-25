import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart';
import 'package:sonara/music/eq.dart';
import 'package:sonara/state.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('v1.5.0 Android EQ & karaoke lyrics', () {
    test('EqSettings persists named presets and preamp trim', () {
      final eq = const EqSettings(
        enabled: true,
        preset: EqPreset.custom,
        custom: [4, 2, 0, -1, 0, 1, 2, 3, 2, 1],
        manualPreampDb: -2.0,
        customPresetId: 'm_1',
        savedPresets: [
          CustomEqPreset(
            id: 'm_1',
            name: 'IEM Bass',
            gains: [4, 2, 0, -1, 0, 1, 2, 3, 2, 1],
            preampDb: -2.0,
          ),
        ],
      );
      final parsed = EqSettings.fromJson(eq.toJson());
      expect(parsed.activeSavedPreset?.name, 'IEM Bass');
      expect(eqAutoPreamp(parsed), closeTo(-4.0, 0.001));
      expect(eqPreamp(parsed), closeTo(-6.0, 0.001));
    });

    test('LyricLine word timings and simulateKaraokeLrc toggle', () {
      final app = AppState();
      addTearDown(app.dispose);
      app.setSimulateKaraokeLrc(true);
      expect(app.simulateKaraokeLrc, isTrue);
      const line = LyricLine('Test line', '', 1000, null, 3000, [
        LyricWordSpan('Test ', 1000, 2000),
        LyricWordSpan('line', 2000, 3000),
      ]);
      expect(line.hasWordTimings, isTrue);
      expect(
        computeKaraokeLineProgress(
          currentMs: 2000,
          lineStartMs: 1000,
          lineEndMs: 3000,
          words: const [
            (startMs: 1000, endMs: 2000, text: 'Test '),
            (startMs: 2000, endMs: 3000, text: 'line'),
          ],
          simulateStandardLrc: false,
        ),
        closeTo(5 / 9, 0.01),
      );
      app.setSimulateKaraokeLrc(false);
    });
  });
}
