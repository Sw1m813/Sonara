import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/liquid_glass.dart';

import '../extensions/theme_controller.dart' show GlassMode;
import '../theme.dart';
import 'tap.dart';

/// Keep the widget tree stable when switching quality or pausing rendering.
class GlassHost extends StatelessWidget {
  const GlassHost({
    super.key,
    required this.mode,
    this.intensity = 1.0,
    required this.child,
  });
  final GlassMode mode;
  final double intensity;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final enabled = mode != GlassMode.off;
    return LiquidGlassScope(
      enabled: enabled,
      quality: mode == GlassMode.ultra
          ? LiquidGlassQuality.ultra
          : LiquidGlassQuality.standard,
      intensity: intensity.clamp(0.0, 1.0),
      child: ValueListenableBuilder<bool>(
        valueListenable: appRenderPause,
        child: LiquidGlassGroup(child: child),
        builder: (_, paused, group) => TickerMode(
          enabled: !paused,
          child: LiquidGlassHost(
            paused: paused,
            enabled: enabled,
            child: ColoredBox(
              color: P.ground,
              child: Offstage(offstage: paused, child: group),
            ),
          ),
        ),
      ),
    );
  }
}

/// Keep artwork sharp and give the cover and caption a single shared pane.
class GlassArtworkCard extends StatelessWidget {
  const GlassArtworkCard({
    super.key,
    required this.child,
    this.width,
    this.enabled = true,
  });
  final double? width;
  final bool enabled;
  final Widget child;
  static const inset = 7.0;

  @override
  Widget build(BuildContext context) {
    if (!enabled || !GlassSurface.enabled(context)) {
      return SizedBox(width: width, child: child);
    }
    return GlassCard(
      width: width,
      padding: const EdgeInsets.all(inset),
      decoration: squircle(20, color: P.surface),
      child: child,
    );
  }
}

/// Sonara's floating controls. The caller supplies the original surface when
/// [enabled] is false, so themes retain their original blur and borders.
class GlassSurface extends StatefulWidget {
  const GlassSurface({
    super.key,
    required this.tint,
    required this.dark,
    required this.cornerRadius,
    required this.child,
    this.shadows = const [],
    this.style,
    this.interactive = true,
  });

  static bool enabled(BuildContext context) => LiquidGlassScope.of(context);

  final Color tint;
  final bool dark, interactive;
  final double cornerRadius;
  final List<BoxShadow> shadows;
  final LiquidGlassStyle? style;
  final Widget child;

  @override
  State<GlassSurface> createState() => _GlassSurfaceState();
}

/// One backdrop sample per switch, even when the track sits inside a card.
class GlassSwitchTrack extends StatelessWidget {
  const GlassSwitchTrack({
    super.key,
    required this.tint,
    required this.amount,
    required this.height,
    required this.child,
    this.radius,
  });
  final Color tint;
  final double amount, height;
  final double? radius;
  final Widget child;

  @override
  Widget build(BuildContext context) => GlassSurface(
    tint: tint,
    dark: P.dark,
    cornerRadius: resolveRadius(radius ?? height / 2).clamp(0.0, height / 2),
    interactive: false,
    style: LiquidGlassStyle(
      tint: tint.withValues(alpha: .38 + .38 * amount),
      blur: 1.5,
      bevel: 7,
      refraction: 18,
      dispersion: 1.2,
      rim: .48,
      rimTail: .17,
      rimAdded: .38,
      hairlineSide: .65,
      saturation: 1.6,
    ),
    child: child,
  );
}

/// Keep the button's original layout and PressScale. Only replace its fill.
class GlassButton extends StatelessWidget {
  const GlassButton({
    super.key,
    required this.duration,
    required this.height,
    required this.decoration,
    required this.child,
    required this.dark,
    this.enabled = true,
    this.width,
    this.padding,
    this.alignment,
  });
  final Duration duration;
  final double height;
  final double? width;
  final Decoration decoration;
  final EdgeInsets? padding;
  final Alignment? alignment;
  final Widget child;
  final bool dark, enabled;

