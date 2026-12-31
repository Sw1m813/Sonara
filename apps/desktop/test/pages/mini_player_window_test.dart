import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart';
import 'package:sonara/extensions/mini_player_view.dart';
import 'package:sonara/shell.dart' show DragWindow;
import 'package:sonara/state.dart';
import 'package:sonara/ui/icons.dart';

import 'pages_smoke_test.dart' show appFor, prepareEnv;

class _MiniTestApp extends AppState {
  @override
  List<LyricLine> get lyricLines => const [LyricLine('Active cue', '', 10000)];
}

void main() {
  const channel = MethodChannel('yesplaymusic/window');
  final native = Platform.isMacOS || Platform.isWindows;
  setUpAll(prepareEnv);

  testWidgets('settings shrinks the window, pin and restore use the host', (
    t,
  ) async {
    const normal = Size(1440, 1100);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = normal;
    addTearDown(t.view.reset);
    final calls = <MethodCall>[];
    final restored = Completer<bool>();
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'titlebarHeight') return 36;
      if (call.method == 'startDrag') calls.add(call);
      if (call.method == 'setMiniMode') {
        calls.add(call);
        if (call.arguments['enabled'] == false) return restored.future;
        return true;
      }
      return null;
    });
    final app = _MiniTestApp()..open('/settings');
    addTearDown(app.dispose);
    const title =
        'A long track title that must leave the restore button visible';
    app.queue = const [
      Track(title: title, artist: 'Artist', cover: '', seconds: 120),
    ];
    await t.pumpWidget(appFor(app));
    await t.pump(const Duration(seconds: 1));
    final enter = find.text('切换到迷你窗');
    await t.ensureVisible(enter);
    await t.pump();
    await t.tap(enter);
    await t.pump();
    expect(app.miniMode, isTrue);
    if (native) {
      expect(calls.single.method, 'setMiniMode');
      expect(calls.single.arguments, {
        'enabled': true,
        'alwaysOnTop': true,
        'width': 380,
        'height': 104,
      });
    }

    t.view.physicalSize = const Size(380, 104);
    await t.pump();
    final mini = find.byType(MiniPlayerWindowView);
    expect(mini, findsOneWidget);
    expect(find.text(title), findsOneWidget);
    expect(find.text('Artist'), findsOneWidget);
    expect(t.takeException(), isNull);
    app.position = 60;
    await t.pump();
    expect(find.text('Active cue'), findsOneWidget);
    final progress = find.descendant(
      of: mini,
      matching: find.byWidgetPredicate(
        (w) =>
            w is Positioned &&
            w.left == 0 &&
            w.top == 0 &&
            w.bottom == 0 &&
            w.width != null,
      ),
    );
    expect(t.widget<Positioned>(progress).width, 190);

    if (native) {
      // macOS reserves a title bar for dragging. Windows uses the mini content.
      final dragHandle = Platform.isMacOS
          ? find.byType(DragWindow)
          : find.text(title);
      await t.drag(dragHandle, const Offset(45, 0));
      expect(calls, hasLength(2));
      expect(calls.last.method, 'startDrag');
    }
    await t.tap(find.text('TOP'));
    await t.pump();
    expect(app.miniAlwaysOnTop, isFalse);
    if (native) {
      expect(calls.last.arguments['enabled'], isTrue);
      expect(calls.last.arguments['alwaysOnTop'], isFalse);
    }
    await t.tap(
      find.byWidgetPredicate((w) => w is Ico && w.name == 'chevron-up'),
    );
    if (native) {
      await t.pump();
      expect(calls.last.arguments['enabled'], isFalse);
      expect(mini, findsOneWidget);
    }
    t.view.physicalSize = normal;
    restored.complete(true);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(app.miniMode, isFalse);
    expect(enter, findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('failed resize leaves the normal window usable', (t) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => false,
    );
    final app = AppState();
    addTearDown(app.dispose);
    await app.toggleMiniMode();
    expect(app.miniMode, isFalse);
    await t.pump(const Duration(seconds: 2));
  }, skip: !native);
}
