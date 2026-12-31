// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:prism_ui/liquid_glass.dart' show LiquidGlassSiblings;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../l10n/l10n.dart';
import '../state.dart';
import '../theme.dart';
import '../ui/tap.dart';
import '../ui/toggle.dart';
import 'desktop_lyrics_controller.dart';
import 'ext_settings_widgets.dart';

/// Settings section for Android floating Desktop Lyrics (overlay permission,
/// animation, font color, alignment, font size, and independent portrait &
/// landscape X / Y / Z axes).
class AndroidDesktopLyricsSettingsSection extends StatefulWidget {
  const AndroidDesktopLyricsSettingsSection({super.key, required this.app});

  final AppState app;

  @override
  State<AndroidDesktopLyricsSettingsSection> createState() =>
      _AndroidDesktopLyricsSettingsSectionState();
}

class _AndroidDesktopLyricsSettingsSectionState
    extends State<AndroidDesktopLyricsSettingsSection> {
  bool? _editingLandscape;

  String _formatX(ExtStrings s, double x) {
    final pct = (x * 100).round();
    if (pct == 0) return s.desktopLyricsCentered;
    return pct > 0 ? '+$pct%' : '$pct%';
  }

  TextAlign _toTextAlign(DesktopLyricsAlign align) => switch (align) {
    DesktopLyricsAlign.left => TextAlign.left,
    DesktopLyricsAlign.right => TextAlign.right,
    DesktopLyricsAlign.center => TextAlign.center,
  };

  Alignment _toAlignment(DesktopLyricsAlign align) => switch (align) {
    DesktopLyricsAlign.left => Alignment.centerLeft,
    DesktopLyricsAlign.right => Alignment.centerRight,
    DesktopLyricsAlign.center => Alignment.center,
  };

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.app.desktopLyrics;
    final es = ExtStrings.of(context.l10n.localeName);

    return ListenableBuilder(
      listenable: Listenable.merge([ctrl, widget.app, widget.app.pos]),
      builder: (context, _) {
        final editingLandscape = _editingLandscape ?? ctrl.currentIsLandscape;
        final axis = ctrl.axisFor(editingLandscape);
        final lyric = ctrl.currentLyric;
        final previewPrimary = lyric.primary.isNotEmpty
            ? lyric.primary
            : es.desktopLyricsEmpty;
        final previewTrans = lyric.primary.isNotEmpty ? lyric.translation : '';
        final previewColor = ctrl.effectiveTextColor;
        final previewSize = ctrl.fontSize.clamp(14.0, 26.0);

        return ExtSectionCard(
          title: es.desktopLyricsShortTitle,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Live floating lyrics preview banner
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    tx(es.desktopLyricsPreviewLabel, 12, w: w600, c: P.muted),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      constraints: const BoxConstraints(minHeight: 68),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: squircle(
                        16,
                        color: P.dark ? wa(0.06) : ba(0.05),
                        side: BorderSide(color: P.line),
                      ),
                      child: Align(
                        alignment: _toAlignment(ctrl.align),
                        child: AnimatedSwitcher(
                          duration: ctrl.transitionAnimation
                              ? const Duration(milliseconds: 220)
                              : Duration.zero,
                          transitionBuilder: (child, anim) {
                            if (!ctrl.transitionAnimation) return child;
                            return FadeTransition(
                              opacity: anim,
                              child: SlideTransition(
                                position: Tween<Offset>(
                                  begin: const Offset(0, 0.18),
                                  end: Offset.zero,
                                ).animate(anim),
                                child: child,
                              ),
                            );
                          },
                          child: FractionallySizedBox(
                            key: ValueKey(
                              '$previewPrimary|$previewTrans|${ctrl.align.wire}',
                            ),
                            widthFactor: axis.z.clamp(0.30, 1.0),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: switch (ctrl.align) {
                                DesktopLyricsAlign.left =>
                                  CrossAxisAlignment.start,
                                DesktopLyricsAlign.right =>
                                  CrossAxisAlignment.end,
                                DesktopLyricsAlign.center =>
                                  CrossAxisAlignment.center,
                              },
                              children: [
                                Text(
                                  previewPrimary,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: _toTextAlign(ctrl.align),
                                  style:
                                      ts(
                                        previewSize,
                                        w: w700,
                                        c: previewColor,
                                        h: 1.25,
                                      ).copyWith(
                                        shadows: const [
                                          Shadow(
                                            color: Color(0xAA000000),
                                            blurRadius: 6,
                                            offset: Offset(0, 1.5),
                                          ),
                                        ],
                                      ),
                                ),
                                if (previewTrans.isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    previewTrans,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: _toTextAlign(ctrl.align),
                                    style: ts(
                                      (previewSize * 0.72).clamp(11.0, 18.0),
                                      w: w600,
                                      c: previewColor.withValues(alpha: 0.85),
                                      h: 1.2,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const ExtDivider(),

              // Main Desktop Lyrics switch
              ExtSettingRow(
                label: es.desktopLyricsShortTitle,
                hint: ctrl.supported
                    ? (ctrl.hasPermission
                          ? es.desktopLyricsPermissionGranted
                          : es.desktopLyricsPermissionNeeded)
                    : '',
                trailing: Toggle(
                  key: const ValueKey('desktop-lyrics-toggle'),
                  value: ctrl.enabled,
                  onChanged: (v) => ctrl.setEnabled(v),
                ),
              ),

              if (ctrl.supported && !ctrl.hasPermission) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ExtActionChip(
                    key: const ValueKey('desktop-lyrics-grant-perm'),
                    label: es.desktopLyricsPermissionGrant,
                    active: true,
                    onTap: () => ctrl.requestPermission(),
                  ),
                ),
              ],

              const ExtDivider(),
              ExtSettingRow(
                label: es.desktopLyricsHideOnPause,
                trailing: Toggle(
                  key: const ValueKey('desktop-lyrics-hide-on-pause'),
                  value: ctrl.hideOnPause,
                  onChanged: ctrl.setHideOnPause,
                ),
              ),

              const ExtDivider(),
              ExtSettingRow(
                label: es.desktopLyricsAnimation,
                hint: es.desktopLyricsAnimationHint,
                trailing: Toggle(
                  key: const ValueKey('desktop-lyrics-anim-toggle'),
                  value: ctrl.transitionAnimation,
                  onChanged: ctrl.setTransitionAnimation,
                ),
              ),

              const ExtDivider(),
              ExtSettingRow(
                label: es.desktopLyricsLock,
                hint: es.desktopLyricsLockHint,
                trailing: Toggle(
                  key: const ValueKey('desktop-lyrics-lock-toggle'),
                  value: ctrl.locked,
                  onChanged: ctrl.setLocked,
                ),
              ),

              const ExtDivider(),
              ExtSettingRow(
                label: es.desktopLyricsTranslationLabel,
                trailing: Toggle(
                  key: const ValueKey('desktop-lyrics-trans-toggle'),
                  value: ctrl.showTranslation,
                  onChanged: ctrl.setShowTranslation,
                ),
              ),

              const ExtDivider(),
              // Font color row
              ExtSettingRow(
                label: es.desktopLyricsFontColor,
                trailing: LiquidGlassSiblings(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ExtActionChip(
                        label: es.desktopLyricsFollowTheme,
                        active: ctrl.followThemeColor,
                        onTap: () =>
                            ctrl.setFollowThemeColor(!ctrl.followThemeColor),
                      ),
                      for (final argb
                          in AndroidDesktopLyricsController.colorPresets)
                        Tap(
                          onTap: () => ctrl.setCustomColor(argb),
                          builder: (_, h, p) {
                            final selected =
                                !ctrl.followThemeColor &&
                                ctrl.customColor == argb;
                            return Container(
                              width: 28,
                              height: 28,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  width: 2,
                                  color: selected
                                      ? P.ink
                                      : P.ink.withValues(alpha: 0),
                                ),
                              ),
                              child: Container(
                                width: 20,
                                height: 20,
                                decoration: BoxDecoration(
                                  color: Color(argb),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: P.dark ? wa(0.25) : ba(0.18),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                    ],
                  ),
                ),
              ),

              const ExtDivider(),
              // Alignment row
              ExtSettingRow(
                label: es.desktopLyricsAlign,
                trailing: LiquidGlassSiblings(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (mode, label) in [
                        (DesktopLyricsAlign.left, es.lyricsAlignLeft),
                        (DesktopLyricsAlign.center, es.lyricsAlignCenter),
                        (DesktopLyricsAlign.right, es.lyricsAlignRight),
                      ])
                        ExtActionChip(
                          label: label,
                          active: ctrl.align == mode,
                          onTap: () => ctrl.setAlign(mode),
                        ),
                    ],
                  ),
                ),
              ),

              const ExtDivider(),
              // Font size slider (independent from X/Y/Z)
              ExtSliderRow(
                label: es.desktopLyricsFontSizeLabel,
                value: ctrl.fontSize,
                min: 12.0,
                max: 42.0,
                valueText: '${ctrl.fontSize.round()} sp',
                onChanged: ctrl.setFontSize,
              ),

              const ExtDivider(),
              // Orientation-specific X / Y / Z layout controls
              Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              tx(
                                es.desktopLyricsLayoutTitle,
                                15,
                                w: w700,
                                c: P.ink,
                              ),
                              const SizedBox(height: 3),
                              tx(
                                es.desktopLyricsLayoutHint,
                                12,
                                w: w500,
                                c: P.muted,
                                lines: 2,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    LiquidGlassSiblings(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ExtActionChip(
                            key: const ValueKey(
                              'desktop-lyrics-orient-portrait',
                            ),
                            label: es.desktopLyricsPortrait,
                            active: !editingLandscape,
                            onTap: () =>
                                setState(() => _editingLandscape = false),
                          ),
                          ExtActionChip(
                            key: const ValueKey(
                              'desktop-lyrics-orient-landscape',
                            ),
                            label: es.desktopLyricsLandscape,
                            active: editingLandscape,
                            onTap: () =>
                                setState(() => _editingLandscape = true),
                          ),
                          ExtActionChip(
                            key: const ValueKey('desktop-lyrics-center-x'),
                            label: es.desktopLyricsCenterX,
                            onTap: () => ctrl.centerHorizontally(
                              isLandscape: editingLandscape,
                            ),
                          ),
                          ExtActionChip(
                            key: const ValueKey('desktop-lyrics-reset-axis'),
                            label: es.desktopLyricsResetAxis,
                            onTap: () =>
                                ctrl.resetAxis(isLandscape: editingLandscape),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              ExtSliderRow(
                key: ValueKey('desktop-lyrics-x-$editingLandscape'),
                label: es.desktopLyricsAxisX,
                value: axis.x,
                min: -1.0,
                max: 1.0,
                valueText: _formatX(es, axis.x),
                onChanged: (v) => ctrl.setAxis(
                  isLandscape: editingLandscape,
                  x: v.abs() < 0.025 ? 0.0 : v,
                ),
              ),
              ExtSliderRow(
                key: ValueKey('desktop-lyrics-y-$editingLandscape'),
                label: es.desktopLyricsAxisY,
                value: axis.y,
                min: 0.0,
                max: 1.0,
                valueText: '${(axis.y * 100).round()}%',
                onChanged: (v) =>
                    ctrl.setAxis(isLandscape: editingLandscape, y: v),
              ),
              ExtSliderRow(
                key: ValueKey('desktop-lyrics-z-$editingLandscape'),
                label: es.desktopLyricsAxisZ,
                value: axis.z,
                min: 0.30,
                max: 1.0,
                valueText: '${(axis.z * 100).round()}%',
                onChanged: (v) =>
                    ctrl.setAxis(isLandscape: editingLandscape, z: v),
              ),
            ],
          ),
        );
      },
    );
  }
}
