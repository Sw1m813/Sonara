import 'package:test/test.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  group(
    'DesktopLyricsThemeConfig & YpmThemeManifest backward compatibility',
    () {
      test('round-trips desktopLyrics block in JSON', () {
        const manifest = YpmThemeManifest(
          id: 'test.overlay',
          name: 'Overlay Test',
          version: '1.0.0',
          desktopLyrics: DesktopLyricsThemeConfig(
            style: ThemeDesktopLyricsStyle.card,
            backgroundColor: 0xFF151923,
            backgroundOpacity: 0.85,
            borderColor: 0x33FFFFFF,
            textColor: 0xFFF5F5F5,
            secondaryTextColor: 0xFFA1A1AA,
            accentColor: 0xFF4F8CFF,
            progressColor: 0xFF34C759,
            cornerRadius: 20,
            coverRadius: 14,
            fontFamily: 'Inter',
            glow: true,
          ),
        );
        final json = manifest.toJson();
        final decoded = YpmThemeManifest.fromJson(json);
        final dl = decoded.desktopLyrics;
        expect(dl, isNotNull);
        expect(dl!.style, ThemeDesktopLyricsStyle.card);
        expect(dl.backgroundColor, 0xFF151923);
        expect(dl.backgroundOpacity, closeTo(0.85, 0.001));
        expect(dl.accentColor, 0xFF4F8CFF);
        expect(dl.progressColor, 0xFF34C759);
        expect(dl.cornerRadius, 20);
        expect(dl.coverRadius, 14);
        expect(dl.fontFamily, 'Inter');
        expect(dl.glow, isTrue);
      });

      test('parses legacy manifest without desktopLyrics cleanly', () {
        final decoded = YpmThemeManifest.fromJson({
          'schemaVersion': 3,
          'id': 'legacy.theme',
          'name': 'Legacy',
          'version': '1.0.0',
        });
        expect(decoded.desktopLyrics, isNull);
      });
    },
  );

  group('karaoke_progress', () {
    test('returns -1 for standard LRC when simulation is disabled', () {
      expect(
        computeKaraokeLineProgress(
          currentMs: 2500,
          lineStartMs: 2000,
          lineEndMs: 4000,
          words: const [],
          simulateStandardLrc: false,
        ),
        -1.0,
      );
    });

    test('simulates linear sweep when simulation is enabled', () {
      expect(
        computeKaraokeLineProgress(
          currentMs: 3000,
          lineStartMs: 2000,
          lineEndMs: 4000,
          words: const [],
          simulateStandardLrc: true,
        ),
        closeTo(0.5, 0.001),
      );
    });

    test('computes character-weighted progress from real word timings', () {
      const words = <KaraokeWordTiming>[
        (startMs: 1000, endMs: 1500, text: 'AB'),
        (startMs: 1500, endMs: 2500, text: 'CD'),
      ];
      // At 1500ms: 'AB' is 100% done (2/4 chars), 'CD' is 0%.
      expect(
        computeKaraokeLineProgress(
          currentMs: 1500,
          lineStartMs: 1000,
          lineEndMs: 2500,
          words: words,
          simulateStandardLrc: false,
        ),
        closeTo(0.5, 0.001),
      );
      // At 2000ms: 'AB' 100% + 'CD' 50% = 0.75.
      expect(
        computeKaraokeLineProgress(
          currentMs: 2000,
          lineStartMs: 1000,
          lineEndMs: 2500,
          words: words,
          simulateStandardLrc: false,
        ),
        closeTo(0.75, 0.001),
      );
    });

    test('infers missing word endMs from next word startMs', () {
      const words = <KaraokeWordTiming>[
        (startMs: 1000, endMs: 0, text: 'Hi'),
        (startMs: 2000, endMs: 3000, text: 'Yo'),
      ];
      expect(
        computeKaraokeLineProgress(
          currentMs: 1500,
          lineStartMs: 1000,
          lineEndMs: 3000,
          words: words,
          simulateStandardLrc: false,
        ),
        closeTo(0.25, 0.001),
      );
    });
  });
}
