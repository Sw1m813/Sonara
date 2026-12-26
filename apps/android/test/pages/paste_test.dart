import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/pages/common.dart';
import 'package:sonara/pages/plugin_install.dart';
import 'package:sonara/state.dart';

import 'pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);
  testWidgets('paste a clipboard link into the plugin installer', (t) async {
    final app = AppState();
    addTearDown(app.dispose);
    const link = 'https://example.org/test';
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => switch (call.method) {
        'Clipboard.hasStrings' => {'value': true},
        'Clipboard.getData' => {'text': link},
        _ => null,
      },
    );
    await t.pumpWidget(
      appFor(app, locale: const Locale('en'), child: const SizedBox()),
    );
    showInstallPlugin(t.element(find.byType(SizedBox).last));
    await t.pumpAndSettle();
    await t.tap(find.text('Paste'));
    await t.pumpAndSettle();
    expect(t.widget<InputBox>(find.byType(InputBox)).controller.text, link);
    await t.pumpWidget(const SizedBox());
  }, skip: !mobileLayout);
}
