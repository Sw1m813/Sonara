// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:test/test.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  test('exposes baseline protocol and theme schema versions', () {
    expect(ypmConnectProtocolVersion, 1);
    expect(ypmConnectMdnsServiceType, '_ypmconnect._tcp');
    expect(ypmThemeSchemaVersion, 2);
    expect(ConnectCapability.values, contains(ConnectCapability.l3Stream));
  });
}
