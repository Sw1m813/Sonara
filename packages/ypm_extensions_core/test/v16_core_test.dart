import 'package:test/test.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  group('buildSimulatedWordTimings', () {
    test('returns empty for empty or untimed lines', () {
      expect(
        buildSimulatedWordTimings(text: '', lineStartMs: 1000, lineEndMs: 3000),
        isEmpty,
      );
      expect(
        buildSimulatedWordTimings(
          text: 'Hello',
          lineStartMs: -1,
          lineEndMs: 3000,
        ),
        isEmpty,
      );
    });

    test('splits CJK into per-character units with monotonic timings', () {
      final units = buildSimulatedWordTimings(
        text: '你好世界',
        lineStartMs: 1000,
        lineEndMs: 5000,
      );
      expect(units.map((u) => u.text).toList(), ['你', '好', '世', '界']);
      expect(units.first.startMs, 1000);
      expect(units.last.endMs, lessThanOrEqualTo(5000));
      for (var i = 0; i < units.length; i++) {
        expect(units[i].endMs, greaterThan(units[i].startMs));
        if (i > 0) {
          expect(units[i].startMs, greaterThanOrEqualTo(units[i - 1].startMs));
        }
      }
    });

    test('keeps ASCII words intact and weights punctuation lighter', () {
      final units = buildSimulatedWordTimings(
        text: 'Hi, 世界',
        lineStartMs: 0,
        lineEndMs: 4000,
      );
      expect(units.map((u) => u.text).toList(), ['Hi', ',', ' ', '世', '界']);
      final commaDur = units[1].endMs - units[1].startMs;
      final cjkDur = units[3].endMs - units[3].startMs;
      expect(commaDur, lessThan(cjkDur));
    });

    test('returns empty safely on oversized lines without throwing', () {
      final longLine = '字' * 2500;
      expect(
        buildSimulatedWordTimings(
          text: longLine,
          lineStartMs: 0,
          lineEndMs: 5000,
        ),
        isEmpty,
      );
    });

    test('never overruns lineEndMs on dense fast lines', () {
      final dense = '字' * 100;
      final units = buildSimulatedWordTimings(
        text: dense,
        lineStartMs: 1000,
        lineEndMs: 2000,
      );
      expect(units.length, 100);
      expect(units.last.endMs, lessThanOrEqualTo(2000));
    });
  });

  group('expandWordTimingsForDisplay', () {
    test('fills missing endMs and subdivides long CJK tokens', () {
      const words = <KaraokeWordTiming>[
        (startMs: 1000, endMs: 0, text: '你好世界'),
        (startMs: 2200, endMs: 2600, text: 'go'),
      ];
      final expanded = expandWordTimingsForDisplay(words, 3000);
      expect(expanded.length, 5);
      expect(expanded.take(4).map((w) => w.text).join(), '你好世界');
      expect(expanded[0].startMs, 1000);
      expect(expanded[3].endMs, 2200);
      expect(expanded[4].text, 'go');
      expect(expanded[4].endMs, 2600);
    });
  });
}
