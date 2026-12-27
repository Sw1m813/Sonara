import 'package:flutter/physics.dart';

/// Retarget one running ticker. Starting a fresh controller on every notch
/// loses the first frame of each step, especially on high-rate mice.
class WheelGlide extends Simulation {
  WheelGlide(double origin, double target) {
    retarget(origin, target);
  }

  double _from = 0, target = 0;
  double _time = 0, _start = 0, _duration = 0, _slope = 0;

  bool get canContinue => !isDone(_time);

  void retarget(double from, double to) {
    final distance = to - from;
    final continuing = (target - from) * distance > 0 && canContinue;
    final speed = continuing ? dx(_time) : 0.0;
    _start = _time;
    _from = from;
    target = to;
    _duration = (.115 + distance.abs() * .00028).clamp(.125, .185);
    // A cubic with a zero terminal velocity stays monotone in this range.
    _slope = continuing ? (speed * _duration / distance).clamp(0.0, 3.0) : 2.5;
  }

  double _progress(double t) => ((t - _start) / _duration).clamp(0.0, 1.0);

  @override
  double x(double time) {
    _time = time;
    if (isDone(time)) return target;
    final t = _progress(time);
    final k = t * (t * (3 - 2 * t) + _slope * (1 - t) * (1 - t));
    return _from + (target - _from) * k;
  }

  @override
  double dx(double time) {
    final t = _progress(time);
    return (target - _from) /
        _duration *
        (1 - t) *
        (6 * t + _slope * (1 - 3 * t));
  }

  @override
  bool isDone(double time) => time >= _start + _duration;
}
