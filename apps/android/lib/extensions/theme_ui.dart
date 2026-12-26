// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../l10n/l10n.dart';
import '../theme.dart';
import '../ui/tap.dart';
import '../ui/toggle.dart';
import 'ext_settings_widgets.dart';
import 'theme_controller.dart';

/// Crisp vector Theme/Palette icon drawn without external PNG asset dependencies.
class ThemeGlyph extends StatelessWidget {
  const ThemeGlyph({super.key, this.size = 18, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _ThemeGlyphPainter(color ?? P.ink),
    );
  }
}

class _ThemeGlyphPainter extends CustomPainter {
  const _ThemeGlyphPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0 * s;
    canvas.drawCircle(Offset(12 * s, 12 * s), 8.5 * s, stroke);
    final fill = Paint()..color = color;
    canvas.drawCircle(Offset(9 * s, 9.5 * s), 1.4 * s, fill);
    canvas.drawCircle(Offset(14.5 * s, 9 * s), 1.4 * s, fill);
    canvas.drawCircle(Offset(15.5 * s, 14 * s), 1.4 * s, fill);
  }

  @override
  bool shouldRepaint(_ThemeGlyphPainter old) => old.color != color;
}

/// Layered Appearance & Theme Engine panel matching upstream `squircle(24)` cards:
/// - Tier 1 (Quick Appearance): background image, accent colors, fonts, lyrics/layout
/// - Tier 2 (Advanced Theme Packages): built-in presets, import/export `.ypmtheme`, reset
class ThemeSettingsSection extends StatefulWidget {
  const ThemeSettingsSection({super.key, required this.controller});
  final ThemeController controller;

  @override
  State<ThemeSettingsSection> createState() => _ThemeSettingsSectionState();
}

class _ThemeSettingsSectionState extends State<ThemeSettingsSection> {
  String _toast = '';

