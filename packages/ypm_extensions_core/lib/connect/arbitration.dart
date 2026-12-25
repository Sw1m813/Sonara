// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'protocol.dart';

/// Decision returned by [PeerStateArbiter.evaluateIncoming].
enum ArbitrationDecision {
  /// Apply the incoming snapshot as the new authoritative state.
  accept,

  /// Drop because the message originated from this device (echo suppression).
  dropSelfEcho,

  /// Drop because local state is strictly newer under the peer dual-write order.
  dropStale,
}

/// Deterministic peer dual-write conflict resolver.
///
/// Ordering rule:
/// 1. Higher `revision` wins.
/// 2. Equal `revision`: newer `timestampMs` wins.
/// 3. Equal `revision` and `timestampMs`: lexicographically higher
///    `originDeviceId` wins so concurrent peers always converge.
class PeerStateArbiter {
  PeerStateArbiter({required this.localDeviceId});

  final String localDeviceId;
  PlaybackSnapshot? _current;
  int _localRevision = 0;

  PlaybackSnapshot? get current => _current;
  int get currentRevision => _localRevision;

  /// Allocates the next monotonic revision for a local mutation.
  int nextLocalRevision() {
    final base = _current == null
        ? _localRevision
        : _max(_localRevision, _current!.revision);
    _localRevision = base + 1;
    return _localRevision;
  }

  /// Records a locally produced snapshot after advancing its revision.
  void recordLocal(PlaybackSnapshot snapshot) {
    if (snapshot.revision > _localRevision) {
      _localRevision = snapshot.revision;
    }
    _current = snapshot;
  }

  /// Records a local read-only snapshot (e.g. `queueRequest` reply) without
  /// overwriting a newer remote peer snapshot.
  void recordLocalOutgoing(PlaybackSnapshot snapshot) {
    if (snapshot.revision > _localRevision) {
      _localRevision = snapshot.revision;
    }
    if (_current == null ||
        _current!.originDeviceId == localDeviceId ||
        snapshot.revision >= _current!.revision) {
      _current = snapshot;
    }
  }

  /// Accepts an authoritative initial snapshot from a peer (e.g. `helloAck`),
  /// allowing convergence even if the peer restarted and its revision reset.
  void acceptAuthoritative(PlaybackSnapshot incoming) {
    if (incoming.originDeviceId == localDeviceId) return;
    _current = incoming;
    _localRevision = incoming.revision;
  }

  /// Advances the local revision counter to at least [remoteRevision].
  void syncRevision(int remoteRevision) {
    if (remoteRevision > _localRevision) {
      _localRevision = remoteRevision;
    }
  }

  /// Evaluates an incoming remote snapshot against the current state.
  ArbitrationDecision evaluateIncoming(PlaybackSnapshot incoming) {
    if (incoming.originDeviceId == localDeviceId) {
      return ArbitrationDecision.dropSelfEcho;
    }
    final cur = _current;
    if (cur == null || _compare(incoming, cur) > 0) {
      _current = incoming;
      if (incoming.revision > _localRevision) {
        _localRevision = incoming.revision;
      }
      return ArbitrationDecision.accept;
    }
    return ArbitrationDecision.dropStale;
  }

  /// Smoothly interpolates playback position locally without high-frequency packets.
  static int interpolatePositionMs(PlaybackSnapshot snapshot, int nowMs) {
    if (!snapshot.playing)
      return snapshot.positionMs.clamp(0, _maxPos(snapshot));
    final elapsed = nowMs - snapshot.positionCapturedAtMs;
    final raw = snapshot.positionMs + (elapsed > 0 ? elapsed : 0);
    return raw.clamp(0, _maxPos(snapshot));
  }

  /// Returns the target seek position in ms when playback drift exceeds [thresholdMs],
  /// or `null` when drift is small enough to leave libmpv undisturbed.
  static int? computeDriftCorrectionMs({
    required int expectedMs,
    required int actualMs,
    int thresholdMs = 600,
  }) {
    if ((expectedMs - actualMs).abs() <= thresholdMs) return null;
    return expectedMs < 0 ? 0 : expectedMs;
  }

  /// Estimates RTT in ms from a ping/pong exchange.
  static int estimateRttMs({required int sentAtMs, required int receivedAtMs}) {
    final rtt = receivedAtMs - sentAtMs;
    return rtt < 0 ? 0 : rtt;
  }

