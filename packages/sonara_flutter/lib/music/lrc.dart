// LRC lyrics parsing, normalising Lyrics into time-sorted LyricLines.
//
// Supports: several timestamps per line, [offset:±ms], enhanced LRC per-word timing <mm:ss.xx>,
// a separate translation LRC, and the same timestamp appearing twice (second line is the translation).

import 'dart:math' as math;

import 'package:collection/collection.dart' show lowerBound;
import 'package:flutter/foundation.dart';
import 'package:ypm_extensions_core/music/playback_models.dart';

final _stamp = RegExp(r'\s*\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
final _word = RegExp(r'<(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?>');
final _offset = RegExp(r'^\[offset:\s*([+-]?\d+)\s*\]', caseSensitive: false);

int _ms(Match m) {
  final frac = m.group(3) ?? '0';
  // .5 is 500ms, .05 is 50ms, .005 is 5ms.
  final fracMs = int.parse(frac.padRight(3, '0').substring(0, 3));
  return (int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!)) * 1000 + fracMs;
}

/// Parses an LRC text into timestamp order, keeping file order for equal times.
List<LyricLine> parseLrc(String lrc) {
  final rows = lrc.split(RegExp(r'\r?\n'));
  var offset = 0;
  for (final row in rows.reversed) {
    final off = _offset.firstMatch(row.trimLeft());
    if (off != null) {
      // An offset too large for an int counts as no offset.
      offset = int.tryParse(off.group(1)!) ?? 0;
      break;
    }
  }
  final out = <LyricLine>[];
  for (final raw in rows) {
    final line = raw.trim();
    final stamps = <int>[];
    var rest = line;
    while (true) {
      final m = _stamp.matchAsPrefix(rest);
      if (m == null) break;
      stamps.add(_ms(m));
      rest = rest.substring(m.end);
    }
    // Metadata like [ti:] or [ar:], or lines without a time
    if (stamps.isEmpty) continue;
    for (final s in stamps) {
      final (text, words) = _words(rest, s);
      // A positive offset makes lyrics appear earlier.
      final start = (s - offset).clamp(0, 1 << 31);
      out.add(
        LyricLine(start: start, text: text, words: _shift(words, -offset)),
      );
    }
  }
  mergeSort(out, compare: (a, b) => a.start.compareTo(b.start));
  return out;
}

(String, List<LyricWord>) _words(String s, int lineStart) {
  final ms = _word.allMatches(s).toList();
  if (ms.isEmpty) return (s.trim(), const []);
  final words = <LyricWord>[];
  final prefix = s.substring(0, ms.first.start);
  if (prefix.trim().isNotEmpty) {
    words.add(
      LyricWord(
        start: lineStart,
        end: math.max(lineStart, _ms(ms.first)),
        text: prefix,
      ),
    );
  }
  for (var i = 0; i < ms.length; i++) {
    final end = i + 1 < ms.length ? ms[i + 1].start : s.length;
    final text = s.substring(ms[i].end, end);
    // A trailing <time> only marks the end of the previous word
    if (text.isEmpty) continue;
    final next = i + 1 < ms.length ? _ms(ms[i + 1]) : 0;
    words.add(LyricWord(start: _ms(ms[i]), end: next, text: text));
  }
  return (words.map((w) => w.text).join().trim(), words);
}

List<LyricWord> _shift(List<LyricWord> ws, int d) => d == 0
    ? ws
    : [
        for (final w in ws)
          LyricWord(
            start: w.start + d,
            end: w.end == 0 ? 0 : w.end + d,
            text: w.text,
          ),
      ];

/// Cue times arrive in order from parseLrc. Only build a search index when
/// an exact lookup misses. A plugin may supply original lines out of order.
class _Translations {
  final byTime = <int, String>{};
  late final _times = byTime.keys.toList(growable: false);

  String at(int start) {
    if (byTime.isEmpty) return '';
    final exact = byTime[start];
    if (exact != null) return exact;
    final i = lowerBound(_times, start);
    final before = i == 0 ? 101 : start - _times[i - 1];
    final after = i == _times.length ? 101 : _times[i] - start;
    if (before > 100 && after > 100) return '';
    return byTime[_times[before <= after ? i - 1 : i]]!;
  }
}

/// Explicit lines keep their timings. Plain LRC uses the next cue as its end.
List<LyricLine> lyricLines(Lyrics l) {
  final explicit = l.lines.isNotEmpty;
  if (explicit &&
      (l.translation.isEmpty || l.lines.any((x) => x.translation.isNotEmpty))) {
    return l.lines;
  }

  var lines = explicit ? l.lines : parseLrc(l.lrc);
  final trans = _Translations();
  if (l.translation.isNotEmpty) {
    for (final t in parseLrc(l.translation)) {
      if (t.text.isNotEmpty) trans.byTime[t.start] = t.text;
    }
    if (explicit && trans.byTime.isEmpty) return lines;
  } else {
    // At a repeated timestamp, only the first extra non-empty line translates.
    final merged = <LyricLine>[];
    for (final line in lines) {
      if (merged.isNotEmpty &&
          merged.last.start == line.start &&
          merged.last.text.isNotEmpty &&
          line.text.isNotEmpty &&
          !trans.byTime.containsKey(line.start)) {
        trans.byTime[line.start] = line.text;
      } else {
        merged.add(line);
      }
    }
    lines = merged;
  }
  return [
    for (final (i, line) in lines.indexed)
      LyricLine(
        start: line.start,
        end: explicit
            ? line.end
            : (i + 1 < lines.length ? lines[i + 1].start : 0),
        text: line.text,
        translation: trans.at(line.start),
        words: line.words,
      ),
  ];
}

/// The line being sung at a given moment, or -1 if none.
@visibleForTesting
int lineAt(List<LyricLine> lines, int ms) {
  var lo = 0, hi = lines.length - 1, ans = -1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    if (lines[mid].start <= ms) {
      ans = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return ans;
}
