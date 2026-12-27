import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';

import '../data.dart';
import '../state.dart';
import '../theme.dart';

/// Inputs that determine lyric measurement and line positions.
///
/// [lines] is compared by identity: AppState replaces the list when lyrics
/// change, so a new list correctly misses the cache while unchanged lyrics hit
/// it without an O(N) comparison on every playback-position tick.
class LyricsGeometrySpec {
  const LyricsGeometrySpec({
    required this.lines,
    required this.mode,
    required this.maxWidth,
    this.maxActiveHeight = double.infinity,
    required this.textScaler,
    this.locale,
    this.big = 40,
    this.subBig = 18,
    this.small = 0.55,
    this.subSmall = 0.8,
    this.gap = 34,
    this.subGap = 8,
    this.lineHeight = 1.1,
    this.fontFamily,
    this.fontFamilyFallback,
    this.fontScale = 1,
    this.letterSpacing = 0,
    this.weightOffset = 0,
  });

  final List<LyricLine> lines;
  final LyricMode mode;
  final double maxWidth;

  /// Unfaded viewport height available to the current lyric and translation.
  final double maxActiveHeight;
  final TextScaler textScaler;
  final Locale? locale;

  /// Full-size lyrics. Every line is laid out at this font, so line breaks are fixed;
  /// other rows only paint scaled down (scaling doesn't re-layout), so lines don't jump when switching.
  /// Other rows use [small] for lyrics (about 22pt) and [subSmall] for translations (about 14pt).
  final double big, subBig, small, subSmall;

  /// Vertical gap between rows and between the lyrics and translation inside a row.
  final double gap, subGap;

  /// Active line-height multiplier and optional custom lyrics font family / fallback.
  final double lineHeight;
  final String? fontFamily;
  final List<String>? fontFamilyFallback;
  final double fontScale, letterSpacing;
  final int weightOffset;

  String mainText(int row) =>
      mode == LyricMode.trans && lines[row].trans.isNotEmpty
      ? lines[row].trans
      : lines[row].text;

  String? subText(int row) =>
      mode == LyricMode.both && lines[row].trans.isNotEmpty
      ? lines[row].trans
      : null;

  @override
  bool operator ==(Object other) =>
      other is LyricsGeometrySpec &&
      identical(lines, other.lines) &&
      mode == other.mode &&
      maxWidth == other.maxWidth &&
      maxActiveHeight == other.maxActiveHeight &&
      textScaler == other.textScaler &&
      locale == other.locale &&
      big == other.big &&
      subBig == other.subBig &&
      small == other.small &&
      subSmall == other.subSmall &&
      gap == other.gap &&
      subGap == other.subGap &&
      lineHeight == other.lineHeight &&
      fontFamily == other.fontFamily &&
      fontScale == other.fontScale &&
      letterSpacing == other.letterSpacing &&
      weightOffset == other.weightOffset &&
      listEquals(fontFamilyFallback, other.fontFamilyFallback);

  @override
  int get hashCode => Object.hash(
    identityHashCode(lines),
    mode,
    maxWidth,
    maxActiveHeight,
    textScaler,
    locale,
    big,
    subBig,
    small,
    subSmall,
    gap,
    subGap,
    lineHeight,
    fontFamily,
    fontFamilyFallback == null ? null : Object.hashAll(fontFamilyFallback!),
    fontScale,
    letterSpacing,
    weightOffset,
  );
}

/// Inclusive-exclusive range of lyric rows to build.
class LyricsWindow {
  const LyricsWindow(this.start, this.end);

  final int start, end;

  int get length => end - start;
  bool get isEmpty => end <= start;

  @override
  bool operator ==(Object other) =>
      other is LyricsWindow && start == other.start && end == other.end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'LyricsWindow($start, $end)';
}

/// Cached line measurements and positions for one immutable lyric list/configuration.
///
/// Positions are stored for browsing geometry (every row small). Follow geometry
/// enlarges only the active row, so its positions are derived in O(1): rows after
/// the active row shift by that row's height delta.
class LyricsGeometry {
  LyricsGeometry._(this.spec, int anchor)
    : _first = anchor,
      _last = anchor,
      _tops = List<double>.filled(spec.lines.length, 0),
      _mainHeights = List<double>.filled(spec.lines.length, 0),
      _browseHeights = List<double>.filled(spec.lines.length, 0),
      _activeHeights = List<double>.filled(spec.lines.length, 0) {
    if (lineCount > 0) _measure(anchor);
  }

  /// A complete layout with the first line at zero, e.g. for export.
  factory LyricsGeometry.measure(LyricsGeometrySpec spec) {
    final geometry = LyricsGeometry._(spec, 0);
    if (geometry.lineCount > 0) geometry._extendTo(geometry.lineCount - 1);
    return geometry;
  }

  final LyricsGeometrySpec spec;
  final List<double> _tops, _mainHeights, _browseHeights, _activeHeights;
  final _fittedScales = <int, double>{};

  // The player needs exact distances around the current line, not the
  // absolute length of the whole song. Positive and negative offsets grow
  // away from a fixed origin, so filling in earlier rows never moves a drag.
  int _first, _last;
  bool get atStart => _first == 0;
  bool get atEnd => _last == lineCount - 1;
  @visibleForTesting
  int get measuredRows => lineCount == 0 ? 0 : _last - _first + 1;
  double _maxDelta = 0, _maxBrowse = 0;
  double get maxActiveDelta => _maxDelta;
  double get maxBrowseHeight => _maxBrowse;
  int get lineCount => _tops.length;

  late final _primary = tsLyrics(
    spec.big,
    w: w900,
    f: F.wide,
    h: spec.lineHeight,
  );
  // Match the wide face used to render translations, including wrapped lines.
  late final _secondary = tsLyrics(spec.subBig, w: w700, h: 1.3);
  final _heights = <(bool, String), double>{};

