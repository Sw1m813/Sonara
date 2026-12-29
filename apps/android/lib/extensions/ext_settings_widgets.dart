// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/liquid_glass.dart'
    show
        LiquidGlassQuality,
        LiquidGlassScope,
        LiquidGlassSiblings,
        LiquidGlassStyle;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../data.dart';
import '../l10n/l10n.dart';
import '../state.dart';
import '../theme.dart';
import '../ui/liquid_glass.dart';
import '../ui/scrubber.dart';
import '../ui/tap.dart';
import 'karaoke_lyric_text.dart';

/// Shared responsive two-column container matching upstream `_GeneralTab` rhythm.
/// Collapses cleanly to a single column when narrow or on mobile.
class ExtTwoColumnLayout extends StatelessWidget {
  const ExtTwoColumnLayout({
    super.key,
    required this.left,
    required this.right,
    this.gap = 24,
  });

  final List<Widget> left;
  final List<Widget> right;
  final double gap;

  Widget _stack(List<Widget> items) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < items.length; i++) ...[
        if (i > 0) SizedBox(height: gap),
        items[i],
      ],
    ],
  );

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: ExtConfig.settingsMaxWidth),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final twoCol =
              constraints.maxWidth >= ExtConfig.settingsTwoColumnBreakpoint;
          if (!twoCol) {
            return _stack([...left, ...right]);
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _stack(left)),
              SizedBox(width: gap),
              Expanded(child: _stack(right)),
            ],
          );
        },
      ),
    );
  }
}

/// Upstream-matched `squircle(24, color: P.surface)` settings card with section title.
class ExtSectionCard extends StatelessWidget {
  const ExtSectionCard({
    super.key,
    required this.title,
    required this.child,
    this.trailing,
  });

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: tx(title, 20, w: w700, f: F.semi, c: P.ink),
            ),
            ?trailing,
          ],
        ),
        const SizedBox(height: 10),
        RepaintBoundary(
          child: GlassCard(
            width: double.infinity,
            glassButtons: true,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            decoration: squircle(
              24,
              color: activeTheme.hasBackdrop
                  ? P.surface.withValues(
                      alpha:
                          (activeTheme.glassOpacity *
                                  activeTheme.surfaceOpacity)
                              .clamp(0.2, 1.0),
                    )
                  : P.surface,
            ),
            child: child,
          ),
        ),
      ],
    );
  }
}

/// Thin horizontal divider matching upstream `_rule()`.
class ExtDivider extends StatelessWidget {
  const ExtDivider({super.key});

  @override
  Widget build(BuildContext context) => Container(height: 1, color: P.line);
}

/// Translucent Liquid Glass sub-panel for nested cards, inputs, and log boxes
/// inside an [ExtSectionCard] or [GlassCard], falling back to a flat squircle
/// container when Liquid Glass is disabled.
class ExtGlassPanel extends StatelessWidget {
  const ExtGlassPanel({
    super.key,
    required this.child,
    required this.fallbackColor,
    this.radius = 12,
    this.fallbackSide = BorderSide.none,
    this.glassBorderColor,
    this.width,
    this.height,
    this.constraints,
    this.padding,
    this.alignment,
  });

  final Widget child;
  final Color fallbackColor;
  final double radius;
  final BorderSide fallbackSide;
  final Color? glassBorderColor;
  final double? width;
  final double? height;
  final BoxConstraints? constraints;
  final EdgeInsetsGeometry? padding;
  final AlignmentGeometry? alignment;

