// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../l10n/l10n.dart';
import '../theme.dart';
import '../ui/tap.dart';

/// Full-screen camera QR scanner overlay for Android Connect pairing.
void showConnectQrScanner(
  BuildContext context, {
  required void Function(PairingPayload payload) onScanned,
}) {
  final overlay = Overlay.of(context);
  late OverlayEntry entry;
  var handled = false;
  entry = OverlayEntry(
    builder: (_) => ColoredBox(
      color: black,
      child: Stack(
        children: [
          Positioned.fill(
            child: MobileScanner(
              onDetect: (capture) {
                if (handled) return;
                for (final code in capture.barcodes) {
                  final raw = code.rawValue;
                  if (raw == null) continue;
                  final payload = PairingPayload.tryParse(raw);
                  if (payload != null) {
                    handled = true;
                    entry.remove();
                    onScanned(payload);
                    return;
                  }
                }
              },
            ),
          ),
          Positioned(
            top: 48,
            left: 16,
            right: 16,
            child: Row(
              children: [
                Tap(
                  onTap: () => entry.remove(),
                  builder: (_, h, p) => Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: squircle(12, color: ba(0.65)),
                    child: tx(
                      ExtStrings.of(context.l10n.localeName).actionClose,
                      14,
                      w: w600,
                      c: white,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: squircle(12, color: ba(0.55)),
                    child: tx(
                      ExtStrings.of(context.l10n.localeName).connectQrHint,
                      13,
                      w: w600,
                      c: white,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
  overlay.insert(entry);
}
