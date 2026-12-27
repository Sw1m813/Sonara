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

/// Refracting material reserved for transport, seeking and volume on Now Playing.
class NowPlayingGlass extends StatelessWidget {
  const NowPlayingGlass({
    super.key,
    required this.radius,
    this.child = const SizedBox.expand(),
    this.isPanel = false,
  });

  final double radius;
  final Widget child;
  final bool isPanel;

  static bool enabled(BuildContext context) => GlassSurface.enabled(context);

  Widget _transport(BuildContext context) {
    final light = TransportBackdrop.isLight(context);
    final style = LiquidGlassStyle(
      tint: light ? const Color(0x00ffffff) : const Color(0x00000000),
      contrast: light ? .68 : -.68,
      // Preserve the original sampling footprint shared with nearby panes.
      blur: 3,
      bevel: 12,
      refraction: 34,
      saturation: 1.25,
      dispersion: 1.4,
      rim: .68,
      rimWidth: 1.5,
      rimTail: .31,
      rimAdded: .28,
      hairline: .28,
      hairlineSide: .58,
    );
    final corners = BorderRadius.circular(radius);
    final content = ClipRSuperellipse(
      borderRadius: corners,
      child: CustomPaint(painter: _TransportRim(corners), child: child),
    );
    const shadows = [
      BoxShadow(color: Color(0x26000000), blurRadius: 6, offset: Offset(0, 2)),
    ];
    return GlassSurface(
      tint: style.tint,
      dark: !light,
      cornerRadius: radius,
      style: style,
      shadows: shadows,
      child: content,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!isPanel) return _transport(context);
    final light = TransportBackdrop.isLight(context);
    final base = light ? white : const Color(0xff000000);
    final style = LiquidGlassStyle(
      tint: base.withValues(alpha: .05),
      contrast: light ? .78 : -.78,
      blur: 1.5,
      bevel: 2,
      refraction: 3,
      saturation: 1.2,
      dispersion: 0,
      rim: .65,
      rimWidth: .7,
      rimTail: .21,
      rimAdded: .42,
      hairline: .4,
      hairlineSide: .7,
    );
    return GlassSurface(
      tint: base,
      dark: !light,
      cornerRadius: radius,
      interactive: false,
      style: style,
      shadows: const [
        BoxShadow(
          color: Color(0x30000000),
          blurRadius: 5,
          offset: Offset(0, 2),
        ),
      ],
      child: ClipRSuperellipse(
        borderRadius: BorderRadius.circular(radius),
        child: child,
      ),
    );
  }
}

/// Glints along the curved ends. Keep the center completely clear.
class _TransportRim extends CustomPainter {
  const _TransportRim(this.corners);
  final BorderRadius corners;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.shortestSide < 6) return;
    final rect = Offset.zero & size;
    final edge = corners.toRSuperellipse(rect);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0x48ffffff),
          Color(0x14000000),
          Color(0x00000000),
          Color(0x16000000),
          Color(0x38ffffff),
        ],
        stops: [0, .23, .5, .77, 1],
      ).createShader(rect);
    canvas.drawRSuperellipse(edge.deflate(2.5), paint);
    paint
      ..strokeWidth = 1.1
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xd9ffffff),
          Color(0x10ffffff),
          Color(0x08ffffff),
          Color(0xbfffffff),
        ],
        stops: [.05, .29, .71, .95],
      ).createShader(rect);
    canvas.drawRSuperellipse(edge.deflate(1), paint);
  }

  @override
  bool shouldRepaint(_TransportRim old) => corners != old.corners;
}