  /// Estimates one-way clock offset (`remoteNowMs - localNowMs`) from a ping/pong
  /// exchange using the midpoint of local send/receive timestamps.
  static int estimateClockOffsetMs({
    required int sentAtMs,
    required int serverAtMs,
    required int receivedAtMs,
  }) {
    final localMidMs = (sentAtMs + receivedAtMs) ~/ 2;
    return serverAtMs - localMidMs;
  }

  static int _compare(PlaybackSnapshot a, PlaybackSnapshot b) {
    final revDiff = a.revision.compareTo(b.revision);
    if (revDiff != 0) return revDiff;
    final tsDiff = a.timestampMs.compareTo(b.timestampMs);
    if (tsDiff != 0) return tsDiff;
    return a.originDeviceId.compareTo(b.originDeviceId);
  }

  static int _max(int a, int b) => a >= b ? a : b;

  static int _maxPos(PlaybackSnapshot s) =>
      s.durationMs > 0 ? s.durationMs : 1 << 31;
}

/// Prevents pause-broadcast feedback loops during active device handoffs.
class HandoffGuard {
  final Map<String, int> _pending = {};
  int _suppressBroadcastUntilMs = 0;

  void registerOutgoing(String handoffId, {int nowMs = 0, int ttlMs = 30000}) {
    final now = nowMs == 0 ? DateTime.now().millisecondsSinceEpoch : nowMs;
    _prune(now);
    _pending[handoffId] = now + ttlMs;
  }

  /// Marks an outgoing handoff as accepted and suppresses outgoing pause
  /// broadcasts briefly so pausing the origin device stays local.
  bool consumeAccepted(
    String handoffId, {
    int nowMs = 0,
    int suppressMs = 1500,
  }) {
    final now = nowMs == 0 ? DateTime.now().millisecondsSinceEpoch : nowMs;
    _prune(now);
    final removed = _pending.remove(handoffId) != null;
    if (removed) {
      _suppressBroadcastUntilMs = now + suppressMs;
    }
    return removed;
  }

  bool shouldSuppressLocalPauseBroadcast({int nowMs = 0}) {
    final now = nowMs == 0 ? DateTime.now().millisecondsSinceEpoch : nowMs;
    return now <= _suppressBroadcastUntilMs;
  }

  void _prune(int nowMs) {
    _pending.removeWhere((_, exp) => exp < nowMs);
  }
}

/// Estimates clock skew between local wall clock and a remote Connect peer
/// using ping/pong timestamps (`serverAtMs - localMidMs`).
///
/// Outlier samples with excessive RTT (> [maxAcceptedRttMs]) are rejected so
/// transient Wi-Fi stalls do not corrupt playback interpolation.
class ClockSyncEstimator {
  ClockSyncEstimator({this.maxAcceptedRttMs = 2000, this.ewmaAlpha = 0.25});

  final int maxAcceptedRttMs;
  final double ewmaAlpha;

  int _offsetMs = 0;
  int _lastRttMs = 0;
  int _samples = 0;

  /// Current estimated `remoteMs - localMs` offset.
  int get clockOffsetMs => _offsetMs;

  /// Most recent accepted round-trip time in milliseconds.
  int get lastRttMs => _lastRttMs;

  /// Number of accepted samples since the last [reset].
  int get sampleCount => _samples;

  /// Records a pong exchange. Returns `true` if the sample was accepted.
  bool recordPong({
    required int clientSentAtMs,
    required int serverAtMs,
    required int clientReceivedAtMs,
  }) {
    if (clientSentAtMs <= 0 || clientReceivedAtMs < clientSentAtMs) {
      return false;
    }
    final rtt = clientReceivedAtMs - clientSentAtMs;
    _lastRttMs = rtt;
    if (serverAtMs <= 0 || rtt > maxAcceptedRttMs) {
      return false;
    }
    final sampleOffset = PeerStateArbiter.estimateClockOffsetMs(
      sentAtMs: clientSentAtMs,
      serverAtMs: serverAtMs,
      receivedAtMs: clientReceivedAtMs,
    );
    if (_samples == 0 || rtt <= 80 && _samples < 3) {
      _offsetMs = sampleOffset;
    } else {
      _offsetMs = ((_offsetMs * (1.0 - ewmaAlpha)) + (sampleOffset * ewmaAlpha))
          .round();
    }
    _samples++;
    return true;
  }

  /// Converts a remote peer timestamp into local wall-clock time.
  int toLocalTimestampMs(int remoteMs) => remoteMs - _offsetMs;

  /// Converts a local timestamp into remote peer wall-clock time.
  int toRemoteTimestampMs(int localMs) => localMs + _offsetMs;

  void reset() {
    _offsetMs = 0;
    _lastRttMs = 0;
    _samples = 0;
  }
}
