import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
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
      await t.runAsync(() => state.setAppIcon(3));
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
      if (Platform.isMacOS) {
        final native = img.decodePng(calls.first as Uint8List)!;
        expect((native.width, native.height), (512, 512));
        final source = await iconPixels(
          'assets/macos_app_icons/svg/12.svg',
          512,
        );
        for (final y in [96, 256]) {
          final pixel = native.getPixel(256, y);
          final offset = (y * 512 + 256) * 4;
          expect([
            pixel.r,
            pixel.g,
            pixel.b,
            pixel.a,
          ], Uint8List.sublistView(source, offset, offset + 4));
        }
      }
      final restored = AppState();
      addTearDown(restored.dispose);
      expect(restored.appIcon, 12);
      expect(await restored.setAppIcon(3), isTrue);
      if (Platform.isMacOS) expect(calls.last, isNull);
    },
  );

  test('appIconPalettes match all 12 source SVG colour palettes', () {
    Color hexToColor(String hex) =>
        Color(0xFF000000 | int.parse(hex.substring(1), radix: 16));

    expect(appIconPalettes, hasLength(12));
    for (var id = 1; id <= 12; id++) {
      final raw = File('assets/app_icons/svg/$id.svg').readAsStringSync();
      final skyXml = RegExp(
        r'<linearGradient id="sky"[\s\S]*?</linearGradient>',
      ).firstMatch(raw)!.group(0)!;
      final stops = RegExp(r'stop-color="(#[0-9A-Fa-f]{6})"')
          .allMatches(skyXml)
          .map((m) => hexToColor(m.group(1)!))
          .toList();
      final fills = RegExp(r'<path fill="(#[0-9A-Fa-f]{6})"')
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

  testWidgets('icon preview animates on hover and stops on exit', (t) async {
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
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }

    for (var id = 1; id <= 12; id++) {
      expect(find.byKey(ValueKey('app_icon_anim_$id')), findsNothing);
    }

    final gesture = await t.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    for (final id in [3, 10]) {
      final option = iconPreview(id);
      await Scrollable.ensureVisible(t.element(option), alignment: 0.5);
      await t.pump();
      await gesture.moveTo(t.getCenter(option));
      await t.pump();
      expect(find.byKey(ValueKey('app_icon_anim_$id')), findsOneWidget);
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byKey(ValueKey('app_icon_anim_$id')), findsOneWidget);

      await gesture.moveTo(Offset.zero);
      await t.pump();
      expect(find.byKey(ValueKey('app_icon_anim_$id')), findsNothing);
    }

    await t.pumpWidget(const SizedBox());
  });
}
