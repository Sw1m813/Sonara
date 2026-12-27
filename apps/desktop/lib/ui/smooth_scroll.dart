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
      current.motion.retarget(pixels, target);
    } else {
      beginActivity(_WheelMotion(this, WheelGlide(pixels, target)));
    }
  }
}

class _WheelMotion extends DrivenScrollActivity {
  _WheelMotion(_PagePosition position, this.motion)
    : super.simulation(position, motion, vsync: position.context.vsync);

  final WheelGlide motion;
  double get target => motion.target;
}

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
