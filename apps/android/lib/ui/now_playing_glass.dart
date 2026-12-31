import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/liquid_glass.dart';

import '../state.dart';
import '../theme.dart';
import 'liquid_glass.dart';

/// Share the app's capture and quality setting, including when glass is off.
/// A player embedded on its own still needs a host.
class PhonePlaybackGlassHost extends StatelessWidget {
  const PhonePlaybackGlassHost({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (context.dependOnInheritedWidgetOfExactType<LiquidGlassScope>() !=
        null) {
      return child;
    }
    return GlassHost(
      mode: context.app.themeEngine.prefs.effectiveGlassMode,
      intensity: context.app.themeEngine.prefs.glassIntensity,
      child: child,
    );
  }
}

/// Phone controls and labels sit directly on the artwork, which may be much
/// lighter than the app's normal palette.
class TransportBackdrop extends InheritedWidget {
  const TransportBackdrop({
    super.key,
    required this.light,
    required super.child,
  });
  final bool light;

  static bool isLight(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TransportBackdrop>()?.light ??
      false;

  static Color foreground(BuildContext context) =>
      isLight(context) ? darkInk : white;

  static Color accentForeground(BuildContext context) =>
      isLight(context) && accent.computeLuminance() > .16
      ? Color.lerp(accent, darkInk, .55)!
      : accent;

  @override
  bool updateShouldNotify(TransportBackdrop oldWidget) =>
      oldWidget.light != light;
}

/// A flat track shared by the phone's playback and volume controls. The hit
/// area stays full size while the rail thickens slightly under the finger.
class PhoneSliderTrack extends StatelessWidget {
  const PhoneSliderTrack({
    super.key,
    required this.fraction,
    this.height = 4,
    required this.dragging,
    this.hover,
    this.tint,
  });

  final double fraction, height;
  final bool dragging;
  final double? hover;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final light = TransportBackdrop.isLight(context);
    final ink = light ? darkInk : white;
    final played = tint == null ? ink : Color.lerp(ink, tint, .3)!;
    return TweenAnimationBuilder<double>(
      tween: Tween(
        end:
            height +
            (dragging
                ? 2
                : hover != null
                ? 1
                : 0),
      ),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : themeDuration(fast),
      curve: Curves.easeOut,
      builder: (_, thickness, _) => Center(
        child: SizedBox(
          width: double.infinity,
          height: thickness,
          child: CustomPaint(
            painter: _PhoneTrackPainter(
              fraction: fraction,
              hover: hover,
              track: ink.withValues(alpha: light ? .20 : .25),
              fill: played.withValues(alpha: dragging ? .90 : .68),
            ),
          ),
        ),
      ),
    );
  }
}

class _PhoneTrackPainter extends CustomPainter {
  const _PhoneTrackPainter({
    required this.fraction,
    required this.hover,
    required this.track,
    required this.fill,
  });

  final double fraction;
  final double? hover;
  final Color track, fill;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final h = size.height;
    final radius = Radius.circular(h / 2);
    final bounds = RRect.fromRectAndRadius(Offset.zero & size, radius);
    final paint = Paint()..color = track;
    canvas.drawRRect(bounds, paint);

    void drawLevel(double level, Color color) {
      final x = level.clamp(0.0, 1.0) * size.width;
      if (x <= 0) return;
      // Clip the round tip instead of showing a full dot at the first second.
      if (x < h) {
        canvas.save();
        canvas.clipRRect(bounds);
      }
      canvas.drawRRect(
        RRect.fromLTRBR(math.min(0, x - h), 0, x, h, radius),
        paint..color = color,
      );
      if (x < h) canvas.restore();
    }

    if (hover != null && hover! > fraction) drawLevel(hover!, track);
    drawLevel(fraction, fill);
  }

  @override
  bool shouldRepaint(_PhoneTrackPainter old) =>
      fraction != old.fraction ||
      hover != old.hover ||
      track != old.track ||
      fill != old.fill;
}