  static bool enabledIn(BuildContext context) =>
      GlassSurface.enabled(context) &&
      context.findAncestorWidgetOfExactType<GlassSurface>() == null;

  @override
  Widget build(BuildContext context) {
    final glass = enabled && enabledIn(context);
    final body = AnimatedContainer(
      duration: duration,
      width: width,
      height: height,
      padding: padding,
      alignment: alignment,
      decoration: glass ? null : decoration,
      child: child,
    );
    if (!glass) return body;
    final color = switch (decoration) {
      ShapeDecoration(:final color) || BoxDecoration(:final color) => color,
      _ => null,
    };
    final radius = switch (decoration) {
      ShapeDecoration(shape: RoundedSuperellipseBorder(:final borderRadius)) ||
      ShapeDecoration(
        shape: RoundedRectangleBorder(:final borderRadius),
      ) => borderRadius.resolve(Directionality.of(context)).topLeft.x,
      _ => height / 2,
    };
    final base = dark ? const Color(0xff171824) : white;
    return GlassSurface(
      tint: Color.alphaBlend(color ?? const Color(0x00000000), base),
      dark: dark,
      cornerRadius: radius,
      child: body,
    );
  }
}

/// Playback controls sit on cover artwork even in a light app theme.
class CoverGlass extends StatelessWidget {
  const CoverGlass({
    super.key,
    required this.child,
    required this.color,
    this.radius = 24,
    this.light = false,
    this.hover = false,
    this.width,
    this.height,
    this.padding,
    this.duration,
    this.clip = false,
    this.alignment,
    this.track = false,
  });
  final Widget child;
  final Color color;
  final double radius;
  final double? width, height;
  final EdgeInsets? padding;
  final Alignment? alignment;
  final Duration? duration;
  final bool light, hover, clip, track;

  @override
  Widget build(BuildContext context) {
    final glass = GlassSurface.enabled(context);
    final decoration = squircle(radius, color: color);
    if (!glass) {
      if (duration case final time?) {
        return AnimatedContainer(
          duration: time,
          width: width,
          height: height,
          alignment: alignment,
          padding: padding,
          decoration: decoration,
          child: child,
        );
      }
      return Container(
        width: width,
        height: height,
        padding: padding,
        decoration: decoration,
        clipBehavior: clip ? Clip.antiAlias : Clip.none,
        child: child,
      );
    }
    final r = track ? radius : resolveRadius(radius, isCard: radius >= 14);
    Widget content = Container(
      alignment: alignment,
      padding: padding,
      child: child,
    );
    if (clip) {
      content = ClipRSuperellipse(
        borderRadius: BorderRadius.circular(r),
        child: content,
      );
    }
    return SizedBox(
      width: width,
      height: height,
      child: GlassSurface(
        tint: light
            ? white
            : (hover ? const Color(0xff373943) : const Color(0xff131420)),
        dark: !light,
        cornerRadius: r,
        interactive: !track,
        style: track
            ? LiquidGlassStyle(
                tint: color,
                blur: 1.5,
                bevel: 1,
                refraction: 4,
                rim: .32,
                dispersion: 1.2,
              )
            : null,
        child: content,
      ),
    );
  }
}

