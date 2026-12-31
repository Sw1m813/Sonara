import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/ext_settings_widgets.dart';
import 'package:sonara/l10n/l10n.dart';
import 'package:sonara/pages/settings.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';
import 'package:sonara/ui/buttons.dart';
import 'package:sonara/ui/toggle.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import 'pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);

  test(
    'custom accent and switching back to a swatch survive restart',
    () async {
      Future<AppState> load() async {
        final app = AppState();
        addTearDown(app.dispose);
        await app.themeEngine.init();
        app.applyTheme();
        return app;
      }

      const color = 0xff123abc;
      final first = await load();
      await first.themeEngine.setCustomAccent(color);
      final restored = await load();
      expect(restored.themeEngine.prefs.userAccentColorValue, color);
      expect(accent.toARGB32(), color);

      await restored.themeEngine.selectUserSwatch();
      final reset = await load();
      expect(reset.themeEngine.prefs.userAccentColorValue, isNull);
      expect(
        accent,
        (reset.isDark ? swatchesDark : swatchesLight)[reset.swatch],
      );
    },
  );

  testWidgets('Appearance has one accent editor and previews before applying', (
    t,
  ) async {
    t.view.physicalSize = const Size(1440, 960);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final app = AppState();
    addTearDown(app.dispose);
    final controller = app.themeEngine;
    controller.addListener(app.applyTheme);
    openSettings(app, SettingsTab.appearance);
    addTearDown(() => openSettings(app));

    // The settings tab and picker have independent entrance animations.
    Future<void> frames() async {
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Finder key(String name) => find.byKey(ValueKey('accent-$name'));
    Future<void> tap(String name) async {
      await t.tap(key(name));
      await frames();
    }

    await t.pumpWidget(appFor(app, child: const SettingsPage()));
    await frames();
    final l = t.element(find.byType(SettingsPage)).l10n;
    final s = ExtStrings.of(l.localeName);
    Finder setting(String label) =>
        find.byWidgetPredicate((w) => w is ExtSettingRow && w.label == label);
    final colorRow = setting(l.settingsAccentColor);
    expect(colorRow, findsOneWidget);
    expect(key('custom'), findsOneWidget);
    expect(
      find.descendant(of: colorRow, matching: key('custom')),
      findsOneWidget,
    );
    expect(find.text(s.cardAccentTitle), findsNothing);
    expect(find.text(s.accentSwatchesLabel), findsNothing);
    expect(find.text(s.accentCustomLabel), findsNothing);
    final top = t.getCenter(key('custom')).dy;
    final icons = t.getCenter(find.text(l.settingsAppIcon).first).dy;
    for (final label in [
      s.dynamicPaletteLabel,
      if (Platform.isMacOS) l.liquidGlass,
      s.reducedBlurLabel,
    ]) {
      final row = setting(label);
      expect(row, findsOneWidget);
      final toggle = find.descendant(of: row, matching: find.byType(Toggle));
      expect(toggle, findsOneWidget);
      expect(t.getCenter(toggle).dy, inExclusiveRange(top, icons));
    }

    final field = find.descendant(
      of: key('hex'),
      matching: find.byType(EditableText),
    );
    String hex() => t.widget<EditableText>(field).controller.text;
    await tap('custom');
    final initial = hex();
    await tap('plane');
    final mixed = hex();
    expect(mixed, isNot(initial));
    await tap('hue');
    expect(hex(), isNot(mixed));
    await t.enterText(field, '#12GG45');
    await t.pump();
    expect(t.widget<Btn>(key('apply')).enabled, isFalse);
    await tap('apply');
    expect(field, findsOneWidget);
    expect(controller.prefs.userAccentColorValue, isNull);
    await tap('cancel');
    expect(field, findsNothing);
    expect(controller.prefs.userAccentColorValue, isNull);

    for (final input in ['#123ABC', '123abc']) {
      await tap('custom');
      await t.enterText(field, input);
      await t.pump();
      expect(t.widget<Btn>(key('apply')).enabled, isTrue);
      expect(controller.prefs.userAccentColorValue, isNull);
      await tap('apply');
      expect(field, findsNothing);
      expect(controller.prefs.userAccentColorValue, 0xff123abc);
      await tap('swatch-0');
      expect(controller.prefs.userAccentColorValue, isNull);
      expect(app.swatch, 0);
      expect(accent, (app.isDark ? swatchesDark : swatchesLight).first);
    }
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}
