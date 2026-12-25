// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../l10n/l10n.dart';
import '../theme.dart';

/// Compact bordered `E` badge indicating explicit content rating (Plugin API v3.2).
class ExplicitBadge extends StatelessWidget {
  const ExplicitBadge({super.key, this.onDark = false});

  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final s = ExtStrings.of(currentLocale.languageCode);
    final fg = onDark ? wa(0.75) : P.muted;
    final border = onDark ? wa(0.4) : P.line;
    return Semantics(
      label: s.explicitBadgeTooltip,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0.5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: border, width: 1),
        ),
        child: tx('E', 9, w: w700, c: fg),
      ),
    );
  }
}

/// Renders a track title followed by an inline [ExplicitBadge] when [explicit] is true.
class ExplicitTrackTitle extends StatelessWidget {
  const ExplicitTrackTitle({
    super.key,
    required this.title,
    required this.explicit,
    required this.size,
    this.w = w700,
    this.c,
    this.onDark = false,
  });

  final String title;
  final bool explicit;
  final double size;
  final FontWeight w;
  final Color? c;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    if (!explicit) return tx(title, size, w: w, c: c);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: tx(title, size, w: w, c: c),
        ),
        const SizedBox(width: 5),
        ExplicitBadge(onDark: onDark),
      ],
    );
  }
}
