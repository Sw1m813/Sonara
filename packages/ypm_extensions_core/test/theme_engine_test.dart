// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:test/test.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  test('dynamic palette enforces maxSaturation and min contrast', () {
    const bg = 0xFF0E1015;
    final derived = deriveDynamicAccent(
      0xFFFF0000,
      dark: true,
      backgroundArgb: bg,
      maxSaturation: 0.55,
      enforceMinContrast: 4.5,
    );
    expect(contrastRatio(derived, bg), greaterThanOrEqualTo(4.5));
    expect(HslColor.fromArgb(derived).s, lessThanOrEqualTo(0.56));
  });
}
