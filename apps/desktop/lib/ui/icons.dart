// Common widgets: icons, covers.

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../data.dart';
import '../theme.dart';

// ───────────── Icons / covers ─────────────

/// AnimatedSwitcher's default transition puts the child's key on the FadeTransition,
/// so when switching back and forth quickly (e.g. sweeping over list rows while scrolling) the fading-out old widget and the new one share a key
/// and throw Duplicate keys. Always use this keyless version instead.
Widget fadeOnly(Widget child, Animation<double> animation) =>
    FadeTransition(opacity: animation, child: child);

/// Built-in icons use SVG artwork aligned to the 16, 20 or 24 px grid.
class Ico extends StatelessWidget {
  const Ico(this.name, {super.key, this.size = 20, this.color});
  final String name;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => RepaintBoundary(child: _image(context));

  // Keep asynchronously decoded textures in their own composited layer above
  // native AppKit glass, including when a surrounding card is retained.
  Widget _image(BuildContext context) {
    final c = color ?? P.ink;
    return SvgPicture.asset(
      size <= 16
          ? 'assets/icons/16/$name.svg'
          : size <= 20
          ? 'assets/icons/20/$name.svg'
          : 'assets/icons/$name.svg',
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(c, BlendMode.srcIn),
      // Icons are decorative: button names come from the tooltip or nearby text
      excludeFromSemantics: true,
    );
  }
}

/// A cover clipped with rounded corners.
class Cover extends StatelessWidget {
  const Cover(this.id, {super.key, this.w, this.h, this.r = 8, this.scale = 1});
  final String id;
  final double? w, h;
  final double r;
  final double scale;

  @override
  Widget build(BuildContext context) {
    // Local/network covers can be thousands of pixels; decode at display size so lists don't decode full-size images.
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2;
    final px = w == null ? null : (w! * scale * dpr).ceil();
    Widget img = Image(
      image: ResizeImage.resizeIfNeeded(px, null, coverImage(id, px: px)),
      width: w,
      height: h,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) =>
          Container(width: w, height: h, color: P.raised),
    );
    if (scale != 1) img = Transform.scale(scale: scale, child: img);
    final child = SizedBox(width: w, height: h, child: img);
    final baseR = activeTheme.hasCoverRadiusOverride
        ? (r * (activeTheme.coverRadius / 24.0)).clamp(0.0, 36.0)
        : r;
    final effR = resolveRadius(baseR);
    return ClipRSuperellipse(
      borderRadius: BorderRadius.circular(effR),
      child: child,
    );
  }
}
