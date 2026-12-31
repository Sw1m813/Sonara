import 'dart:math' as math;
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  test('a delayed continuity microphone must hear the entire sweep', () {
    final stimulus = generateCalibrationSweep();
    const lag = 48000;
    final recording = Float32List(stimulus.samples.length + lag)
      ..setAll(lag, stimulus.samples);
    RoomCalibrationResult measure(Float32List samples) => analyzeRoomCapture(
      recordings: [samples],
      stimulus: stimulus,
      captureSource: 'local_mic',
      isLosslessRaw: false,
    );
    final full = measure(recording);
    expect(full.ok, isTrue);
    expect(full.inspection.alignedOffsetSamples, lag);
    expect(full.metadata.isLosslessRaw, isFalse);
    final partial = measure(recording.sublist(0, stimulus.samples.length));
    expect(partial.ok, isFalse);
    expect(partial.fittedPeq.active, isFalse);
  });

  test('ambient calibration rejects silence, dropouts and nonfinite PCM', () {
    MusicSensingResult measure(Float32List samples) =>
        analyzeAmbientMusicCapture(microphone: samples, isLosslessRaw: false);
    final pcm = Float32List(48000 * 5);
    expect(measure(pcm).ok, isFalse);
    final rng = math.Random(1);
    for (var i = 0; i < pcm.length; i++) {
      if (i == 24000) expect(measure(pcm).ok, isFalse);
      pcm[i] = (rng.nextDouble() - .5) * .1;
    }
    expect(measure(pcm).ok, isTrue);
    pcm[1000] = double.nan;
    expect(measure(pcm).ok, isFalse);
  });
}
