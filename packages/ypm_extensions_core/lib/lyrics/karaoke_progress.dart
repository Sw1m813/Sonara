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
