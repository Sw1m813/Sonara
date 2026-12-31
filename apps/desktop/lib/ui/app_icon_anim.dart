import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../state.dart';

/// Four-colour palette extracted verbatim from `assets/app_icons/svg/{id}.svg`.
class AppIconPalette {
  const AppIconPalette({
    required this.bgTop,
    required this.bgBot,
    required this.primary,
    required this.accent,
  });

  final Color bgTop;
  final Color bgBot;
  final Color primary;
  final Color accent;
}

const Map<int, AppIconPalette> appIconPalettes = {
  1: AppIconPalette(
    bgTop: Color(0xFFB7B5EB),
    bgBot: Color(0xFF8C89C5),
    primary: Color(0xFFFAF8FF),
    accent: Color(0xFFFFD197),
  ),
  2: AppIconPalette(
    bgTop: Color(0xFFA6CEC5),
    bgBot: Color(0xFF78A9A5),
    primary: Color(0xFF164F55),
    accent: Color(0xFFFF976F),
  ),
  3: AppIconPalette(
    bgTop: Color(0xFF95B7DD),
    bgBot: Color(0xFF648BBB),
    primary: Color(0xFFF2F8FF),
    accent: Color(0xFFFFDB80),
  ),
  4: AppIconPalette(
    bgTop: Color(0xFFFFF2D9),
    bgBot: Color(0xFFF2DBB9),
    primary: Color(0xFF76584F),
    accent: Color(0xFFEF795A),
  ),
  5: AppIconPalette(
    bgTop: Color(0xFFE5ABAF),
    bgBot: Color(0xFFC98391),
    primary: Color(0xFFFFF7F3),
    accent: Color(0xFFA8E8D2),
  ),
  6: AppIconPalette(
    bgTop: Color(0xFFACBDA0),
    bgBot: Color(0xFF829B81),
    primary: Color(0xFFF9F9E9),
    accent: Color(0xFFFFDB86),
  ),
  7: AppIconPalette(
    bgTop: Color(0xFFFFD2B3),
    bgBot: Color(0xFFF0A887),
    primary: Color(0xFF794A4E),
    accent: Color(0xFF638CC4),
  ),
  8: AppIconPalette(
    bgTop: Color(0xFF657499),
    bgBot: Color(0xFF455478),
    primary: Color(0xFFD5E3FF),
    accent: Color(0xFFFFA77E),
  ),
  9: AppIconPalette(
    bgTop: Color(0xFFE3DAF6),
    bgBot: Color(0xFFCBBFE7),
    primary: Color(0xFF69578E),
    accent: Color(0xFF46AFA2),
  ),
  10: AppIconPalette(
    bgTop: Color(0xFFC4E6EA),
    bgBot: Color(0xFF9CCAD6),
    primary: Color(0xFF39647C),
    accent: Color(0xFFF77968),
  ),
  11: AppIconPalette(
    bgTop: Color(0xFFA88376),
    bgBot: Color(0xFF805F5C),
    primary: Color(0xFFF8E8D9),
    accent: Color(0xFFF7A2B6),
  ),
  12: AppIconPalette(
    bgTop: Color(0xFF987EAA),
    bgBot: Color(0xFF705B8D),
    primary: Color(0xFFF4E7FF),
    accent: Color(0xFFFFC586),
  ),
};

AppIconPalette appIconPalette(int id) =>
    appIconPalettes[id] ?? appIconPalettes[3]!;

/// Renders the static app icon SVG when idle and overlays the solid-only
/// `compose` loading animation while [animate] is true (and animations are not
/// disabled via [MediaQuery]).
class AppIconComposePreview extends StatefulWidget {
  const AppIconComposePreview({
    super.key,
    required this.iconId,
    required this.size,
    required this.animate,
    this.cornerRadius,
  });

  final int iconId;
  final double size;
  final bool animate;
  final double? cornerRadius;

  @override
  State<AppIconComposePreview> createState() => _AppIconComposePreviewState();
}

