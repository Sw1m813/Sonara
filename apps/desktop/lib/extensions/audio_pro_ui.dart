// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:prism_ui/liquid_glass.dart' show LiquidGlassSiblings;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../l10n/l10n.dart';
import '../state.dart';
import '../theme.dart';
import '../ui/dialog.dart';
import '../ui/icons.dart';
import '../ui/menu.dart';
import '../ui/misc.dart' show showToast;
import '../ui/liquid_glass.dart';
import '../ui/toggle.dart';
import '../ui/tap.dart';
import 'desktop_lyrics_controller.dart';
import 'ext_settings_widgets.dart';

ExtStrings _extStrings() => ExtStrings.of(currentLocale.languageCode);

/// Toggle button styled consistently with Sonara's widgets-only extension layer.
class _ProSwitch extends StatelessWidget {
  const _ProSwitch({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    if (GlassSurface.enabled(context)) {
      return Toggle(value: value, onChanged: onChanged, compact: true);
    }
    return Tap(
      onTap: () => onChanged(!value),
      builder: (_, _, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: 44,
        height: 24,
        padding: const EdgeInsets.all(2),
        decoration: buttonDecoration(
          context,
          8,
          color: value ? accent : P.raised,
          side: value || P.dark ? null : BorderSide(color: P.line),
        ),
        alignment: value ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          width: 20,
          height: 20,
          decoration: buttonDecoration(
            context,
            6,
            color: white,
            shadows: P.dark
                ? null
                : [
                    BoxShadow(
                      color: const Color(0x28000000),
                      blurRadius: 3,
                      offset: const Offset(0, 1),
                    ),
                  ],
          ),
        ),
      ),
    );
  }
}

/// Color accent for a [SignalPathQuality] tier.
Color _qualityColor(SignalPathQuality q) => switch (q) {
  SignalPathQuality.bitPerfect => const Color(0xFF4F8CFF),
  SignalPathQuality.lossless => const Color(0xFF34C759),
  SignalPathQuality.enhanced => const Color(0xFFFFB020),
  SignalPathQuality.standard => P.muted,
};

String _qualityLabel(ExtStrings s, SignalPathQuality q) => switch (q) {
  SignalPathQuality.bitPerfect => s.signalPathBitPerfectBadge,
  SignalPathQuality.lossless => s.signalPathLosslessBadge,
  SignalPathQuality.enhanced => s.signalPathEnhancedBadge,
  SignalPathQuality.standard => s.signalPathStandardBadge,
};

String _stageLabel(ExtStrings s, SignalPathStageKind k) => switch (k) {
  SignalPathStageKind.source => s.signalPathStageSource,
  SignalPathStageKind.decode => s.signalPathStageDecode,
  SignalPathStageKind.dsp => s.signalPathStageDsp,
  SignalPathStageKind.resample => s.signalPathStageResample,
  SignalPathStageKind.output => s.signalPathStageOutput,
};

