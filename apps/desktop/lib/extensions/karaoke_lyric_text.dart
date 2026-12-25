// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../data.dart';
import '../music/lyric_formats.dart';
import '../state.dart';
import '../theme.dart';

/// Active-line karaoke text widget supporting both true per-word timings
/// (ELRC / YRC / QRC / TTML) and optional simulated smooth LRC sweep.
///
/// Subscribes directly to [AppState.pos] so only the currently sung line
/// repaints during playback while preserving exact font metrics and line breaks.
class KaraokeLyricText extends StatelessWidget {
  const KaraokeLyricText({
    super.key,
    required this.line,
    required this.text,
    required this.style,
    required this.activeColor,
    required this.inactiveColor,
    this.textAlign,
    this.maxLines,
    this.overflow,
  });

  final LyricLine line;
  final String text;
  final TextStyle style;
  final Color activeColor;
  final Color inactiveColor;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    final app = context.appRead;
    final useWords =
        line.hasWordTimings &&
        !(app.lyricMode == LyricMode.trans && line.trans.trim().isNotEmpty);
    final useSim =
        !useWords &&
        app.simulateKaraokeLrc &&
        line.start >= 0 &&
        line.start < untimedLyricStart;

    if (!useWords && !useSim) {
      return CjkText(
        text,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: overflow,
        style: style.copyWith(color: activeColor),
      );
    }

    return ValueListenableBuilder<double>(
      valueListenable: app.pos,
      builder: (_, _, _) {
        final nowMs = app.effectiveLyricPositionMs;
        if (useWords) {
          final spans = <InlineSpan>[];
          for (final w in line.words) {
            final frac = computeWordFillFraction(
              currentMs: nowMs,
              startMs: w.start,
              endMs: w.end,
            );
            final color = frac >= 1.0
                ? activeColor
                : frac <= 0.0
                ? inactiveColor
                : (Color.lerp(inactiveColor, activeColor, frac) ?? activeColor);
            spans.add(
              TextSpan(
                text: w.text,
                style: style.copyWith(color: color),
              ),
            );
          }
          return CjkText.rich(
            TextSpan(children: spans),
            style: style,
            textAlign: textAlign,
            maxLines: maxLines,
            overflow: overflow,
          );
        }

        final prog = app.karaokeProgressForLine(line);
        if (prog < 0) {
          return CjkText(
            text,
            textAlign: textAlign,
            maxLines: maxLines,
            overflow: overflow,
            style: style.copyWith(color: activeColor),
          );
        }
        final lead = (prog - 0.03).clamp(0.0, 1.0);
        final trail = (prog + 0.03).clamp(0.0, 1.0);
        return ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (bounds) => LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [activeColor, activeColor, inactiveColor, inactiveColor],
            stops: [0.0, lead, trail, 1.0],
          ).createShader(bounds),
          child: CjkText(
            text,
            textAlign: textAlign,
            maxLines: maxLines,
            overflow: overflow,
            style: style.copyWith(color: white),
          ),
        );
      },
    );
  }
}
