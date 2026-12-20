// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'protocol.dart';

/// Scored candidate returned when executing L2 cross-source matching.
class MatchCandidateScore {
  const MatchCandidateScore({required this.candidate, required this.score});

  final ConnectTrackRef candidate;
  final double score;
}

/// Implements L1 (exact plugin source + ID), L2 (cross-source fuzzy metadata),
/// and L3 (local stream/artwork/lyrics URL) handoff resolution helpers.
class TrackHandoffMatcher {
  const TrackHandoffMatcher._();

  /// Returns `true` when the target peer has the exact same plugin source enabled
  /// and the track carries non-empty `sourceId` + `trackId` (L1 path).
  static bool canAttemptL1(
    ConnectTrackRef track,
    Set<String> availableSourceIds,
  ) {
    if (track.isLocal) return false;
    return track.sourceId.isNotEmpty &&
        track.trackId.isNotEmpty &&
        availableSourceIds.contains(track.sourceId);
  }

  /// Picks the best L2 cross-source match from [candidates] above [minScore].
  static MatchCandidateScore? pickBestL2Match(
    ConnectTrackRef target,
    List<ConnectTrackRef> candidates, {
    double minScore = 0.58,
    int durationToleranceMs = 5000,
  }) {
    final targetTitle = normalizeText(target.title);
    final targetArtist = normalizeText(target.artist);
    if (targetTitle.isEmpty || candidates.isEmpty) return null;

    MatchCandidateScore? best;
    for (final c in candidates) {
      final score = scoreCandidate(
        targetTitle: targetTitle,
        targetArtist: targetArtist,
        targetDurationMs: target.durationMs,
        candidate: c,
        durationToleranceMs: durationToleranceMs,
      );
      if (score >= minScore && (best == null || score > best.score)) {
        best = MatchCandidateScore(candidate: c, score: score);
      }
    }
    return best;
  }

  static double scoreCandidate({
    required String targetTitle,
    required String targetArtist,
    required int targetDurationMs,
    required ConnectTrackRef candidate,
    int durationToleranceMs = 5000,
  }) {
    final cTitle = normalizeText(candidate.title);
    final cArtist = normalizeText(candidate.artist);
    if (cTitle.isEmpty) return 0.0;

    final titleSim = _tokenSimilarity(targetTitle, cTitle);
    final artistSim = targetArtist.isEmpty || cArtist.isEmpty
        ? 0.5
        : _tokenSimilarity(targetArtist, cArtist);

    var durationSim = 0.6;
    if (targetDurationMs > 0 && candidate.durationMs > 0) {
      final diff = (targetDurationMs - candidate.durationMs).abs();
      if (diff <= durationToleranceMs) {
        durationSim = 1.0 - (diff / (durationToleranceMs * 2));
      } else {
        durationSim = (1.0 - (diff / 30000.0)).clamp(0.0, 0.35);
      }
    }

    return (titleSim * 0.55) + (artistSim * 0.25) + (durationSim * 0.20);
  }

  /// Builds the L3 read-only relative endpoint paths for a whitelisted stream ID.
  static ({String streamPath, String artworkPath, String lyricsPath})
  buildL3Paths(String streamId) => (
    streamPath: '/stream/$streamId',
    artworkPath: '/artwork/$streamId',
    lyricsPath: '/lyrics/$streamId',
  );

  static String normalizeText(String input) => input
      .toLowerCase()
      .replaceAll(RegExp(r'\s*\((feat|ft|live|remix|remaster)[^)]*\)'), '')
      .replaceAll(RegExp(r'[^\p{L}\p{N}\s]+', unicode: true), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static double _tokenSimilarity(String a, String b) {
    if (a == b) return 1.0;
    if (a.contains(b) || b.contains(a)) {
      final shorter = a.length < b.length ? a.length : b.length;
      final longer = a.length > b.length ? a.length : b.length;
      return (shorter / longer).clamp(0.65, 0.96);
    }
    final ta = a.split(' ').where((t) => t.isNotEmpty).toSet();
    final tb = b.split(' ').where((t) => t.isNotEmpty).toSet();
    if (ta.isEmpty || tb.isEmpty) return 0.0;
    final intersection = ta.intersection(tb).length;
    final union = ta.union(tb).length;
    return union == 0 ? 0.0 : intersection / union;
  }
}
