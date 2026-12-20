// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

/// Parses `#RRGGBB` or `#AARRGGBB` hex colors into a 32-bit ARGB int.
/// Returns `null` if invalid.
int? parseHexArgb(String? raw) {
  if (raw == null) return null;
  final s = raw.trim().replaceFirst('#', '');
  if (s.length == 6 && RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(s)) {
    return int.parse('FF$s', radix: 16);
  }
  if (s.length == 8 && RegExp(r'^[0-9a-fA-F]{8}$').hasMatch(s)) {
    return int.parse(s, radix: 16);
  }
  return null;
}

/// Formats a 32-bit ARGB int as `#AARRGGBB` (or `#RRGGBB` when fully opaque).
String formatHexArgb(int argb) {
  final a = (argb >> 24) & 0xFF;
  final rgb = (argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();
  if (a == 0xFF) return '#$rgb';
  return '#${a.toRadixString(16).padLeft(2, '0').toUpperCase()}$rgb';
}

/// Computes WCAG 2.1 relative luminance for an sRGB color.
double relativeLuminance(int argb) {
  double linear(int channel) {
    final c = channel / 255.0;
    return c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  }

  final r = linear((argb >> 16) & 0xFF);
  final g = linear((argb >> 8) & 0xFF);
  final b = linear(argb & 0xFF);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

/// Computes WCAG 2.1 contrast ratio between two opaque colors (1.0 .. 21.0).
double contrastRatio(int argbA, int argbB) {
  final l1 = relativeLuminance(argbA);
  final l2 = relativeLuminance(argbB);
  final hi = l1 > l2 ? l1 : l2;
  final lo = l1 > l2 ? l2 : l1;
  return (hi + 0.05) / (lo + 0.05);
}

/// Simple pure-Dart HSL representation (`h` in 0..360, `s`/`l` in 0..1).
class HslColor {
  const HslColor(this.h, this.s, this.l, [this.a = 0xFF]);

  final double h;
  final double s;
  final double l;
  final int a;

  static HslColor fromArgb(int argb) {
    final a = (argb >> 24) & 0xFF;
    final r = ((argb >> 16) & 0xFF) / 255.0;
    final g = ((argb >> 8) & 0xFF) / 255.0;
    final b = (argb & 0xFF) / 255.0;
    final maxC = math.max(r, math.max(g, b));
    final minC = math.min(r, math.min(g, b));
    final delta = maxC - minC;
    final l = (maxC + minC) / 2.0;

    if (delta == 0) return HslColor(0, 0, l, a);
    final s = l > 0.5 ? delta / (2.0 - maxC - minC) : delta / (maxC + minC);
    double h;
    if (maxC == r) {
      h = ((g - b) / delta + (g < b ? 6 : 0)) * 60.0;
    } else if (maxC == g) {
      h = ((b - r) / delta + 2) * 60.0;
    } else {
      h = ((r - g) / delta + 4) * 60.0;
    }
    return HslColor(h % 360.0, s.clamp(0.0, 1.0), l.clamp(0.0, 1.0), a);
  }

  int toArgb() {
    if (s == 0) {
      final v = (l * 255.0).round().clamp(0, 255);
      return (a << 24) | (v << 16) | (v << 8) | v;
    }
    final q = l < 0.5 ? l * (1 + s) : l + s - l * s;
    final p = 2 * l - q;
    final hk = h / 360.0;
    double hueToRgb(double t) {
      var x = t;
      if (x < 0) x += 1;
      if (x > 1) x -= 1;
      if (x < 1 / 6) return p + (q - p) * 6 * x;
      if (x < 1 / 2) return q;
      if (x < 2 / 3) return p + (q - p) * (2 / 3 - x) * 6;
      return p;
    }

    final r = (hueToRgb(hk + 1 / 3) * 255.0).round().clamp(0, 255);
    final g = (hueToRgb(hk) * 255.0).round().clamp(0, 255);
    final b = (hueToRgb(hk - 1 / 3) * 255.0).round().clamp(0, 255);
    return (a << 24) | (r << 16) | (g << 8) | b;
  }
}

/// Derives a safe dynamic accent color from a cover art seed color while
/// capping saturation and nudging lightness to satisfy [enforceMinContrast].
int deriveDynamicAccent(
  int seedArgb, {
  required bool dark,
  required int backgroundArgb,
  double maxSaturation = 0.55,
  double enforceMinContrast = 4.5,
}) {
  final hsl = HslColor.fromArgb(seedArgb);
  final clampedSat = hsl.s.clamp(0.0, maxSaturation.clamp(0.0, 1.0));
  var l = dark ? math.max(hsl.l, 0.62) : math.min(hsl.l, 0.44);
  var candidate = HslColor(hsl.h, clampedSat, l).toArgb();

  for (var i = 0; i < 16; i++) {
    if (contrastRatio(candidate, backgroundArgb) >= enforceMinContrast) break;
    l = dark ? (l + 0.03).clamp(0.0, 0.96) : (l - 0.03).clamp(0.06, 1.0);
    candidate = HslColor(hsl.h, clampedSat, l).toArgb();
  }
  return candidate;
}

/// Linearly blends two ARGB colors by [t] (`0.0` = [a], `1.0` = [b]).
int blendArgb(int a, int b, double t) {
  final f = t.clamp(0.0, 1.0);
  int ch(int shift) {
    final ca = (a >> shift) & 0xFF;
    final cb = (b >> shift) & 0xFF;
    return (ca + (cb - ca) * f).round().clamp(0, 255);
  }

  return (ch(24) << 24) | (ch(16) << 16) | (ch(8) << 8) | ch(0);
}
