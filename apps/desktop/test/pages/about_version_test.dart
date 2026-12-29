import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/l10n/l10n.dart';
import 'package:sonara/pages/settings.dart';
import 'package:sonara/state.dart';
import 'package:sonara/version.dart';

import 'pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);

  testWidgets('About shows the current version and both authors', (t) async {
    t.view.physicalSize = const Size(1240, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final app = AppState();
    addTearDown(() {
      openSettings(app);
      app.dispose();
    });
    openSettings(app, SettingsTab.about);
    await t.pumpWidget(
      appFor(app, child: const SettingsPage(isWindows: false)),
    );
    await t.pump();
    expect(find.text(L.aboutVersion(appVersion)), findsOneWidget);
    expect(find.text('Sw1m813, Rhinemor & 9mb-Project'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
