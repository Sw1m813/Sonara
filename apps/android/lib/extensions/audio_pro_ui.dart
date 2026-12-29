// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../l10n/l10n.dart';
import '../state.dart';
import '../theme.dart';
import '../ui/liquid_glass.dart';
import '../ui/toggle.dart';
import '../ui/modal_depth.dart';
import '../ui/tap.dart';
import 'ext_settings_widgets.dart';

ExtStrings _extStrings() => ExtStrings.of(currentLocale.languageCode);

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

class ProAudioSettingsSection extends StatelessWidget {
  const ProAudioSettingsSection({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final s = _extStrings();
    final pro = app.audioPro;
    return ListenableBuilder(
      listenable: pro,
      builder: (_, _) => ExtSectionCard(
        title: s.proAudioSectionTitle,
        trailing: ExtActionChip(
          label: s.signalPathTitle,
          onTap: () => showSignalPathDialog(context, app),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExtSettingRow(
              label: s.audioBitPerfectLabel,
              hint: s.audioBitPerfectHint,
              trailing: _ProSwitch(
                value: pro.bitPerfectEnabled,
                onChanged: (v) => pro.setBitPerfect(v),
              ),
            ),
            const ExtDivider(),
            if (!app.usesSystemVolume) ...[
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
            ],
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: SignalPathCompactCard(app: app),
            ),
          ],
        ),
      ),
    );
  }
}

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
          ListenableBuilder(
            listenable: app,
            builder: (_, _) => tx(
              '${s.signalPathActiveDevice}: ${info.deviceId} · ${s.signalPathVolume}: ${(app.audioPro.localOutputVolume * 100).round()}%',
              11,
              w: w500,
              c: P.muted,
              lines: 1,
            ),
          ),
        ],
      ),
    );
  }
}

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
            child: GlassCard(
              popup: true,
              glassButtons: true,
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
