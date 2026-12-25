// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../l10n/l10n.dart';
import '../state.dart';
import '../theme.dart';
import '../ui/misc.dart' show showToast;
import '../ui/modal_depth.dart';
import '../ui/tap.dart';
import 'ext_settings_widgets.dart';

ExtStrings _extStrings() => ExtStrings.of(currentLocale.languageCode);

/// Toggle button styled consistently with Sonara's widgets-only extension layer.
class _ProSwitch extends StatelessWidget {
  const _ProSwitch({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Tap(
      onTap: () => onChanged(!value),
      builder: (_, _, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: 44,
        height: 24,
        padding: const EdgeInsets.all(2),
        decoration: squircle(
          12,
          color: value ? accent : P.raised,
          side: value || P.dark ? null : BorderSide(color: P.line),
        ),
        alignment: value ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          width: 20,
          height: 20,
          decoration: squircle(
            10,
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

String _filterLabel(ExtStrings s, PeqFilterType t) => switch (t) {
  PeqFilterType.peaking => s.peqFilterTypePeaking,
  PeqFilterType.lowshelf => s.peqFilterTypeLowShelf,
  PeqFilterType.highshelf => s.peqFilterTypeHighShelf,
  PeqFilterType.lowpass => s.peqFilterTypeLowPass,
  PeqFilterType.highpass => s.peqFilterTypeHighPass,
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

/// Parametric EQ editor & mode switcher (10-band graphic vs PEQ + AutoEQ import).
class ParametricEqSettingsSection extends StatelessWidget {
  const ParametricEqSettingsSection({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final s = _extStrings();
    final pro = app.audioPro;
    return ListenableBuilder(
      listenable: pro,
      builder: (_, _) {
        final peq = pro.parametricEq;
        return ExtSectionCard(
          title: s.peqModeParametric,
          trailing: Wrap(
            spacing: 8,
            children: [
              ExtActionChip(
                label: s.peqModeGraphic,
                active: !pro.useParametricEq,
                onTap: () => pro.setUseParametricEq(false),
              ),
              ExtActionChip(
                label: s.peqModeParametric,
                active: pro.useParametricEq,
                onTap: () => pro.setUseParametricEq(true),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExtSettingRow(
                label: s.peqEnabledLabel,
                hint: peq.profileName.isNotEmpty
                    ? '${peq.profileName} · ${s.peqPreampLabel} ${peq.effectivePreampDb.toStringAsFixed(1)} dB'
                    : '${s.peqPreampLabel}: ${peq.effectivePreampDb.toStringAsFixed(1)} dB',
                trailing: _ProSwitch(
                  value: peq.enabled,
                  onChanged: (v) =>
                      pro.setParametricEq(peq.copyWith(enabled: v)),
                ),
              ),
              const ExtDivider(),
              ExtSettingRow(
                label: s.peqAutoPreampLabel,
                trailing: _ProSwitch(
                  value: peq.autoPreamp,
                  onChanged: (v) => pro.setParametricEq(
                    peq.copyWith(autoPreamp: v, clipProtection: v),
                  ),
                ),
              ),
              const ExtDivider(),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ExtActionChip(
                      label: s.peqImportAutoEq,
                      onTap: () => showAutoEqImportDialog(context, app),
                    ),
                    ExtActionChip(
                      label: s.peqAddBand,
                      onTap: () {
                        if (peq.bands.length >= 32) {
                          showToast(s.peqBandLimitReached);
                          return;
                        }
                        final updated = [
                          ...peq.bands,
                          const PeqBand(freqHz: 1000, gainDb: 0, q: 1.41),
                        ];
                        pro.setParametricEq(
                          peq.copyWith(bands: updated, enabled: true),
                        );
                      },
                    ),
                    ExtActionChip(
                      label: s.actionReset,
                      onTap: () => pro.setParametricEq(
                        const ParametricEqSettings(enabled: false),
                      ),
                    ),
                  ],
                ),
              ),
              for (var i = 0; i < peq.bands.length; i++) ...[
                const ExtDivider(),
                _PeqBandRow(
                  index: i,
                  band: peq.bands[i],
                  strings: s,
                  onChanged: (next) {
                    final list = [...peq.bands];
                    list[i] = next;
                    pro.setParametricEq(peq.copyWith(bands: list));
                  },
                  onDelete: peq.bands.length <= 1
                      ? null
                      : () {
                          final list = [...peq.bands]..removeAt(i);
                          pro.setParametricEq(peq.copyWith(bands: list));
                        },
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _PeqBandRow extends StatelessWidget {
  const _PeqBandRow({
    required this.index,
    required this.band,
    required this.strings,
    required this.onChanged,
    this.onDelete,
  });

  final int index;
  final PeqBand band;
  final ExtStrings strings;
  final ValueChanged<PeqBand> onChanged;
  final VoidCallback? onDelete;

  void _cycleType() {
    final types = PeqFilterType.values;
    final next = types[(band.type.index + 1) % types.length];
    onChanged(band.copyWith(type: next));
  }

  @override
  Widget build(BuildContext context) {
    final freqStep = band.freqHz >= 1000 ? 100.0 : 25.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ExtActionChip(
            label: '#${index + 1}',
            active: band.enabled,
            onTap: () => onChanged(band.copyWith(enabled: !band.enabled)),
          ),
          ExtActionChip(
            label: _filterLabel(strings, band.type),
            onTap: _cycleType,
          ),
          _MiniStep(
            label: '${band.freqHz.round()}Hz',
            onDec: () =>
                onChanged(band.copyWith(freqHz: band.freqHz - freqStep)),
            onInc: () =>
                onChanged(band.copyWith(freqHz: band.freqHz + freqStep)),
          ),
          if (band.type != PeqFilterType.lowpass &&
              band.type != PeqFilterType.highpass)
            _MiniStep(
              label:
                  '${band.gainDb >= 0 ? '+' : ''}${band.gainDb.toStringAsFixed(1)}dB',
              onDec: () => onChanged(band.copyWith(gainDb: band.gainDb - 0.5)),
              onInc: () => onChanged(band.copyWith(gainDb: band.gainDb + 0.5)),
            ),
          _MiniStep(
            label: 'Q ${band.q.toStringAsFixed(2)}',
            onDec: () => onChanged(band.copyWith(q: band.q - 0.1)),
            onInc: () => onChanged(band.copyWith(q: band.q + 0.1)),
          ),
          if (onDelete != null)
            ExtActionChip(label: '×', danger: true, onTap: onDelete!),
        ],
      ),
    );
  }
}

class _MiniStep extends StatelessWidget {
  const _MiniStep({
    required this.label,
    required this.onDec,
    required this.onInc,
  });

  final String label;
  final VoidCallback onDec;
  final VoidCallback onInc;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: squircle(
        8,
        color: P.raised,
        side: BorderSide(color: P.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tap(
            onTap: onDec,
            builder: (_, _, _) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: tx('−', 12, w: w700, c: P.ink),
            ),
          ),
          tx(label, 11, w: w600, c: P.ink, tnum: true),
          Tap(
            onTap: onInc,
            builder: (_, _, _) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: tx('+', 12, w: w700, c: P.ink),
            ),
          ),
        ],
      ),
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
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: squircle(
        14,
        color: P.raised,
        side: BorderSide(color: P.line),
      ),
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

/// Settings section for Windows desktop lyrics overlay and Mini-Player window.
class DesktopWindowToolsSection extends StatelessWidget {
  const DesktopWindowToolsSection({super.key, required this.app});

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
                label: app.miniMode ? s.miniPlayerExit : s.miniPlayerEnter,
                active: app.miniMode,
                onTap: () => app.toggleMiniMode(),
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
                label: s.desktopLyricsLock,
                trailing: _ProSwitch(
                  value: lyrics.locked,
                  onChanged: (v) => lyrics.setLocked(v),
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
              const ExtDivider(),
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
            ] else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: tx(
                  s.desktopLyricsWindowsOnly,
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

/// Modal displaying the live Signal Path chain over any page.
Future<void> showSignalPathDialog(BuildContext context, AppState app) async {
  await app.audioPro.refreshSignalPath();
  if (!context.mounted) return;
  final s = _extStrings();
  final lease = AppModalLease()..acquire();
  try {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: s.actionClose,
      barrierColor: const Color(0x99000000),
      transitionDuration: const Duration(milliseconds: 160),
      pageBuilder: (ctx, _, _) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: squircle(
                20,
                color: P.surface,
                side: BorderSide(color: P.line),
              ),
              child: ListenableBuilder(
                listenable: app.audioPro,
                builder: (_, _) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: tx(s.signalPathTitle, 18, w: w700, c: P.ink),
                        ),
                        ExtActionChip(
                          label: s.actionClose,
                          onTap: () => Navigator.of(ctx).pop(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    SignalPathCompactCard(app: app),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  } finally {
    lease.release();
  }
}

/// Modal dialog for pasting and importing standard AutoEQ / EqualizerAPO text profiles.
Future<void> showAutoEqImportDialog(BuildContext context, AppState app) async {
  final s = _extStrings();
  final controller = TextEditingController();
  final nameController = TextEditingController(text: 'AutoEQ');
  final nameFocus = FocusNode();
  final textFocus = FocusNode();
  String? errorText;
  final lease = AppModalLease()..acquire();
  try {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: s.actionClose,
      barrierColor: const Color(0x99000000),
      transitionDuration: const Duration(milliseconds: 160),
      pageBuilder: (ctx, _, _) => StatefulBuilder(
        builder: (ctx, setState) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: squircle(
                  20,
                  color: P.surface,
                  side: BorderSide(color: P.line),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    tx(s.peqAutoEqTitle, 17, w: w700, c: P.ink),
                    const SizedBox(height: 6),
                    tx(s.peqAutoEqHint, 12, w: w500, c: P.muted, lines: 2),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: squircle(
                        10,
                        color: P.raised,
                        side: BorderSide(color: P.line),
                      ),
                      child: EditableText(
                        controller: nameController,
                        focusNode: nameFocus,
                        style: TextStyle(fontSize: 13, color: P.ink),
                        cursorColor: accent,
                        backgroundCursorColor: P.muted,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      height: 180,
                      padding: const EdgeInsets.all(12),
                      decoration: squircle(
                        12,
                        color: P.raised,
                        side: BorderSide(color: P.line),
                      ),
                      child: EditableText(
                        controller: controller,
                        focusNode: textFocus,
                        maxLines: null,
                        expands: true,
                        style: TextStyle(fontSize: 12, color: P.ink),
                        cursorColor: accent,
                        backgroundCursorColor: P.muted,
                      ),
                    ),
                    if (errorText != null) ...[
                      const SizedBox(height: 8),
                      tx(errorText!, 12, w: w600, c: const Color(0xFFFF5C7A)),
                    ],
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        ExtActionChip(
                          label: s.actionCancel,
                          onTap: () => Navigator.of(ctx).pop(),
                        ),
                        const SizedBox(width: 10),
                        ExtActionChip(
                          label: s.actionConfirm,
                          active: true,
                          onTap: () {
                            final res = app.audioPro.importAutoEqText(
                              controller.text,
                              profileName: nameController.text.trim(),
                            );
                            if (!res.ok) {
                              setState(() => errorText = res.error);
                              return;
                            }
                            showToast(s.peqAutoEqImported(res.importedBands));
                            Navigator.of(ctx).pop();
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  } finally {
    nameFocus.dispose();
    textFocus.dispose();
    controller.dispose();
    nameController.dispose();
    lease.release();
  }
}
