// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/ext_settings_widgets.dart';
import 'package:sonara/l10n/l10n.dart';
import 'package:sonara/pages/settings.dart';
import 'package:sonara/state.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import 'pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);
  for (final language in ['zh', 'en']) {
    testWidgets('Desktop lyrics controls in a 1280 × 800 window ($language)', (
      tester,
    ) async {
      final app = AppState();
      addTearDown(app.dispose);
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const channel = MethodChannel('sonara/desktop_lyrics');
      final calls = <String>[];
      final configurations = <Map<Object?, Object?>>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        if (call.method == 'availableFontFamilies') {
          expect(call.arguments as List, contains('KaiTi'));
          return ['KaiTi', 'SimSun'];
        }
        if (call.method == 'configure') {
          configurations.add(call.arguments as Map<Object?, Object?>);
        }
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      app.desktopLyrics.attach();
      if (Platform.isMacOS) await app.desktopLyrics.setWindowScale(1);
      final strings = ExtStrings.of(language);
      await tester.pumpWidget(appFor(app, locale: Locale(language)));
      openSettings(app, SettingsTab.lyrics);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
      Future<void> tapSetting(String label) async {
        final row = tester.widget<ExtSettingRow>(
          find.byWidgetPredicate((w) => w is ExtSettingRow && w.label == label),
        );
        final target = find.byWidget(row.trailing);
        await tester.ensureVisible(target);
        await tester.pump();
        await tester.tap(target);
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      }

      await tapSetting(strings.desktopLyricsShow);
      expect(app.desktopLyrics.visible, isTrue);
      final before = app.desktopLyrics.hideOnPause;
      await tapSetting(strings.desktopLyricsHideOnPause);
      expect(app.desktopLyrics.hideOnPause, !before);
      expect(app.desktopLyrics.visible, isTrue);
      await tapSetting(strings.desktopLyricsHideOnPause);
      await tapSetting(strings.desktopLyricsLock);
      expect(app.desktopLyrics.locked, isTrue);
      if (Platform.isWindows) {
        final font = find.byKey(const Key('desktop-lyrics-font'));
        expect(font, findsOneWidget);
        expect(calls, isNot(contains('availableFontFamilies')));
        await tester.ensureVisible(font);
        await tester.pump(const Duration(milliseconds: 350));
        Future<void> openFonts() async {
          await tester.tap(font);
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 200));
        }

        await openFonts();
        String label(String family) => ExtConfig.systemFonts
            .firstWhere((f) => f.family == family)
            .label(language);
        expect(find.text(label('Roboto')), findsNothing);
        await tester.tap(find.text(label('KaiTi')));
        await tester.pump(const Duration(milliseconds: 250));
        expect(configurations.last['fontFamily'], 'KaiTi');
        expect(configurations.last['cjkFontFamily'], 'KaiTi');
        expect(app.desktopLyrics.locked, isTrue);
        await openFonts();
        await tester.tap(find.text(label('SimSun')));
        await tester.pump(const Duration(milliseconds: 250));
        expect(configurations.last['cjkFontFamily'], 'SimSun');
        await openFonts();
        await tester.tap(find.text(strings.desktopLyricsFollowTheme).last);
        await tester.pump(const Duration(milliseconds: 250));
        expect(app.desktopLyrics.overlayFontFamily, isNull);
        expect(configurations.last['cjkFontFamily'], isNot('SimSun'));
        expect(app.desktopLyrics.locked, isTrue);
      }
      if (Platform.isMacOS) {
        final scale = find.byWidgetPredicate(
          (w) => w is ExtRangeStepper && w.label == L.desktopLyricsScale,
        );
        final plus = find.descendant(
          of: scale,
          matching: find.byWidgetPredicate(
            (w) => w is ExtActionChip && w.label == '+',
          ),
        );
        await tester.ensureVisible(plus);
        await tester.pump();
        final before = (app.desktopLyrics.windowScale * 100).round();
        await tester.tap(plus);
        await tester.pump(const Duration(milliseconds: 300));
        expect(app.desktopLyrics.windowScale, (before + 5) / 100);
        expect(
          tester.widget<ExtRangeStepper>(scale).valueText,
          '${before + 5}%',
        );
        expect(app.desktopLyrics.locked, isTrue);
      }
      final classic = find.byWidgetPredicate(
        (w) =>
            w is ExtActionChip && w.label == strings.desktopLyricsStyleClassic,
      );
      await tester.ensureVisible(classic);
      await tester.pump();
      await tester.tap(classic);
      await tester.pump(const Duration(milliseconds: 300));
      expect(app.desktopLyrics.effectiveStyle, ThemeDesktopLyricsStyle.classic);
      await tapSetting(strings.desktopLyricsShow);
      expect(
        calls,
        containsAllInOrder(['show', 'setLocked', 'configure', 'hide']),
      );
      expect(tester.takeException(), isNull);
    }, skip: !Platform.isMacOS && !Platform.isWindows);
  }

  testWidgets('Mac resize persists once and preserves width and typography', (
    tester,
  ) async {
    const channel = MethodChannel('sonara/desktop_lyrics');
    final messenger = tester.binding.defaultBinaryMessenger;
    final configs = <Map>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'configure') configs.add(call.arguments as Map);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final app = AppState();
    addTearDown(app.dispose);
    final controller = app.desktopLyrics..attach();
    await controller.setFontSize(34);
    await controller.setWidthScale(0.85);
    await controller.setWindowScale(5);
    expect(configs.last['windowScale'], 1.75);
    await controller.setWindowScale(0);
    expect(configs.last['windowScale'], 0.75);
    final before = configs.length;
    Future<void> resize(Object value) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('onResize', {'windowScale': value}),
        ),
        (_) {},
      );
      await tester.pump();
    }

    await resize(1.23);
    await resize(double.nan);
    await resize('invalid');
    expect(
      configs.length,
      before,
      reason: 'native resize must not echo configure',
    );
    expect(controller.windowScale, 1.23);
    final next = AppState();
    addTearDown(next.dispose);
    next.desktopLyrics.attach();
    await tester.pump();
    expect(next.desktopLyrics.windowScale, 1.23);
    expect(next.desktopLyrics.fontSize, 34);
    expect(next.desktopLyrics.widthScale, 0.85);
    expect(configs.last['windowScale'], 1.23);
    expect(configs.last['labels']['size'], L.desktopLyricsScale);
  }, skip: !Platform.isMacOS);
}
