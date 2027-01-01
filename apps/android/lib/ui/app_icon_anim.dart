import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Four-colour palette extracted verbatim from `assets/app_icons/{id}.svg`.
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
    bgTop: Color(0xFFB2B0E7),
    bgBot: Color(0xFF918EC9),
    primary: Color(0xFFFAF8FF),
    accent: Color(0xFFFFD197),
  ),
  2: AppIconPalette(
    bgTop: Color(0xFFA1CAC1),
    bgBot: Color(0xFF7DADA9),
    primary: Color(0xFF164F55),
    accent: Color(0xFFFF976F),
  ),
  3: AppIconPalette(
    bgTop: Color(0xFF8FB2D9),
    bgBot: Color(0xFF6A90BF),
    primary: Color(0xFFF2F8FF),
    accent: Color(0xFFFFDB80),
  ),
  4: AppIconPalette(
    bgTop: Color(0xFFFEEFD5),
    bgBot: Color(0xFFF3DEBD),
    primary: Color(0xFF76584F),
    accent: Color(0xFFEF795A),
  ),
  5: AppIconPalette(
    bgTop: Color(0xFFE2A6AC),
    bgBot: Color(0xFFCC8894),
    primary: Color(0xFFFFF7F3),
    accent: Color(0xFFA8E8D2),
  ),
  6: AppIconPalette(
    bgTop: Color(0xFFA7B99C),
    bgBot: Color(0xFF879F85),
    primary: Color(0xFFF9F9E9),
    accent: Color(0xFFFFDB86),
  ),
  7: AppIconPalette(
    bgTop: Color(0xFFFDCDAE),
    bgBot: Color(0xFFF2AD8C),
    primary: Color(0xFF794A4E),
    accent: Color(0xFF638CC4),
  ),
  8: AppIconPalette(
    bgTop: Color(0xFF617095),
    bgBot: Color(0xFF49587C),
    primary: Color(0xFFD5E3FF),
    accent: Color(0xFFFFA77E),
  ),
  9: AppIconPalette(
    bgTop: Color(0xFFE0D7F4),
    bgBot: Color(0xFFCEC2E9),
    primary: Color(0xFF69578E),
    accent: Color(0xFF46AFA2),
  ),
  10: AppIconPalette(
    bgTop: Color(0xFFBFE3E8),
    bgBot: Color(0xFFA1CDD8),
    primary: Color(0xFF39647C),
    accent: Color(0xFFF77968),
  ),
  11: AppIconPalette(
    bgTop: Color(0xFFA37F73),
    bgBot: Color(0xFF85635F),
    primary: Color(0xFFF8E8D9),
    accent: Color(0xFFF7A2B6),
  ),
  12: AppIconPalette(
    bgTop: Color(0xFF937AA7),
    bgBot: Color(0xFF755F90),
    primary: Color(0xFFF4E7FF),
    accent: Color(0xFFFFC586),
  ),
};

AppIconPalette appIconPalette(int id) =>
    appIconPalettes[id] ?? appIconPalettes[3]!;

/// Renders the static app icon SVG when idle and overlays the solid-only
/// `compose` animation while hovering ([animate]) or playing a tap-triggered
/// one-shot cycle ([playToken]). Respects reduced-motion via [MediaQuery].
class AppIconComposePreview extends StatefulWidget {
  const AppIconComposePreview({
    super.key,
    required this.iconId,
    required this.size,
    this.animate = false,
    this.playToken = 0,
    this.cornerRadius,
    this.onAnimationComplete,
  });

  final int iconId;
  final double size;
  final bool animate;
  final int playToken;
  final double? cornerRadius;
  final VoidCallback? onAnimationComplete;

  @override
  State<AppIconComposePreview> createState() => _AppIconComposePreviewState();
}

class _AppIconComposePreviewState extends State<AppIconComposePreview>
    with SingleTickerProviderStateMixin {
  static const Duration _loopDuration = Duration(milliseconds: 2550);
  // 2550 * 0.91 = 2320.5ms: phase sweeps 0.84 -> 1.0 -> 0.75 (full resting icon).
  static const Duration _oneShotDuration = Duration(milliseconds: 2320);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _loopDuration,
  )..addStatusListener(_handleStatus);

  bool _playingOneShot = false;
  bool _playingLoop = false;
  int _lastHandledToken = 0;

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

  void _handleStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !_playingOneShot || !mounted) {
      return;
    }
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final resumeLoop = widget.animate && !reduce;
    setState(() {
      _playingOneShot = false;
      if (resumeLoop) {
        _playingLoop = true;
        _controller
          ..duration = _loopDuration
          ..repeat();
      } else {
        _playingLoop = false;
        _controller.value = 0;
      }
    });
    widget.onAnimationComplete?.call();
  }

  void _syncAnimation() {
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    if (widget.playToken == 0) {
      _lastHandledToken = 0;
      if (_playingOneShot) {
        _playingOneShot = false;
        _controller.stop();
        _controller.value = 0;
      }
    } else if (reduce) {
      _lastHandledToken = widget.playToken;
      if (_playingOneShot) {
        _playingOneShot = false;
        _controller.stop();
        _controller.value = 0;
      }
    } else if (widget.playToken != _lastHandledToken) {
      _lastHandledToken = widget.playToken;
      _playingOneShot = true;
      _playingLoop = false;
      _controller
        ..stop()
        ..duration = _oneShotDuration
        ..forward(from: 0);
      return;
    }

    if (_playingOneShot) return;

    final nextLoop = widget.animate && !reduce;
    if (nextLoop == _playingLoop) return;
    _playingLoop = nextLoop;
    if (_playingLoop) {
      _controller
        ..duration = _loopDuration
        ..repeat();
    } else {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller
      ..removeStatusListener(_handleStatus)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final staticIcon = SvgPicture.asset(
      'assets/app_icons/${widget.iconId}.svg',
      width: widget.size,
      height: widget.size,
      excludeFromSemantics: true,
    );
    if (!_playingOneShot && !_playingLoop) return staticIcon;

    final palette = appIconPalette(widget.iconId);
    return SizedBox.square(
      dimension: widget.size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          staticIcon,
          RepaintBoundary(
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final phase = _playingOneShot
                    ? (0.84 + _controller.value * 0.91) % 1.0
                    : _controller.value;
                return CustomPaint(
                  key: ValueKey('app_icon_anim_${widget.iconId}'),
                  painter: _AppIconComposePainter(palette: palette, t: phase),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _AppIconComposePainter extends CustomPainter {
  _AppIconComposePainter({required this.palette, required this.t});

  final AppIconPalette palette;
  final double t;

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
    return t < 0.5 ? 8 * t * t * t * t : 1 - math.pow(-2 * t + 2, 4) / 2;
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

    // Match Android SVG vertical background gradient with no bevel stroke.
    const fullRect = Rect.fromLTWH(0, 0, _designSize, _designSize);
    canvas.drawRect(
      fullRect,
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(0, 0),
          const Offset(0, _designSize),
          [palette.bgTop, palette.bgBot],
        ),
    );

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
      final segment = _waveMetric.extractPath(wTail * totalLen, wIn * totalLen);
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
      oldDelegate.t != t || oldDelegate.palette != palette;
}
