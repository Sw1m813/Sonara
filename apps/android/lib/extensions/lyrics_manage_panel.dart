// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../l10n/l10n.dart';
import '../state.dart';
import '../theme.dart';
import '../ui/dialog.dart';
import '../ui/liquid_glass.dart';
import '../ui/misc.dart' show showToast;
import '../ui/tap.dart';

ExtStrings _extStrings() => ExtStrings.of(currentLocale.languageCode);

/// Opens the interactive lyrics management & appearance quick control card.
void showLyricsManagePanel(BuildContext context, AppState app) {
  final s = _extStrings();
  showDialogCard(
    context,
    title: s.lyricsAppearanceTitle,
    width: 440,
    body: (close) => _LyricsManageBody(app: app, onClose: close),
  );
}

class _LyricsManageBody extends StatelessWidget {
  const _LyricsManageBody({required this.app, required this.onClose});

  final AppState app;
  final VoidCallback onClose;

  Widget _pill({
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) => Tap(
    onTap: onTap,
    builder: (context, hover, _) {
      final glass = GlassSurface.enabled(context);
      final tint = active
          ? accent
          : hover
          ? P.hover
          : P.raised;
      final body = Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: glass ? null : squircle(12, color: tint),
        child: Center(
          widthFactor: 1,
          child: tx(
            label,
            13,
            w: w600,
            c: active
                ? (accent.computeLuminance() > .32 ? darkInk : white)
                : P.ink,
            lines: 1,
          ),
        ),
      );
      if (!glass) return body;
      return GlassSwitchTrack(
        tint: tint,
        amount: active ? 1 : 0,
        height: 44,
        radius: 12,
        child: body,
      );
    },
  );

  Widget _stepBtn({required String label, required VoidCallback onTap}) => Tap(
    onTap: onTap,
    builder: (_, hover, _) => Container(
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: squircle(12, color: hover ? P.hover : P.raised),
      child: Center(
        widthFactor: 1,
        child: tx(label, 13, w: w700, c: P.ink),
      ),
    ),
  );

  Widget _sectionLabel(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: tx(text, 12, w: w700, c: P.muted),
  );

