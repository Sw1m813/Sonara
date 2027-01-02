// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/connect_ui.dart';
import 'package:sonara/l10n/l10n.dart';
import 'package:sonara/state.dart';
import 'package:sonara/ui/liquid_glass.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import 'helpers/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'ConnectPinPromptOverlay renders inside Stack -> Positioned.fill without ParentDataWidget errors and dismisses on reject',
    (tester) async {
      useFakeEngine(FakePlaybackEngine());
      final app = createTestApp();
      final connect = app.connect;

      connect.activePairPrompt = IncomingPairRequest(
        deviceId: 'tv-1',
        deviceName: 'Sonara · Android TV',
        remoteIp: '192.168.1.25',
        code: '482913',
        expiresAtMs: DateTime.now().millisecondsSinceEpoch + 120000,
      );

      await tester.pumpWidget(
        WidgetsApp(
          color: const Color(0xFF0B0B0D),
          locale: const Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          builder: (context, _) {
            syncGlobalL10n(context);
            return AppScope(
              state: app,
              child: GlassHost(
                mode: app.themeEngine.prefs.effectiveGlassMode,
                intensity: 0.5,
                child: Stack(
                  children: [
                    Overlay(
                      initialEntries: [
                        OverlayEntry(
                          builder: (_) => const SizedBox.expand(),
                        ),
                      ],
                    ),
                    Positioned.fill(
                      child: ConnectPinPromptOverlay(connect: connect),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('482 913'), findsOneWidget);
      expect(find.textContaining('Sonara · Android TV'), findsOneWidget);

      final strings = ExtStrings.of('zh');
      await tester.tap(find.text(strings.connectPinReject));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(connect.activePairPrompt, isNull);
      expect(find.text('482 913'), findsNothing);
    },
  );
}
