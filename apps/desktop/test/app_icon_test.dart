import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:sonara/pages/settings.dart';

import 'pages/pages_smoke_test.dart' show appFor, prepareEnv;

import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/state.dart';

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
      final folder = Platform.isMacOS ? 'macos_app_icons' : 'app_icons';
      Finder preview(int id) => find.image(
        ResizeImage(AssetImage('assets/$folder/$id.png'), width: 48),
      );
      for (var id = 1; id <= 12; id++) {
        expect(preview(id), findsOneWidget);
      }
      final option = preview(8);
      await t.ensureVisible(option);
      await t.tap(option);
      await t.pump();
      expect(state.appIcon, 8);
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
      if (Platform.isMacOS) {
        expect(
          calls.first,
          File('assets/macos_app_icons/12.png').readAsBytesSync(),
        );
      }
      final restored = AppState();
      addTearDown(restored.dispose);
      expect(restored.appIcon, 12);
      expect(await restored.setAppIcon(3), isTrue);
      if (Platform.isMacOS) expect(calls.last, isNull);
    },
  );
}
