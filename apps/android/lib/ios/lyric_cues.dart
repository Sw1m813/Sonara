// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../data.dart';
import '../music/lyric_formats.dart';
import '../state.dart' show AppState, LyricMode;

/// UTF-16 ranges address both Flutter paragraphs and Core Text, including
/// mixed-width text. Whitespace belongs to the layout, not to the singer.
typedef LyricCue = ({int from, int to, int startMs, int endMs});

/// Only this small, numeric message crosses the channel on playback ticks.
/// The clock is signed: a negative offset can precede the start of the song.
List<num> iosPlaybackPosition(AppState app) {
  final connect = app.connect;
  if (connect.shouldShowRemotePlayer) {
    return [connect.remotePositionSec, connect.remoteDurationSec, -1, 0, 0, -1];
  }
  final active = app.lyricIndex;
  return [
    app.position,
    app.playbackDuration,
    active,
    app.effectiveLyricPositionMs,
    app.lyricClockRunning ? 1 : 0,
    active >= 0 ? active : app.lyricAnchorIndex,
  ];
}

/// AppState replaces its immutable line list when a track or source changes.
/// Keep the timing inputs here; the host already retains the last encoded JSON.
class IOSLyricTimeline {
  (List<LyricLine>, LyricMode, bool)? _source;
  int? _openStart;
  int _duration = 0;

  /// Null means the native player already has this timeline. An empty list
  /// explicitly clears it, including on a switch to Connect playback.
  List<Map<String, Object>>? update(AppState app) {
    final remote = app.connect.shouldShowRemotePlayer;
    final lines = remote ? const <LyricLine>[] : app.lyricLines;
    final mode = app.lyricMode;
    final simulate = app.simulateKaraokeLrc;
    final source = (lines, mode, simulate);
    final duration = remote ? 0 : (app.playbackDuration * 1000).round();
    final start = _openStart;
    if (_source == source &&
        (start == null ||
            _duration == duration ||
            (_duration <= start && duration <= start))) {
      return null;
    }
    _source = source;
    _duration = duration;
    _openStart = null;
    return [for (final line in lines) _encode(line, mode, simulate)];
  }

  Map<String, Object> _encode(LyricLine line, LyricMode mode, bool simulate) {
    // Whitespace affects Core Text offsets. Trim only for the empty check,
    // matching the original strings that SwiftUI actually displays.
    final translated = mode == LyricMode.trans && line.trans.trim().isNotEmpty;
    final cues = lyricCues(
      line,
      text: translated ? line.trans : line.text,
      translation: translated,
      simulate: simulate,
      trackEndMs: _duration,
      onOpenEnd: () => _openStart ??= line.start,
    );
    return {
      'text': line.text,
      'translation': line.trans,
      'start': line.start,
      'end': line.end,
      'timed': line.hasWordTimings,
      'cues': [
        for (final cue in cues) [cue.from, cue.to, cue.startMs, cue.endMs],
      ],
    };
  }
}

/// Use the actual displayed string. A source may trim a word or insert spaces
/// between words, and a translation must never borrow the original's offsets.
List<LyricCue> lyricCues(
  LyricLine line, {
  required String text,
  required bool simulate,
  required int trackEndMs,
  bool translation = false,
  void Function()? onOpenEnd,
}) {
  if (text.isEmpty || line.start < 0 || line.start >= untimedLyricStart) {
    return const [];
  }
  final end = line.end > line.start
      ? line.end
      : trackEndMs > line.start
      ? trackEndMs
      : line.start + 4000;
  // Providers and fonts can use different apostrophes. Each replacement is
  // one UTF-16 code unit, keeping indices in the original display string.
  final normalized = text.replaceAll(_curlyApostrophe, "'");
  if (!translation && line.hasWordTimings) {
    final units = expandWordTimingsForDisplay([
      for (final w in line.words)
        (
          startMs: w.start,
          endMs: w.end,
          text: w.text.replaceAll(_curlyApostrophe, "'"),
        ),
    ], end);
    final matched = _matchCues(normalized, units);
    if (matched.isNotEmpty) {
      // Only a missing word end with no usable next timestamp needs the
      // track duration. Complete provider timestamps always take precedence.
      if (line.end <= line.start && onOpenEnd != null) {
        for (final (i, word) in line.words.indexed) {
          if (word.end <= word.start &&
              (i + 1 == line.words.length ||
                  line.words[i + 1].start <= word.start)) {
            onOpenEnd();
            break;
          }
        }
      }
      return matched;
    }
  }
  if (!simulate) return const [];
  if (line.end <= line.start) onOpenEnd?.call();
  return _matchCues(
    normalized,
    buildSimulatedWordTimings(
      text: normalized,
      lineStartMs: line.start,
      lineEndMs: end,
    ),
  );
}

final _space = RegExp(r'\s+');

final _curlyApostrophe = RegExp('[‘’ʼ＇]');
final _wordJoin = RegExp(r"(?<=[\p{L}\p{N}])'(?=[\p{L}\p{N}])", unicode: true);

List<LyricCue> _matchCues(String text, List<KaraokeWordTiming> units) {
  if (units.isEmpty) return const [];
  // Map code units back to complete grapheme clusters. Timings can split a
  // combining mark, a variation selector, or even a joined emoji.
  final offsets = <({int from, int to})>[];
  var offset = 0;
  for (final cluster in text.characters) {
    final next = offset + cluster.length;
    final length = cluster.replaceAll(_space, '').length;
    for (var i = 0; i < length; i++) {
      offsets.add((from: offset, to: next));
    }
    offset = next;
  }
  final compact = text.replaceAll(_space, '');
  // A standalone punctuation timestamp can be late, missing, or out of
  // order. Keep contractions on a single sweep between the spoken letters.
  final joins = <int>{
    if (text.contains("'"))
      for (final match in _wordJoin.allMatches(text)) ...[
        match.start,
        match.end,
      ],
  };
  final result = <LyricCue>[];
  var cursor = 0;
  for (final unit in units) {
    final part = unit.text.replaceAll(_space, '');
    if (part.isEmpty) continue;
    final first = cursor;
    for (var i = 0; i < part.length; i++) {
      // Some providers time "Im" or "I" + "m" but display "I’m". Absorb
      // only a word-internal apostrophe into this cue, preserving the
      // original UTF-16 range and all pauses between words.
      if (joins.isNotEmpty &&
          cursor < compact.length &&
          compact[cursor] == "'" &&
          part[i] != "'" &&
          joins.contains(offsets[cursor].from)) {
        cursor++;
      }
      if (cursor >= compact.length ||
          compact.codeUnitAt(cursor) != part.codeUnitAt(i)) {
        return const [];
      }
      cursor++;
    }
    var from = offsets[first].from;
    final to = offsets[cursor - 1].to;
    var start = unit.startMs;
    var end = unit.endMs;
    if (result.isNotEmpty && from < result.last.to) {
      final previous = result.removeLast();
      from = previous.from;
      start = previous.startMs;
      if (end < previous.endMs) end = previous.endMs;
    } else if (result.isNotEmpty &&
        joins.contains(from) &&
        from == result.last.to) {
      final previous = result.removeLast();
      from = previous.from;
      start = previous.startMs;
      if (end <= start) end = previous.endMs;
    }
    result.add((
      from: from,
      to: to,
      startMs: start,
      endMs: end > start ? end : start + 1,
    ));
  }
  return cursor == compact.length ? result : const [];
}
