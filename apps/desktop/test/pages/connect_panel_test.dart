import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/shortcuts.dart' show ShortcutHandler;
import 'package:sonara/ui/buttons.dart' show IconBtn;
import 'package:sonara/ui/modal_depth.dart' show appModalDepth;
import 'package:ypm_extensions_core/ypm_extensions_core.dart'
    show PairedDeviceRecord;

import '../helpers/fakes.dart';
import 'pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);

  testWidgets('Connect follows its button and closes over the lyrics page', (
    t,
  ) async {
    setTestViewport(t, 1280, 800);
    final app = createTestApp()
      ..clearQueue()
      ..queue = [fakeTrack('local')];
    final shortcuts = ShortcutHandler(app)..attach();
    addTearDown(shortcuts.detach);
    await t.pumpWidget(appFor(app));
    await pumpFrames(t);

    final initialDepth = appModalDepth.value;
    final panel = find.byKey(const ValueKey('connect-device-panel'));
    final mini = find.byKey(const ValueKey('mini-connect'));
    final lyrics = find.byKey(const ValueKey('np-desktop-connect'));

    void expectAbove(Finder anchor) {
      final button = t.getRect(anchor);
      final bounds = t.getRect(panel);
      expect(bounds.bottom, lessThan(button.top));
      expect(button.center.dx, inInclusiveRange(bounds.left, bounds.right));
      expect(bounds.top, greaterThanOrEqualTo(0));
      expect(bounds.left, greaterThanOrEqualTo(0));
      expect(bounds.right, lessThanOrEqualTo(t.view.physicalSize.width));
      expect(appModalDepth.value, initialDepth + 1);
    }

    await t.tap(mini);
    await pumpFrames(t);
    expectAbove(mini);
    final before = t.getRect(panel);
    t.view.physicalSize = const Size(1800, 920);
    await pumpFrames(t);
    expectAbove(mini);
    expect(t.getRect(panel).left, greaterThan(before.left));
    expect(t.getRect(panel).bottom, greaterThan(before.bottom));
    await t.tapAt(const Offset(16, 100));
    await pumpFrames(t);
    expect(panel, findsNothing);
    expect(appModalDepth.value, initialDepth);

    app.openNowPlaying();
    await pumpFrames(t);
    await t.tap(lyrics);
    await pumpFrames(t);
    expectAbove(lyrics);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await pumpFrames(t);
    expect(panel, findsNothing);
    expect(appModalDepth.value, initialDepth);
    expect(app.npOpen, isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await pumpFrames(t);
    expect(app.npOpen, isFalse);
  });

  testWidgets(
    'long device lists scroll and the picker leaves with the player',
    (t) async {
      setTestViewport(t, 1280, 640);
      final app = createTestApp()
        ..clearQueue()
        ..queue = [fakeTrack('local')];
      app.connect.config = app.connect.config.copyWith(
        pairedDevices: List.generate(
          12,
          (i) => PairedDeviceRecord(
            deviceId: 'peer-$i',
            deviceName: 'Speaker $i',
            hosts: const ['127.0.0.1'],
            port: 37421,
            fingerprintSha256: 'test',
            token: 'test',
            pairedAtMs: 1,
          ),
        ),
      );
      await t.pumpWidget(appFor(app));
      await pumpFrames(t);
      final initialDepth = appModalDepth.value;
      final mini = find.byKey(const ValueKey('mini-connect'));
      final panel = find.byKey(const ValueKey('connect-device-panel'));
      await t.tap(mini);
      await pumpFrames(t);
      final bounds = t.getRect(panel);
      expect(bounds.top, greaterThan(0));
      expect(bounds.bottom, lessThan(t.getTopLeft(mini).dy));
      final close = find.descendant(of: panel, matching: find.byType(IconBtn));
      final header = t.getRect(close);
      final scroll = find.descendant(
        of: panel,
        matching: find.byType(Scrollable),
      );
      await t.drag(scroll, const Offset(0, -250));
      await pumpFrames(t);
      expect(t.state<ScrollableState>(scroll).position.pixels, greaterThan(0));
      expect(t.getRect(close), header);
      await t.tap(close);
      await pumpFrames(t);
      expect(panel, findsNothing);
      await t.tap(mini);
      await pumpFrames(t);
      expect(panel, findsOneWidget);
      app.clearQueue();
      await pumpFrames(t);
      expect(panel, findsNothing);
      expect(appModalDepth.value, initialDepth);
    },
  );
}
