// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../l10n/l10n.dart';
import '../state.dart';
import '../theme.dart';
import '../ui/icons.dart';
import '../ui/liquid_glass.dart' show buttonDecoration;
import '../ui/tap.dart';

const _winChannel = MethodChannel('yesplaymusic/window');

/// Compact always-on-top Mini-Player layout shown when `app.miniMode` is true.
/// Draggable across the desktop with cover art, track info, active lyric line,
/// transport controls, desktop lyrics toggle, pin toggle, and restore button.
class MiniPlayerWindowView extends StatelessWidget {
  const MiniPlayerWindowView({
    super.key,
    required this.app,
    required this.alwaysOnTop,
    required this.onTogglePin,
    required this.onExitMini,
  });

  final AppState app;
  final bool alwaysOnTop;
  final VoidCallback onTogglePin;
  final VoidCallback onExitMini;

  String _activeLyric() {
    final idx = app.lyricIndex;
    if (idx >= 0 && idx < app.lyricLines.length) {
      final line = app.lyricLines[idx].text.trim();
      if (line.isNotEmpty) return line;
    }
    return app.track.artist;
  }

  @override
  Widget build(BuildContext context) {
    final s = ExtStrings.of(currentLocale.languageCode);
    final t = app.track;
    final dur = app.playbackDuration;
    final prog = dur > 0 ? (app.position / dur).clamp(0.0, 1.0) : 0.0;
    final subtitle = _activeLyric();

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: Platform.isWindows || Platform.isMacOS
          ? (_) => _winChannel.invokeMethod('startDrag').catchError((_) => null)
          : null,
      child: Container(
        color: P.surface,
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        width: 56,
                        height: 56,
                        child: t.cover.isEmpty
                            ? ColoredBox(
                                color: P.raised,
                                child: Center(
                                  child: Ico('music', color: P.muted),
                                ),
                              )
                            : Cover(t.cover, w: 56, h: 56, r: 10),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          tx(
                            t.title.isEmpty ? 'Sonara' : t.title,
                            14,
                            w: w700,
                            c: P.ink,
                            lines: 1,
                          ),
                          const SizedBox(height: 3),
                          tx(
                            subtitle.isEmpty ? '—' : subtitle,
                            11,
                            w: w500,
                            c: P.muted,
                            lines: 1,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _MiniIconBtn(
                      icon: 'previous',
                      tip: s.commandPrevTrack,
                      onTap: () => app.prev(),
                    ),
                    _MiniIconBtn(
                      icon: app.playing ? 'pause' : 'play',
                      tip: s.commandTogglePlay,
                      filled: true,
                      onTap: () => app.togglePlay(),
                    ),
                    _MiniIconBtn(
                      icon: 'next',
                      tip: s.commandNextTrack,
                      onTap: () => app.next(),
                    ),
                    if (app.desktopLyrics.supported)
                      _MiniTextBtn(
                        label: 'LRC',
                        tip: app.desktopLyrics.visible
                            ? s.desktopLyricsHide
                            : s.desktopLyricsShow,
                        active: app.desktopLyrics.visible,
                        onTap: () => app.desktopLyrics.toggleVisible(),
                      ),
                    _MiniTextBtn(
                      label: 'TOP',
                      tip: s.miniPlayerPin,
                      active: alwaysOnTop,
                      onTap: onTogglePin,
                    ),
                    _MiniIconBtn(
                      icon: 'chevron-up',
                      tip: s.miniPlayerExit,
                      onTap: onExitMini,
                    ),
                  ],
                ),
              ),
            ),
            SizedBox(
              height: 3,
              child: LayoutBuilder(
                builder: (_, c) => Stack(
                  children: [
                    Positioned.fill(child: Container(color: P.line)),
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: c.maxWidth * prog,
                      child: Container(color: accent),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniIconBtn extends StatelessWidget {
  const _MiniIconBtn({
    required this.icon,
    required this.tip,
    required this.onTap,
    this.filled = false,
  });

  final String icon;
  final String tip;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Tap(
      tip: tip,
      onTap: onTap,
      builder: (_, h, p) => Container(
        width: filled ? 34 : 28,
        height: filled ? 34 : 28,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: buttonDecoration(
          context,
          filled ? 11 : 8,
          color: filled
              ? accent.withValues(alpha: p ? 0.8 : 1.0)
              : (h ? P.hover : const Color(0x00000000)),
        ),
        alignment: Alignment.center,
        child: Ico(icon, size: filled ? 16 : 14, color: filled ? white : P.ink),
      ),
    );
  }
}

class _MiniTextBtn extends StatelessWidget {
  const _MiniTextBtn({
    required this.label,
    required this.tip,
    required this.onTap,
    this.active = false,
  });

  final String label;
  final String tip;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Tap(
      tip: tip,
      onTap: onTap,
      builder: (_, h, p) => Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: buttonDecoration(
          context,
          8,
          color: active
              ? accent.withValues(alpha: p ? 0.24 : 0.18)
              : (h ? P.hover : const Color(0x00000000)),
        ),
        alignment: Alignment.center,
        child: tx(label, 10, w: w700, c: active ? accent : P.muted),
      ),
    );
  }
}