/// Settings section covering output device switching, exclusive mode,
/// Bit-Perfect bypass, volume protection ceiling, and live Signal Path.
class ProAudioSettingsSection extends StatelessWidget {
  const ProAudioSettingsSection({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final s = _extStrings();
    final pro = app.audioPro;
    return ListenableBuilder(
      listenable: pro,
      builder: (_, _) {
        final fallback = pro.exclusiveFallbackNotice != null;
        return ExtSectionCard(
          title: s.proAudioSectionTitle,
          trailing: ExtActionChip(
            label: s.signalPathTitle,
            onTap: () => showSignalPathDialog(context, app),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (pro.supportsDevicePicker) ...[
                ExtSettingRow(
                  label: s.audioOutputDeviceLabel,
                  hint: s.audioDeviceProfileHint,
                  trailing: ExtActionChip(
                    label: s.audioRefreshDevices,
                    onTap: pro.refreshDevices,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final dev in pro.devices)
                        ExtActionChip(
                          label: dev.id == 'auto'
                              ? s.audioSystemDefaultDevice
                              : dev.description,
                          active: dev.id == pro.selectedDeviceId,
                          onTap: () => pro.selectDevice(dev.id),
                        ),
                    ],
                  ),
                ),
                const ExtDivider(),
              ],
              if (pro.supportsExclusiveMode) ...[
                ExtSettingRow(
                  label: s.audioExclusiveModeLabel,
                  hint: s.audioExclusiveModeHint,
                  trailing: _ProSwitch(
                    value: pro.exclusiveEnabled,
                    onChanged: (v) => pro.setExclusiveMode(v),
                  ),
                ),
                if (fallback)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: squircle(
                        10,
                        color: const Color(0x22FFB020),
                        side: const BorderSide(color: Color(0x55FFB020)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: tx(
                              s.audioExclusiveFallbackNotice,
                              12,
                              w: w600,
                              c: P.ink,
                              lines: 2,
                            ),
                          ),
                          const SizedBox(width: 8),
                          ExtActionChip(
                            label: s.actionClose,
                            onTap: pro.clearExclusiveFallbackNotice,
                          ),
                        ],
                      ),
                    ),
                  ),
                const ExtDivider(),
              ],
              ExtSettingRow(
                label: s.audioBitPerfectLabel,
                hint: s.audioBitPerfectHint,
                trailing: _ProSwitch(
                  value: pro.bitPerfectEnabled,
                  onChanged: (v) => pro.setBitPerfect(v),
                ),
              ),
              const ExtDivider(),
              ExtRangeStepper(
                label: s.audioVolumeCeilingLabel,
                value: pro.volumeCeiling,
                spec: const RangeSpec(
                  min: 0.1,
                  max: 1.0,
                  step: 0.05,
                  defaultValue: 1.0,
                ),
                valueText: '${(pro.volumeCeiling * 100).round()}%',
                onChanged: (v) => pro.setVolumeCeiling(v),
              ),
              const ExtDivider(),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: SignalPathCompactCard(app: app),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Compact inline Signal Path display showing Source → Decode → DSP → Resample → Output.
class SignalPathCompactCard extends StatelessWidget {
  const SignalPathCompactCard({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final s = _extStrings();
    final info = app.audioPro.signalPath;
    final stages = info.buildStages();
    final overallColor = _qualityColor(info.overallQuality);
    return ExtGlassPanel(
      width: double.infinity,
      radius: 14,
      padding: const EdgeInsets.all(14),
      fallbackColor: P.raised,
      fallbackSide: BorderSide(color: P.line),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: squircle(4, color: overallColor),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: tx(
                  _qualityLabel(s, info.overallQuality),
                  13,
                  w: w700,
                  c: P.ink,
                ),
              ),
              if (info.formatBadge.isNotEmpty)
                tx(info.formatBadge, 11, w: w600, c: P.muted, tnum: true),
              const SizedBox(width: 8),
              ExtActionChip(
                label: s.actionRefresh,
                onTap: app.audioPro.refreshSignalPath,
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < stages.length; i++) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsets.only(left: 3, top: 2, bottom: 2),
                child: Container(width: 2, height: 10, color: P.line),
              ),
            Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: squircle(
                    4,
                    color: _qualityColor(stages[i].quality),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 78,
                  child: tx(
                    _stageLabel(s, stages[i].kind),
                    12,
                    w: w600,
                    c: P.muted,
                  ),
                ),
                Expanded(
                  child: tx(stages[i].detail, 12, w: w600, c: P.ink, lines: 1),
                ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          tx(
            '${s.signalPathActiveDevice}: ${info.deviceId} · ${s.signalPathVolume}: ${info.volumePercent}%',
            11,
            w: w500,
            c: P.muted,
            lines: 1,
          ),
        ],
      ),
    );
  }
}

/// Compact system window card (Mini-Player toggle) for the General settings tab.
class DesktopSystemWindowSection extends StatelessWidget {
  const DesktopSystemWindowSection({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final s = _extStrings();
    return ListenableBuilder(
      listenable: app,
      builder: (_, _) => ExtSectionCard(
        title: s.settingsSystemSection,
        child: ExtSettingRow(
          label: s.miniPlayerTitle,
          trailing: ExtActionChip(
            label: app.miniMode ? s.miniPlayerExit : s.miniPlayerEnter,
            active: app.miniMode,
            onTap: () => app.toggleMiniMode(),
          ),
        ),
      ),
    );
  }
}

/// Choose a single face for the detached lyric window. The normal lyrics
/// view and the rest of the application keep their own font preferences.
class _OverlayFontRow extends StatelessWidget {
  const _OverlayFontRow({required this.app});

  final AppState app;