  @override
  Widget build(BuildContext context) {
    final useGlass = GlassSurface.enabled(context);
    if (!useGlass) {
      return Container(
        width: width,
        height: height,
        constraints: constraints,
        padding: padding,
        alignment: alignment,
        decoration: squircle(radius, color: fallbackColor, side: fallbackSide),
        child: child,
      );
    }
    final ultra =
        LiquidGlassScope.qualityOf(context) == LiquidGlassQuality.ultra;
    final opacity = activeTheme.isDefault ? 1.0 : activeTheme.glassOpacity;
    final base = P.dark ? const Color(0xff141520) : white;
    final body = Container(
      width: width,
      height: height,
      constraints: constraints,
      padding: padding,
      alignment: alignment,
      decoration: glassBorderColor != null
          ? squircle(radius, side: BorderSide(color: glassBorderColor!))
          : null,
      child: child,
    );
    return GlassSurface(
      tint: base,
      dark: P.dark,
      cornerRadius: radius,
      interactive: false,
      style: LiquidGlassStyle(
        tint: base.withValues(
          alpha: ((P.dark ? 0.34 : 0.44) * opacity).clamp(0.18, 0.52),
        ),
        contrast: (P.dark ? -1 : 1) * 0.28,
        blur: ultra ? 2.0 : 3.5,
        haze: 0,
        refraction: 34,
        bevel: 12,
        saturation: 1.38,
        rim: P.dark ? 0.34 : 0.44,
        rimWidth: 1.15,
        rimTail: 0.16,
        rimAdded: 0.26,
        hairlineSide: 0.48,
        dispersion: 1.2,
      ),
      child: body,
    );
  }
}

/// Clean settings row matching upstream `_row()` proportions.
class ExtSettingRow extends StatelessWidget {
  const ExtSettingRow({
    super.key,
    required this.label,
    required this.trailing,
    this.hint = '',
    this.minHeight = 58,
  });