/// The narrow lens stays fixed. Only this rail
/// follows playback. Its painted range matches the full Scrubber hit area.
class GlassSeekRail extends StatelessWidget {
  const GlassSeekRail({
    super.key,
    required this.fraction,
    required this.height,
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
    final focus = dragging
        ? 1.0
        : hover != null
        ? .5
        : 0.0;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: focus),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : themeDuration(fast),
      curve: Curves.easeOut,
      builder: (_, amount, _) {
        // Allow for the slightly thicker rail while scrubbing and antialiasing.
        const inset = 2.0;
        return Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            Positioned(
              left: -inset,
              right: -inset,
              height: height + 2 * inset,
              child: ClipRect(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _SeekRailPainter(
                      fraction: fraction,
                      height: height,
                      light: light,
                      tint: tint,
                      hover: hover,
                      focus: amount,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SeekRailPainter extends CustomPainter {
  const _SeekRailPainter({
    required this.fraction,
    required this.height,
    required this.light,
    required this.tint,
    required this.hover,
    required this.focus,
  });
  final double fraction, height, focus;
  final bool light;
  final Color? tint;
  final double? hover;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final inset = (size.height - height) / 2;
    final w = size.width - 2 * inset;
    if (w <= 0) return;
    final y = size.height / 2;
    final x = w * fraction.clamp(0.0, 1.0);
    final h = math.min(w, height + 2 * focus);
    final ink = light ? darkInk : white;
    final paint = Paint();
    RRect track(double end) => RRect.fromLTRBR(
      inset + math.min(0, end - h),
      y - h / 2,
      inset + end,
      y + h / 2,
      Radius.circular(h / 2),
    );
    final bounds = track(w);
    final rect = bounds.outerRect;
    // Let the backdrop show through the middle. A neutral shade in the
    // channel maintains separation even on mid-tone artwork.
    final channel = light ? const Color(0x299ba1ac) : const Color(0x36191d24);
    paint.shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        ink.withValues(alpha: .23),
        channel,
        channel,
        ink.withValues(alpha: .35),
      ],
      stops: const [0, .21, .69, 1],
    ).createShader(rect);
    canvas.drawRRect(bounds, paint);
    paint
      ..shader = null
      ..color = ink.withValues(alpha: light ? .12 : .18)
      ..style = PaintingStyle.stroke
      ..strokeWidth = .75;
    canvas.drawRRect(bounds.deflate(.375), paint);
    paint.style = PaintingStyle.fill;
    final marker = (hover ?? fraction).clamp(0.0, 1.0) * w;
    // Keep a round cap even in the first few pixels of a long track.
    final clipStart = x < h && (x > 0 || hover != null);
    if (clipStart) {
      canvas.save();
      canvas.clipRRect(bounds);
    }
    if (marker > x) {
      canvas.drawRRect(
        track(marker),
        paint..color = ink.withValues(alpha: .14),
      );
    }
    if (x > 0) {
      final played = track(x);
      final color = Color.lerp(ink, tint ?? ink, .12)!;
      // A fine specular rim above a translucent body. Keep all reflections
      // anchored to the rail so that they don't slide as the song advances.
      paint
        ..color = white
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            ink.withValues(alpha: .94),
            color.withValues(alpha: .64),
            color.withValues(alpha: light ? .57 : .54),
            color.withValues(alpha: light ? .52 : .47),
            ink.withValues(alpha: .81),
          ],
          stops: const [0, .13, .36, .73, 1],
        ).createShader(rect);
      canvas.drawRRect(played, paint);
      paint.shader = LinearGradient(
        colors: [
          ink.withValues(alpha: .19),
          ink.withValues(alpha: .02),
          ink.withValues(alpha: .24),
          ink.withValues(alpha: .02),
          ink.withValues(alpha: .15),
        ],
        stops: const [0, .16, .37, .61, 1],
      ).createShader(rect);
      canvas.drawRRect(played, paint);
      // Light gathers along the rounded cut edge without adding a handle.
      final edge = played.outerRect;
      paint.shader =
          LinearGradient(
            colors: [
              ink.withValues(alpha: 0),
              ink.withValues(alpha: .28),
              ink.withValues(alpha: .85),
            ],
            stops: const [0, .85, 1],
          ).createShader(
            Rect.fromLTRB(
              edge.right - h * 2,
              edge.top,
              edge.right,
              edge.bottom,
            ),
          );
      canvas.drawRRect(played, paint);
    }
    if (clipStart) canvas.restore();
  }

  @override
  bool shouldRepaint(_SeekRailPainter old) =>
      old.fraction != fraction ||
      old.height != height ||
      old.light != light ||
      old.tint != tint ||
      old.hover != hover ||
      old.focus != focus;
}

/// Fixed lens shared by phone playback and remote volume.
class PhoneSeekLens extends StatelessWidget {
  const PhoneSeekLens({super.key, required this.height});
  final double height;

  @override
  Widget build(BuildContext context) => Center(
    child: SizedBox(
      width: double.infinity,
      height: height,
      child: NowPlayingGlass(radius: height / 2, isPanel: true),
    ),
  );
}
