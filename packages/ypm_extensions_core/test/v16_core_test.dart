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

  group('Apple Music karaoke physics', () {
    test('computeAppleMusicLift rises smoothly and holds floated state', () {
      expect(
        computeAppleMusicLift(
          frac: 0.0,
          nowMs: 1000,
          startMs: 1000,
          endMs: 1500,
        ),
        0.0,
      );
      expect(
        computeAppleMusicLift(
          frac: 0.5,
          nowMs: 1250,
          startMs: 1000,
          endMs: 1500,
          enabled: false,
        ),
        0.0,
      );
      final mid = computeAppleMusicLift(
        frac: 0.5,
        nowMs: 1250,
        startMs: 1000,
        endMs: 1500,
      );
      expect(mid, lessThan(-3.0));
      expect(mid, greaterThan(-5.5));
      expect(
        computeAppleMusicLift(
          frac: 1.0,
          nowMs: 1500,
          startMs: 1000,
          endMs: 1500,
        ),
        closeTo(-5.5, 0.001),
      );
      // Stays floated until the line switches away.
      expect(
        computeAppleMusicLift(
          frac: 1.0,
          nowMs: 2500,
          startMs: 1000,
          endMs: 1500,
        ),
        closeTo(-5.5, 0.001),
      );
      // Fast word respects minRiseMs (240ms).
      final fastEnd = computeAppleMusicLift(
        frac: 1.0,
        nowMs: 1120,
        startMs: 1000,
        endMs: 1120,
      );
      expect(fastEnd, greaterThan(-5.5));
      expect(fastEnd, lessThan(-2.0));
      expect(
        computeAppleMusicLift(
          frac: 1.0,
          nowMs: 1260,
          startMs: 1000,
          endMs: 1120,
        ),
        closeTo(-5.5, 0.001),
      );
      // Legacy fallback without startMs.
      expect(computeAppleMusicLift(frac: 0.0, nowMs: 1000, endMs: 1500), 0.0);
      expect(
        computeAppleMusicLift(frac: 1.0, nowMs: 1500, endMs: 1500),
        closeTo(-5.5, 0.001),
      );
    });

    test('computeKaraokeWordGlow glows every word with C0 continuity', () {
      expect(
        computeKaraokeWordGlow(
          frac: 0.0,
          durationMs: 300,
          nowMs: 1000,
          endMs: 1300,
        ),
        0.0,
      );
      final shortPeak = computeKaraokeWordGlow(
        frac: 0.5,
        durationMs: 300,
        nowMs: 1150,
        endMs: 1300,
      );
      expect(shortPeak, closeTo(0.68, 0.001));
      final heldPeak = computeKaraokeWordGlow(
        frac: 0.5,
        durationMs: 1500,
        nowMs: 1750,
        endMs: 2500,
      );
      expect(heldPeak, closeTo(1.0, 0.001));
      expect(heldPeak, greaterThan(shortPeak));
      // C0 continuity across endMs boundary for both short and held notes.
      final beforeShortEnd = computeKaraokeWordGlow(
        frac: 0.9999,
        durationMs: 300,
        nowMs: 1299,
        endMs: 1300,
      );
      final atShortEnd = computeKaraokeWordGlow(
        frac: 1.0,
        durationMs: 300,
        nowMs: 1300,
        endMs: 1300,
      );
      expect(atShortEnd, closeTo(beforeShortEnd, 0.005));
      final shortFade = computeKaraokeWordGlow(
        frac: 1.0,
        durationMs: 300,
        nowMs: 1450,
        endMs: 1300,
      );
      expect(shortFade, greaterThan(0.0));
      expect(shortFade, lessThan(atShortEnd));
      expect(
        computeKaraokeWordGlow(
          frac: 1.0,
          durationMs: 300,
          nowMs: 1700,
          endMs: 1300,
        ),
        0.0,
      );
      // Held note fades over 420ms.
      final atHeldEnd = computeKaraokeWordGlow(
        frac: 1.0,
        durationMs: 1500,
        nowMs: 2500,
        endMs: 2500,
      );
      expect(atHeldEnd, closeTo(0.72, 0.001));
      expect(
        computeKaraokeWordGlow(
          frac: 1.0,
          durationMs: 1500,
          nowMs: 2800,
          endMs: 2500,
        ),
        greaterThan(0.0),
      );
      expect(
        computeKaraokeWordGlow(
          frac: 1.0,
          durationMs: 1500,
          nowMs: 2950,
          endMs: 2500,
        ),
        0.0,
      );
    });

    test('computeHeldNoteGlow triggers only for held notes >= 750ms', () {
      expect(
        computeHeldNoteGlow(
          frac: 0.5,
          durationMs: 400,
          nowMs: 1200,
          endMs: 1400,
        ),
        0.0,
      );
      final peak = computeHeldNoteGlow(
        frac: 0.5,
        durationMs: 1500,
        nowMs: 1750,
        endMs: 2500,
      );
      expect(peak, closeTo(1.0, 0.001));
      final tail = computeHeldNoteGlow(
        frac: 1.0,
        durationMs: 1500,
        nowMs: 2640,
        endMs: 2500,
      );
      expect(
        computeHeldNoteGlow(
          frac: 1.0,
          durationMs: 1500,
          nowMs: 2500,
          endMs: 2500,
        ),
        closeTo(0.45, 0.001),
      );
      expect(tail, greaterThan(0.0));
      expect(tail, lessThan(0.45));
      expect(
        computeHeldNoteGlow(
          frac: 1.0,
          durationMs: 1500,
          nowMs: 3000,
          endMs: 2500,
        ),
        0.0,
      );
    });
  });
}