  final String label;
  final String hint;
  final Widget trailing;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final labelBlock = Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                tx(label, 15, w: w700, c: P.ink),
                if (hint.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  tx(hint, 12, w: w500, c: P.muted, lines: 2),
                ],
              ],
            );
            if (constraints.maxWidth < 360) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [labelBlock, const SizedBox(height: 8), trailing],
              );
            }
            return Row(
              children: [
                Expanded(child: labelBlock),
                const SizedBox(width: 14),
                Flexible(fit: FlexFit.loose, child: trailing),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Compact pill button used consistently across extension settings cards.
class ExtActionChip extends StatelessWidget {
  const ExtActionChip({
    super.key,
    required this.label,
    required this.onTap,
    this.active = false,
    this.danger = false,
    this.width,
  });

  final String label;
  final VoidCallback onTap;
  final bool active;
  final bool danger;
  final double? width;

  static const _pressedDangerAlpha = 0.28;

  Color _dangerLabel(Color dangerColor) {
    if (P.dark) return white;
    // Keep the label stable across states, using the strongest tint as the
    // contrast check. Preserve theme colors that already pass unchanged.
    final pressed = Color.alphaBlend(
      dangerColor.withValues(alpha: _pressedDangerAlpha),
      P.surface,
    ).toARGB32();
    final ink = dangerColor.withValues(alpha: 1);
    if (contrastRatio(ink.toARGB32(), pressed) >= 4.5) return ink;
    return Color(
      deriveDynamicAccent(
        ink.toARGB32(),
        dark: false,
        backgroundArgb: pressed,
        maxSaturation: 1,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final destructive = danger && !active;
    final useGlass = !destructive && GlassSurface.enabled(context);
    final dangerColor = P.dark ? const Color(0xFFFF5C7A) : P.danger;
    final bg = active ? accent : P.raised;
    final fg = active
        ? (accent.computeLuminance() > 0.45 ? darkInk : white)
        : (destructive ? _dangerLabel(dangerColor) : P.ink);
    final radius = useGlass ? 15.0 : 10.0;
    return Tap(
      onTap: onTap,
      builder: (_, h, p) {
        final color = destructive
            ? (P.dark
                  ? (p
                        ? const Color(0xFF862338)
                        : h
                        ? const Color(0xFFBF354F)
                        : const Color(0xFFA82D46))
                  : dangerColor.withValues(
                      alpha: p ? _pressedDangerAlpha : (h ? 0.22 : 0.16),
                    ))
            : useGlass
            ? (active
                  ? accent.withValues(alpha: p ? 0.72 : (h ? 0.90 : 0.84))
                  : (P.dark
                        ? wa(p ? 0.14 : (h ? 0.16 : 0.10))
                        : ba(p ? 0.10 : (h ? 0.12 : 0.06))))
            : bg.withValues(
                alpha: (bg.a * (p ? 0.78 : (h ? 0.92 : 1.0))).clamp(0.0, 1.0),
              );
        final content = Center(
          widthFactor: width == null ? 1 : null,
          child: tx(label, 12, w: w600, c: fg),
        );
        return PressScale(
          pressed: p,
          down: 0.95,
          child: GlassButton(
            enabled: useGlass,
            dark: active ? fg.computeLuminance() > 0.5 : P.dark,
            duration: fast,
            height: 30,
            width: width,
            padding: width == null
                ? const EdgeInsets.symmetric(horizontal: 12)
                : EdgeInsets.zero,
            decoration: squircle(
              radius,
              color: color,
              side: useGlass || active
                  ? BorderSide.none
                  : BorderSide(
                      color: destructive
                          ? dangerColor.withValues(alpha: 0.35)
                          : P.line,
                    ),
            ),
            child: content,
          ),
        );
      },
    );
  }
}

/// Numeric stepper control driven by [RangeSpec] (zero magic bounds).
class ExtRangeStepper extends StatelessWidget {
  const ExtRangeStepper({
    super.key,
    required this.label,
    required this.value,
    required this.spec,
    required this.valueText,
    required this.onChanged,
  });

  final String label;
  final double value;
  final RangeSpec spec;
  final String valueText;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final clamped = spec.clamp(value);
    return ExtSettingRow(
      label: label,
      minHeight: 54,
      trailing: LiquidGlassSiblings(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExtActionChip(
              label: '−',
              width: 32,
              onTap: () => onChanged(spec.clamp(clamped - spec.step)),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 56,
              child: tx(
                valueText,
                13,
                w: w700,
                c: P.ink,
                align: TextAlign.center,
                tnum: true,
              ),
            ),
            const SizedBox(width: 8),
            ExtActionChip(
              label: '+',
              width: 32,
              onTap: () => onChanged(spec.clamp(clamped + spec.step)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Full-window / full-screen backdrop rendered behind `Shell` (Schema v3).
/// Layer order: gradient → user file wallpaper OR bundled package wallpaper → blur/dim → analog grain.
/// Respects [ActiveThemeStyle.reducedBlurMode] and [appRenderPaused] to save GPU.
class ThemeBackdropLayer extends StatelessWidget {
  const ThemeBackdropLayer({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: context.appRead.themeEngine,
    builder: (context, _) => _backdrop(context),
  );

  int _targetDecodeWidth(BuildContext context, double blur) {
    final mq = MediaQuery.maybeOf(context);
    final width = mq == null ? 1080.0 : mq.size.width * mq.devicePixelRatio;
    final cap = blur > 4.0 ? 960 : 1440;
    return width.round().clamp(480, cap);
  }

  Widget _backdrop(BuildContext context) {
    final isDark = P.dark;
    final gradColors = isDark
        ? activeTheme.backgroundGradient
        : (activeTheme.lightBackgroundGradient ??
              activeTheme.backgroundGradient);
    final hasGradient = gradColors != null && gradColors.length >= 2;
    final blur =
        !activeTheme.reducedBlurMode &&
            !appRenderPaused &&
            activeTheme.backgroundBlur > 0.1
        ? ExtConfig.backgroundBlur.clamp(activeTheme.backgroundBlur)
        : 0.0;
    final decodeW = _targetDecodeWidth(context, blur);

    Widget? imageWidget;
    final path = activeTheme.backgroundImagePath;
    if (path != null && path.isNotEmpty) {
      final file = File(path);
      if (file.existsSync()) {
        imageWidget = Image(
          image: ResizeImage.resizeIfNeeded(decodeW, null, FileImage(file)),
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        );
      }
    }
    if (imageWidget == null) {
      final mem = isDark
          ? activeTheme.darkBackgroundImageBytes
          : (activeTheme.lightBackgroundImageBytes ??
                activeTheme.darkBackgroundImageBytes);
      if (mem != null && mem.isNotEmpty) {
        imageWidget = Image(
          image: ResizeImage.resizeIfNeeded(decodeW, null, MemoryImage(mem)),
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        );
      }
    }

    final noise = activeTheme.noiseOpacity.clamp(0.0, 0.25);
    if (!hasGradient && imageWidget == null && noise <= 0.005) {
      return const SizedBox.shrink();
    }

    if (imageWidget != null && blur > 0.1) {
      imageWidget = ClipRect(
        child: ImageFiltered(
          imageFilter: ImageFilter.blur(
            sigmaX: blur,
            sigmaY: blur,
            tileMode: TileMode.clamp,
          ),
          child: imageWidget,
        ),
      );
    }

    Alignment angleAlign(double deg) {
      final rad = deg * math.pi / 180.0;
      return Alignment(math.cos(rad), math.sin(rad));
    }

    final start = angleAlign(activeTheme.gradientAngleDeg + 180.0);
    final end = angleAlign(activeTheme.gradientAngleDeg);

    return IgnorePointer(
      child: RepaintBoundary(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (hasGradient)
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: start,
                    end: end,
                    colors: gradColors,
                  ),
                ),
              ),
            ?imageWidget,
            if (imageWidget != null)
              ColoredBox(
                color: P.ground.withValues(
                  alpha: ExtConfig.backgroundDim.clamp(
                    activeTheme.backgroundDim,
                  ),
                ),
              ),
            if (noise > 0.005)
              CustomPaint(
                painter: _BackdropNoisePainter(opacity: noise, light: !isDark),
              ),
          ],
        ),
      ),
    );
  }
}

/// Independent backdrop layer for Now Playing / Lyrics (overrides gradient, image, blur, dim, and grain).
class LyricsThemeBackdropLayer extends StatelessWidget {
  const LyricsThemeBackdropLayer({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: context.appRead.themeEngine,
    builder: (context, _) => _backdrop(context),
  );

  int _targetDecodeWidth(BuildContext context, double blur) {
    final mq = MediaQuery.maybeOf(context);
    final width = mq == null ? 1080.0 : mq.size.width * mq.devicePixelRatio;
    final cap = blur > 4.0 ? 960 : 1440;
    return width.round().clamp(480, cap);
  }

  Widget _backdrop(BuildContext context) {
    final gradColors = activeTheme.lyricsBackgroundGradient;
    final hasGradient = gradColors != null && gradColors.length >= 2;
    final blur =
        !activeTheme.reducedBlurMode &&
            !appRenderPaused &&
            activeTheme.lyricsBackgroundBlur > 0.1
        ? ExtConfig.backgroundBlur.clamp(activeTheme.lyricsBackgroundBlur)
        : 0.0;
    final decodeW = _targetDecodeWidth(context, blur);

    Widget? imageWidget;
    final path = activeTheme.lyricsBackgroundImagePath;
    if (path != null && path.isNotEmpty) {
      final file = File(path);
      if (file.existsSync()) {
        imageWidget = Image(
          image: ResizeImage.resizeIfNeeded(decodeW, null, FileImage(file)),
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        );
      }
    }
    if (imageWidget == null) {
      final mem = activeTheme.lyricsBackgroundImageBytes;
      if (mem != null && mem.isNotEmpty) {
        imageWidget = Image(
          image: ResizeImage.resizeIfNeeded(decodeW, null, MemoryImage(mem)),
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        );
      }
    }

    final noise = activeTheme.lyricsBackgroundNoiseOpacity.clamp(0.0, 0.25);
    if (!hasGradient && imageWidget == null && noise <= 0.005) {
      return const SizedBox.shrink();
    }

    if (imageWidget != null && blur > 0.1) {
      imageWidget = ClipRect(
        child: ImageFiltered(
          imageFilter: ImageFilter.blur(
            sigmaX: blur,
            sigmaY: blur,
            tileMode: TileMode.clamp,
          ),
          child: imageWidget,
        ),
      );
    }

    Alignment angleAlign(double deg) {
      final rad = deg * math.pi / 180.0;
      return Alignment(math.cos(rad), math.sin(rad));
    }

    final start = angleAlign(
      activeTheme.lyricsBackgroundGradientAngleDeg + 180,
    );
    final end = angleAlign(activeTheme.lyricsBackgroundGradientAngleDeg);
    final scrimBase = activeTheme.lyricsBackgroundColor ?? P.ground;

    return IgnorePointer(
      child: RepaintBoundary(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (hasGradient)
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: start,
                    end: end,
                    colors: gradColors,
                  ),
                ),
              ),
            ?imageWidget,
            if (imageWidget != null)
              ColoredBox(
                color: scrimBase.withValues(
                  alpha: ExtConfig.backgroundDim.clamp(
                    activeTheme.lyricsBackgroundDim,
                  ),
                ),
              ),
            if (noise > 0.005)
              CustomPaint(
                painter: _BackdropNoisePainter(opacity: noise, light: false),
              ),
          ],
        ),
      ),
    );
  }
}

class _BackdropNoisePainter extends CustomPainter {
  const _BackdropNoisePainter({required this.opacity, required this.light});
  final double opacity;
  final bool light;

  @override
  void paint(Canvas canvas, Size size) {
    final rng = math.Random(42);
    final paint = Paint()
      ..color = (light ? const Color(0xFF000000) : const Color(0xFFFFFFFF))
          .withValues(alpha: opacity * 0.45);
    const step = 10.0;
    final maxPoints = ((size.width * size.height) / (step * step * 6))
        .round()
        .clamp(400, 3500);
    for (var i = 0; i < maxPoints; i++) {
      final x = rng.nextDouble() * size.width;
      final y = rng.nextDouble() * size.height;
      canvas.drawRect(Rect.fromLTWH(x, y, 1.2, 1.2), paint);
    }
  }

  @override
  bool shouldRepaint(_BackdropNoisePainter old) =>
      old.opacity != opacity || old.light != light;
}

/// Safe declarative JSON cards contributed by authorized plugins to the library/home page.
class PluginHomeCardsStrip extends StatelessWidget {
  const PluginHomeCardsStrip({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final cards = app.pluginHomeCards;
    if (cards.isEmpty) return const SizedBox.shrink();
    final s = ExtStrings.of(context.l10n.localeName);
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 8, 40, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          tx(s.pluginHomeCardsTitle, 12, w: w700, c: P.muted),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              for (final card in cards)
                Tap(
                  onTap: card.actionId.isEmpty
                      ? null
                      : () => app.triggerPluginExtensionAction(
                          card.pluginId,
                          card.actionId,
                        ),
                  builder: (_, h, _) => GlassCard(
                    interactive: true,
                    constraints: const BoxConstraints(
                      minWidth: 160,
                      maxWidth: 260,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: squircle(
                      16,
                      color: h ? P.hover : P.surface,
                      side: BorderSide(color: P.line),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: tx(card.title, 13, w: w700, c: P.ink),
                            ),
                            if (card.badge.isNotEmpty) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1,
                                ),
                                decoration: squircle(
                                  6,
                                  color: accent.withValues(alpha: 0.2),
                                ),
                                child: tx(card.badge, 10, w: w700, c: accent),
                              ),
                            ],
                          ],
                        ),
                        if (card.subtitle.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          tx(card.subtitle, 11, w: w500, c: P.muted, lines: 2),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Subtle declarative JSON status pill contributed by an authorized plugin to Now Playing.
class PluginNowPlayingBannerStrip extends StatelessWidget {
  const PluginNowPlayingBannerStrip({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final banner = app.pluginNowPlayingBanner;
    if (banner == null) return const SizedBox.shrink();
    return Tap(
      onTap: banner.actionId.isEmpty
          ? null
          : () => app.triggerPluginExtensionAction(
              banner.pluginId,
              banner.actionId,
            ),
      builder: (_, h, _) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: squircle(
          14,
          color: h ? wa(0.18) : wa(0.11),
          side: BorderSide(color: wa(0.2)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (banner.badge.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: squircle(6, color: accent.withValues(alpha: 0.28)),
                child: tx(banner.badge, 10, w: w700, c: white),
              ),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: tx(banner.text, 12, w: w600, c: white),
            ),
          ],
        ),
      ),
    );
  }
}

/// Smooth draggable continuous slider matching Sonara's visual language.
class ExtSliderRow extends StatelessWidget {
  const ExtSliderRow({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.valueText,
    required this.onChanged,
    this.enabled = true,
    this.hint = '',
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String valueText;
  final ValueChanged<double> onChanged;
  final bool enabled;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final span = math.max(0.0001, max - min);
    final frac = ((value - min) / span).clamp(0.0, 1.0);
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: tx(label, 15, w: w700, c: P.ink),
                ),
                tx(valueText, 13, w: w700, c: P.muted, tnum: true),
              ],
            ),
            if (hint.isNotEmpty) ...[
              const SizedBox(height: 2),
              tx(hint, 12, w: w500, c: P.muted, lines: 2),
            ],
            const SizedBox(height: 6),
            IgnorePointer(
              ignoring: !enabled,
              child: Scrubber(
                onChanged: (f) => onChanged(min + f * span),
                builder: (context, hoverAt, dragging) {
                  final active = dragging || hoverAt != null;
                  final thumbSize = active ? 16.0 : 13.0;
                  return SizedBox(
                    height: 28,
                    width: double.infinity,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final trackW = math.max(1.0, constraints.maxWidth);
                        final knobX = (trackW * frac).clamp(
                          thumbSize * 0.5,
                          math.max(thumbSize * 0.5, trackW - thumbSize * 0.5),
                        );
                        return Stack(
                          alignment: Alignment.centerLeft,
                          clipBehavior: Clip.none,
                          children: [
                            Container(
                              height: 4.5,
                              width: trackW,
                              decoration: squircle(
                                3,
                                color: P.dark ? wa(0.14) : ba(0.10),
                              ),
                            ),
                            Container(
                              height: 4.5,
                              width: math.max(0.0, trackW * frac),
                              decoration: squircle(3, color: accent),
                            ),
                            Positioned(
                              left: knobX - thumbSize * 0.5,
                              child: Container(
                                width: thumbSize,
                                height: thumbSize,
                                decoration: BoxDecoration(
                                  color: white,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: accent.withValues(
                                      alpha: active ? 0.95 : 0.72,
                                    ),
                                    width: active ? 2.5 : 2.0,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: ba(0.28),
                                      blurRadius: active ? 8 : 4,
                                      offset: const Offset(0, 1),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Live animated preview card demonstrating soft glow spread, intensity, and
/// wave-float motion using the exact same [KaraokeLyricText] renderer.
class KaraokeEffectPreview extends StatefulWidget {
  const KaraokeEffectPreview({super.key});

  @override
  State<KaraokeEffectPreview> createState() => _KaraokeEffectPreviewState();
}

class _KaraokeEffectPreviewState extends State<KaraokeEffectPreview> {
  final Stopwatch _clock = Stopwatch();
  ScrollPosition? _scroll;
  double _top = 0, _bottom = 0;
  String _sampleText = '';
  LyricLine _line = const LyricLine('', '');
  int _loopMs = 4200;

  // The settings scroll view keeps the entire tab mounted. Measure once
  // after layout so scrolling only needs two comparisons per update.
  void _measure(Duration _) {
    if (!mounted || _scroll == null) return;
    final card = context.findRenderObject();
    final viewport = RenderAbstractViewport.maybeOf(card);
    if (card == null || viewport == null) return;
    final start = viewport.getOffsetToReveal(card, 0);
    _top = start.offset;
    _bottom = _top + start.rect.height;
    _onScroll();
  }

  void _onScroll() {
    final scroll = _scroll;
    if (scroll == null || !scroll.hasViewportDimension) return;
    final visible =
        _bottom > scroll.pixels &&
        _top < scroll.pixels + scroll.viewportDimension;
    if (visible == _clock.isRunning) return;
    setState(visible ? _clock.start : _clock.stop);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sample = ExtStrings.of(context.l10n.localeName)
        .lyricsKaraokePreviewSample;
    if (sample != _sampleText) {
      _sampleText = sample;
      _line = _buildPreviewLine(sample);
      _loopMs = math.max(2400, _line.end + 900);
    }
    final enabled = TickerMode.valuesOf(context).enabled && !appRenderPaused;
    final scroll = enabled ? Scrollable.maybeOf(context)?.position : null;
    if (scroll != _scroll) {
      _scroll?.removeListener(_onScroll);
      _scroll = scroll;
      scroll?.addListener(_onScroll);
    }
    if (!enabled) {
      _clock.stop();
    } else if (scroll == null) {
      _clock.start();
    } else {
      // Resizing the window or opening the keyboard can change the viewport
      // without changing the scroll offset.
      MediaQuery.maybeSizeOf(context);
      MediaQuery.maybeViewInsetsOf(context);
      WidgetsBinding.instance.addPostFrameCallback(_measure);
    }
  }

  LyricLine _buildPreviewLine(String sample) {
    final base = buildSimulatedWordTimings(
      text: sample,
      lineStartMs: 250,
      lineEndMs: 2700,
    );
    if (base.isEmpty) return LyricLine(sample, '', 250, null, 3200);
    var holdIdx = base.length - 1;
    for (var i = base.length - 1; i >= 0; i--) {
      if (base[i].text.trim().isNotEmpty) {
        holdIdx = i;
        break;
      }
    }
    final spans = <LyricWordSpan>[];
    var cursor = 250;
    for (var i = 0; i < base.length; i++) {
      final origDur = math.max(180, base[i].endMs - base[i].startMs);
      final dur = i == holdIdx ? 950 : origDur;
      spans.add(LyricWordSpan(base[i].text, cursor, cursor + dur));
      cursor += dur;
    }
    return LyricLine(sample, '', 250, null, cursor, spans);
  }

  int _loopPosMs() => _clock.elapsedMilliseconds % _loopMs;

  @override
  void dispose() {
    _scroll?.removeListener(_onScroll);
    _clock.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final es = ExtStrings.of(context.l10n.localeName);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
      decoration: squircle(
        18,
        color: const Color(0xFF14161D),
        side: BorderSide(color: wa(0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          tx(es.lyricsKaraokePreviewLabel, 11, w: w600, c: wa(0.46)),
          const SizedBox(height: 18),
          Center(
            child: KaraokeLyricText(
              line: _line,
              text: _sampleText,
              textAlign: TextAlign.center,
              style: tsLyrics(24, w: w900, f: F.wide, c: white, h: 1.25),
              activeColor: white,
              inactiveColor: wa(0.36),
              overrideGlowEnabled: app.karaokeGlowEnabled,
              overrideGlowRadius: app.karaokeGlowRadius,
              overrideGlowIntensity: app.karaokeGlowIntensity,
              overrideWordFloat: app.karaokeWordFloat,
              overridePositionMs: _loopPosMs,
              overridePlaying: _clock.isRunning,
              overrideSimulateKaraoke: false,
            ),
          ),
        ],
      ),
    );
  }
}
