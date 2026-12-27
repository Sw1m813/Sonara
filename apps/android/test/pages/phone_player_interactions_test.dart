import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart';
import 'package:sonara/extensions/karaoke_lyric_text.dart';
import 'package:sonara/music/lyric_formats.dart' show untimedLyricStart;
import 'package:sonara/pages/now_playing.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';
import 'package:sonara/ui.dart' show Ico, Tap;

import '../helpers/fakes.dart';
import 'pages_smoke_test.dart' show appFor, prepareEnv;

class _PhoneApp extends AppState {
  _PhoneApp() {
    clearQueue();
    queue = [fakeTrack('Demo', title: 'Morning', duration: 210000)];
    position = 12;
  }

  final lines = List.generate(
    64,
    (i) => LyricLine('Lyric line $i', 'Translation $i', i * 3000),
  );
  bool available = true;
  @override
  List<LyricLine> get lyricLines => available ? lines : const [];

  void changeAvailability(bool value) {
    available = value;
    notifyListeners();
  }
}

final _lyrics = find.byKey(const ValueKey('np-phone-lyrics'));
final _grip = find.byKey(const ValueKey('np-phone-grip'));
final _pill = find.byKey(const ValueKey('lyric-seek-pill'));
final _player = find.byType(NowPlayingPage);
final _pager = find.descendant(of: _player, matching: find.byType(PageView));

Future<_PhoneApp> _open(WidgetTester t, {bool lyrics = false}) async {
  setTestViewport(t, 390, 844);
  writePrefsJson({
    'phonePlayerTab': lyrics ? 'lyrics' : 'cover',
    'lyricOffsets': {},
  });
  final app = _PhoneApp();
  addTearDown(app.dispose);
  await t.pumpWidget(appFor(app, locale: const Locale('en')));
  app.openNowPlaying();
  await pumpFrames(t);
  return app;
}

