import 'package:clock/clock.dart';

/// Interpolate between player events for both lyric views. After a stall the
/// last interpolated frame stays on screen until a fresh position arrives.
class LyricClock {
  static const _maxDriftMs = 350;
  final Stopwatch _elapsed = identical(clock, const Clock())
      ? Stopwatch()
      : clock.stopwatch();
  int _anchorMs = 0;

  void sync(int positionMs, {required bool playing, bool force = false}) {
    if (!force && _anchorMs == positionMs && _elapsed.isRunning == playing) {
      return;
    }
    _anchorMs = positionMs;
    _elapsed
      ..stop()
      ..reset();
    if (playing) _elapsed.start();
  }

  int get positionMs =>
      _anchorMs + _elapsed.elapsedMilliseconds.clamp(0, _maxDriftMs);

  bool get stalled => _elapsed.elapsedMilliseconds >= _maxDriftMs;
}
