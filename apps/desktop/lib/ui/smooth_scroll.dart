import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/widgets.dart';

/// Ease discrete wheel notches after Scrollable has resolved nested targets,
/// axis modifiers and direction. Touch drags and pan-zoom stay pixel-for-pixel.
class SmoothScrollController extends ScrollController {
  SmoothScrollController({super.initialScrollOffset});

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    if (defaultTargetPlatform == TargetPlatform.macOS ||
        axisDirectionToAxis(context.axisDirection) == Axis.horizontal) {
      return super.createScrollPosition(physics, context, oldPosition);
    }
    return _PagePosition(
      physics: physics,
      context: context,
      initialPixels: initialScrollOffset,
      oldPosition: oldPosition,
    );
  }
}

class _PagePosition extends ScrollPositionWithSingleContext {
  _PagePosition({
    required super.physics,
    required super.context,
    required super.initialPixels,
    required super.oldPosition,
  });

  @override
  void pointerScroll(double delta) {
    // High resolution devices supply their own motion. A zero delta is the
    // framework's cancellation signal. Keep horizontal shelves independent.
    if (delta.abs() < 24 ||
        axis != Axis.vertical ||
        context.storageContext
                .getInheritedWidgetOfExactType<MediaQuery>()
                ?.data
                .disableAnimations ==
            true) {
      super.pointerScroll(delta);
      return;
    }
    final current = activity;
    // Continue from the pending destination while moving in one direction.
    // Reversing direction, tapping or jumping discards any remaining travel.
    final base =
        current is _WheelMotion && (current.target - pixels) * delta > 0
        ? current.target
        : pixels;
    final target = (base + delta).clamp(minScrollExtent, maxScrollExtent);
    if (current is _WheelMotion && target == current.target) return;
    if (target == pixels) {
      goIdle();
      return;
    }
    updateUserScrollDirection(
      delta > 0 ? ScrollDirection.reverse : ScrollDirection.forward,
    );
    if (current is _WheelMotion && current.motion.canContinue) {
      current.motion.retarget(pixels, target, delta: delta);
    } else {
      beginActivity(
        _WheelMotion(this, WheelGlide(pixels, target, delta: delta)),
      );
    }
  }
}

class _WheelMotion extends DrivenScrollActivity {
  _WheelMotion(_PagePosition position, this.motion)
    : super.simulation(position, motion, vsync: position.context.vsync);

  final WheelGlide motion;
  double get target => motion.target;
}

/// Velocity-adaptive damped wheel simulation.
///
/// Wheel spin cadence controls the glide speed (capped at [maxSpeed]), while
/// an exponential damping tail lets the page coast smoothly to rest after the
/// wheel stops instead of braking abruptly. Retargets reuse the active ticker
/// with C1-continuous velocity and zero overshoot.
class WheelGlide extends Simulation {
  WheelGlide(double origin, double target, {double? delta}) {
    retarget(origin, target, delta: delta);
  }

  /// Upper bound on scroll velocity in logical pixels per second.
  static const double maxSpeed = 3400.0;
  static const double _minCruiseCap = 1050.0;
  static const double _accel = 22000.0;
  static const double _minDamping = 6.8;
  static const double _maxDamping = 9.2;
  static const double _settleEps = 0.45;

  double _from = 0, target = 0;
  double _dir = 1;
  double _time = 0, _start = 0;
  double _v0 = 0, _vPeak = 0;
  double _t1 = 0, _t2 = 0;
  double _d1 = 0, _d2 = 0;
  double _k = _maxDamping;
  double _totalDuration = 0;
  double _wheelSpeed = 0;
  double _lastRetargetTime = -1;

  bool get canContinue => !isDone(_time);