Future<void> _capture(WidgetTester t) async {
  if (!const bool.fromEnvironment('GLASS_SCREENSHOTS')) return;
  final assets = t
      .widgetList<Image>(find.byType(Image))
      .map((w) => w.image)
      .whereType<AssetImage>()
      .toSet();
  await t.runAsync(
    () => Future.wait([
      for (final asset in assets) precacheImage(asset, t.element(_player)),
    ]),
  );
  await t.pump();
  final boundary = t.renderObject<RenderRepaintBoundary>(
    find.ancestor(of: _player, matching: find.byType(RepaintBoundary)).first,
  );
  final image = (boundary.debugLayer! as OffsetLayer).toImageSync(
    Offset.zero & boundary.size,
    pixelRatio: 1.5,
  );
  await t.runAsync(() async {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('build/capsule-phone-lyrics.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
  });
  image.dispose();
}

void main() {
  setUpAll(prepareEnv);
  group('phone player', () {
    for (final custom in [false, true]) {
      testWidgets(
        'light lyric pages respect explicit text colors, custom=$custom',
        (t) async {
          final previous = activeTheme;
          addTearDown(() => activeTheme = previous);
          const primary = Color(0xff384472);
          const secondary = Color(0xff5c4969);
          activeTheme = ActiveThemeStyle(
            isDefault: false,
            lyricsBackgroundColor: white,
            paletteMixStrength: 0,
            lyricsTextColor: custom ? primary : null,
            lyricsSecondaryTextColor: custom ? secondary : null,
          );
          await _open(t, lyrics: true);
          final lyric = t.widget<KaraokeLyricText>(
            find.byType(KaraokeLyricText),
          );
          expect(lyric.activeColor, custom ? primary : darkInk);
          final translation = t.widget<CjkText>(
            find.byWidgetPredicate(
              (w) => w is CjkText && w.data == 'Translation 4',
            ),
          );
          expect(
            translation.style!.color,
            custom ? secondary : darkInk.withValues(alpha: .85),
          );
        },
      );
    }

    testWidgets(
      'restores the last settled tab, even after songs without lyrics',
      (t) async {
        final app = await _open(t);
        expect(_grip, findsOneWidget);
        expect(
          find.descendant(
            of: _player,
            matching: find.byWidgetPredicate(
              (w) => w is Ico && w.name == 'chevron-down',
            ),
          ),
          findsNothing,
        );
        final viewport = t.getRect(_pager);
        expect(t.widget<PageView>(_pager).controller!.page, 0);
        final swipe = await t.startGesture(t.getCenter(_pager));
        await swipe.moveBy(const Offset(-28, 1));
        await swipe.moveBy(const Offset(-245, 7));
        await t.pump();
        expect(t.getRect(_pager), viewport);
        expect(t.widget<PageView>(_pager).controller!.page, greaterThan(.5));
        expect(readPrefsJson()['phonePlayerTab'], 'cover');
        await swipe.up();
        await pumpFrames(t);
        expect(app.phonePlayerTab, PhonePlayerTab.lyrics);
        expect(readPrefsJson()['phonePlayerTab'], 'lyrics');
        expect(_lyrics, findsOneWidget);
        expect(_pill, findsNothing);
        expect(find.byType(KaraokeLyricText), findsOneWidget);
        await t.tap(_grip);
        await pumpFrames(t);
        expect(_player, findsNothing);
        app.openNowPlaying();
        await pumpFrames(t);
        expect(t.widget<PageView>(_pager).controller!.page, 1);
        app.changeAvailability(false);
        await pumpFrames(t);
        expect(t.widget<PageView>(_pager).controller!.page, 0);
        expect(readPrefsJson()['phonePlayerTab'], 'lyrics');
        app.changeAvailability(true);
        await pumpFrames(t);
        expect(_lyrics, findsOneWidget);
        expect(createTestApp().phonePlayerTab, PhonePlayerTab.lyrics);
        await t.drag(_lyrics, const Offset(320, 9));
        await pumpFrames(t);
        expect(app.phonePlayerTab, PhonePlayerTab.cover);
        expect(readPrefsJson()['phonePlayerTab'], 'cover');
      },
    );

    testWidgets(
      'dragging the header follows the finger and can be cancelled or dismissed',
      (t) async {
        final app = await _open(t, lyrics: true);
        final touch = await t.startGesture(t.getCenter(_grip));
        await touch.moveBy(const Offset(0, 60));
        await t.pump();
        expect(t.getTopLeft(_player).dy, closeTo(60, .5));
        await touch.cancel();
        await pumpFrames(t);
        expect(app.npOpen, isTrue);
        expect(t.getTopLeft(_player).dy, 0);
        final release = await t.startGesture(t.getCenter(_grip));
        await release.moveBy(const Offset(0, 160));
        await t.pump();
        final dy = t.getTopLeft(_player).dy;
        expect(dy, closeTo(160, .5));
        await release.up();
        await t.pump();
        expect(t.getTopLeft(_player).dy, greaterThanOrEqualTo(dy - .5));
        await pumpFrames(t);
        expect(app.npOpen, isFalse);
        expect(_player, findsNothing);
      },
    );

    testWidgets(
      'new lyrics and system back cannot leave a partially dismissed player',
      (t) async {
        final app = await _open(t, lyrics: true);
        final touch = await t.startGesture(t.getCenter(_grip));
        await touch.moveBy(const Offset(0, 52));
        await t.pump();
        app.changeAvailability(false);
        await t.pump();
        await touch.up();
        await pumpFrames(t);
        expect(app.npOpen, isTrue);
        expect(t.getTopLeft(_player).dy, 0);
        final cover = await t.startGesture(t.getCenter(_pager));
        await cover.moveBy(const Offset(0, 80));
        await t.pump();
        app.closeNowPlaying();
        await t.pump();
        await cover.moveBy(const Offset(0, 45));
        await cover.up();
        await pumpFrames(t);
        expect(_player, findsNothing);
      },
    );

    testWidgets(
      'vertical lyrics move immediately, keep a held selection and seek only on tap',
      (t) async {
        final app = await _open(t, lyrics: true);
        final drag = await t.startGesture(t.getCenter(_lyrics));
        await drag.moveBy(const Offset(0, -128));
        await t.pump();
        await t.pump(const Duration(milliseconds: 150));
        expect(_pill, findsOneWidget);
        final selected = t.getRect(_pill);
        final preview = t.widget<Tap>(_pill).semanticLabel!;
        expect(preview, contains('0:18'));
        final row = find.byWidgetPredicate(
          (w) => w is CjkText && w.data == 'Lyric line 6',
        );
        final previous = t.widget(row);
        expect(t.getCenter(row).dy, closeTo(selected.center.dy, 1));
        await drag.moveBy(const Offset(0, -5));
        await t.pump();
        expect(t.getRect(_pill).top, closeTo(selected.top - 5, .01));
        expect(t.widget(row), same(previous));
        await t.pump(const Duration(seconds: 4));
        expect(_pill, findsOneWidget);
        expect(app.npOpen, isTrue);
        expect(app.position, 12);
        await _capture(t);
        await drag.up();
        await t.pump();
        await t.tap(_pill);
        await t.pump();
        expect(app.position, 18);
        expect(_pill, findsNothing);
        expect(find.byType(KaraokeLyricText), findsOneWidget);
      },
    );

    testWidgets(
      'preview respects the lyric offset, the start and the end of the track',
      (t) async {
        final app = await _open(t, lyrics: true);
        app.setLyricOffset(1200);
        await t.pump();
        expect(app.lyricSeekTime(0), 0);
        expect(app.lyricSeekTime(-1), isNull);
        expect(app.lyricSeekTime(64), isNull);
        await t.drag(_lyrics, const Offset(0, -135));
        await t.pump();
        expect(t.widget<Tap>(_pill).semanticLabel, contains('0:17'));
        await t.tap(_pill);
        await t.pump();
        expect(app.position, closeTo(16.8, .001));
        app.lines.last = const LyricLine('Outro', '', 240000);
        expect(app.lyricSeekTime(63), 210);
        app.setLyricOffset(0);
        await t.pump();
      },
    );

    testWidgets(
      'untimed lyrics do not offer a seek and browsing expires after release',
      (t) async {
        final app = await _open(t, lyrics: true);
        await t.drag(_lyrics, const Offset(0, 100));
        await t.pump();
        expect(_pill, findsOneWidget);
        expect(app.npOpen, isTrue);
        await t.pump(const Duration(milliseconds: 3100));
        expect(_pill, findsNothing);
        expect(find.byType(KaraokeLyricText), findsOneWidget);
        app.changeAvailability(false);
        await t.pump();
        app.lines.fillRange(
          0,
          app.lines.length,
          const LyricLine('Text', '', untimedLyricStart),
        );
        app.changeAvailability(true);
        await t.pump();
        await t.drag(_lyrics, const Offset(0, -110));
        await t.pump();
        expect(_pill, findsNothing);
        expect(app.npOpen, isTrue);
      },
    );
  }, skip: !mobileLayout);
}
