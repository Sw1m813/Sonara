import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/cover_color.dart';
import 'package:sonara/data.dart';
import 'package:sonara/extensions/theme_controller.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/pages/album.dart';
import 'package:sonara/pages/common.dart';
import 'package:sonara/shell.dart';
import 'package:sonara/state.dart';
import 'package:sonara/ui.dart';

import 'pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);

  testWidgets(
    'album wash reaches behind the Mac title bar without moving controls',
    (t) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      const window = MethodChannel('yesplaymusic/window');
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        window,
        (call) async => call.method == 'titlebarHeight' ? 32 : null,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(window, null));
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      app.themeEngine.prefs = const ThemeEnginePrefs(glassMode: GlassMode.off);
      app.libraryAlbums = const [
        Album(
          id: 'wash',
          title: 'Album',
          artist: 'Artist',
          cover: '',
          year: 2026,
          spine: 0,
        ),
      ];
      app.open(AppState.albumRoute('wash'));
      final key = GlobalKey();
      await t.pumpWidget(
        appFor(
          app,
          child: RepaintBoundary(key: key, child: const Shell()),
        ),
      );
      await t.pumpAndSettle();
      final back = find.descendant(
        of: find.byType(AlbumPage),
        matching: find.byType(BackBtn),
      );
      Future<void> check(double inset) async {
        expect(t.getTopLeft(back).dy, inset + 20);
        expect(back.hitTestable(), findsOneWidget);
        // Check painted pixels, since a correctly sized wash can still be clipped.
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = boundary.toImageSync();
        final bytes = await t.runAsync(
          () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        final width = image.width;
        image.dispose();
        for (final x in [16, 640, 1250]) {
          final rgba = bytes!.getUint32(4 * (2 * width + x));
          final sample = Color(0xff000000 | (rgba >> 8));
          expect(
            sample,
            isSameColorAs(CoverPalette.fallback.deep, threshold: 2 / 255),
            reason: 'Top edge at x=$x with title bar height $inset',
          );
        }
      }

      await check(32);
      for (final height in [0, 44]) {
        await messenger.handlePlatformMessage(
          window.name,
          window.codec.encodeMethodCall(MethodCall('titlebarHeight', height)),
          (_) {},
        );
        await t.pumpAndSettle();
        await check(height.toDouble());
      }
    },
    skip: !Platform.isMacOS,
  );

  testWidgets('album info fits above the mini player at 1280×800', (t) async {
    t.view.physicalSize = const Size(1280, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    final app = AppState()..clearQueue();
    addTearDown(app.dispose);
    app.libraryAlbums = const [
      Album(
        id: 'test-album',
        title: 'WWWW WWWW',
        artist: 'Test Artist',
        cover: '',
        year: 2024,
        spine: 0,
      ),
    ];
    app.open(AppState.albumRoute('test-album'));
    await t.pumpWidget(appFor(app));
    await t.pumpAndSettle();

    final album = find.byType(AlbumPage);
    final cover = find.descendant(of: album, matching: find.byType(Cover));
    final back = find.descendant(of: album, matching: find.byType(BackBtn));
    final actions = [
      find.descendant(of: album, matching: find.byType(PlayPill)),
      for (final icon in ['heart', 'more'])
        find.descendant(
          of: album,
          matching: find.byWidgetPredicate(
            (w) => w is RoundBtn && w.icon == icon,
          ),
        ),
    ];
    final initialRects = actions.map(t.getRect).toList();
    final initialCover = t.getRect(cover);
    final initialBack = t.getRect(back);
    expect(initialCover.size, const Size.square(400));

    t.view.physicalSize = const Size(1280, 800);
    await t.pumpAndSettle();
    for (final (i, action) in actions.indexed) {
      expect(t.getRect(action), initialRects[i]);
      expect(action.hitTestable(), findsOneWidget);
    }

    app.addToQueue(Track.of(const m.Track(id: 'test-song', name: 'Test Song')));
    await t.pumpAndSettle();
    final volume = find.descendant(
      of: find.byType(MiniPlayer),
      matching: find.byType(VolumeSeg),
    );
    final playerTop =
        t.getBottomLeft(volume).dy - t.widget<VolumeSeg>(volume).base;
    for (final action in actions) {
      expect(t.getBottomLeft(action).dy, lessThanOrEqualTo(playerTop));
      expect(action.hitTestable(), findsOneWidget);
    }
    expect(t.getRect(back), initialBack);
    expect(back.hitTestable(), findsOneWidget);
    final compactCover = t.getRect(cover);
    expect(compactCover.topLeft, initialCover.topLeft);
    expect(compactCover.width, inExclusiveRange(160, 400));
    expect(compactCover.height, compactCover.width);
    expect(compactCover.bottom, lessThan(t.getTopLeft(actions.first).dy));

    t.view.physicalSize = const Size(1280, 1000);
    await t.pumpAndSettle();
    expect(t.getRect(cover), initialCover);
    expect(t.getRect(back), initialBack);
    for (final (i, action) in actions.indexed) {
      expect(t.getRect(action), initialRects[i]);
      expect(action.hitTestable(), findsOneWidget);
    }
  });
}