  Future<void> _pickFile(ExtStrings strings) async {
    try {
      final path = await app.themeEngine.chooseFontFile();
      if (path == null) return;
      if (await app.desktopLyrics.setOverlayFont(filePath: path)) return;
    } catch (_) {
      // Keep the current font if the picker or the file is unavailable.
    }
    showToast(strings.fontLoadFailed);
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.l10n.localeName;
    final s = ExtStrings.of(lang);
    final lyrics = app.desktopLyrics;
    final selected = lyrics.overlayFontFamily;
    final label =
        ExtConfig.systemFonts
            .where((font) => selected != null && font.family == selected)
            .firstOrNull
            ?.label(lang) ??
        lyrics.overlayFontName ??
        s.desktopLyricsFollowTheme;
    return Tap(
      key: const Key('desktop-lyrics-font'),
      onTap: () async {
        final results = await Future.wait([
          lyrics.availableOverlayFonts(),
          lyrics.installedOverlayFonts(),
        ]);
        if (!context.mounted) return;
        final fonts = results[0] as List<SystemFontPreset>;
        final installed = results[1] as List<String>;
        final cjk = {for (final f in ExtConfig.cjkSystemFonts) f.family};
        final groups = [
          fonts.where((font) => cjk.contains(font.family)),
          fonts.where((font) => !cjk.contains(font.family)),
        ];
        Future<void> select(String? family) async {
          if (!await lyrics.setOverlayFont(family: family)) {
            showToast(s.fontLoadFailed);
          }
        }

        final box = context.findRenderObject()! as RenderBox;
        showMenu(
          context,
          box.localToGlobal(Offset(box.size.width, 0)),
          MenuSpec(
            groups: [
              [
                MenuItem(
                  '',
                  s.desktopLyricsFollowTheme,
                  checked: selected == null,
                  onTap: () => select(null),
                ),
                MenuItem('folder', s.pickFontFile, onTap: () => _pickFile(s)),
                if (installed.isNotEmpty)
                  MenuItem(
                    '',
                    s.desktopLyricsAllSystemFonts,
                    sub: [
                      for (final family in installed)
                        MenuItem(
                          '',
                          family,
                          checked: selected == family,
                          onTap: () => select(family),
                        ),
                    ],
                  ),
              ],
              for (final group in groups)
                if (group.isNotEmpty)
                  [
                    for (final font in group)
                      MenuItem(
                        '',
                        font.label(lang),
                        checked: selected == font.family,
                        onTap: () => select(font.family),
                      ),
                  ],
            ],
          ),
        );
      },
      builder: (_, hover, pressed) => ExtSettingRow(
        label: s.cardFontsTitle,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: tx(label, 14, c: hover || pressed ? P.ink : P.muted),
            ),
            const SizedBox(width: 6),
            Ico('chevron-down', size: 16, color: P.muted),
          ],
        ),
      ),
    );
  }
}

/// Full fine-grained settings section for the desktop lyrics overlay on Windows and macOS.
class DesktopLyricsSettingsSection extends StatelessWidget {
  const DesktopLyricsSettingsSection({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final lyrics = app.desktopLyrics;
    return ListenableBuilder(
      listenable: lyrics,
      builder: (_, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DesktopLyricsMainCard(app: app),
          if (lyrics.supported) ...[
            const SizedBox(height: 20),
            DesktopLyricsElementsCard(app: app),
            const SizedBox(height: 20),
            DesktopLyricsTypographyCard(app: app),
            if (lyrics.supportsTrackBanner) ...[
              const SizedBox(height: 20),
              TrackBannerSettingsCard(app: app),
            ],
          ],
        ],
      ),
    );
  }
}

