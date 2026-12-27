// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart';
import 'package:sonara/pages/library.dart';
import 'package:sonara/state.dart';

import 'pages_smoke_test.dart' show appFor, prepareEnv;

class _Albums extends AppState {
  @override
  final SourceLibrary library = SourceLibrary();
  int clicks = 0;
  int batches = 0;
}

final _bar = find.byWidgetPredicate(
  (widget) => widget is CustomPaint && widget.painter is TicksPainter,
);

Future<_Albums> _boot(
  WidgetTester t, {
  int count = 6,
  int sort = 1,
  Size size = const Size(1440, 900),
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final app = _Albums();
  addTearDown(app.dispose);
  app.library.albums = [
    for (var i = 0; i < count; i++)
      Album(
        id: '$i',
        title: String.fromCharCode(90 - i % 26),
        artist: 'Artist',
        cover: '',
        year: 2026 - i,
        spine: 48,
      ),
  ];
  app.shelfSort = sort;
  app.shelfId = '0';
  const channel = MethodChannel('yesplaymusic/window');
  final messenger = t.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'albumTicks') {
      app.clicks += call.arguments as int;
      app.batches++;
    }
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  await t.pumpWidget(appFor(app, child: const LibraryPage(tab: 'albums')));
  await t.pumpAndSettle();
  return app;
}

