// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:prism_ui/liquid_glass.dart' show LiquidGlassSiblings;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../l10n/l10n.dart';
import '../theme.dart';
import '../ui/icons.dart';
import '../ui/liquid_glass.dart';
import '../ui/menu.dart';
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

/// Appearance settings for desktop controls, colors, fonts and lyrics.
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

  Widget _stepper(
    String label,
    double value,
    RangeSpec spec,
    String text,
    ValueChanged<double> onChanged,
  ) => ExtRangeStepper(
    label: label,
    value: value,
    spec: spec,
    valueText: text,
    onChanged: onChanged,
  );

  Widget _chipRow<T>(
    String label,
    List<(T, String)> items,
    T active,
    ValueChanged<T> onSelect,
  ) => ExtSettingRow(
    label: label,
    trailing: Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final (value, text) in items)
          ExtActionChip(
            label: text,
            active: active == value,
            onTap: () => onSelect(value),
          ),
      ],
    ),
  );

  Widget _toggleRow(
    String label,
    bool value,
    ValueChanged<bool> onChanged, {
    String hint = '',
  }) => ExtSettingRow(
    label: label,
    hint: hint,
    trailing: Toggle(value: value, onChanged: onChanged),
  );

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
        final isDark = app.isDark;
        final bgPath = prefs.backgroundImagePath;
        final hasBg = bgPath != null && bgPath.isNotEmpty;
        final lyricsBgPath = prefs.lyricsBackgroundImagePath;
        final hasLyricsBg = lyricsBgPath != null && lyricsBgPath.isNotEmpty;
        final currentAlign = prefs.lyricsAlignOverride ?? ThemeLyricsAlign.left;
        final swatches = isDark ? swatchesDark : swatchesLight;
        final inactiveBlurDefault = Platform.isAndroid
            ? 3.5
            : activeTheme.inactiveLyricsBlur;
        final inactiveBlurVal =
            prefs.inactiveLyricsBlurOverride ?? inactiveBlurDefault;
        final glassOpacityVal =
            prefs.glassOpacityOverride ?? activeTheme.glassOpacity;
        final surfaceOpacityVal =
            prefs.surfaceOpacityOverride ?? activeTheme.surfaceOpacity;
        final borderWidthVal =
            prefs.borderWidthOverride ?? activeTheme.borderWidth;
        final coverRadiusVal =
            prefs.coverRadiusOverride ?? activeTheme.coverRadius;
        final radiusScaleVal =
            prefs.radiusScaleOverride ?? activeTheme.radiusScale;
        final fontScaleVal = prefs.fontScaleOverride ?? activeTheme.fontScale;
        final motionSpeedVal =
            prefs.motionSpeedOverride ?? activeTheme.motionSpeed;
        final lyricsFontVal =
            prefs.lyricsFontSizeOverride ?? activeTheme.lyricsFontSize;
        final lyricsHeightVal =
            prefs.lyricsLineHeightOverride ?? activeTheme.lyricsLineHeight;
        final save = controller.updatePrefs;

        Widget bgRow(
          String label,
          String? path,
          String hint,
          VoidCallback onPick,
          VoidCallback onClear,
        ) {
          final has = path != null && path.isNotEmpty;
          return ExtSettingRow(
            label: label,
            hint: has ? p.basename(path) : hint,
            trailing: Wrap(
              spacing: 8,
              children: [
                ExtActionChip(
                  label: s.pickBackgroundImage,
                  active: !has,
                  onTap: onPick,
                ),
                if (has)
                  ExtActionChip(
                    label: s.clearBackgroundImage,
                    danger: true,
                    onTap: onClear,
                  ),
              ],
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            tx(s.appearanceTitle, 22, w: w700, c: P.ink),
            const SizedBox(height: 6),
            tx(s.appearanceSubtitle, 13, w: w500, c: P.muted, lines: 3),
            if (_toast.isNotEmpty) ...[
              const SizedBox(height: 12),
              _NoticeBanner(text: _toast, tint: accent),
            ],
            const SizedBox(height: 22),

            ExtTwoColumnLayout(
              left: [
                ExtSectionCard(
                  title: s.cardBackgroundTitle,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      bgRow(
                        s.backgroundImageLabel,
                        hasBg ? bgPath : null,
                        s.backgroundImageHint,
                        controller.pickBackgroundImage,
                        () => controller.setBackgroundImage(null),
                      ),
                      const ExtDivider(),
                      _stepper(
                        s.backgroundBlurLabel,
                        activeTheme.backgroundBlur,
                        ExtConfig.backgroundBlur,
                        '${activeTheme.backgroundBlur.round()} px',
                        (v) => save(prefs.copyWith(backgroundBlur: v)),
                      ),
                      const ExtDivider(),
                      _stepper(
                        s.backgroundDimLabel,
                        activeTheme.backgroundDim,
                        ExtConfig.backgroundDim,
                        '${(activeTheme.backgroundDim * 100).round()}%',
                        (v) => save(prefs.copyWith(backgroundDim: v)),
                      ),
                      const ExtDivider(),
                      _stepper(
                        s.glassOpacityLabel,
                        glassOpacityVal,
                        ExtConfig.glassOpacity,
                        '${(glassOpacityVal * 100).round()}%',
                        (v) => save(prefs.copyWith(glassOpacityOverride: v)),
                      ),
                      const ExtDivider(),
                      _stepper(
                        s.surfaceOpacityLabel,
                        surfaceOpacityVal,
                        ExtConfig.surfaceOpacity,
                        '${(surfaceOpacityVal * 100).round()}%',
                        (v) => save(prefs.copyWith(surfaceOpacityOverride: v)),
                      ),
                      const ExtDivider(),
                      _stepper(
                        s.borderWidthLabel,
                        borderWidthVal,
                        ExtConfig.borderWidth,
                        '${borderWidthVal.toStringAsFixed(1)} px',
                        (v) => save(prefs.copyWith(borderWidthOverride: v)),
                      ),
                      const ExtDivider(),
                      _stepper(
                        s.coverRadiusLabel,
                        coverRadiusVal,
                        ExtConfig.coverRadius,
                        '${coverRadiusVal.round()} px',
                        (v) => save(prefs.copyWith(coverRadiusOverride: v)),
                      ),
                    ],
                  ),
                ),
                ThemeFontSettings(controller: controller, onNotice: _flash),
                ExtSectionCard(
                  title: s.cardShapeLayoutTitle,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _stepper(
                        s.radiusScaleLabel,
                        radiusScaleVal,
                        ExtConfig.radiusScale,
                        '${radiusScaleVal.toStringAsFixed(1)}×',
                        (v) => save(prefs.copyWith(radiusScaleOverride: v)),
                      ),
                      const ExtDivider(),
                      if (_isDesktop)
                        ExtSettingRow(
                          label: context.l10n.controlShape,
                          hint: context.l10n.controlShapeHint,
                          trailing: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final shape in ControlShape.values)
                                ExtActionChip(
                                  label: switch (shape) {
                                    ControlShape.capsule =>
                                      context.l10n.controlShapeCapsule,
                                    ControlShape.roundedRectangle =>
                                      context.l10n.controlShapeRoundedRectangle,
                                  },
                                  active: shape == prefs.controlShape,
                                  onTap: () =>
                                      save(prefs.copyWith(controlShape: shape)),
                                ),
                            ],
                          ),
                        )
                      else
                        _chipRow<ThemeMobileNavStyle>(
                          s.mobileNavStyleLabel,
                          [
                            (ThemeMobileNavStyle.docked, s.mobileNavDocked),
                            (ThemeMobileNavStyle.floating, s.mobileNavFloating),
                          ],
                          activeTheme.mobileNavStyle,
                          (v) =>
                              save(prefs.copyWith(mobileNavStyleOverride: v)),
                        ),
                    ],
                  ),
                ),
                ExtSectionCard(
                  title: s.cardTypographyMotionTitle,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _stepper(
                        s.fontScaleLabel,
                        fontScaleVal,
                        ExtConfig.fontScale,
                        '${(fontScaleVal * 100).round()}%',
                        (v) => save(prefs.copyWith(fontScaleOverride: v)),
                      ),
                      const ExtDivider(),
                      _stepper(
                        s.motionSpeedLabel,
                        motionSpeedVal,
                        ExtConfig.motionSpeed,
                        '${motionSpeedVal.toStringAsFixed(2)}×',
                        (v) => save(prefs.copyWith(motionSpeedOverride: v)),
                      ),
                    ],
                  ),
                ),
              ],
              right: [
                ExtSectionCard(
                  title: s.cardAccentTitle,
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
                                    app.swatch == i;
                                return Container(
                                  width: 34,
                                  height: 34,
                                  alignment: Alignment.center,
                                  decoration: buttonDecoration(
                                    context,
                                    11,
                                    side: BorderSide(
                                      width: 2,
                                      color: selected
                                          ? P.ink
                                          : const Color(0x00000000),
                                    ),
                                  ),
                                  child: Container(
                                    width: h ? 26 : 24,
                                    height: h ? 26 : 24,
                                    decoration: buttonDecoration(
                                      context,
                                      8,
                                      color: col,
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
                      LiquidGlassSiblings(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final preset in ExtConfig.accentPresets)
                              Tap(
                                onTap: () => controller.setCustomAccent(
                                  preset.argbFor(isDark),
                                ),
                                builder: (context, h, p) {
                                  final argb = preset.argbFor(isDark);
                                  final selected =
                                      prefs.userAccentColorValue == argb;
                                  final useGlass = GlassButton.enabledIn(
                                    context,
                                  );
                                  return PressScale(
                                    pressed: p,
                                    down: 0.95,
                                    child: GlassButton(
                                      enabled: useGlass,
                                      dark: P.dark,
                                      duration: fast,
                                      height: 30,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                      ),
                                      radius: 10,
                                      color: selected
                                          ? accent.withValues(alpha: 0.28)
                                          : (useGlass
                                                ? (P.dark
                                                      ? wa(h ? 0.16 : 0.10)
                                                      : ba(h ? 0.12 : 0.06))
                                                : (h ? P.hover : P.raised)),
                                      side: useGlass
                                          ? BorderSide.none
                                          : BorderSide(
                                              color: selected ? accent : P.line,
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
                                            w: selected ? w700 : w600,
                                            c: selected ? accent : P.ink,
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      const ExtDivider(),
                      _toggleRow(
                        s.dynamicPaletteLabel,
                        activeTheme.dynamicPaletteEnabled,
                        (v) => save(prefs.copyWith(dynamicPaletteOverride: v)),
                        hint: s.dynamicPaletteHint,
                      ),
                      const ExtDivider(),
                      if (Platform.isWindows ||
                          Platform.isMacOS ||
                          Platform.isAndroid) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: tx(
                                      context.l10n.liquidGlass,
                                      15,
                                      w: w600,
                                      c: P.ink,
                                    ),
                                  ),
                                  if (Platform.isMacOS)
                                    Toggle(
                                      value:
                                          prefs.effectiveGlassMode !=
                                          GlassMode.off,
                                      onChanged: (enabled) => save(
                                        prefs.copyWith(
                                          glassMode: enabled
                                              ? GlassMode.standard
                                              : GlassMode.off,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              if (prefs.reducedBlurMode)
                                tx(s.reducedBlurLabel, 12, c: P.muted),
                              if (!Platform.isMacOS) ...[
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
                                        active:
                                            mode == prefs.effectiveGlassMode,
                                        onTap: () => save(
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
                            ],
                          ),
                        ),
                        const ExtDivider(),
                      ],
                      _toggleRow(
                        s.reducedBlurLabel,
                        prefs.reducedBlurMode,
                        (v) => save(prefs.copyWith(reducedBlurMode: v)),
                        hint: s.reducedBlurHint,
                      ),
                    ],
                  ),
                ),
                ExtSectionCard(
                  title: s.cardLyricsTitle,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      bgRow(
                        s.lyricsBackgroundLabel,
                        hasLyricsBg ? lyricsBgPath : null,
                        s.lyricsBackgroundHint,
                        controller.pickLyricsBackgroundImage,
                        () => controller.setLyricsBackgroundImage(null),
                      ),
                      const ExtDivider(),
                      _chipRow<ThemeNowPlayingLayout>(
                        s.nowPlayingLayoutLabel,
                        [
                          (ThemeNowPlayingLayout.classic, s.npLayoutClassic),
                          (ThemeNowPlayingLayout.centered, s.npLayoutCentered),
                          (ThemeNowPlayingLayout.vinyl, s.npLayoutVinyl),
                          (
                            ThemeNowPlayingLayout.immersive,
                            s.npLayoutImmersive,
                          ),
                        ],
                        activeTheme.nowPlayingLayout,
                        (v) =>
                            save(prefs.copyWith(nowPlayingLayoutOverride: v)),
                      ),
                      const ExtDivider(),
                      _chipRow<ThemeScrubberStyle>(
                        s.scrubberStyleLabel,
                        [
                          (ThemeScrubberStyle.bar, s.scrubberBar),
                          (ThemeScrubberStyle.pill, s.scrubberPill),
                          (ThemeScrubberStyle.thin, s.scrubberThin),
                        ],
                        activeTheme.scrubberStyle,
                        (v) => save(prefs.copyWith(scrubberStyleOverride: v)),
                      ),
                      const ExtDivider(),
                      _chipRow<ThemeLyricHighlight>(
                        s.lyricHighlightLabel,
                        [
                          (
                            ThemeLyricHighlight.standard,
                            s.lyricHighlightStandard,
                          ),
                          (ThemeLyricHighlight.glow, s.lyricHighlightGlow),
                          (ThemeLyricHighlight.accent, s.lyricHighlightAccent),
                        ],
                        activeTheme.lyricHighlightStyle,
                        (v) => save(prefs.copyWith(lyricHighlightOverride: v)),
                      ),
                      const ExtDivider(),
                      _chipRow<ThemeLyricsAlign>(
                        s.lyricsAlignLabel,
                        [
                          (ThemeLyricsAlign.left, s.lyricsAlignLeft),
                          (ThemeLyricsAlign.center, s.lyricsAlignCenter),
                          (ThemeLyricsAlign.right, s.lyricsAlignRight),
                        ],
                        currentAlign,
                        (v) => save(prefs.copyWith(lyricsAlignOverride: v)),
                      ),
                      const ExtDivider(),
                      _stepper(
                        s.lyricsFontSizeLabel,
                        lyricsFontVal,
                        ExtConfig.lyricsFontSize,
                        '${lyricsFontVal.round()} pt',
                        (v) => save(prefs.copyWith(lyricsFontSizeOverride: v)),
                      ),
                      const ExtDivider(),
                      _stepper(
                        s.lyricsLineHeightLabel,
                        lyricsHeightVal,
                        ExtConfig.lyricsLineHeight,
                        lyricsHeightVal.toStringAsFixed(2),
                        (v) =>
                            save(prefs.copyWith(lyricsLineHeightOverride: v)),
                      ),
                      const ExtDivider(),
                      _stepper(
                        s.inactiveLyricsBlurLabel,
                        inactiveBlurVal,
                        ExtConfig.inactiveLyricsBlur,
                        '${inactiveBlurVal.toStringAsFixed(1)} px',
                        (v) =>
                            save(prefs.copyWith(inactiveLyricsBlurOverride: v)),
                      ),
                      const ExtDivider(),
                      _toggleRow(
                        s.compactTrackListLabel,
                        activeTheme.compactTrackList,
                        (v) =>
                            save(prefs.copyWith(compactTrackListOverride: v)),
                      ),
                      if (_isDesktop) ...[
                        const ExtDivider(),
                        _toggleRow(
                          s.showSidebarLabel,
                          activeTheme.showSidebar,
                          (v) => save(prefs.copyWith(showSidebarOverride: v)),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// Each font slot builds its preset list only when the row is opened.
class ThemeFontSettings extends StatelessWidget {
  const ThemeFontSettings({
    super.key,
    required this.controller,
    required this.onNotice,
  });

  final ThemeController controller;
  final ValueChanged<String> onNotice;

  @override
  Widget build(BuildContext context) {
    final lang = context.l10n.localeName;
    final s = ExtStrings.of(lang);
    final prefs = controller.prefs;

    Widget row(
      String title,
      String? family,
      String? path, {
      bool lyrics = false,
      bool cjk = false,
    }) {
      final presets = cjk ? ExtConfig.cjkSystemFonts : ExtConfig.systemFonts;
      final hasFile = path != null && path.isNotEmpty;
      final current = hasFile
          ? null
          : presets
                .where((f) => (f.family ?? '') == (family ?? ''))
                .firstOrNull;
      final display = hasFile
          ? controller.customFontName(path) ?? s.fontPresetCustom
          : current?.label(lang) ?? family ?? presets.first.label(lang);
      return Builder(
        builder: (ctx) => Tap(
          onTap: () {
            final desktop =
                (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
            final box = ctx.findRenderObject()! as RenderBox;
            showMenu(
              ctx,
              box.localToGlobal(Offset(box.size.width, 0)),
              MenuSpec(
                title: hasFile
                    ? (display == s.fontPresetCustom
                          ? title
                          : s.fontPresetCustom)
                    : null,
                subtitle: display,
                groups: [
                  [
                    MenuItem(
                      'folder',
                      s.pickFontFile,
                      onTap: () async {
                        final name = await controller.pickCustomFont(
                          forLyrics: lyrics,
                          forCjk: cjk,
                        );
                        if (name != null) onNotice(s.fontLoadedToast(name));
                      },
                    ),
                  ],
                  [
                    for (final preset in presets)
                      if (desktop || !preset.desktopOnly)
                        MenuItem(
                          '',
                          preset.family == null && current != preset
                              ? s.resetFont
                              : preset.label(lang),
                          checked: current == preset,
                          onTap: () {
                            if (current == preset) return;
                            controller.setCustomFont(
                              forLyrics: lyrics,
                              forCjk: cjk,
                              family: preset.family,
                            );
                          },
                        ),
                  ],
                ],
              ),
            );
          },
          builder: (_, hover, pressed) => Container(
            constraints: const BoxConstraints(minHeight: 54),
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  flex: 3,
                  child: tx(title, 15, w: w700, c: P.ink, lines: 2),
                ),
                const SizedBox(width: 8),
                Flexible(
                  flex: 2,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: buttonDecoration(
                      context,
                      10,
                      color: hover || pressed ? P.raised : null,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: tx(
                            display,
                            14,
                            c: hover || pressed ? P.ink : P.muted,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Ico('chevron-down', size: 16, color: P.muted),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return ExtSectionCard(
      title: s.cardFontsTitle,
      child: Column(
        children: [
          row(s.uiFontLabel, prefs.customUiFontFamily, prefs.customUiFontPath),
          const ExtDivider(),
          row(
            s.uiCjkFontLabel,
            prefs.customUiCjkFontFamily,
            prefs.customUiCjkFontPath,
            cjk: true,
          ),
          const ExtDivider(),
          row(
            s.lyricsFontLabel,
            prefs.customLyricsFontFamily,
            prefs.customLyricsFontPath,
            lyrics: true,
          ),
          const ExtDivider(),
          row(
            s.lyricsCjkFontLabel,
            prefs.customLyricsCjkFontFamily,
            prefs.customLyricsCjkFontPath,
            lyrics: true,
            cjk: true,
          ),
        ],
      ),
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
