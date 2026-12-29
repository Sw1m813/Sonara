import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/liquid_glass.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart'
    show ThemeScrubberStyle;

import '../theme.dart';
import 'liquid_glass.dart';

/// The transport and seek labels share the cover's foreground contrast.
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

  static Color iconColor(BuildContext context) =>
      isLight(context) ? darkInk : white;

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
    this.volume,
    this.isPanel = false,
    this.pressed = false,
  }) : assert(!isPanel || volume == null);

  final double radius;
  final Widget child;
  final double? volume;
  final bool pressed, isPanel;

  static bool enabled(BuildContext context) =>
      Platform.isWindows && GlassSurface.enabled(context);

  Widget _transport(BuildContext context) {
    final light = TransportBackdrop.isLight(context);
    // The nested desktop play button needs less tint than the outer strip.
    final style = LiquidGlassStyle(
      tint: light
          ? const Color(0x00ffffff)
          : const Color(0xff000000).withValues(alpha: .14),
      contrast: light ? .68 : -.68,
      // Preserve the original sampling footprint shared with nearby panes.
      blur: 3,
      bevel: 16,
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
    if (!isPanel && volume == null) return _transport(context);
    final light = TransportBackdrop.isLight(context);
    final base = light ? white : const Color(0xff000000);
    final style = LiquidGlassStyle(
      tint: base.withValues(alpha: .30),
      contrast: light ? .78 : -.78,
      blur: 3,
      bevel: 16,
      refraction: 30,
      saturation: 1.2,
      dispersion: 1.4,
      rim: .65,
      rimWidth: 1.4,
      rimTail: .21,
      rimAdded: .42,
      hairline: .4,
      hairlineSide: .7,
    );
    final corners = BorderRadius.circular(radius);
    final content = ClipRSuperellipse(
      borderRadius: corners,
      child: isPanel
          ? child
          : CustomPaint(painter: _VolumeSheen(volume!), child: child),
    );
    return GlassSurface(
      tint: base,
      dark: !light,
      cornerRadius: radius,
      interactive: false,
      style: style,
      child: content,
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

/// The whole capsule is the track. Only its outer corners are rounded so the
/// vertical edge matches the pointer position even near the start and end.
class GlassSeekFill extends StatelessWidget {
  const GlassSeekFill({
    super.key,
    required this.fraction,
    required this.dragging,
    this.hover,
    this.style = ThemeScrubberStyle.bar,
    this.radius,
  });

  final double fraction;
  final bool dragging;
  final double? hover;
  final ThemeScrubberStyle style;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final ink = TransportBackdrop.iconColor(context);
    final light = ink == darkInk;
    final fill = switch (style) {
      ThemeScrubberStyle.bar => ink.withValues(alpha: light ? .10 : .18),
      ThemeScrubberStyle.pill => Color.lerp(
        ink,
        accent,
        .4,
      )!.withValues(alpha: light ? .14 : .22),
      ThemeScrubberStyle.thin => ink.withValues(alpha: light ? .08 : .12),
    };
    return CustomPaint(
      size: Size.infinite,
      painter: _SeekFillPainter(
        fraction.clamp(0.0, 1.0),
        dragging ? null : hover?.clamp(0.0, 1.0),
        dragging,
        style == ThemeScrubberStyle.thin,
        ink,
        fill,
        radius,
        activeTheme.radiusScale,
      ),
    );
  }
}

/// Keep pointer and playhead updates in paint, without laying out bands.
class _SeekFillPainter extends CustomPainter {
  const _SeekFillPainter(
    this.fraction,
    this.hover,
    this.dragging,
    this.thin,
    this.ink,
    this.fill,
    this.radius,
    this.radiusScale,
  );

  final double fraction;
  final double? hover;
  final bool dragging, thin;
  final Color ink, fill;
  final double? radius;
  final double radiusScale;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final played = size.width * fraction;
    final marker = size.width * (hover ?? fraction);
    final paint = Paint();
    void band(double left, double right, Color color) {
      canvas.drawRect(
        Rect.fromLTRB(left, 0, right, size.height),
        paint..color = color,
      );
    }

    canvas.save();
    final r = (radius ?? resolveRadius(size.height / 2, isCard: true))
        .clamp(0.0, size.height / 2);
    canvas.clipRRect(
      RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(r)),
    );
    if (played > 0) band(0, played, fill);
    if (marker > played) {
      band(played, marker, ink.withValues(alpha: ink == darkInk ? .04 : .08));
    }
    if (dragging || hover != null) {
      band(marker - 1, marker + 1, ink.withValues(alpha: .42));
    } else if (thin && played > 0) {
      band(played - 1, played, ink.withValues(alpha: .45));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SeekFillPainter old) =>
      old.fraction != fraction ||
      old.hover != hover ||
      old.dragging != dragging ||
      old.thin != thin ||
      old.ink != ink ||
      old.fill != fill ||
      old.radius != radius ||
      old.radiusScale != radiusScale;
}

/// A translucent level and fine meniscus keep the white readout legible.
class _VolumeSheen extends CustomPainter {
  const _VolumeSheen(this.fraction);
  final double fraction;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final amount = fraction.clamp(0.0, 1.0);
    final y = size.height * (1 - amount);
    final filled = Rect.fromLTRB(0, y, size.width, size.height);
    if (amount == 0) return;
    final paint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0x33ffffff), Color(0x1fffffff), Color(0x30ffffff)],
      ).createShader(filled);
    canvas.drawRect(filled, paint);
    if (amount == 1) return;
    paint
      ..shader = null
      ..color = const Color(0x66ffffff);
    canvas.drawRect(
      Rect.fromLTWH(0, y, size.width, math.min(1, filled.height)),
      paint,
    );
  }

  @override
  bool shouldRepaint(_VolumeSheen old) => old.fraction != fraction;
}
