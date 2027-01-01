import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/pages/settings.dart';
import 'package:sonara/state.dart';
import 'package:sonara/ui/app_icon_anim.dart';

import 'helpers/icon_previews.dart';
import 'pages/pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(prepareEnv);

  testWidgets(
    'appearance shows twelve icons and switches by tapping a preview',
    (t) async {
      t.view.physicalSize = const Size(1440, 960);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      const channel = MethodChannel('yesplaymusic/window');
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => null,
      );
      final state = AppState();
      addTearDown(state.dispose);
      openSettings(state, SettingsTab.appearance);
      await t.pumpWidget(appFor(state));
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      for (var id = 1; id <= 12; id++) {
        expect(iconPreview(id), findsOneWidget);
      }
      await selectIcon(t, state, 8);
      await state.setAppIcon(3);
      await t.pumpWidget(const SizedBox());
    },
  );

  test('only installed icon numbers can override the blue default', () {
    for (final value in [null, 0, -1, 13, '2', false]) {
      expect(AppState.iconFromPrefs(value), 3);
    }
    for (var id = 1; id <= 12; id++) {
      expect(AppState.iconFromPrefs(id), id);
    }
  });

  test(
    'switching persists and a failed native update keeps the selection',
    () async {
      const channel = MethodChannel('yesplaymusic/window');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'setAppIcon') {
          calls.add(call.arguments);
          if (calls.length == 2) throw PlatformException(code: 'failed');
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final app = AppState();
      addTearDown(app.dispose);
      expect(app.appIcon, 3);
      expect(await app.setAppIcon(12), isTrue);
      expect(await app.setAppIcon(1), isFalse);
      expect(app.appIcon, 12);
      expect(calls, hasLength(2));
      final restored = AppState();
      addTearDown(restored.dispose);
      expect(restored.appIcon, 12);
      expect(await restored.setAppIcon(3), isTrue);
    },
  );

  test('appIconPalettes match all 12 source SVG colour palettes', () {
    Color hexToColor(String hex) =>
        Color(0xFF000000 | int.parse(hex.substring(1), radix: 16));

    expect(appIconPalettes, hasLength(12));
    for (var id = 1; id <= 12; id++) {
      final raw = File('assets/app_icons/$id.svg').readAsStringSync();
      final bgXml = RegExp(r'<linearGradient id="bg"[\s\S]*?</linearGradient>')
          .firstMatch(raw)!
          .group(0)!;
      final stops = RegExp(r'stop-color="(#[0-9A-Fa-f]{6})"')
          .allMatches(bgXml)
          .map((m) => hexToColor(m.group(1)!))
          .toList();
      final fills = RegExp(r'fill="(#[0-9A-Fa-f]{6})"')
          .allMatches(raw)
          .map((m) => hexToColor(m.group(1)!))
          .toList();
      final palette = appIconPalette(id);
      expect(palette.bgTop, stops[0], reason: 'icon $id bgTop');
      expect(palette.bgBot, stops[1], reason: 'icon $id bgBot');
      expect(palette.primary, fills[0], reason: 'icon $id primary');
      expect(palette.accent, fills[1], reason: 'icon $id accent');
    }
  });

  testWidgets(
    'icon preview plays one-shot animation on tap, replays, and switches',
    (t) async {
      t.view.physicalSize = const Size(1440, 960);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      const channel = MethodChannel('yesplaymusic/window');
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => null,
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final state = AppState();
      addTearDown(state.dispose);
      openSettings(state, SettingsTab.appearance);
      await t.pumpWidget(appFor(state));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }

      for (var id = 1; id <= 12; id++) {
        expect(find.byKey(ValueKey('app_icon_anim_$id')), findsNothing);
      }

      await selectIcon(t, state, 10);
      expect(find.byKey(const ValueKey('app_icon_anim_10')), findsOneWidget);
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('app_icon_anim_10')), findsOneWidget);
      await t.pump(const Duration(milliseconds: 1000));
      expect(find.byKey(const ValueKey('app_icon_anim_10')), findsOneWidget);
      await t.pump(const Duration(milliseconds: 1000));
      expect(find.byKey(const ValueKey('app_icon_anim_10')), findsNothing);

      // Tapping the already-selected icon replays the animation.
      await selectIcon(t, state, 10);
      expect(find.byKey(const ValueKey('app_icon_anim_10')), findsOneWidget);
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('app_icon_anim_10')), findsOneWidget);

      // Tapping another icon immediately cancels the previous one.
      await selectIcon(t, state, 8);
      expect(find.byKey(const ValueKey('app_icon_anim_10')), findsNothing);
      expect(find.byKey(const ValueKey('app_icon_anim_8')), findsOneWidget);
      await t.pump(const Duration(milliseconds: 2400));
      expect(find.byKey(const ValueKey('app_icon_anim_8')), findsNothing);

      await state.setAppIcon(3);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('icon preview skips tap animation when animations are disabled', (
    t,
  ) async {
    t.view.physicalSize = const Size(1440, 960);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    const channel = MethodChannel('yesplaymusic/window');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => null,
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final state = AppState();
    addTearDown(state.dispose);
    openSettings(state, SettingsTab.appearance);
    await t.pumpWidget(
      appFor(
        state,
        child: const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: SettingsPage(),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }

    await selectIcon(t, state, 10);
    expect(find.byKey(const ValueKey('app_icon_anim_10')), findsNothing);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('app_icon_anim_10')), findsNothing);

    await state.setAppIcon(3);
    await t.pumpWidget(const SizedBox());
  });
}
