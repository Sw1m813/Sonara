import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/theme_ui.dart';
import 'package:sonara/state.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../helpers/fakes.dart';
import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);

  testWidgets('appearance lists only imported themes and supported shapes', (
    t,
  ) async {
    setTestViewport(t, mobileLayout ? 390 : 1080, 850);
    final app = createTestApp();
    final s = ExtStrings.of('zh');
    Future<void> open() async {
      await t.pumpWidget(
        appFor(
          app,
          locale: const Locale('zh'),
          child: SingleChildScrollView(
            child: ThemeSettingsSection(controller: app.themeEngine),
          ),
        ),
      );
      await t.pump();
      expect(t.takeException(), isNull);
    }

    await open();
    for (final text in [
      s.shapeRounded,
      s.shapeSquircle,
      s.shapePill,
      s.importThemePackage,
      s.exportFullTheme,
    ]) {
      expect(find.text(text), findsOneWidget);
    }
    for (final text in [
      '直角',
      'Minimal Glass',
      'Warm Paper',
      'Editorial Sharp',
      s.themeFullLabel,
      s.themeUiSlotLabel,
      s.themeLyricsSlotLabel,
    ]) {
      expect(find.text(text), findsNothing);
    }
    final archive = YpmThemePackageBuilder.build(
      manifest: const YpmThemeManifest(
        id: 'my-theme',
        name: 'Custom',
        version: '1.0.0',
      ),
      assets: {},
    );
    expect(
      await t.runAsync(() => app.themeEngine.applyPackageBytes(archive)),
      isTrue,
    );
    await t.pump();
    expect(find.text(s.themeFullLabel), findsOneWidget);
    expect(find.text(s.themeUiSlotLabel), findsOneWidget);
    expect(find.text(s.themeLyricsSlotLabel), findsOneWidget);
    expect(find.text('my-theme'), findsNWidgets(3));
    await t.runAsync(() => app.themeEngine.removeInstalledTheme('my-theme'));
    await t.pump();
    expect(find.text(s.themeFullLabel), findsNothing);
    expect(find.text(s.importThemePackage), findsOneWidget);
  });
}
