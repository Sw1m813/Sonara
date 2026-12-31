import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart';
import 'package:sonara/extensions/desktop_lyrics_controller.dart';
import 'package:sonara/extensions/desktop_lyrics_ui.dart';
import 'package:sonara/state.dart';
import 'package:sonara/ui/toggle.dart';

import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

class _Player extends AppState {
  @override
  List<LyricLine> get lyricLines => const [
    LyricLine('First', '甲', 0, 1000),
    LyricLine('Second', '乙', 4000),
  ];

  void reportPlaying(bool value) {
    playing = value;
    notifyListeners();
  }
}

class _AndroidOverlay extends AndroidDesktopLyricsController {
  _AndroidOverlay(super.app);

  @override
  bool get supported => true;
}

void main() {
  setUpAll(prepareEnv);

  test(
    'pause temporarily detaches the overlay and preserves the main switch',
    () async {
      final app = _Player();
      addTearDown(app.dispose);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = AndroidDesktopLyricsController.channel;
      final events = <Object>[];
      var permission = true;
      final prompt = Completer<void>();
      final grant = Completer<bool>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'hasPermission':
            return permission;
          case 'requestPermission':
            prompt.complete();
            return grant.future;
          case 'updateLyric':
            events.add(call.arguments['primary'] as String);
          case 'setVisible':
            events.add(call.arguments['visible'] as bool);
            return true;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      var ctrl = _AndroidOverlay(app);
      addTearDown(() => ctrl.dispose());
      await ctrl.init();
      expect(ctrl.hideOnPause, isFalse);
      events.clear();
      expect(await ctrl.setEnabled(true), isTrue);
      expect(events, ['First', true]);
      await ctrl.setHideOnPause(true);
      expect(events.last, false);
      expect(ctrl.enabled, isTrue);

      // Restore the saved preference while paused without briefly showing.
      ctrl.dispose();
      ctrl = _AndroidOverlay(app);
      events.clear();
      await ctrl.init();
      expect(ctrl.hideOnPause, isTrue);
      expect(ctrl.enabled, isTrue);
      expect(events, [false]);
      app.pos.value = 2;
      app.reportPlaying(true);
      app.reportPlaying(true);
      app.reportPlaying(false);
      app.pos.value = 5;
      expect(events, [false, 'First', true, false]);
      app.reportPlaying(true);
      expect(events, [false, 'First', true, false, 'Second', true]);

      app.reportPlaying(false);
      events.clear();
      await ctrl.setHideOnPause(false);
      expect(events, ['Second', true]);
      await ctrl.setHideOnPause(true);
      expect(events.last, false);
      await ctrl.setEnabled(false);
      events.clear();
      app.reportPlaying(true);
      expect(events, isEmpty);
      expect(ctrl.enabled, isFalse);

      app.reportPlaying(false);
      await ctrl.setEnabled(true);
      permission = false;
      await ctrl.refreshPermission();
      app.reportPlaying(true);
      expect(events, isEmpty);
      expect(ctrl.enabled, isFalse);

      // A late grant cannot undo a newer manual disable.
      final enabling = ctrl.setEnabled(true);
      await prompt.future;
      await ctrl.setEnabled(false);
      grant.complete(true);
      expect(await enabling, isFalse);
      expect(events, isEmpty);
      expect(ctrl.enabled, isFalse);
    },
  );

  testWidgets('the pause switch keeps the settings preview available', (
    t,
  ) async {
    final app = _Player();
    addTearDown(app.dispose);
    await t.pumpWidget(
      appFor(
        app,
        child: SingleChildScrollView(
          child: AndroidDesktopLyricsSettingsSection(app: app),
        ),
      ),
    );
    final toggle = find.byKey(const ValueKey('desktop-lyrics-hide-on-pause'));
    expect(t.widget<Toggle>(toggle).value, isFalse);
    await t.ensureVisible(toggle);
    await t.tap(toggle);
    await t.pump();
    expect(t.widget<Toggle>(toggle).value, isTrue);
    expect(find.text('First'), findsOneWidget);
    expect(find.text('甲'), findsOneWidget);
  });
}