  void retarget(double from, double to, {double? delta}) {
    final distance = to - from;
    final dist = distance.abs();
    if (dist <= _settleEps) {
      _from = to;
      target = to;
      _start = _time;
      _t1 = 0;
      _t2 = 0;
      _d1 = 0;
      _d2 = 0;
      _v0 = 0;
      _vPeak = 0;
      _totalDuration = 0;
      return;
    }

    final newDir = distance >= 0 ? 1.0 : -1.0;
    final continuing = (target - from) * distance > 0 && canContinue;
    final hasAdvanced = continuing && _time > _start;
    final speed0 = hasAdvanced
        ? (dx(_time) * newDir).clamp(0.0, maxSpeed)
        : 0.0;

    final step = (delta?.abs() ?? dist).clamp(1.0, maxSpeed);
    if (continuing && _lastRetargetTime >= 0) {
      final dt = (_time - _lastRetargetTime).clamp(0.012, 0.35);
      final instant = (step / dt).clamp(0.0, maxSpeed * 1.5);
      _wheelSpeed = (_wheelSpeed * 0.45 + instant * 0.55).clamp(0.0, maxSpeed);
    } else {
      _wheelSpeed = (step / 0.14).clamp(600.0, maxSpeed);
    }
    _lastRetargetTime = _time;

    final speedFrac = ((_wheelSpeed - 600.0) / (maxSpeed - 600.0)).clamp(
      0.0,
      1.0,
    );
    final vCap = (_wheelSpeed * 1.32).clamp(_minCruiseCap, maxSpeed);
    final kBase = _maxDamping - (_maxDamping - _minDamping) * speedFrac;

    _start = _time;
    _from = from;
    target = to;
    _dir = newDir;
    _v0 = speed0;

    if (speed0 > 0 && speed0 / kBase >= dist) {
      // Approaching a clamped edge at speed: increase damping so we settle
      // right at target with continuous velocity and zero overshoot.
      _t1 = 0;
      _t2 = 0;
      _d1 = 0;
      _d2 = 0;
      _vPeak = speed0;
      _k = speed0 / dist;
    } else if (speed0 >= vCap) {
      _t1 = 0;
      _d1 = 0;
      _vPeak = speed0;
      _k = kBase;
      final d3 = _vPeak / _k;
      _d2 = math.max(0.0, dist - d3);
      _t2 = _d2 > 0 ? _d2 / _vPeak : 0;
    } else {
      final ratio = _accel / kBase;
      final uncappedPeak =
          -ratio +
          math.sqrt(ratio * ratio + speed0 * speed0 + 2 * _accel * dist);
      _k = kBase;
      if (uncappedPeak <= vCap) {
        _vPeak = math.max(speed0, uncappedPeak);
        _t1 = (_vPeak - speed0) / _accel;
        _d1 = math.max(0.0, dist - _vPeak / _k);
        _d2 = 0;
        _t2 = _t1;
      } else {
        _vPeak = vCap;
        _t1 = (_vPeak - speed0) / _accel;
        _d1 = (_vPeak * _vPeak - speed0 * speed0) / (2 * _accel);
        final d3 = _vPeak / _k;
        _d2 = math.max(0.0, dist - _d1 - d3);
        _t2 = _t1 + _d2 / _vPeak;
      }
    }

    final d3 = math.max(0.0, dist - _d1 - _d2);
    final t3 = d3 > _settleEps ? math.log(d3 / _settleEps) / _k : 0.0;
    _totalDuration = _t2 + t3;
  }

  @override
  double x(double time) {
    _time = time;
    if (isDone(time)) return target;
    final dt = time - _start;
    if (dt <= 0) return _from;
    final dist = (target - _from).abs();
    final double moved;
    if (dt < _t1) {
      moved = _v0 * dt + 0.5 * _accel * dt * dt;
    } else if (dt < _t2) {
      moved = _d1 + _vPeak * (dt - _t1);
    } else {
      final u = dt - _t2;
      final d3 = math.max(0.0, dist - _d1 - _d2);
      moved = _d1 + _d2 + d3 * (1.0 - math.exp(-_k * u));
    }
    return _from + _dir * moved.clamp(0.0, dist);
  }

  @override
  double dx(double time) {
    if (isDone(time)) return 0.0;
    final dt = time - _start;
    if (dt <= 0) return _dir * _v0;
    if (dt < _t1) return _dir * (_v0 + _accel * dt);
    if (dt < _t2) return _dir * _vPeak;
    return _dir * _vPeak * math.exp(-_k * (dt - _t2));
  }

  @override
  bool isDone(double time) => time >= _start + _totalDuration;
}

/// Uncontrolled vertical views (e.g. profile and search history) use a
/// controller scoped to their own route, including during a cross-fade.
class SmoothPageScroll extends StatefulWidget {
  const SmoothPageScroll({super.key, required this.child});
  final Widget child;

  @override
  State<SmoothPageScroll> createState() => _SmoothPageScrollState();
}

class _SmoothPageScrollState extends State<SmoothPageScroll> {
  final _controller = SmoothScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PrimaryScrollController(
    controller: _controller,
    automaticallyInheritForPlatforms: const {
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
    },
    child: widget.child,
  );
}