  bool get _isDesktop =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  void _flash(String msg) {
    if (!mounted) return;
    setState(() => _toast = msg);
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final lang = context.l10n.localeName;
    final s = ExtStrings.of(lang);

    return ListenableBuilder(
      listenable: Listenable.merge([controller, controller.app]),
      builder: (context, _) {
        final app = controller.app;
        final prefs = controller.prefs;
        final uiActiveId = prefs.activeUiThemeId;
        final lyricsActiveId = prefs.activeLyricsThemeId;
        final bothActiveId =
            uiActiveId.isNotEmpty && uiActiveId == lyricsActiveId
            ? uiActiveId
            : '';
        final isDark = app.isDark;
        final bgPath = prefs.backgroundImagePath;
        final hasBg = bgPath != null && bgPath.isNotEmpty;
        final lyricsBgPath = prefs.lyricsBackgroundImagePath;
        final hasLyricsBg = lyricsBgPath != null && lyricsBgPath.isNotEmpty;
        final uiFontChoices = ExtConfig.systemFonts
            .where((f) => _isDesktop || !f.desktopOnly)
            .toList();
        final cjkFontChoices = ExtConfig.cjkSystemFonts
            .where((f) => _isDesktop || !f.desktopOnly)
            .toList();
        final currentAlign =
            prefs.lyricsAlignOverride ??
            controller.activeLyricsManifest?.nowPlaying.lyricsAlign ??
            ThemeLyricsAlign.left;
        final swatches = isDark ? swatchesDark : swatchesLight;
        final hasThemeAccent =
            activeTheme.customAccent != null && !activeTheme.isDefault;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            tx(s.appearanceTitle, 22, w: w700, c: P.ink),
            const SizedBox(height: 6),
            tx(s.appearanceSubtitle, 13, w: w500, c: P.muted, lines: 3),
            if (controller.safeModeTriggered) ...[
              const SizedBox(height: 12),
              _NoticeBanner(
                text: s.safeModeBanner,
                tint: const Color(0xFFF6C453),
              ),
            ],
            if (controller.activeWarnings.isNotEmpty) ...[
              const SizedBox(height: 12),
              _NoticeBanner(
                text: s.contrastWarningPrefix(
                  controller.activeWarnings.join(' · '),
                ),
                tint: const Color(0xFFFF9A5C),
              ),
            ],
            if (_toast.isNotEmpty) ...[
              const SizedBox(height: 12),
              _NoticeBanner(text: _toast, tint: accent),
            ],
            const SizedBox(height: 22),

            // ─── Tier 1: Quick Appearance (2-column on desktop) ───
            ExtTwoColumnLayout(
              left: [
                ExtSectionCard(
                  title: s.cardBackgroundTitle,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ExtSettingRow(
                        label: s.backgroundImageLabel,
                        hint: hasBg
                            ? p.basename(bgPath)
                            : s.backgroundImageHint,
                        trailing: Wrap(
                          spacing: 8,
                          children: [
                            ExtActionChip(
                              label: s.pickBackgroundImage,
                              active: !hasBg,
                              onTap: () => controller.pickBackgroundImage(),
                            ),
                            if (hasBg)
                              ExtActionChip(
                                label: s.clearBackgroundImage,
                                danger: true,
                                onTap: () =>
                                    controller.setBackgroundImage(null),
                              ),
                          ],
                        ),
                      ),
                      const ExtDivider(),
                      ExtRangeStepper(
                        label: s.backgroundBlurLabel,
                        value: activeTheme.backgroundBlur,
                        spec: ExtConfig.backgroundBlur,
                        valueText: '${activeTheme.backgroundBlur.round()} px',
                        onChanged: (v) => controller.updatePrefs(
                          prefs.copyWith(backgroundBlur: v),
                        ),
                      ),
                      const ExtDivider(),
                      ExtRangeStepper(
                        label: s.backgroundDimLabel,
                        value: activeTheme.backgroundDim,
                        spec: ExtConfig.backgroundDim,
                        valueText: '${(activeTheme.backgroundDim * 100).round()}%',
                        onChanged: (v) => controller.updatePrefs(
                          prefs.copyWith(backgroundDim: v),
                        ),
                      ),
                      const ExtDivider(),
                      ExtRangeStepper(
                        label: s.glassOpacityLabel,
                        value:
                            prefs.glassOpacityOverride ??
                            activeTheme.glassOpacity,
                        spec: ExtConfig.glassOpacity,
                        valueText:
                            '${((prefs.glassOpacityOverride ?? activeTheme.glassOpacity) * 100).round()}%',
                        onChanged: (v) => controller.updatePrefs(
                          prefs.copyWith(glassOpacityOverride: v),
                        ),
                      ),
                      const ExtDivider(),
                      ExtRangeStepper(
                        label: s.surfaceOpacityLabel,
                        value:
                            prefs.surfaceOpacityOverride ??
                            activeTheme.surfaceOpacity,
                        spec: ExtConfig.surfaceOpacity,
                        valueText:
                            '${((prefs.surfaceOpacityOverride ?? activeTheme.surfaceOpacity) * 100).round()}%',
                        onChanged: (v) => controller.updatePrefs(
                          prefs.copyWith(surfaceOpacityOverride: v),
                        ),
                      ),
                      const ExtDivider(),
                      ExtRangeStepper(
                        label: s.borderWidthLabel,
                        value:
                            prefs.borderWidthOverride ??
                            activeTheme.borderWidth,
                        spec: ExtConfig.borderWidth,
                        valueText:
                            '${(prefs.borderWidthOverride ?? activeTheme.borderWidth).toStringAsFixed(1)} px',
                        onChanged: (v) => controller.updatePrefs(
                          prefs.copyWith(borderWidthOverride: v),
                        ),
                      ),
                      const ExtDivider(),
                      ExtRangeStepper(
                        label: s.coverRadiusLabel,
                        value:
                            prefs.coverRadiusOverride ??
                            activeTheme.coverRadius,
                        spec: ExtConfig.coverRadius,
                        valueText:
                            '${(prefs.coverRadiusOverride ?? activeTheme.coverRadius).round()} px',
                        onChanged: (v) => controller.updatePrefs(
                          prefs.copyWith(coverRadiusOverride: v),
                        ),
                      ),
                    ],
                  ),
                ),
                ExtSectionCard(
                  title: s.cardFontsTitle,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 12),
                      _buildFontGroup(
                        title: s.uiFontLabel,
                        presets: uiFontChoices,
                        lang: lang,
                        s: s,
                        forLyrics: false,
                        forCjk: false,
                        customPath: prefs.customUiFontPath,
                        customFamily: prefs.customUiFontFamily,
                        controller: controller,
                      ),
                      const SizedBox(height: 14),
                      const ExtDivider(),
                      const SizedBox(height: 14),
                      _buildFontGroup(
                        title: s.uiCjkFontLabel,
                        presets: cjkFontChoices,
                        lang: lang,
                        s: s,
                        forLyrics: false,
                        forCjk: true,
                        customPath: prefs.customUiCjkFontPath,
                        customFamily: prefs.customUiCjkFontFamily,
                        controller: controller,
                      ),
                      const SizedBox(height: 14),
                      const ExtDivider(),
                      const SizedBox(height: 14),
                      _buildFontGroup(
                        title: s.lyricsFontLabel,
                        presets: uiFontChoices,
                        lang: lang,
                        s: s,
                        forLyrics: true,
                        forCjk: false,
                        customPath: prefs.customLyricsFontPath,
                        customFamily: prefs.customLyricsFontFamily,
                        controller: controller,
                      ),
                      const SizedBox(height: 14),
                      const ExtDivider(),
                      const SizedBox(height: 14),
                      _buildFontGroup(
                        title: s.lyricsCjkFontLabel,
                        presets: cjkFontChoices,
                        lang: lang,
                        s: s,
                        forLyrics: true,
                        forCjk: true,
                        customPath: prefs.customLyricsCjkFontPath,
                        customFamily: prefs.customLyricsCjkFontFamily,
                        controller: controller,
                      ),
                      const SizedBox(height: 12),
                    ],
                  ),
                ),
                ExtSectionCard(
                  title: s.cardShapeLayoutTitle,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ExtSettingRow(
                        label: s.shapeStyleLabel,
                        trailing: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final item in [
                              (ThemeShapeStyle.squircle, s.shapeSquircle),
                              (ThemeShapeStyle.rounded, s.shapeRounded),
                              (ThemeShapeStyle.sharp, s.shapeSharp),
                              (ThemeShapeStyle.pill, s.shapePill),
                            ])
                              ExtActionChip(
                                label: item.$2,
                                active: activeTheme.shapeStyle == item.$1,
                                onTap: () => controller.updatePrefs(
                                  prefs.copyWith(shapeStyleOverride: item.$1),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const ExtDivider(),
                      ExtRangeStepper(
                        label: s.radiusScaleLabel,
                        value:
                            prefs.radiusScaleOverride ??
                            activeTheme.radiusScale,
                        spec: ExtConfig.radiusScale,
                        valueText:
                            '${(prefs.radiusScaleOverride ?? activeTheme.radiusScale).toStringAsFixed(1)}×',
                        onChanged: (v) => controller.updatePrefs(
                          prefs.copyWith(radiusScaleOverride: v),
                        ),
                      ),
                      const ExtDivider(),
                      if (_isDesktop) ...[
                        ExtSettingRow(
                          label: s.sidebarStyleLabel,
                          trailing: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final item in [
                                (ThemeSidebarStyle.rail, s.sidebarRail),
                                (ThemeSidebarStyle.floating, s.sidebarFloating),
                                (ThemeSidebarStyle.compact, s.sidebarCompact),
                                (ThemeSidebarStyle.hidden, s.sidebarHidden),
                              ])
                                ExtActionChip(
                                  label: item.$2,
                                  active: activeTheme.sidebarStyle == item.$1,
                                  onTap: () => controller.updatePrefs(
                                    prefs.copyWith(
                                      sidebarStyleOverride: item.$1,
                                      showSidebarOverride:
                                          item.$1 != ThemeSidebarStyle.hidden,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const ExtDivider(),
                      ] else ...[
                        ExtSettingRow(
                          label: s.mobileNavStyleLabel,
                          trailing: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final item in [
                                (ThemeMobileNavStyle.docked, s.mobileNavDocked),
                                (
                                  ThemeMobileNavStyle.floating,
                                  s.mobileNavFloating,
                                ),
                              ])
                                ExtActionChip(
                                  label: item.$2,
                                  active: activeTheme.mobileNavStyle == item.$1,
                                  onTap: () => controller.updatePrefs(
                                    prefs.copyWith(
                                      mobileNavStyleOverride: item.$1,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const ExtDivider(),
                      ],
                      ExtSettingRow(
                        label: s.miniPlayerStyleLabel,
                        trailing: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final item in [
                              (
                                ThemeMiniPlayerStyle.floating,
                                s.miniPlayerFloating,
                              ),
                              (ThemeMiniPlayerStyle.docked, s.miniPlayerDocked),
                              (
                                ThemeMiniPlayerStyle.compact,
                                s.miniPlayerCompact,
                              ),
                            ])
                              ExtActionChip(
                                label: item.$2,
                                active: activeTheme.miniPlayerStyle == item.$1,
                                onTap: () => controller.updatePrefs(
                                  prefs.copyWith(
                                    miniPlayerStyleOverride: item.$1,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                ExtSectionCard(
                  title: s.cardTypographyMotionTitle,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ExtRangeStepper(
                        label: s.fontScaleLabel,
                        value: prefs.fontScaleOverride ?? activeTheme.fontScale,
                        spec: ExtConfig.fontScale,
                        valueText:
                            '${((prefs.fontScaleOverride ?? activeTheme.fontScale) * 100).round()}%',
                        onChanged: (v) => controller.updatePrefs(
                          prefs.copyWith(fontScaleOverride: v),
                        ),
                      ),
                      const ExtDivider(),
                      ExtRangeStepper(
                        label: s.motionSpeedLabel,
                        value:
                            prefs.motionSpeedOverride ??
                            activeTheme.motionSpeed,
                        spec: ExtConfig.motionSpeed,
                        valueText:
                            '${(prefs.motionSpeedOverride ?? activeTheme.motionSpeed).toStringAsFixed(2)}×',
                        onChanged: (v) => controller.updatePrefs(
                          prefs.copyWith(motionSpeedOverride: v),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              right: [
                ExtSectionCard(
                  title: s.cardAccentTitle,
                  trailing:
                      hasThemeAccent &&
                          (prefs.preferUserSwatch ||
                              prefs.userAccentColorValue != null)
                      ? ExtActionChip(
                          label: s.followThemeAccent,
                          onTap: () => controller.followThemeAccent(),
                        )
                      : null,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 12),
                      tx(s.accentSwatchesLabel, 14, w: w700, c: P.ink),
                      const SizedBox(height: 4),
                      tx(s.accentOverrideHint, 12, w: w500, c: P.muted),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          for (final (i, col) in swatches.indexed)
                            Tap(
                              onTap: () => app.setSwatch(i),
                              builder: (_, h, _) {
                                final selected =
                                    prefs.userAccentColorValue == null &&
                                    app.swatch == i &&
                                    (!hasThemeAccent || prefs.preferUserSwatch);
                                return Container(
                                  width: 34,
                                  height: 34,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      width: 2,
                                      color: selected
                                          ? P.ink
                                          : const Color(0x00000000),
                                    ),
                                  ),
                                  child: Container(
                                    width: h ? 26 : 24,
                                    height: h ? 26 : 24,
                                    decoration: BoxDecoration(
                                      color: col,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      tx(s.accentCustomLabel, 13, w: w600, c: P.muted),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final preset in ExtConfig.accentPresets)
                            Tap(
                              onTap: () => controller.setCustomAccent(
                                preset.argbFor(isDark),
                              ),
                              builder: (_, h, _) {
                                final argb = preset.argbFor(isDark);
                                final selected =
                                    prefs.userAccentColorValue == argb;
                                return Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  decoration: squircle(
                                    10,
                                    color: selected
                                        ? accent.withValues(alpha: 0.22)
                                        : (h ? P.hover : P.raised),
                                    side: BorderSide(
                                      color: selected ? accent : P.line,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 12,
                                        height: 12,
                                        decoration: BoxDecoration(
                                          color: Color(argb),
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      tx(
                                        preset.label(lang),
                                        12,
                                        w: w600,
                                        c: P.ink,
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const ExtDivider(),
                      ExtSettingRow(
                        label: s.dynamicPaletteLabel,
                        hint: s.dynamicPaletteHint,
                        trailing: Toggle(
                          value: activeTheme.dynamicPaletteEnabled,
                          onChanged: (v) => controller.updatePrefs(
                            prefs.copyWith(dynamicPaletteOverride: v),
                          ),
                        ),
                      ),
                      const ExtDivider(),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            tx(context.l10n.liquidGlass, 15, w: w600, c: P.ink),
                            if (prefs.reducedBlurMode)
                              tx(s.reducedBlurLabel, 12, c: P.muted),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final mode in GlassMode.values)
                                  ExtActionChip(
                                    label: switch (mode) {
                                      GlassMode.off =>
                                        context.l10n.liquidGlassOff,
                                      GlassMode.standard =>
                                        context.l10n.liquidGlassStandard,
                                      GlassMode.ultra =>
                                        context.l10n.liquidGlassUltra,
                                    },
                                    active: mode == prefs.effectiveGlassMode,
                                    onTap: () => controller.updatePrefs(
                                      prefs.copyWith(
                                        glassMode: mode,
                                        reducedBlurMode:
                                            mode == GlassMode.off &&
                                            prefs.reducedBlurMode,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const ExtDivider(),
                      ExtSettingRow(
                        label: s.reducedBlurLabel,
                        hint: s.reducedBlurHint,
                        trailing: Toggle(
                          value: prefs.reducedBlurMode,
                          onChanged: (v) => controller.updatePrefs(
                            prefs.copyWith(reducedBlurMode: v),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                ExtSectionCard(
                  title: s.cardLyricsTitle,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ExtSettingRow(
                        label: s.lyricsBackgroundLabel,
                        hint: hasLyricsBg
                            ? p.basename(lyricsBgPath)
                            : s.lyricsBackgroundHint,
                        trailing: Wrap(
                          spacing: 8,
                          children: [
                            ExtActionChip(
                              label: s.pickBackgroundImage,
                              active: !hasLyricsBg,
                              onTap: () =>
                                  controller.pickLyricsBackgroundImage(),
                            ),
                            if (hasLyricsBg)
                              ExtActionChip(
                                label: s.clearBackgroundImage,
                                danger: true,
                                onTap: () =>
                                    controller.setLyricsBackgroundImage(null),
                              ),
                          ],
                        ),
                      ),
                      const ExtDivider(),
                      ExtSettingRow(
                        label: s.nowPlayingLayoutLabel,
                        trailing: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final item in [
                              (
                                ThemeNowPlayingLayout.classic,
                                s.npLayoutClassic,
                              ),
                              (
                                ThemeNowPlayingLayout.centered,
                                s.npLayoutCentered,
                              ),
                              (ThemeNowPlayingLayout.vinyl, s.npLayoutVinyl),
                              (
                                ThemeNowPlayingLayout.immersive,
                                s.npLayoutImmersive,
                              ),
                            ])
                              ExtActionChip(
                                label: item.$2,
                                active: activeTheme.nowPlayingLayout == item.$1,
                                onTap: () => controller.updatePrefs(
                                  prefs.copyWith(
                                    nowPlayingLayoutOverride: item.$1,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const ExtDivider(),
                      ExtSettingRow(
                        label: s.scrubberStyleLabel,
                        trailing: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final item in [
                              (ThemeScrubberStyle.bar, s.scrubberBar),
                              (ThemeScrubberStyle.pill, s.scrubberPill),
                              (ThemeScrubberStyle.thin, s.scrubberThin),
                            ])
                              ExtActionChip(
                                label: item.$2,
                                active: activeTheme.scrubberStyle == item.$1,
                                onTap: () => controller.updatePrefs(
                                  prefs.copyWith(
                                    scrubberStyleOverride: item.$1,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const ExtDivider(),
                      ExtSettingRow(
                        label: s.lyricHighlightLabel,
                        trailing: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final item in [
                              (
                                ThemeLyricHighlight.standard,
                                s.lyricHighlightStandard,
                              ),
                              (ThemeLyricHighlight.glow, s.lyricHighlightGlow),
                              (
                                ThemeLyricHighlight.accent,
                                s.lyricHighlightAccent,
                              ),
                            ])
                              ExtActionChip(
                                label: item.$2,
                                active:
                                    activeTheme.lyricHighlightStyle == item.$1,
                                onTap: () => controller.updatePrefs(
                                  prefs.copyWith(
                                    lyricHighlightOverride: item.$1,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const ExtDivider(),
                      ExtSettingRow(
                        label: s.lyricsAlignLabel,
                        trailing: Wrap(
                          spacing: 6,
                          children: [
                            ExtActionChip(
                              label: s.lyricsAlignLeft,
                              active: currentAlign == ThemeLyricsAlign.left,
                              onTap: () => controller.updatePrefs(
                                prefs.copyWith(
                                  lyricsAlignOverride: ThemeLyricsAlign.left,
                                ),
                              ),
                            ),
                            ExtActionChip(
                              label: s.lyricsAlignCenter,
                              active: currentAlign == ThemeLyricsAlign.center,
                              onTap: () => controller.updatePrefs(
                                prefs.copyWith(
                                  lyricsAlignOverride: ThemeLyricsAlign.center,
                                ),
                              ),
                            ),
                            ExtActionChip(
                              label: s.lyricsAlignRight,
                              active: currentAlign == ThemeLyricsAlign.right,
                              onTap: () => controller.updatePrefs(
                                prefs.copyWith(
                                  lyricsAlignOverride: ThemeLyricsAlign.right,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const ExtDivider(),
                      ExtRangeStepper(
                        label: s.lyricsFontSizeLabel,
                        value:
                            prefs.lyricsFontSizeOverride ??
                            activeTheme.lyricsFontSize,
                        spec: ExtConfig.lyricsFontSize,
                        valueText:
                            '${(prefs.lyricsFontSizeOverride ?? activeTheme.lyricsFontSize).round()} pt',
                        onChanged: (v) => controller.updatePrefs(
                          prefs.copyWith(lyricsFontSizeOverride: v),
                        ),
                      ),
                      const ExtDivider(),
                      ExtRangeStepper(
                        label: s.lyricsLineHeightLabel,
                        value:
                            prefs.lyricsLineHeightOverride ??
                            activeTheme.lyricsLineHeight,
                        spec: ExtConfig.lyricsLineHeight,
                        valueText:
                            (prefs.lyricsLineHeightOverride ??
                                    activeTheme.lyricsLineHeight)
                                .toStringAsFixed(2),
                        onChanged: (v) => controller.updatePrefs(
                          prefs.copyWith(lyricsLineHeightOverride: v),
                        ),
                      ),
                      const ExtDivider(),
                      ExtRangeStepper(
                        label: s.inactiveLyricsBlurLabel,
                        value:
                            prefs.inactiveLyricsBlurOverride ??
                            (!activeTheme.hasLyricsPackage && !_isDesktop
                                ? 3.5
                                : activeTheme.inactiveLyricsBlur),
                        spec: ExtConfig.inactiveLyricsBlur,
                        valueText:
                            '${(prefs.inactiveLyricsBlurOverride ?? (!activeTheme.hasLyricsPackage && !_isDesktop ? 3.5 : activeTheme.inactiveLyricsBlur)).toStringAsFixed(1)} px',
                        onChanged: (v) => controller.updatePrefs(
                          prefs.copyWith(inactiveLyricsBlurOverride: v),
                        ),
                      ),
                      const ExtDivider(),
                      ExtSettingRow(
                        label: s.compactTrackListLabel,
                        trailing: Toggle(
                          value: activeTheme.compactTrackList,
                          onChanged: (v) => controller.updatePrefs(
                            prefs.copyWith(compactTrackListOverride: v),
                          ),
                        ),
                      ),
                      if (_isDesktop) ...[
                        const ExtDivider(),
                        ExtSettingRow(
                          label: s.showSidebarLabel,
                          trailing: Toggle(
                            value: activeTheme.showSidebar,
                            onChanged: (v) => controller.updatePrefs(
                              prefs.copyWith(showSidebarOverride: v),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),

            const SizedBox(height: 28),

            // ─── Tier 2: Advanced Theme Packages (.ypmtheme) ───
            ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: ExtConfig.settingsMaxWidth,
              ),
              child: ExtSectionCard(
                title: s.appearanceAdvancedHeader,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 12),
                    tx(s.themeFullPresetsLabel, 13, w: w700, c: P.ink),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ExtActionChip(
                          label: s.defaultThemeLabel,
                          active: uiActiveId.isEmpty && lyricsActiveId.isEmpty,
                          onTap: () => controller.applyThemeById(''),
                        ),
                        for (final entry in _fullBuiltinPresets)
                          ExtActionChip(
                            label: entry.$2,
                            active: bothActiveId == entry.$1,
                            onTap: () => controller.applyThemeById(entry.$1),
                          ),
                        for (final id in controller.installedIds)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ExtActionChip(
                                label: id,
                                active: bothActiveId == id,
                                onTap: () => controller.applyThemeById(id),
                              ),
                              const SizedBox(width: 4),
                              ExtActionChip(
                                label: '×',
                                danger: true,
                                onTap: () =>
                                    controller.removeInstalledTheme(id),
                              ),
                            ],
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const ExtDivider(),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              tx(s.themeUiSlotLabel, 13, w: w700, c: P.ink),
                              const SizedBox(height: 2),
                              tx(
                                s.themeUiSlotHint,
                                12,
                                w: w500,
                                c: P.muted,
                                lines: 2,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        ExtActionChip(
                          label: s.resetUiTheme,
                          danger: uiActiveId.isNotEmpty,
                          onTap: () => controller.resetUiTheme(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ExtActionChip(
                          label: s.defaultThemeLabel,
                          active: uiActiveId.isEmpty,
                          onTap: () => controller.applyThemeById(
                            '',
                            targetScope: ThemeScope.ui,
                          ),
                        ),
                        for (final entry in _fullBuiltinPresets)
                          ExtActionChip(
                            label: entry.$2,
                            active: uiActiveId == entry.$1,
                            onTap: () => controller.applyThemeById(
                              entry.$1,
                              targetScope: ThemeScope.ui,
                            ),
                          ),
                        for (final id in controller.installedIds)
                          ExtActionChip(
                            label: id,
                            active: uiActiveId == id,
                            onTap: () => controller.applyThemeById(
                              id,
                              targetScope: ThemeScope.ui,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const ExtDivider(),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              tx(s.themeLyricsSlotLabel, 13, w: w700, c: P.ink),
                              const SizedBox(height: 2),
                              tx(
                                s.themeLyricsSlotHint,
                                12,
                                w: w500,
                                c: P.muted,
                                lines: 2,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        ExtActionChip(
                          label: s.resetLyricsTheme,
                          danger: lyricsActiveId.isNotEmpty,
                          onTap: () => controller.resetLyricsTheme(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ExtActionChip(
                          label: s.defaultThemeLabel,
                          active: lyricsActiveId.isEmpty,
                          onTap: () => controller.applyThemeById(
                            '',
                            targetScope: ThemeScope.lyrics,
                          ),
                        ),
                        for (final entry in _lyricsBuiltinPresets)
                          ExtActionChip(
                            label: entry.$2,
                            active: lyricsActiveId == entry.$1,
                            onTap: () => controller.applyThemeById(
                              entry.$1,
                              targetScope: ThemeScope.lyrics,
                            ),
                          ),
                        for (final entry in _fullBuiltinPresets)
                          ExtActionChip(
                            label: entry.$2,
                            active: lyricsActiveId == entry.$1,
                            onTap: () => controller.applyThemeById(
                              entry.$1,
                              targetScope: ThemeScope.lyrics,
                            ),
                          ),
                        for (final id in controller.installedIds)
                          ExtActionChip(
                            label: id,
                            active: lyricsActiveId == id,
                            onTap: () => controller.applyThemeById(
                              id,
                              targetScope: ThemeScope.lyrics,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const ExtDivider(),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        ExtActionChip(
                          label: s.importThemePackage,
                          active: true,
                          onTap: () async {
                            final ok = await controller.importFromPicker();
                            if (ok) {
                              _flash(
                                s.themeImportSuccess(
                                  controller.activeManifest?.name ?? '',
                                ),
                              );
                            }
                          },
                        ),
                        ExtActionChip(
                          label: s.exportFullTheme,
                          onTap: () => _exportTheme(
                            controller,
                            s,
                            scope: ThemeScope.full,
                          ),
                        ),
                        ExtActionChip(
                          label: s.exportUiTheme,
                          onTap: () =>
                              _exportTheme(controller, s, scope: ThemeScope.ui),
                        ),
                        ExtActionChip(
                          label: s.exportLyricsTheme,
                          onTap: () => _exportTheme(
                            controller,
                            s,
                            scope: ThemeScope.lyrics,
                          ),
                        ),
                        ExtActionChip(
                          label: s.resetAllAppearance,
                          danger: true,
                          onTap: () => controller.resetToDefault(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  static const List<(String, String)> _fullBuiltinPresets = [
    (BuiltinThemes.minimalGlassId, 'Minimal Glass'),
    (BuiltinThemes.warmPaperId, 'Warm Paper'),
    (BuiltinThemes.vinylNoirId, 'Vinyl Noir'),
    (BuiltinThemes.editorialSharpId, 'Editorial Sharp'),
  ];

  static const List<(String, String)> _lyricsBuiltinPresets = [
    (BuiltinThemes.lyricsVinylStageId, 'Vinyl Stage'),
    (BuiltinThemes.lyricsNeonImmersiveId, 'Neon Immersive'),
  ];

  Future<void> _exportTheme(
    ThemeController controller,
    ExtStrings s, {
    required ThemeScope scope,
  }) async {
    try {
      final out = await controller.exportCurrentTheme(
        name: s.exportThemeDefaultName,
        scope: scope,
      );
      if (out != null) {
        _flash(s.themeExportSuccess(out));
      }
    } catch (e) {
      _flash(s.themeExportFailed('$e'));
    }
  }

  Widget _buildFontGroup({
    required String title,
    required List<SystemFontPreset> presets,
    required String lang,
    required ExtStrings s,
    required bool forLyrics,
    required bool forCjk,
    required String? customPath,
    required String? customFamily,
    required ThemeController controller,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: tx(title, 15, w: w700, c: P.ink),
            ),
            ExtActionChip(
              label: s.pickFontFile,
              onTap: () async {
                final name = await controller.pickCustomFont(
                  forLyrics: forLyrics,
                  forCjk: forCjk,
                );
                if (name != null) {
                  _flash(s.fontLoadedToast(name));
                }
              },
            ),
            if (customFamily != null || customPath != null) ...[
              const SizedBox(width: 6),
              ExtActionChip(
                label: s.resetFont,
                danger: true,
                onTap: () => controller.setCustomFont(
                  forLyrics: forLyrics,
                  forCjk: forCjk,
                ),
              ),
            ],
          ],
        ),
        if (customPath != null) ...[
          const SizedBox(height: 4),
          tx(
            '${s.fontPresetCustom}: ${p.basename(customPath)}',
            12,
            w: w500,
            c: accent,
          ),
        ],
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in presets)
              ExtActionChip(
                label: preset.label(lang),
                active:
                    customPath == null &&
                    (customFamily ?? '') == (preset.family ?? ''),
                onTap: () => controller.setCustomFont(
                  forLyrics: forLyrics,
                  forCjk: forCjk,
                  family: preset.family,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _NoticeBanner extends StatelessWidget {
  const _NoticeBanner({required this.text, required this.tint});
  final String text;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: squircle(
        12,
        color: tint.withValues(alpha: 0.14),
        side: BorderSide(color: tint.withValues(alpha: 0.4)),
      ),
      child: tx(text, 12, w: w600, c: P.ink, lines: 3),
    );
  }
}