/// Card-sized panes use downsampled frost even in Ultra to keep large grids
/// within the shared atlas budget. Preserve the original box when disabled.
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.decoration,
    required this.child,
    this.width,
    this.height,
    this.constraints,
    this.margin,
    this.padding,
    this.duration,
    this.clipBehavior = Clip.none,
    this.enabled = true,
    this.popup = false,
    this.coverTint = false,
    this.minTintAlpha,
    this.interactive = false,
    this.dark,
  });

  final Decoration decoration;
  final Widget child;
  final double? width, height;
  final BoxConstraints? constraints;
  final EdgeInsetsGeometry? margin, padding;
  final Duration? duration;
  final Clip clipBehavior;
  final bool enabled, interactive, popup, coverTint;
  final double? minTintAlpha;
  final bool? dark;

  @override
  Widget build(BuildContext context) {
    if (!enabled ||
        !GlassSurface.enabled(context) ||
        (!popup &&
            context.findAncestorWidgetOfExactType<GlassSurface>() != null)) {
      if (duration case final time?) {
        return AnimatedContainer(
          duration: time,
          width: width,
          height: height,
          constraints: constraints,
          margin: margin,
          padding: padding,
          decoration: decoration,
          clipBehavior: clipBehavior,
          child: child,
        );
      }
      return Container(
        width: width,
        height: height,
        constraints: constraints,
        margin: margin,
        padding: padding,
        decoration: decoration,
        clipBehavior: clipBehavior,
        child: child,
      );
    }
    final radius = switch (decoration) {
      ShapeDecoration(shape: RoundedSuperellipseBorder(:final borderRadius)) ||
      ShapeDecoration(shape: RoundedRectangleBorder(:final borderRadius)) ||
      BoxDecoration(
        borderRadius: final borderRadius?,
      ) => borderRadius.resolve(Directionality.of(context)).topLeft.x,
      _ => 0.0,
    };
    final shade = dark ?? P.dark;
    final base = switch (decoration) {
      ShapeDecoration(:final color) ||
      BoxDecoration(:final color) => color ?? P.surface,
      _ => P.surface,
    };
    final color = base.a < .35 ? Color.alphaBlend(base, P.surface) : base;
    final ultra =
        LiquidGlassScope.qualityOf(context) == LiquidGlassQuality.ultra;
    // Replacing the original decoration's alpha must not discard the user's
    // card opacity setting. Apply it once, including for cover-derived colors.
    final opacity = activeTheme.isDefault
        ? 1.0
        : activeTheme.glassOpacity * activeTheme.surfaceOpacity;
    final baseTintAlpha = popup
        ? (shade ? .46 : .58)
        : coverTint
        ? ((shade ? .54 : .62) * opacity).clamp(shade ? .36 : .46, .72)
        : ((shade ? .38 : .46) * opacity).clamp(.1, .55);
    final floor = minTintAlpha?.clamp(0.0, 1.0);
    final tintAlpha = floor != null && floor > baseTintAlpha
        ? floor
        : baseTintAlpha;
    final inset = decoration.padding.add(padding ?? EdgeInsets.zero);
    // Keep a card's artwork and labels in a bounded picture. Otherwise the
    // following panes replay a page-sized picture for each preceding card.
    final content = RepaintBoundary(
      child: Padding(padding: inset, child: child),
    );
    final card = Container(
      width: width,
      height: height,
      constraints: constraints,
      margin: margin,
      child: GlassSurface(
        shadows: popup
            ? [
                BoxShadow(
                  color: ba(.24),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ]
            : const [],
        tint: color,
        dark: shade,
        cornerRadius: radius,
        interactive: interactive,
        style: LiquidGlassStyle(
          tint: color.withValues(alpha: tintAlpha),
          contrast: (shade ? -1 : 1) * (popup ? .55 : .38),
          blur: popup ? 10 : (ultra ? 2.5 : 4),
          haze: ultra ? (popup ? .3 : .16) : 0,
          hazeBlur: activeTheme.glassBlur.clamp(15.6, 32.0),
          refraction: popup ? 68 : 42,
          bevel: 18,
          saturation: 1.45,
          rim: shade ? .32 : .44,
          rimWidth: 1.3,
          rimTail: .17,
          rimAdded: .3,
          hairlineSide: .48,
          dispersion: 1.6,
        ),
        child: clipBehavior == Clip.none
            ? content
            : ClipRSuperellipse(
                clipBehavior: clipBehavior,
                borderRadius: BorderRadius.circular(radius),
                child: content,
              ),
      ),
    );
    // OverlayPortal retains the parent menu's widget ancestry even though
    // its submenu paints separately above the application.
    return popup ? LiquidGlassGroup(child: card) : card;
  }
}