  @override
  Widget build(BuildContext context) {
    final s = _extStrings();
    return ListenableBuilder(
      listenable: Listenable.merge([app, app.themeEngine]),
      builder: (_, _) {
        final offsetMs = app.lyricOffsetMs;
        final te = app.themeEngine;
        final fontSize =
            te.prefs.lyricsFontSizeOverride ?? activeTheme.lyricsFontSize;
        final blur =
            te.prefs.inactiveLyricsBlurOverride ??
            activeTheme.inactiveLyricsBlur;
        final align = te.prefs.lyricsAlignOverride ?? ThemeLyricsAlign.left;
        final plugins = app.lyricsCapablePlugins;

        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Timing Offset
              _sectionLabel(s.lyricsOffset),
              Row(
                children: [
                  _stepBtn(
                    label: '-0.5s',
                    onTap: () => app.adjustLyricOffset(-500),
                  ),
                  const SizedBox(width: 6),
                  _stepBtn(
                    label: '-0.1s',
                    onTap: () => app.adjustLyricOffset(-100),
                  ),
                  Expanded(
                    child: Center(
                      child: tx(
                        s.lyricsOffsetValue(offsetMs),
                        14,
                        w: w700,
                        c: offsetMs == 0 ? P.muted : accent,
                        tnum: true,
                      ),
                    ),
                  ),
                  _stepBtn(
                    label: '+0.1s',
                    onTap: () => app.adjustLyricOffset(100),
                  ),
                  const SizedBox(width: 6),
                  _stepBtn(
                    label: '+0.5s',
                    onTap: () => app.adjustLyricOffset(500),
                  ),
                ],
              ),
              if (offsetMs != 0) ...[
                const SizedBox(height: 8),
                _stepBtn(
                  label: s.lyricsOffsetReset,
                  onTap: app.resetLyricOffset,
                ),
              ],
              const SizedBox(height: 18),

              // Translation Mode
              _sectionLabel(s.lyricsDisplayMode),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _pill(
                    label: s.lyricsModeOriginal,
                    active: app.lyricMode == LyricMode.original,
                    onTap: () => app.setLyricMode(LyricMode.original),
                  ),
                  _pill(
                    label: s.lyricsModeBoth,
                    active: app.lyricMode == LyricMode.both,
                    onTap: () => app.setLyricMode(LyricMode.both),
                  ),
                  _pill(
                    label: s.lyricsModeTrans,
                    active: app.lyricMode == LyricMode.trans,
                    onTap: () => app.setLyricMode(LyricMode.trans),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              // Lyrics Source
              _sectionLabel(s.lyricsSource),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _pill(
                    label: s.lyricsSourceAuto,
                    active: app.lyricsSourceId.isEmpty,
                    onTap: () => app.setLyricsSourceId(''),
                  ),
                  for (final src in plugins)
                    _pill(
                      label: src.info.name,
                      active: app.lyricsSourceId == src.id,
                      onTap: () => app.setLyricsSourceId(src.id),
                    ),
                ],
              ),
              const SizedBox(height: 18),

              // Typography & Appearance
              _sectionLabel(s.lyricsFontSize),
              Row(
                children: [
                  _stepBtn(
                    label: 'A-',
                    onTap: () => te.updatePrefs(
                      te.prefs.copyWith(
                        lyricsFontSizeOverride: ExtConfig.lyricsFontSize.clamp(
                          fontSize - 2,
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Center(
                      child: tx(
                        '${fontSize.round()} px',
                        14,
                        w: w700,
                        c: P.ink,
                        tnum: true,
                      ),
                    ),
                  ),
                  _stepBtn(
                    label: 'A+',
                    onTap: () => te.updatePrefs(
                      te.prefs.copyWith(
                        lyricsFontSizeOverride: ExtConfig.lyricsFontSize.clamp(
                          fontSize + 2,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              _sectionLabel(s.lyricsAlignment),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _pill(
                    label: s.lyricsAlignLeft,
                    active: align == ThemeLyricsAlign.left,
                    onTap: () => te.updatePrefs(
                      te.prefs.copyWith(
                        lyricsAlignOverride: ThemeLyricsAlign.left,
                      ),
                    ),
                  ),
                  _pill(
                    label: s.lyricsAlignCenter,
                    active: align == ThemeLyricsAlign.center,
                    onTap: () => te.updatePrefs(
                      te.prefs.copyWith(
                        lyricsAlignOverride: ThemeLyricsAlign.center,
                      ),
                    ),
                  ),
                  _pill(
                    label: s.lyricsAlignRight,
                    active: align == ThemeLyricsAlign.right,
                    onTap: () => te.updatePrefs(
                      te.prefs.copyWith(
                        lyricsAlignOverride: ThemeLyricsAlign.right,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              _sectionLabel(s.lyricsBlur),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _stepBtn(
                    label: '-',
                    onTap: () => te.updatePrefs(
                      te.prefs.copyWith(
                        inactiveLyricsBlurOverride: ExtConfig.inactiveLyricsBlur
                            .clamp(blur - 1.0),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: tx(
                      blur.toStringAsFixed(1),
                      14,
                      w: w700,
                      c: P.ink,
                      tnum: true,
                    ),
                  ),
                  _stepBtn(
                    label: '+',
                    onTap: () => te.updatePrefs(
                      te.prefs.copyWith(
                        inactiveLyricsBlurOverride: ExtConfig.inactiveLyricsBlur
                            .clamp(blur + 1.0),
                      ),
                    ),
                  ),
                  _stepBtn(
                    label: s.lyricsResetAppearance,
                    onTap: () => te.updatePrefs(
                      te.prefs.copyWith(
                        clearLyricsAlign: true,
                        clearLyricsFontSize: true,
                        clearInactiveLyricsBlur: true,
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 14),
              _pill(
                label: s.lyricsSimulateKaraoke,
                active: app.simulateKaraokeLrc,
                onTap: () => app.setSimulateKaraokeLrc(!app.simulateKaraokeLrc),
              ),

              const SizedBox(height: 20),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _stepBtn(
                    label: s.lyricsReload,
                    onTap: () {
                      if (!app.hasQueue) return;
                      app.reloadLyrics();
                      showToast(s.lyricsReloaded);
                    },
                  ),
                  _stepBtn(
                    label: s.lyricsCopy,
                    onTap: () {
                      final text = app.formatCurrentLyricsForCopy();
                      if (text.isEmpty) {
                        showToast(s.lyricsEmptyCopy);
                        return;
                      }
                      Clipboard.setData(ClipboardData(text: text));
                      showToast(s.lyricsCopied);
                    },
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
