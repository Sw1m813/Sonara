import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart';
import 'package:sonara/music/eq.dart';
import 'package:sonara/state.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  group('v1.5.0 EQ named presets & preamp', () {
    test('round-trips savedPresets, manualPreampDb, and customPresetId', () {
      const saved = CustomEqPreset(
        id: 'ceq_1',
        name: 'Warm Vocal',
        gains: [2, 1, 0, 1, 3, 2, 0, -1, 1, 2],
        preampDb: -1.5,
      );
      final eq = const EqSettings(
        enabled: true,
        preset: EqPreset.custom,
        custom: [2, 1, 0, 1, 3, 2, 0, -1, 1, 2],
        manualPreampDb: -1.5,
        customPresetId: 'ceq_1',
        savedPresets: [saved],
      );
      final decoded = EqSettings.fromJson(eq.toJson());
      expect(decoded.enabled, isTrue);
      expect(decoded.manualPreampDb, closeTo(-1.5, 0.001));
      expect(decoded.customPresetId, 'ceq_1');
      expect(decoded.activeSavedPreset?.name, 'Warm Vocal');
      expect(eqAutoPreamp(decoded), closeTo(-3.0, 0.001));
      expect(eqPreamp(decoded), closeTo(-4.5, 0.001));
    });

    test('clamps positive manualPreampDb to 0 dB to prevent clipping', () {
      expect(clampEqPreampTrim(4.0), 0.0);
      expect(clampEqPreampTrim(-20.0), -12.0);
      final eq = const EqSettings(
        enabled: true,
        preset: EqPreset.flat,
      ).copyWith(manualPreampDb: 3.0);
      expect(eq.manualPreampDb, 0.0);
      expect(eq.active, isFalse);
      expect(eqPreamp(const EqSettings(enabled: true, manualPreampDb: 3.0)), 0.0);
    });
  });

  group('v1.5.0 karaoke lyrics & desktop lyrics controller', () {
    test('LyricLine preserves word spans and computes progress', () {
      final line = const LyricLine('Hello world', '你好世界', 1000, null, 3000, [
        LyricWordSpan('Hello ', 1000, 2000),
        LyricWordSpan('world', 2000, 3000),
      ]);
      expect(line.hasWordTimings, isTrue);
      expect(
        computeWordFillFraction(currentMs: 1500, startMs: 1000, endMs: 2000),
        closeTo(0.5, 0.001),
      );
    });

    test('DesktopLyricsController toggles style and opacity safely', () async {
      final app = AppState();
      addTearDown(app.dispose);
      await app.desktopLyrics.setStyle(ThemeDesktopLyricsStyle.classic);
      expect(app.desktopLyrics.effectiveStyle, ThemeDesktopLyricsStyle.classic);
      await app.desktopLyrics.setStyle(ThemeDesktopLyricsStyle.card);
      expect(app.desktopLyrics.effectiveStyle, ThemeDesktopLyricsStyle.card);
      await app.desktopLyrics.setOpacity(0.7);
      expect(app.desktopLyrics.effectiveOpacity, closeTo(0.7, 0.001));
      app.setSimulateKaraokeLrc(true);
      expect(app.simulateKaraokeLrc, isTrue);
      app.setSimulateKaraokeLrc(false);
    });
  });
}