class _GlassSurfaceState extends State<GlassSurface> {
  int? _pointer;
  Offset? _touchStart;
  Timer? _pressDelay;

  void _down(PointerDownEvent event) {
    if (_pointer != null) return;
    // A raw listener keeps receiving moves after a list wins the drag. Give
    // touch scrolling a chance to start before lighting up the whole card.
    if (event.kind == PointerDeviceKind.touch &&
        Scrollable.maybeOf(context) != null) {
      _pointer = event.pointer;
      _touchStart = event.position;
      _pressDelay = Timer(kPressTimeout, () {
        setState(() => _pressDelay = null);
      });
    } else {
      setState(() => _pointer = event.pointer);
    }
  }

  void _move(PointerMoveEvent event) {
    final start = _touchStart;
    if (_pointer != event.pointer || start == null) return;
    final slop = computeHitSlop(
      event.kind,
      MediaQuery.maybeGestureSettingsOf(context),
    );
    if ((event.position - start).distance > slop) _release(event);
  }

  void _release(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _touchStart = null;
    if (_pressDelay != null) {
      _pressDelay!.cancel();
      _pressDelay = null;
      _pointer = null;
    } else {
      setState(() => _pointer = null);
    }
  }

  @override
  void dispose() {
    _pressDelay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!GlassSurface.enabled(context)) return widget.child;
    final ultra =
        LiquidGlassScope.qualityOf(context) == LiquidGlassQuality.ultra;
    final intensity = LiquidGlassScope.intensityOf(context);
    final pressed =
        _pointer != null &&
        _pressDelay == null &&
        !MediaQuery.disableAnimationsOf(context) &&
        (activeTheme.isDefault || activeTheme.motionSpeed > .01);
    final opacity = activeTheme.isDefault ? 1.0 : activeTheme.glassOpacity;
    final baseStyle =
        widget.style ??
        LiquidGlassStyle(
          tint: widget.tint.withValues(
            alpha: ((widget.dark ? .29 : .48) * opacity).clamp(.21, .52),
          ),
          contrast: widget.dark ? -.52 : .46,
          blur: ultra ? 1.5 : 3,
          haze: ultra ? .38 : 0,
          refraction: 78,
          hazeBlur: activeTheme.glassBlur > 0 ? activeTheme.glassBlur : 15.6,
          saturation: widget.dark ? 1.925 : 2.1,
          rim: widget.dark ? .42 : .48,
          rimWidth: 1.3,
          rimTail: .17,
          rimAdded: .38,
          hairline: widget.dark ? 0 : .25,
          hairlineSide: .65,
          dispersion: 1.6,
        );
    final k = intensity.clamp(0.0, 1.0);
    final style = k >= 0.999
        ? baseStyle
        : baseStyle.copyWith(
            contrast: baseStyle.contrast * (0.40 + 0.60 * k),
            blur: baseStyle.blur * (1.40 - 0.40 * k),
            haze: baseStyle.haze * k,
            refraction: baseStyle.refraction * (0.15 + 0.85 * k),
            saturation: 1.0 + (baseStyle.saturation - 1.0) * k,
            rim: baseStyle.rim * (0.25 + 0.75 * k),
            rimAdded: baseStyle.rimAdded * (0.20 + 0.80 * k),
            hairlineSide: baseStyle.hairlineSide == null
                ? null
                : baseStyle.hairlineSide! * (0.35 + 0.65 * k),
            dispersion: baseStyle.dispersion * k,
          );
    final pane = TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: style.tint),
      duration: appRenderPaused || MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : themeDuration(fast),
      builder: (context, tint, child) => LiquidGlass(
        style: tint == style.tint ? style : style.copyWith(tint: tint),
        borderRadius: BorderRadius.circular(widget.cornerRadius),
        shadows: widget.shadows,
        pressed: pressed,
        child: child,
      ),
      child: widget.child,
    );
    if (!widget.interactive) return pane;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: _release,
      onPointerCancel: _release,
      child: PressScale(pressed: pressed, down: .975, child: pane),
    );
  }
}
