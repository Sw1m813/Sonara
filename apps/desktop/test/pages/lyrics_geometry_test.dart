import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart';
import 'package:sonara/pages/lyrics_geometry.dart';
import 'package:sonara/state.dart';

import 'pages_smoke_test.dart' show prepareEnv;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepareEnv);
  tearDown(clearLyricsGeometryCache);

  LyricsGeometrySpec specFor(
    List<LyricLine> lines, {
    LyricMode mode = LyricMode.both,
    double maxWidth = 760,
    double maxActiveHeight = double.infinity,
    TextScaler textScaler = TextScaler.noScaling,
    Locale? locale,
    double big = 40,
    double fontScale = 1,
    double letterSpacing = 0,
    int weightOffset = 0,
  }) => LyricsGeometrySpec(
    lines: lines,
    mode: mode,
    maxWidth: maxWidth,
    maxActiveHeight: maxActiveHeight,
    textScaler: textScaler,
    locale: locale,
    big: big,
    fontScale: fontScale,
    letterSpacing: letterSpacing,
    weightOffset: weightOffset,
  );

  test(
    'geometry cache hits the same inputs and misses every key dimension',
    () {
      final lines = [
        const LyricLine('first line', '第一行', 0),
        const LyricLine('second line', '第二行', 1000),
      ];
      final base = specFor(lines, locale: const Locale('zh'));
      final cached = lyricsGeometryFor(base);
      expect(
        identical(
          cached,
          lyricsGeometryFor(specFor(lines, locale: const Locale('zh'))),
        ),
        isTrue,
      );

      final missed = [
        specFor([
          const LyricLine('first line', '第一行', 0),
          const LyricLine('second line', '第二行', 1000),
        ], locale: const Locale('zh')),
        specFor(lines, mode: LyricMode.original, locale: const Locale('zh')),
        specFor(lines, maxWidth: 500, locale: const Locale('zh')),
        specFor(lines, maxActiveHeight: 300, locale: const Locale('zh')),
        specFor(
          lines,
          textScaler: const TextScaler.linear(1.4),
          locale: const Locale('zh'),
        ),
        specFor(lines, locale: const Locale('en')),
        specFor(lines, big: 38, locale: const Locale('zh')),
        specFor(lines, fontScale: 1.2, locale: const Locale('zh')),
        specFor(lines, letterSpacing: 1, locale: const Locale('zh')),
        specFor(lines, weightOffset: -100, locale: const Locale('zh')),
      ];
      for (final spec in missed) {
        expect(identical(cached, lyricsGeometryFor(spec)), isFalse);
      }
    },
  );

  test(
    'a height limit fits only the active block without moving browse rows',
    () {
      const lines = [
        LyricLine('short', '', 0),
        LyricLine('one\ntwo\nthree\nfour', '第一行\n第二行', 1000),
        LyricLine('next', '', 2000),
      ];
      final normal = lyricsGeometryFor(specFor(lines));
      final limit = normal.height(1, activeRow: 1) * .93;
      final fitted = lyricsGeometryFor(specFor(lines, maxActiveHeight: limit));
      expect(fitted.activeScale(0), 1);
      expect(fitted.activeScale(1), inExclusiveRange(.8, 1));
      expect(fitted.height(1, activeRow: 1), closeTo(limit, .01));
      expect(fitted.top(2, activeRow: -1), normal.top(2, activeRow: -1));
      expect(
        fitted.top(2, activeRow: 1) - fitted.top(1, activeRow: 1),
        closeTo(limit + fitted.spec.gap, .01),
      );
      final tiny = lyricsGeometryFor(specFor(lines, maxActiveHeight: 20));
      expect(tiny.activeScale(1), tiny.spec.subSmall);
      expect(
        tiny.height(1, activeRow: 1),
        greaterThan(tiny.height(1, activeRow: -1)),
      );
      expect(normal.activeScale(1), 1);
    },
  );

  test(
    'follow positions derive from browsing positions with one active-row delta',
    () {
      final lines = [
        const LyricLine('short', '', 0),
        const LyricLine(
          'a much longer active line that wraps at the lyric width and has a translation',
          '一行很长而且会换行的翻译文本',
          1000,
        ),
        const LyricLine('after', '之后', 2000),
        const LyricLine('last', '', 3000),
      ];
      final g = lyricsGeometryFor(specFor(lines));
      final active = 1;
      final delta =
          g.height(active, activeRow: active) - g.height(active, activeRow: -1);
      expect(delta, greaterThan(0));

      for (var row = 0; row < lines.length; row++) {
        final browseTop = g.top(row, activeRow: -1);
        final expected = row > active ? browseTop + delta : browseTop;
        expect(g.top(row, activeRow: active), closeTo(expected, 0.0001));
      }
      expect(g.mainText(1), lines[1].text);
      expect(g.subText(1), lines[1].trans);
    },
  );

  test('lyric mode selects original, translation, or both rows', () {
    final lines = [const LyricLine('original words', '翻译歌词', 0)];
    final both = lyricsGeometryFor(specFor(lines));
    expect(both.mainText(0), 'original words');
    expect(both.subText(0), '翻译歌词');

    final original = lyricsGeometryFor(
      specFor(lines, mode: LyricMode.original),
    );
    expect(original.mainText(0), 'original words');
    expect(original.subText(0), isNull);

    final trans = lyricsGeometryFor(specFor(lines, mode: LyricMode.trans));
    expect(trans.mainText(0), '翻译歌词');
    expect(trans.subText(0), isNull);
  });

  test('visible window binary search matches brute-force row intersection', () {
    final lines = [
      for (var i = 0; i < 90; i++)
        LyricLine(
          i % 7 == 0
              ? 'line $i with enough text to wrap around the lyrics column'
              : 'line $i',
          i % 5 == 0 ? '第 $i 行翻译，用来改变这一行的高度' : '',
          i * 1000,
        ),
    ];
    final g = lyricsGeometryFor(specFor(lines));
    final maxOffset = g.top(lines.length - 1, activeRow: -1) + 500;

    for (final activeRow in [-1, 0, 41, 89]) {
      for (final offset in [-120.0, 0.0, 733.0, maxOffset]) {
        for (final viewport in [240.0, 458.0]) {
          const overscan = 137.0;
          final actual = g.visibleWindow(
            activeRow: activeRow,
            offset: offset,
            viewportHeight: viewport,
            overscan: overscan,
          );
          final minY = offset - overscan;
          final maxY = offset + viewport + overscan;
          bool visible(int row) {
            final top = g.top(row, activeRow: activeRow);
            final bottom = top + g.height(row, activeRow: activeRow);
            return bottom >= minY && top <= maxY;
          }

          var start = 0;
          while (start < lines.length && !visible(start)) {
            start++;
          }
          var end = start;
          while (end < lines.length && visible(end)) {
            end++;
          }
          expect(
            actual,
            LyricsWindow(start, end),
            reason: 'active=$activeRow offset=$offset viewport=$viewport',
          );
        }
      }
    }
  });

  test('a long song opens near playback without measuring skipped verses', () {
    final spec = specFor([
      for (var i = 0; i < 10000; i++)
        LyricLine('Line $i', 'Translation $i', i * 1000),
    ]);
    final view = lyricsGeometryFor(spec, anchor: 7300);
    final visible = view.visibleWindow(
      activeRow: 7300,
      offset: -150,
      viewportHeight: 560,
      overscan: 280,
    );
    expect(visible.start, lessThan(7300));
    expect(visible.end, greaterThan(7300));
    expect(view.measuredRows, lessThan(40));
    expect(view.atStart, isFalse);
    expect(view.atEnd, isFalse);
    expect(lyricsGeometryFor(spec, anchor: 7301), same(view));
    final seek = lyricsGeometryFor(spec, anchor: 8900);
    expect(seek, isNot(same(view)));
    expect(seek.measuredRows, 1);
    expect(seek.rowAt(0, activeRow: -1), 8900);
    expect(view.measuredRows, lessThan(40));
  });

  test('lazy positions agree with full layout across both edges and seeks', () {
    final spec = specFor([
      for (var i = 0; i < 190; i++)
        LyricLine(
          i % 3 == 1 ? 'Line $i with wrapping words' : 'Line $i',
          i.isOdd ? 'Translation $i' : '',
          i * 3000,
        ),
    ], maxWidth: 320);
    final full = LyricsGeometry.measure(spec);
    final view = lyricsGeometryFor(spec, anchor: 90);
    final start = full.top(90, activeRow: -1);
    for (final row in [90, 89, 95, 120, 187, 189, 24, 0, 90]) {
      for (final active in [-1, row]) {
        final y = full.top(row, activeRow: active) - 140;
        LyricsWindow visible(LyricsGeometry g, double offset) =>
            g.visibleWindow(
              activeRow: active,
              offset: offset,
              viewportHeight: 530,
              overscan: 280,
            );
        expect(visible(view, y - start), visible(full, y));
        expect(
          view.rowAt(y - start + 102, activeRow: active),
          full.rowAt(y + 102, activeRow: active),
        );
        expect(view.top(90, activeRow: -1), 0);
        expect(
          view.top(row, activeRow: active) + start,
          closeTo(full.top(row, activeRow: active), .001),
        );
      }
    }
    expect(view.atStart && view.atEnd, isTrue);
    expect(lyricsGeometryFor(spec).top(0, activeRow: -1), 0);
  });

  test('text scaling participates in measurement', () {
    final lines = [const LyricLine('scaling lyric line', '', 0)];
    final normal = lyricsGeometryFor(specFor(lines));
    final scaled = lyricsGeometryFor(
      specFor(lines, textScaler: const TextScaler.linear(1.5)),
    );
    expect(scaled.mainHeight(0), greaterThan(normal.mainHeight(0)));
  });
}
