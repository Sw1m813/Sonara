// Common widgets: icons, covers.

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

/// Use the optical size closest to the requested grid. The note logo only
/// has one master, so it always uses the scalable 24-point asset.
String iconAsset(String name, double size) {
  if (name == 'logo' || size > 20) return 'assets/icons/$name.svg';
  final grid = size <= 16 ? 16 : 20;
  return 'assets/icons/$grid/$name.svg';
}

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
      iconAsset(name, size),
      width: effSize,
      height: effSize,
      colorFilter: ColorFilter.mode(c, BlendMode.srcIn),
      // Icons are decorative: button names come from the tooltip or nearby text
      excludeFromSemantics: true,
    );
  }
}

/// Optical 40-point master for the rail, with a little more space between
/// the three bars than the large app icon. Sample at twice the device scale
/// before compositing to smooth the small, high-contrast diagonal edges.
class SidebarLogo extends StatelessWidget {
  const SidebarLogo({
    super.key,
    required this.size,
    required this.ink,
    required this.circular,
  });
  final double size;
  final Color ink;
  final bool circular;

  static const _invert = ColorFilter.matrix(<double>[
    -1, 0, 0, 0, 255, // R
    0, -1, 0, 0, 255, // G
    0, 0, -1, 0, 255, // B
    0, 0, 0, 1, 0, // A
  ]);

  @override
  Widget build(BuildContext context) {
    final sample = size * 2;
    return SizedBox.square(
      dimension: size,
      child: RepaintBoundary(
        child: OverflowBox(
          minWidth: sample,
          maxWidth: sample,
          minHeight: sample,
          maxHeight: sample,
          child: Transform.scale(
            scale: 0.5,
            filterQuality: FilterQuality.low,
            child: SvgPicture.asset(
              circular
                  ? 'assets/app_icons/svg/sidebar.svg'
                  : 'assets/app_icons/svg/monochrome.svg',
              colorFilter: circular
                  ? (ink == const Color(0xFF000000) ? null : _invert)
                  : ColorFilter.mode(ink, BlendMode.srcIn),
              width: sample,
              height: sample,
              excludeFromSemantics: true,
            ),
          ),
        ),
      ),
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