/// Core desktop lyrics overlay settings (visibility, lock, style, alignment,
/// opacity, scale, width).
class DesktopLyricsMainCard extends StatelessWidget {
  const DesktopLyricsMainCard({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final s = _extStrings();
    final lyrics = app.desktopLyrics;
    return ListenableBuilder(
      listenable: lyrics,
      builder: (_, _) => ExtSectionCard(
        title: s.desktopLyricsTitle,
        trailing: lyrics.supported
            ? ExtActionChip(
                label: s.desktopLyricsResetTheme,
                onTap: () => lyrics.resetThemeOverrides(),
              )
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (lyrics.supported) ...[
              ExtSettingRow(
                label: s.desktopLyricsShow,
                trailing: _ProSwitch(
                  value: lyrics.visible,
                  onChanged: (v) => lyrics.setVisible(v),
                ),
              ),
              const ExtDivider(),
              ExtSettingRow(
                label: s.desktopLyricsHideOnPause,
                trailing: _ProSwitch(
                  value: lyrics.hideOnPause,
                  onChanged: (v) => lyrics.setHideOnPause(v),
                ),
              ),
              const ExtDivider(),
              ExtSettingRow(
                label: s.desktopLyricsLock,
                trailing: _ProSwitch(
                  value: lyrics.locked,
                  onChanged: (v) => lyrics.setLocked(v),
                ),
              ),
              const ExtDivider(),
              ExtSettingRow(
                label: s.desktopLyricsStyle,
                trailing: LiquidGlassSiblings(
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ExtActionChip(
                        label: s.desktopLyricsStyleCard,
                        active:
                            lyrics.effectiveStyle ==
                            ThemeDesktopLyricsStyle.card,
                        onTap: () =>
                            lyrics.setStyle(ThemeDesktopLyricsStyle.card),
                      ),
                      ExtActionChip(
                        label: s.desktopLyricsStyleClassic,
                        active:
                            lyrics.effectiveStyle ==
                            ThemeDesktopLyricsStyle.classic,
                        onTap: () =>
                            lyrics.setStyle(ThemeDesktopLyricsStyle.classic),
                      ),
                    ],
                  ),
                ),
              ),
              if (lyrics.effectiveStyle == ThemeDesktopLyricsStyle.classic) ...[
                const ExtDivider(),
                ExtSettingRow(
                  label: s.desktopLyricsTextAlign,
                  trailing: LiquidGlassSiblings(
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        ExtActionChip(
                          label: s.desktopLyricsAlignLeft,
                          active: lyrics.textAlign == 'left',
                          onTap: () => lyrics.setTextAlign('left'),
                        ),
                        ExtActionChip(
                          label: s.desktopLyricsAlignCenter,
                          active: lyrics.textAlign == 'center',
                          onTap: () => lyrics.setTextAlign('center'),
                        ),
                        ExtActionChip(
                          label: s.desktopLyricsAlignRight,
                          active: lyrics.textAlign == 'right',
                          onTap: () => lyrics.setTextAlign('right'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const ExtDivider(),
              ExtRangeStepper(
                label: s.desktopLyricsOpacity,
                value: lyrics.effectiveOpacity * 100,
                spec: const RangeSpec(
                  min: 0,
                  max: 100,
                  step: 5,
                  defaultValue: 88,
                ),
                valueText: '${(lyrics.effectiveOpacity * 100).round()}%',
                onChanged: (v) => lyrics.setOpacity(v / 100.0),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LiquidGlassSiblings(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final pct in const [0, 35, 70, 90, 100])
                            ExtActionChip(
                              label: '$pct%',
                              active:
                                  (lyrics.effectiveOpacity * 100).round() ==
                                  pct,
                              onTap: () => lyrics.setOpacity(pct / 100.0),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    tx(
                      s.desktopLyricsTransparentHint,
                      11,
                      w: w500,
                      c: P.faint,
                      lines: 2,
                    ),
                  ],
                ),
              ),
              const ExtDivider(),
              if (lyrics.supportsResize) ...[
                ExtRangeStepper(
                  label: context.l10n.desktopLyricsScale,
                  value: (lyrics.windowScale * 100).roundToDouble(),
                  spec: const RangeSpec(
                    min: 75,
                    max: 175,
                    step: 5,
                    defaultValue: 100,
                  ),
                  valueText: '${(lyrics.windowScale * 100).round()}%',
                  onChanged: (v) => lyrics.setWindowScale(v / 100),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: tx(
                    context.l10n.desktopLyricsScaleHint,
                    11,
                    w: w500,
                    c: P.faint,
                    lines: null,
                  ),
                ),
                const ExtDivider(),
              ],
              ExtSettingRow(
                label: s.desktopLyricsWidth,
                trailing: LiquidGlassSiblings(
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ExtActionChip(
                        label: s.desktopLyricsWidthCompact,
                        active: lyrics.widthScale < 0.9,
                        onTap: () => lyrics.setWidthScale(0.85),
                      ),
                      ExtActionChip(
                        label: s.desktopLyricsWidthStandard,
                        active:
                            lyrics.widthScale >= 0.9 &&
                            lyrics.widthScale <= 1.1,
                        onTap: () => lyrics.setWidthScale(1.0),
                      ),
                      ExtActionChip(
                        label: s.desktopLyricsWidthWide,
                        active: lyrics.widthScale > 1.1,
                        onTap: () => lyrics.setWidthScale(1.25),
                      ),
                    ],
                  ),
                ),
              ),
            ] else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: tx(
                  s.desktopLyricsSupportedPlatforms,
                  12,
                  w: w500,
                  c: P.muted,
                  lines: 2,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Toggleable card elements for desktop lyrics (cover, progress bar, translation).
class DesktopLyricsElementsCard extends StatelessWidget {
  const DesktopLyricsElementsCard({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final s = _extStrings();
    final lyrics = app.desktopLyrics;
    return ListenableBuilder(
      listenable: lyrics,
      builder: (_, _) => ExtSectionCard(
        title: s.desktopLyricsElementsSection,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExtSettingRow(
              label: s.desktopLyricsShowCover,
              trailing: _ProSwitch(
                value: lyrics.showCover,
                onChanged: (v) => lyrics.setShowCover(v),
              ),
            ),
            const ExtDivider(),
            ExtSettingRow(
              label: s.desktopLyricsShowProgress,
              trailing: _ProSwitch(
                value: lyrics.showProgress,
                onChanged: (v) => lyrics.setShowProgress(v),
              ),
            ),
            const ExtDivider(),
            ExtSettingRow(
              label: s.desktopLyricsTranslationLabel,
              trailing: _ProSwitch(
                value: lyrics.showTranslation,
                onChanged: (v) => lyrics.setShowTranslation(v),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Font, stroke, glow, and color overrides for desktop lyrics.
class DesktopLyricsTypographyCard extends StatelessWidget {
  const DesktopLyricsTypographyCard({super.key, required this.app});

  final AppState app;

  static const _activeSwatches = <int>[
    0xFFD6B0FA,
    0xFF4F8CFF,
    0xFF34C759,
    0xFFFF9F0A,
    0xFFFF453A,
    0xFFFFFFFF,
  ];
  static const _inactiveSwatches = <int>[
    0x99F7F7F8,
    0x99A1A1AA,
    0xB3D4D4D8,
    0x80000000,
    0xAAFFFFFF,
  ];
  static const _bgSwatches = <int>[
    0xFF18181B,
    0xFF0F172A,
    0xFF1E1B2E,
    0xFF0A0A0A,
    0xFFF4F1EA,
    0xFFFFFFFF,
  ];

  @override
  Widget build(BuildContext context) {
    final s = _extStrings();
    final lyrics = app.desktopLyrics;
    return ListenableBuilder(
      listenable: lyrics,
      builder: (_, _) => ExtSectionCard(
        title: s.desktopLyricsTypographySection,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (lyrics.supportsFontOverride) ...[
              _OverlayFontRow(app: app),
              const ExtDivider(),
            ],
            ExtRangeStepper(
              label: s.desktopLyricsFontSizeLabel,
              value: lyrics.fontSize,
              spec: const RangeSpec(
                min: 16,
                max: 56,
                step: 2,
                defaultValue: 28,
              ),
              valueText: '${lyrics.fontSize.round()}px',
              onChanged: (v) => lyrics.setFontSize(v),
            ),
            const ExtDivider(),
            ExtSettingRow(
              label: s.desktopLyricsBoldFont,
              trailing: _ProSwitch(
                value: lyrics.boldFont,
                onChanged: (v) => lyrics.setBoldFont(v),
              ),
            ),
            const ExtDivider(),
            ExtSettingRow(
              label: s.desktopLyricsTextStroke,
              trailing: _ProSwitch(
                value: lyrics.textStroke,
                onChanged: (v) => lyrics.setTextStroke(v),
              ),
            ),
            const ExtDivider(),
            ExtSettingRow(
              label: s.desktopLyricsColorMode,
              trailing: LiquidGlassSiblings(
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ExtActionChip(
                      label: s.desktopLyricsFollowTheme,
                      active: !lyrics.customColorsEnabled,
                      onTap: () => lyrics.setCustomColorsEnabled(false),
                    ),
                    ExtActionChip(
                      label: s.desktopLyricsCustomColors,
                      active: lyrics.customColorsEnabled,
                      onTap: () => lyrics.setCustomColorsEnabled(true),
                    ),
                  ],
                ),
              ),
            ),
            if (lyrics.customColorsEnabled) ...[
              const ExtDivider(),
              _ColorSwatchRow(
                label: s.desktopLyricsActiveColor,
                colors: _activeSwatches,
                selected: lyrics.customActiveColor,
                onSelect: (c) => lyrics.setCustomActiveColor(c),
              ),
              const ExtDivider(),
              _ColorSwatchRow(
                label: s.desktopLyricsInactiveColor,
                colors: _inactiveSwatches,
                selected: lyrics.customInactiveColor,
                onSelect: (c) => lyrics.setCustomInactiveColor(c),
              ),
              const ExtDivider(),
              _ColorSwatchRow(
                label: s.desktopLyricsBgColor,
                colors: _bgSwatches,
                selected: lyrics.customBgColor,
                onSelect: (c) => lyrics.setCustomBgColor(c),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Appearance and timing of the Windows track change banner.
class TrackBannerSettingsCard extends StatelessWidget {
  const TrackBannerSettingsCard({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final s = _extStrings();
    final lyrics = app.desktopLyrics;
    final locale = currentLocale.toLanguageTag();
    final pixels = NumberFormat("0'px'", locale);
    final percent = NumberFormat.percentPattern(locale);
    return ListenableBuilder(
      listenable: lyrics,
      builder: (_, _) => ExtSectionCard(
        title: s.trackBannerSection,
        trailing: ExtActionChip(
          label: s.trackBannerPreview,
          onTap: () => lyrics.previewTrackBanner(),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExtSettingRow(
              label: s.trackBannerEnable,
              hint: s.trackBannerHint,
              trailing: _ProSwitch(
                value: lyrics.trackBannerEnabled,
                onChanged: (v) => lyrics.setTrackBannerEnabled(v),
              ),
            ),
            const ExtDivider(),
            ExtSettingRow(
              label: s.trackBannerLockPosition,
              hint: s.trackBannerPositionHint,
              trailing: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 6,
                children: [
                  ExtActionChip(
                    label: s.trackBannerResetPosition,
                    onTap: lyrics.resetTrackBannerPosition,
                  ),
                  _ProSwitch(
                    value: lyrics.trackBannerPositionLocked,
                    onChanged: lyrics.setTrackBannerPositionLocked,
                  ),
                ],
              ),
            ),
            const ExtDivider(),
            ExtSettingRow(
              label: s.trackBannerAnimation,
              trailing: LiquidGlassSiblings(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final animation in TrackBannerAnimation.values)
                      ExtActionChip(
                        label: switch (animation) {
                          TrackBannerAnimation.pop => s.trackBannerPop,
                          TrackBannerAnimation.fade => s.trackBannerFade,
                        },
                        active: lyrics.trackBannerAnimation == animation,
                        onTap: () =>
                            lyrics.setTrackBannerMotion(animation: animation),
                      ),
                  ],
                ),
              ),
            ),
            if (lyrics.trackBannerAnimation == TrackBannerAnimation.pop) ...[
              const ExtDivider(),
              ExtSettingRow(
                label: s.trackBannerDirection,
                trailing: LiquidGlassSiblings(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final direction in TrackBannerDirection.values)
                        ExtActionChip(
                          label: switch (direction) {
                            TrackBannerDirection.top => s.trackBannerFromTop,
                            TrackBannerDirection.bottom =>
                              s.trackBannerFromBottom,
                            TrackBannerDirection.left => s.trackBannerFromLeft,
                            TrackBannerDirection.right =>
                              s.trackBannerFromRight,
                          },
                          active: lyrics.trackBannerDirection == direction,
                          onTap: () =>
                              lyrics.setTrackBannerMotion(direction: direction),
                        ),
                    ],
                  ),
                ),
              ),
            ],
            const ExtDivider(),
            ExtSettingRow(
              label: s.trackBannerAlwaysShow,
              trailing: _ProSwitch(
                value: lyrics.trackBannerAlwaysShow,
                onChanged: (v) => lyrics.setTrackBannerAlwaysShow(v),
              ),
            ),
            if (!lyrics.trackBannerAlwaysShow) ...[
              const ExtDivider(),
              ExtRangeStepper(
                label: s.trackBannerDuration,
                value: lyrics.trackBannerDurationSec,
                spec: const RangeSpec(
                  min: 1.5,
                  max: 15.0,
                  step: 0.5,
                  defaultValue: 4.5,
                ),
                valueText:
                    '${lyrics.trackBannerDurationSec.toStringAsFixed(1)}s',
                onChanged: (v) => lyrics.setTrackBannerDurationSec(v),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: LiquidGlassSiblings(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final sec in const [3.0, 4.5, 6.0, 10.0])
                        ExtActionChip(
                          label: sec == sec.roundToDouble()
                              ? '${sec.round()}s'
                              : '${sec.toStringAsFixed(1)}s',
                          active:
                              (lyrics.trackBannerDurationSec - sec).abs() <
                              0.05,
                          onTap: () => lyrics.setTrackBannerDurationSec(sec),
                        ),
                    ],
                  ),
                ),
              ),
            ],
            const ExtDivider(),
            ExtSettingRow(
              label: s.trackBannerShowTitle,
              trailing: _ProSwitch(
                value: lyrics.trackBannerShowTitle,
                onChanged: (v) => lyrics.setTrackBannerShowTitle(v),
              ),
            ),
            const ExtDivider(),
            ExtSettingRow(
              label: s.trackBannerShowArtist,
              trailing: _ProSwitch(
                value: lyrics.trackBannerShowArtist,
                onChanged: (v) => lyrics.setTrackBannerShowArtist(v),
              ),
            ),
            const ExtDivider(),
            ExtSettingRow(
              label: s.trackBannerAppearance,
              trailing: ExtActionChip(
                label: s.actionReset,
                onTap: lyrics.resetTrackBannerAppearance,
              ),
            ),
            ExtSliderRow(
              label: s.coverRadiusLabel,
              value: lyrics.trackBannerCoverRadius,
              min: 0,
              max: 47,
              valueText: pixels.format(lyrics.trackBannerCoverRadius),
              onChanged: (v) => lyrics.setTrackBannerAppearance(
                coverRadius: v.roundToDouble(),
              ),
            ),
            if (lyrics.trackBannerShowTitle ||
                lyrics.trackBannerShowArtist) ...[
              const ExtDivider(),
              ExtSliderRow(
                label: s.trackBannerPanelRadius,
                value: lyrics.trackBannerPanelRadius,
                min: 0,
                max: 42,
                valueText: pixels.format(lyrics.trackBannerPanelRadius),
                onChanged: (v) => lyrics.setTrackBannerAppearance(
                  panelRadius: v.roundToDouble(),
                ),
              ),
              const ExtDivider(),
              ExtSliderRow(
                label: s.trackBannerPanelOpacity,
                value: lyrics.trackBannerPanelOpacity * 100,
                min: 0,
                max: 100,
                valueText: percent.format(lyrics.trackBannerPanelOpacity),
                onChanged: (v) => lyrics.setTrackBannerAppearance(
                  panelOpacity: v.round() / 100,
                ),
              ),
              const ExtDivider(),
              ExtSliderRow(
                label: s.trackBannerShadowOpacity,
                value: lyrics.trackBannerShadowOpacity * 100,
                min: 0,
                max: 100,
                valueText: percent.format(lyrics.trackBannerShadowOpacity),
                onChanged: (v) => lyrics.setTrackBannerAppearance(
                  shadowOpacity: v.round() / 100,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ColorSwatchRow extends StatelessWidget {
  const _ColorSwatchRow({
    required this.label,
    required this.colors,
    required this.selected,
    required this.onSelect,
  });

  final String label;
  final List<int> colors;
  final int? selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          tx(label, 13, w: w600, c: P.ink),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final argb in colors)
                Tap(
                  onTap: () => onSelect(argb),
                  builder: (_, h, _) {
                    final isSel = selected == argb;
                    return AnimatedContainer(
                      duration: fast,
                      width: 24,
                      height: 24,
                      alignment: Alignment.center,
                      decoration: buttonDecoration(
                        context,
                        8,
                        side: BorderSide(
                          color: isSel ? P.ink : (h ? P.muted : P.line),
                          width: isSel ? 2 : 1,
                        ),
                      ),
                      child: Container(
                        width: 16,
                        height: 16,
                        decoration: buttonDecoration(
                          context,
                          5,
                          color: Color(argb),
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Modal displaying the live Signal Path chain over any page.
Future<void> showSignalPathDialog(BuildContext context, AppState app) async {
  await app.audioPro.refreshSignalPath();
  if (!context.mounted) return;
  final s = _extStrings();
  showDialogCard(
    context,
    title: s.signalPathTitle,
    width: 444,
    body: (_) => ListenableBuilder(
      listenable: app.audioPro,
      builder: (_, _) => SignalPathCompactCard(app: app),
    ),
  );
}