  double _textHeight(String text, {bool sub = false}) {
    final key = (sub, text);
    final hit = _heights[key];
    if (hit != null) return hit;
    final painter = TextPainter(
      text: cjkSpan(text, sub ? _secondary : _primary),
      textDirection: TextDirection.ltr,
      textScaler: spec.textScaler,
      locale: spec.locale,
    )..layout(maxWidth: spec.maxWidth);
    final height = painter.height;
    painter.dispose();
    if (_heights.length >= 256) _heights.clear();
    return _heights[key] = height;
  }

  void _measure(int i) {
    final main = _mainHeights[i] = _textHeight(mainText(i));
    final sub = subText(i);
    final secondary = sub == null ? 0.0 : _textHeight(sub, sub: true);
    final gap = sub == null ? 0.0 : spec.subGap;
    final browse = _browseHeights[i] =
        main * spec.small + gap + secondary * spec.subSmall;
    // Only fit exceptionally tall rows. Keep the original line breaks and
    // never make either text smaller than when browsing the lyrics.
    final natural = main + secondary;
    var scale = 1.0;
    if (natural > 0 && natural + gap > spec.maxActiveHeight) {
      scale = math.max(
        math.max(spec.small, spec.subSmall),
        (spec.maxActiveHeight - gap) / natural,
      );
      _fittedScales[i] = scale;
    }
    final active = _activeHeights[i] = natural * scale + gap;
    _maxDelta = math.max(_maxDelta, active - browse);
    _maxBrowse = math.max(_maxBrowse, browse);
  }

  void _extendTo(int row) {
    while (_first > row) {
      final i = --_first;
      _measure(i);
      _tops[i] = _tops[i + 1] - _browseHeights[i] - spec.gap;
    }
    while (_last < row) {
      final i = ++_last;
      _measure(i);
      _tops[i] = _tops[i - 1] + _browseHeights[i - 1] + spec.gap;
    }
  }

  /// Measure only newly exposed rows, including the scroll/animation margin.
  void cover(double from, double to, {required int activeRow}) {
    if (lineCount == 0) return;
    if (activeRow >= 0) _extendTo(activeRow);
    while (!atStart && top(_first, activeRow: activeRow) > from) {
      _extendTo(_first - 1);
    }
    while (!atEnd && top(_last, activeRow: activeRow) <= to) {
      _extendTo(_last + 1);
    }
  }

  String mainText(int row) => spec.mainText(row);
  String? subText(int row) => spec.subText(row);
  double activeScale(int row) {
    _extendTo(row);
    return _fittedScales[row] ?? 1.0;
  }

  double mainHeight(int row) {
    _extendTo(row);
    return _mainHeights[row];
  }

  double _delta(int row) => _activeHeights[row] - _browseHeights[row];

  /// Top of [row]. Pass the singing row as [activeRow], or -1 while browsing.
  double top(int row, {required int activeRow}) {
    _extendTo(row);
    if (activeRow >= 0 && row > activeRow) _extendTo(activeRow);
    var out = _tops[row];
    if (activeRow >= 0 && row > activeRow) out += _delta(activeRow);
    return out;
  }

  double height(int row, {required int activeRow}) {
    _extendTo(row);
    return row == activeRow ? _activeHeights[row] : _browseHeights[row];
  }

  /// Row covering the content coordinate [y], clamped to the first and last row.
  ///
  /// Used to tell which line sits at the middle of the viewport, e.g. for the
  /// seek pill shown while the user scrolls the lyrics.
  int rowAt(double y, {required int activeRow}) {
    if (lineCount == 0) return 0;
    cover(y, y, activeRow: activeRow);
    var lo = _first, hi = _last, ans = _first;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (top(mid, activeRow: activeRow) <= y) {
        ans = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return ans;
  }

  /// Binary-search the rows intersecting the viewport plus [overscan].
  ///
  /// [offset] is subtracted from row tops when painting, so content in
  /// `[offset - overscan, offset + viewportHeight + overscan]` can be visible.
  LyricsWindow visibleWindow({
    required int activeRow,
    required double offset,
    required double viewportHeight,
    required double overscan,
  }) {
    if (lineCount == 0) return const LyricsWindow(0, 0);
    final minY = offset - overscan;
    final maxY = offset + viewportHeight + overscan;

    cover(minY, maxY, activeRow: activeRow);
    var lo = _first, hi = _last + 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      final bottom =
          top(mid, activeRow: activeRow) + height(mid, activeRow: activeRow);
      if (bottom < minY) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    final start = lo;

    lo = start;
    hi = _last + 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (top(mid, activeRow: activeRow) <= maxY) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return LyricsWindow(start, math.max(start, lo));
  }
}

final _geometries = <LyricsGeometrySpec, LyricsGeometry>{};

/// Pass [anchor] for a viewport-relative layout. A distant seek starts a
/// fresh window instead of measuring the entire skipped section.
LyricsGeometry lyricsGeometryFor(LyricsGeometrySpec spec, {int? anchor}) {
  final hit = _geometries[spec];
  if (hit != null) {
    if (anchor == null
        ? hit.lineCount == 0 ||
              (hit.atStart && hit.atEnd && hit._tops.first == 0)
        : anchor >= hit._first - 64 && anchor <= hit._last + 64) {
      return hit;
    }
  }
  if (hit == null && _geometries.length >= 8) {
    _geometries.remove(_geometries.keys.first);
  }
  return _geometries[spec] = anchor == null
      ? LyricsGeometry.measure(spec)
      : LyricsGeometry._(spec, anchor);
}

@visibleForTesting
void clearLyricsGeometryCache() => _geometries.clear();
