import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/theme_ui.dart';
import 'package:sonara/l10n/l10n.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../helpers/fakes.dart';
import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);

  testWidgets(
    'appearance keeps control shapes independent of imported themes',
    (t) async {
      setTestViewport(t, 1080, 850);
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
      final l10n = t.element(find.byType(ThemeSettingsSection)).l10n;
      void expectControlSettings() {
        for (final text in [
          l10n.controlShape,
          l10n.controlShapeCapsule,
          l10n.controlShapeRoundedRectangle,
        ]) {
          expect(find.text(text), findsOneWidget);
        }
        for (final text in [
          s.cardShapeLayoutTitle,
          s.shapeRounded,
          s.shapeSquircle,
          s.shapePill,
          s.appearanceAdvancedHeader,
          s.importThemePackage,
          s.exportFullTheme,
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
      }

      expectControlSettings();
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
      expect(app.themeEngine.activeUiManifest?.id, 'my-theme');
      expect(app.themeEngine.activeLyricsManifest?.id, 'my-theme');
      expectControlSettings();
      await t.runAsync(() => app.themeEngine.removeInstalledTheme('my-theme'));
      await t.pump();
      expect(app.themeEngine.activeUiManifest, isNull);
      expect(app.themeEngine.activeLyricsManifest, isNull);
      expectControlSettings();
    },
  );
}