class _AppIconComposePreviewState extends State<AppIconComposePreview>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2550),
  );
  bool _shouldPlay = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant AppIconComposePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimation();
  }

  void _syncAnimation() {
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final next = widget.animate && !reduce;
    if (next == _shouldPlay) return;
    _shouldPlay = next;
    if (_shouldPlay) {
      _controller.repeat();
    } else {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final staticIcon = SvgPicture.asset(
      AppState.appIconAsset(widget.iconId),
      width: widget.size,
      height: widget.size,
      excludeFromSemantics: true,
    );
    final isMacOS = Platform.isMacOS;
    if (isMacOS && !_shouldPlay) return staticIcon;

    final palette = appIconPalette(widget.iconId);
    final radius = widget.cornerRadius ?? (widget.size * 122 / 512);
    return SizedBox.square(
      dimension: widget.size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          staticIcon,
          if (!_shouldPlay)
            CustomPaint(
              painter: _AppIconComposePainter(
                palette: palette,
                t: 0.75,
                isMacOS: false,
                cornerRadius: radius,
              ),
            )
          else
            RepaintBoundary(
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) => CustomPaint(
                  key: ValueKey('app_icon_anim_${widget.iconId}'),
                  painter: _AppIconComposePainter(
                    palette: palette,
                    t: _controller.value,
                    isMacOS: isMacOS,
                    cornerRadius: radius,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _AppIconComposePainter extends CustomPainter {
  _AppIconComposePainter({
    required this.palette,
    required this.t,
    required this.isMacOS,
    required this.cornerRadius,
  });

  final AppIconPalette palette;
  final double t;
  final bool isMacOS;
  final double cornerRadius;

  static const double _designSize = 512.0;
  static const double _leftCx = -135.0;
  static const double _leftCy = 17.5;
  static const double _dotCx = 137.0;
  static const double _dotCy = -34.0;
  static const double _shearX = -0.21255656;

  static final Path _wavePath = Path()
    ..moveTo(-68, 77)
    ..lineTo(-68, -88)
    ..arcToPoint(
      const Offset(0, -88),
      radius: const Radius.circular(34),
      clockwise: true,
    )
    ..lineTo(0, 88)
    ..arcToPoint(
      const Offset(68, 88),
      radius: const Radius.circular(34),
      clockwise: false,
    )
    ..lineTo(68, -52);

  static final ui.PathMetric _waveMetric = _wavePath.computeMetrics().first;

  static double _clamp01(double x) => x < 0 ? 0 : (x > 1 ? 1 : x);

  static double _easeInOutCubic(double x) {
    final t = _clamp01(x);
    return t < 0.5 ? 4 * t * t * t : 1 - math.pow(-2 * t + 2, 3) / 2;
  }

  static double _easeInOutQuart(double x) {
    final t = _clamp01(x);
    return t < 0.5
        ? 8 * t * t * t * t
        : 1 - math.pow(-2 * t + 2, 4) / 2;
  }

  static double _easeInCubic(double x) {
    final t = _clamp01(x);
    return t * t * t;
  }

  static double _springOut(double x) {
    final t = _clamp01(x);
    if (t == 0 || t == 1) return t;
    const c1 = 1.95;
    return 1 + (c1 + 1) * math.pow(t - 1, 3) + c1 * math.pow(t - 1, 2);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / _designSize;
    canvas.save();
    canvas.scale(scale, scale);

    if (isMacOS) {
      final macRect = RRect.fromLTRBR(
        50,
        50,
        462,
        462,
        const Radius.circular(98),
      );
      canvas.drawRRect(
        macRect,
        Paint()
          ..shader = ui.Gradient.linear(
            const Offset(0, 50),
            const Offset(0, 462),
            [palette.bgTop, palette.bgBot],
          ),
      );
      canvas.drawRRect(
        macRect.deflate(2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..shader = ui.Gradient.linear(
            const Offset(50, 50),
            const Offset(462 * 0.85, 462),
            const [
              Color(0xA8FFFFFF),
              Color(0x14FFFFFF),
              Color(0x24FFFFFF),
              Color(0x7AFFFFFF),
            ],
            const [0.0, 0.42, 0.73, 1.0],
          ),
      );
      canvas.translate(50, 50);
      canvas.scale(0.8046875, 0.8046875);
    } else {
      const fullRect = Rect.fromLTWH(0, 0, _designSize, _designSize);
      canvas.drawRect(
        fullRect,
        Paint()
          ..shader = ui.Gradient.linear(
            const Offset(_designSize * 0.35, 0),
            const Offset(_designSize * 0.65, _designSize),
            [palette.bgTop, palette.bgBot],
          ),
      );
      final designRadius = size.shortestSide > 0
          ? (cornerRadius / size.shortestSide) * _designSize
          : 0.0;
      final bevelRadius = math.max(0.0, designRadius - 3.0);
      canvas.drawRRect(
        RRect.fromLTRBR(3, 3, 509, 509, Radius.circular(bevelRadius)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..shader = ui.Gradient.linear(
            const Offset(0, 0),
            const Offset(0, _designSize),
            const [
              Color(0x75FFFFFF),
              Color(0x00FFFFFF),
              Color(0x0026385A),
              Color(0x1426385A),
            ],
            const [0.0, 0.61, 0.62, 1.0],
          ),
      );
    }

    // Apply exact -12 deg horizontal shear centred at (256, 256).
    canvas.translate(256, 256);
    canvas.skew(_shearX, 0);

    final p = t - t.floorToDouble();

    // Left capsule: 0.00 -> 0.18 pop in, 0.84 -> 0.94 shrink out.
    double lScale = 0;
    double lY = 0;
    if (p < 0.18) {
      lScale = math.max(0, _springOut(p / 0.18));
      lY = (1 - lScale) * 16;
    } else if (p < 0.84) {
      lScale = 1;
    } else if (p < 0.94) {
      final out = _easeInCubic((p - 0.84) / 0.10);
      lScale = 1 - out;
      lY = -12 * out;
    }
    if (lScale > 0.02) {
      canvas.save();
      canvas.translate(_leftCx, _leftCy + lY);
      canvas.scale(lScale, lScale);
      canvas.drawLine(
        const Offset(0, -21.5),
        const Offset(0, 21.5),
        Paint()
          ..color = palette.primary
          ..strokeWidth = 50
          ..strokeCap = StrokeCap.round,
      );
      canvas.restore();
    }

    // Middle continuous wave: 0.12 -> 0.56 draw in, 0.84 -> 0.98 retract tail.
    final wIn = _easeInOutQuart((p - 0.12) / 0.44);
    final wTail = _easeInOutCubic((p - 0.84) / 0.14);
    final span = math.max(0.0, wIn - wTail);
    final waveW = 50.0 * (span * 100.0 / 4.0).clamp(0.0, 1.0);
    if (waveW > 0.6 && span > 0.0001) {
      final totalLen = _waveMetric.length;
      final segment = _waveMetric.extractPath(
        wTail * totalLen,
        wIn * totalLen,
      );
      canvas.drawPath(
        segment,
        Paint()
          ..color = palette.primary
          ..style = PaintingStyle.stroke
          ..strokeWidth = waveW
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // Right accent capsule: 0.46 -> 0.68 pop in, 0.89 -> 0.99 shrink out.
    double dScale = 0;
    double dY = 0;
    if (p >= 0.46 && p < 0.68) {
      dScale = math.max(0, _springOut((p - 0.46) / 0.22));
      dY = (1 - dScale) * -12;
    } else if (p >= 0.68 && p < 0.89) {
      dScale = 1;
    } else if (p >= 0.89 && p < 0.99) {
      final out = _easeInCubic((p - 0.89) / 0.10);
      dScale = 1 - out;
      dY = -12 * out;
    }
    if (dScale > 0.02) {
      canvas.save();
      canvas.translate(_dotCx, _dotCy + dY);
      canvas.scale(dScale, dScale);
      canvas.drawLine(
        const Offset(0, -14),
        const Offset(0, 14),
        Paint()
          ..color = palette.accent
          ..strokeWidth = 54
          ..strokeCap = StrokeCap.round,
      );
      canvas.restore();
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AppIconComposePainter oldDelegate) =>
      oldDelegate.t != t ||
      oldDelegate.palette != palette ||
      oldDelegate.isMacOS != isMacOS ||
      oldDelegate.cornerRadius != cornerRadius;
}
