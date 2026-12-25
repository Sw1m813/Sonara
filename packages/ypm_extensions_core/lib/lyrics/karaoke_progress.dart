// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

/// Pure helpers for word-by-word (karaoke) lyric timing calculations.
library karaoke_progress;

/// Single timed word/syllable span in absolute milliseconds.
typedef KaraokeWordTiming = ({int startMs, int endMs, String text});

/// Returns fill fraction `0.0..1.0` for a single word at [currentMs].
double computeWordFillFraction({
  required int currentMs,
  required int startMs,
  required int endMs,
}) {
  if (currentMs <= startMs) return 0.0;
  final effectiveEnd = endMs > startMs ? endMs : startMs + 300;
  if (currentMs >= effectiveEnd) return 1.0;
  return ((currentMs - startMs) / (effectiveEnd - startMs)).clamp(0.0, 1.0);
}

/// Computes overall character-weighted karaoke sweep progress `0.0..1.0` for
/// the active lyric line.
///
/// Returns `-1.0` when the line has no per-word timings and
/// [simulateStandardLrc] is `false` (indicating plain solid active-line highlight),
/// or when the line is untimed.
double computeKaraokeLineProgress({
  required int currentMs,
  required int lineStartMs,
  required int lineEndMs,
  required List<KaraokeWordTiming> words,
  required bool simulateStandardLrc,
}) {
  if (lineStartMs < 0) return -1.0;
  if (words.isNotEmpty) {
    final weights = <double>[];
    var totalWeight = 0.0;
    for (final w in words) {
      final weight = w.text.isEmpty ? 0.0 : w.text.runes.length.toDouble();
      weights.add(weight);
      totalWeight += weight;
    }
    if (totalWeight <= 0) return -1.0;
    var filled = 0.0;
    for (var i = 0; i < words.length; i++) {
      final w = words[i];
      var endMs = w.endMs;
      if (endMs <= w.startMs) {
        if (i + 1 < words.length && words[i + 1].startMs > w.startMs) {
          endMs = words[i + 1].startMs;
        } else if (lineEndMs > w.startMs) {
          endMs = lineEndMs;
        } else {
          endMs = w.startMs + 300;
        }
      }
      final frac = computeWordFillFraction(
        currentMs: currentMs,
        startMs: w.startMs,
        endMs: endMs,
      );
      filled += weights[i] * frac;
    }
    return (filled / totalWeight).clamp(0.0, 1.0);
  }
  if (!simulateStandardLrc) return -1.0;
  if (lineEndMs <= lineStartMs) return -1.0;
  return computeWordFillFraction(
    currentMs: currentMs,
    startMs: lineStartMs,
    endMs: lineEndMs,
  );
}

bool _isWideScript(int rune) =>
    (rune >= 0x3000 && rune <= 0x9FFF) ||
    (rune >= 0xAC00 && rune <= 0xD7AF) ||
    (rune >= 0xF900 && rune <= 0xFAFF) ||
    (rune >= 0xFF00 && rune <= 0xFFEF) ||
    (rune >= 0x20000 && rune <= 0x2FA1F);

bool _isAsciiWordChar(int rune) =>
    (rune >= 0x30 && rune <= 0x39) ||
    (rune >= 0x41 && rune <= 0x5A) ||
    (rune >= 0x61 && rune <= 0x7A) ||
    rune == 0x27;

bool _isWhitespaceRune(int rune) =>
    rune == 0x20 ||
    rune == 0x09 ||
    rune == 0x3000 ||
    rune == 0x0A ||
    rune == 0x0D;

/// Tokenizes a line-timed lyric into weighted character/word units and
/// distributes `[lineStartMs, lineEndMs]` across them for smooth multi-line
/// pseudo-karaoke rendering (avoids whole-box gradient drift on wrapped lines).
List<KaraokeWordTiming> buildSimulatedWordTimings({
  required String text,
  required int lineStartMs,
  required int lineEndMs,
}) {
  if (text.isEmpty || lineStartMs < 0) return const [];
  final rawUnits = <({String text, double weight})>[];
  final runes = text.runes.toList();
  var i = 0;
  while (i < runes.length) {
    final r = runes[i];
    if (_isAsciiWordChar(r)) {
      final start = i;
      while (i < runes.length && _isAsciiWordChar(runes[i])) {
        i++;
      }
      final word = String.fromCharCodes(runes.sublist(start, i));
      rawUnits.add((text: word, weight: word.length * 0.55));
    } else if (_isWhitespaceRune(r)) {
      final start = i;
      while (i < runes.length && _isWhitespaceRune(runes[i])) {
        i++;
      }
      rawUnits.add((
        text: String.fromCharCodes(runes.sublist(start, i)),
        weight: 0.25,
      ));
    } else if (_isWideScript(r)) {
      rawUnits.add((text: String.fromCharCode(r), weight: 1.0));
      i++;
    } else {
      rawUnits.add((text: String.fromCharCode(r), weight: 0.35));
      i++;
    }
  }
  if (rawUnits.isEmpty || rawUnits.length > 240) return const [];
  final totalWeight = rawUnits.fold<double>(0, (acc, u) => acc + u.weight);
  if (totalWeight <= 0) return const [];

  final effectiveEnd = lineEndMs > lineStartMs ? lineEndMs : lineStartMs + 4000;
  final rawSpan = (effectiveEnd - lineStartMs).toDouble();
  // Reserve a 4% tail margin without ever exceeding rawSpan or inverting clamp bounds.
  final usableSpan = (rawSpan * 0.96).clamp(1.0, 60000.0);

  final out = <KaraokeWordTiming>[];
  var accWeight = 0.0;
  for (final u in rawUnits) {
    final s = lineStartMs + (usableSpan * (accWeight / totalWeight)).round();
    accWeight += u.weight;
    final eRaw = lineStartMs + (usableSpan * (accWeight / totalWeight)).round();
    final e = eRaw > s ? eRaw : (s + 1 <= effectiveEnd ? s + 1 : effectiveEnd);
    out.add((startMs: s, endMs: e, text: u.text));
  }
  return out;
}

/// Fills missing word `endMs` values and subdivides long multi-character CJK
/// word tokens (length >= 3) evenly into per-character spans for smoother sweep.
List<KaraokeWordTiming> expandWordTimingsForDisplay(
  List<KaraokeWordTiming> words,
  int lineEndMs,
) {
  if (words.isEmpty) return const [];
  final out = <KaraokeWordTiming>[];
  for (var i = 0; i < words.length; i++) {
    final w = words[i];
    if (w.text.isEmpty) continue;
    var endMs = w.endMs;
    if (endMs <= w.startMs) {
      if (i + 1 < words.length && words[i + 1].startMs > w.startMs) {
        endMs = words[i + 1].startMs;
      } else if (lineEndMs > w.startMs) {
        endMs = lineEndMs;
      } else {
        endMs = w.startMs + 300;
      }
    }
    final runes = w.text.runes.toList();
    final hasWide = runes.any(_isWideScript);
    if (hasWide && runes.length >= 3 && endMs > w.startMs) {
      final span = endMs - w.startMs;
      for (var j = 0; j < runes.length; j++) {
        final s = w.startMs + (span * j ~/ runes.length);
        final e = w.startMs + (span * (j + 1) ~/ runes.length);
        out.add((
          startMs: s,
          endMs: e > s ? e : s + 1,
          text: String.fromCharCode(runes[j]),
        ));
      }
    } else {
      out.add((startMs: w.startMs, endMs: endMs, text: w.text));
    }
  }
  return out;
}
