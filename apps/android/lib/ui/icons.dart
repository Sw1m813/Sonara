// Common widgets: icons, covers.

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../data.dart';
import '../theme.dart';

// ───────────── Icons / covers ─────────────

/// AnimatedSwitcher's default transition puts the child's key on the FadeTransition,
/// so when switching back and forth quickly (e.g. sweeping over list rows while scrolling) the fading-out old widget and the new one share a key
/// and throw Duplicate keys. Always use this keyless version instead.
Widget fadeOnly(Widget child, Animation<double> animation) =>
    FadeTransition(opacity: animation, child: child);

/// Built-in icons use SVG artwork aligned to the 16, 20 or 24 px grid.
/// Theme packages can supply their own SVG or bitmap artwork.
class Ico extends StatelessWidget {
  const Ico(this.name, {super.key, this.size = 20, this.color});
  final String name;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? P.ink;
    final override = activeTheme.iconOverrides[name];
    final effSize = activeTheme.isDefault ? size : size * activeTheme.iconScale;
    final useTint = activeTheme.iconTintMode == ThemeIconTintMode.tint;
    if (override != null && override.isNotEmpty) {
      if (activeTheme.iconOverrideIsSvg[name] == true) {
        return SvgPicture.memory(
          override,
          width: effSize,
          height: effSize,
          colorFilter: useTint ? ColorFilter.mode(c, BlendMode.srcIn) : null,
          excludeFromSemantics: true,
        );
      }
      return Image.memory(
        override,
        width: effSize,
        height: effSize,
        color: useTint ? c : null,
        colorBlendMode: useTint ? BlendMode.srcIn : null,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        excludeFromSemantics: true,
      );
    }
    return SvgPicture.asset(
      size <= 16
          ? 'assets/icons/16/$name.svg'
          : size <= 20
          ? 'assets/icons/20/$name.svg'
          : 'assets/icons/$name.svg',
      width: effSize,
      height: effSize,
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
    // Pick the size variant by the larger side: BoxFit.cover crops the other.
    final side = w == null || h == null ? w ?? h : math.max(w!, h!);
    final fetch = side == null ? null : (side * scale * dpr).ceil();
    Widget img = Image(
      image: ResizeImage.resizeIfNeeded(px, null, coverImage(id, px: fetch)),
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
    final minSide = w != null && h != null ? math.min(w!, h!) : (w ?? h);
    final isCircle = minSide != null && minSide > 0 && r >= minSide * 0.49;
    final double effR;
    if (isCircle) {
      effR = minSide / 2;
    } else {
      final baseR = activeTheme.hasCoverRadiusOverride
          ? (r * (activeTheme.coverRadius / 24.0)).clamp(0.0, 36.0)
          : r;
      final resolved = resolveRadius(baseR);
      // Keep song/album covers as rounded squares; never let theme scale turn
      // a non-avatar square cover into a circle.
      effR = minSide != null && minSide > 0
          ? resolved.clamp(0.0, minSide * 0.38)
          : resolved;
    }
    final useRect =
        !activeTheme.isDefault &&
        activeTheme.shapeStyle == ThemeShapeStyle.rounded;
    if (useRect) {
      return ClipRRect(borderRadius: BorderRadius.circular(effR), child: child);
    }
    return ClipRSuperellipse(
      borderRadius: BorderRadius.circular(effR),
      child: child,
    );
  }
}