void main() {
  setUpAll(prepareEnv);

  testWidgets(
    'a direct drag over covers ticks during contact and not on release',
    (t) async {
      final app = await _boot(t);
      final at = t.getCenter(_bar) - const Offset(0, 260);
      final drag = TestPointer(4, PointerDeviceKind.trackpad);
      await t.sendEventToBinding(drag.panZoomStart(at));
      for (final dx in [-16.0, -130.0, -246.0]) {
        await t.sendEventToBinding(drag.panZoomUpdate(at, pan: Offset(dx, 0)));
        await t.pump(const Duration(milliseconds: 40));
      }
      expect(app.clicks, 2);
      await t.sendEventToBinding(drag.panZoomEnd());
      await t.pumpAndSettle();
      expect(app.shelfId, '2');
      expect(app.clicks, 2);
      final pressed = await t.startGesture(at, kind: PointerDeviceKind.mouse);
      await pressed.moveBy(const Offset(15, 0));
      await pressed.moveBy(const Offset(114, 0));
      await t.pump();
      expect(app.clicks, 3);
      await pressed.up();
      await t.pumpAndSettle();
      expect(app.shelfId, '1');
      expect(app.clicks, 3);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'a drag starts at the pressed stop without ticking through the jump',
    (t) async {
      final app = await _boot(t);
      final area = t.getRect(_bar);
      final p = await t.startGesture(
        area.centerLeft + Offset(area.width * .6, 0),
        kind: PointerDeviceKind.mouse,
      );
      await t.pump(const Duration(milliseconds: 800));
      await p.moveBy(Offset(area.width * .2, 0));
      await t.pump();
      expect(app.shelfId, '4');
      expect(app.clicks, 1);
      await p.moveBy(Offset(area.width * .4, 0));
      await t.pump();
      expect(app.shelfId, '5');
      expect(app.clicks, 2);
      await p.up();
      await t.pumpAndSettle();
      expect(app.shelfId, '5');
      expect(app.clicks, 2);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'a horizontal pan can return past its origin with slight vertical drift',
    (t) async {
      final app = await _boot(t);
      final at = t.getCenter(_bar);
      final p = TestPointer(3, PointerDeviceKind.trackpad);
      await t.sendEventToBinding(p.panZoomStart(at));
      for (final delta in const [Offset(-72, 4), Offset(-3, 5), Offset(5, 6)]) {
        await t.sendEventToBinding(p.panZoomUpdate(at, pan: delta));
        await t.pump(const Duration(milliseconds: 16));
      }
      await t.sendEventToBinding(p.panZoomEnd());
      await t.pumpAndSettle();
      expect(app.shelfId, '0');
      expect(app.clicks, 6);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'a pressed drag on a large library shows the chosen cover immediately',
    (t) async {
      final app = await _boot(t, count: 1000);
      final rect = t.getRect(_bar);
      final p = await t.startGesture(
        rect.centerLeft + const Offset(2, 0),
        kind: PointerDeviceKind.mouse,
      );
      for (final fraction in [.14, .35, .69, .88, .37]) {
        await p.moveTo(rect.centerLeft + Offset(rect.width * fraction, 0));
        await t.pump(const Duration(milliseconds: 16));
        final marker = t.widget<CustomPaint>(_bar).painter! as TicksPainter;
        expect(marker.curX / t.getSize(_bar).width, closeTo(fraction, .003));
        expect(int.parse(app.shelfId), closeTo(999 * fraction, 3));
        final cover = find.byKey(ValueKey(app.shelfId));
        expect(cover, findsOneWidget);
        expect(
          find.descendant(
            of: cover,
            matching: find.byWidgetPredicate(
              (w) => w is Opacity && w.opacity == 0,
            ),
            matchRoot: true,
          ),
          findsNothing,
        );
      }
      final last = app.shelfId;
      expect(app.batches, 5);
      await p.cancel();
      await t.pumpAndSettle();
      expect(app.shelfId, last);
      expect(t.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('a single album stays at its only stop when pressed or swiped', (
    t,
  ) async {
    final app = await _boot(t, count: 1);
    final rect = t.getRect(_bar);
    final p = await t.startGesture(
      rect.centerLeft + const Offset(2, 0),
      kind: PointerDeviceKind.mouse,
    );
    await p.moveTo(rect.center);
    await t.pump();
    expect((t.widget<CustomPaint>(_bar).painter as TicksPainter).curX, 0);
    await p.up();
    final trackpad = TestPointer(3, PointerDeviceKind.trackpad);
    await t.sendEventToBinding(trackpad.panZoomStart(rect.center));
    await t.sendEventToBinding(
      trackpad.panZoomUpdate(rect.center, pan: const Offset(-240, 0)),
    );
    await t.sendEventToBinding(trackpad.panZoomEnd());
    await t.pumpAndSettle();
    expect(app.shelfId, '0');
    expect(app.clicks, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('horizontal trackpad travel selects one album per step', (
    t,
  ) async {
    final app = await _boot(t);
    final at = t.getCenter(_bar);
    final pointer = TestPointer(1, PointerDeviceKind.trackpad);
    Future<void> move(double x) =>
        t.sendEventToBinding(pointer.panZoomUpdate(at, pan: Offset(x, 0)));
    final onMac = defaultTargetPlatform == TargetPlatform.macOS;
    await t.sendEventToBinding(pointer.panZoomStart(at));
    await move(-8);
    await move(-22);
    expect(app.shelfId, '0');
    expect(app.clicks, 0);
    // Multiple events may arrive between frames. Don't lose partial travel.
    await move(-24);
    await move(-72);
    await t.pump();
    expect(app.shelfId, '3');
    expect(app.clicks, onMac ? 3 : 0);
    await move(-242);
    await move(-280);
    await t.pump();
    expect(app.shelfId, '5');
    expect(app.clicks, onMac ? 5 : 0);
    await move(-256);
    await t.sendEventToBinding(pointer.panZoomEnd());
    await t.pumpAndSettle();
    expect(app.shelfId, '4');
    expect(app.clicks, onMac ? 6 : 0);
    expect(t.takeException(), isNull);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets(
    'pressed trackpad drag scrubs live and clamps outside the ruler',
    (t) async {
      final app = await _boot(t, sort: 0, size: const Size(1280, 800));
      final rect = t.getRect(_bar);
      Offset point(double fraction) =>
          Offset(rect.left + rect.width * fraction, rect.center.dy);
      // macOS reports a pressed Force Touch drag as a primary mouse drag.
      final drag = await t.startGesture(
        point(.99),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(point(.60));
      await t.pump();
      expect(app.shelfId, '2');
      expect(app.clicks, 2);
      await drag.moveTo(point(.60));
      await drag.moveTo(point(-.1));
      await drag.moveTo(point(-.2));
      await t.pump();
      expect(app.shelfId, '5');
      expect(app.clicks, 5);
      await drag.moveTo(point(.2));
      await t.pump();
      expect(app.shelfId, '4');
      await drag.up();
      await t.pumpAndSettle();
      expect(app.shelfId, '4');
      expect(app.clicks, 6);
      await t.tapAt(point(.99));
      await t.pumpAndSettle();
      expect(app.shelfId, '0');
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.pumpAndSettle();
      expect(app.shelfId, '1');
      expect(app.clicks, 6);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('vertical pans, zoom and separate partial gestures stay quiet', (
    t,
  ) async {
    final app = await _boot(t);
    final at = t.getCenter(_bar);
    final p = TestPointer(2, PointerDeviceKind.trackpad);
    for (final (delta, scale) in const [
      (Offset(-44, 200), 1.0),
      (Offset(-80, 0), 1.25),
      (Offset(-18, 1), 1.0),
      (Offset(-14, 0), 1.0),
    ]) {
      await t.sendEventToBinding(p.panZoomStart(at));
      await t.sendEventToBinding(p.panZoomUpdate(at, pan: delta, scale: scale));
      await t.sendEventToBinding(p.panZoomEnd());
    }
    await t.pumpAndSettle();
    expect(app.shelfId, '0');
    expect(app.clicks, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    'horizontal scroll signals use scroll direction and ignore vertical wheels',
    (t) async {
      final app = await _boot(t);
      final at = t.getCenter(_bar);
      Future<void> scroll(
        Offset delta, {
        PointerDeviceKind kind = PointerDeviceKind.trackpad,
      }) => t.sendEventToBinding(
        PointerScrollEvent(position: at, scrollDelta: delta, kind: kind),
      );
      await scroll(const Offset(0, 120));
      await scroll(const Offset(3, 60));
      expect(app.shelfId, '0');
      await scroll(const Offset(12, 1));
      await scroll(const Offset(12, 0));
      await t.pump();
      expect(app.shelfId, '1');
      expect(app.clicks, 1);
      await scroll(const Offset(-40, 0), kind: PointerDeviceKind.mouse);
      await t.pumpAndSettle();
      expect(app.shelfId, '0');
      expect(app.clicks, 1);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
