// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:test/test.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

PlaybackSnapshot _snap({
  required String origin,
  required int rev,
  required int ts,
  bool playing = true,
  int pos = 1000,
  int capturedAt = 1000,
  int dur = 100000,
}) => PlaybackSnapshot(
  originDeviceId: origin,
  revision: rev,
  timestampMs: ts,
  playing: playing,
  positionMs: pos,
  positionCapturedAtMs: capturedAt,
  durationMs: dur,
  volume: 0.8,
  muted: false,
  shuffle: false,
  repeatMode: ConnectRepeatMode.off,
);

void main() {
  test('drops self echo and resolves conflicts deterministically', () {
    final arbiter = PeerStateArbiter(localDeviceId: 'dev-a');

    expect(
      arbiter.evaluateIncoming(_snap(origin: 'dev-a', rev: 10, ts: 9999)),
      ArbitrationDecision.dropSelfEcho,
    );
    expect(
      arbiter.evaluateIncoming(_snap(origin: 'dev-b', rev: 5, ts: 1000)),
      ArbitrationDecision.accept,
    );
    // Lower revision rejected
    expect(
      arbiter.evaluateIncoming(_snap(origin: 'dev-b', rev: 4, ts: 9999)),
      ArbitrationDecision.dropStale,
    );
    // Equal revision, newer timestamp wins
    expect(
      arbiter.evaluateIncoming(_snap(origin: 'dev-b', rev: 5, ts: 1200)),
      ArbitrationDecision.accept,
    );
    // Equal revision & timestamp, higher deviceId tie-breaker wins
    expect(
      arbiter.evaluateIncoming(_snap(origin: 'dev-c', rev: 5, ts: 1200)),
      ArbitrationDecision.accept,
    );
    expect(
      arbiter.evaluateIncoming(_snap(origin: 'dev-b', rev: 5, ts: 1200)),
      ArbitrationDecision.dropStale,
    );
    expect(arbiter.nextLocalRevision(), 6);
  });

  test('interpolates position only while playing and clamps to duration', () {
    final playingSnap = _snap(
      origin: 'dev-b',
      rev: 1,
      ts: 1000,
      pos: 5000,
      capturedAt: 1000,
      dur: 10000,
    );
    expect(PeerStateArbiter.interpolatePositionMs(playingSnap, 3500), 7500);
    expect(PeerStateArbiter.interpolatePositionMs(playingSnap, 99999), 10000);

    final pausedSnap = _snap(
      origin: 'dev-b',
      rev: 2,
      ts: 2000,
      playing: false,
      pos: 5000,
      capturedAt: 1000,
      dur: 10000,
    );
    expect(PeerStateArbiter.interpolatePositionMs(pausedSnap, 9000), 5000);
  });

  test('drift correction triggers only above threshold', () {
    expect(
      PeerStateArbiter.computeDriftCorrectionMs(
        expectedMs: 5000,
        actualMs: 5400,
        thresholdMs: 600,
      ),
      isNull,
    );
    expect(
      PeerStateArbiter.computeDriftCorrectionMs(
        expectedMs: 5000,
        actualMs: 3900,
        thresholdMs: 600,
      ),
      5000,
    );
  });

  test('HandoffGuard suppresses local pause broadcast after ack', () {
    final guard = HandoffGuard();
    guard.registerOutgoing('ho-1', nowMs: 1000);
    expect(guard.shouldSuppressLocalPauseBroadcast(nowMs: 1100), isFalse);
    expect(guard.consumeAccepted('ho-1', nowMs: 1200, suppressMs: 1000), isTrue);
    expect(guard.consumeAccepted('ho-1', nowMs: 1250), isFalse);
    expect(guard.shouldSuppressLocalPauseBroadcast(nowMs: 1500), isTrue);
    expect(guard.shouldSuppressLocalPauseBroadcast(nowMs: 2500), isFalse);
  });

  test('acceptAuthoritative resets after peer restart and syncRevision advances counter', () {
    final arbiter = PeerStateArbiter(localDeviceId: 'dev-a');
    expect(
      arbiter.evaluateIncoming(_snap(origin: 'dev-b', rev: 50, ts: 10000)),
      ArbitrationDecision.accept,
    );
    // Restarted peer emits rev=1 on helloAck -> accepted authoritatively
    arbiter.acceptAuthoritative(_snap(origin: 'dev-b', rev: 1, ts: 20000));
    expect(arbiter.current?.revision, 1);
    expect(
      arbiter.evaluateIncoming(_snap(origin: 'dev-b', rev: 2, ts: 21000)),
      ArbitrationDecision.accept,
    );
    arbiter.syncRevision(25);
    expect(arbiter.nextLocalRevision(), 26);
  });
}
