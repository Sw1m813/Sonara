// Now Playing page: the cover on the right scales with window size, stays out of the lyrics area on the left, and is vertically centered on the right when space is tight.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderBox, RenderParagraph;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/data.dart';
import 'package:sonara/extensions/karaoke_lyric_text.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/music/source.dart';
import 'package:sonara/pages/now_playing.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';
import 'package:sonara/ui.dart' show Cover, Ico, Scrubber;

import '../helpers/fakes.dart';
import '../helpers/hover_row.dart';
import 'pages_smoke_test.dart' show appFor, prepareEnv;

Source _lyricsSource(String lrc) => StubSource(
  id: 'test',
  name: 'Test',
  ops: const {Op.lyrics},
  onLyrics: (_) async => m.Lyrics(lrc: lrc),
);

void main() {
  late AppState app;

  setUpAll(prepareEnv);

  setUp(() {
    app = AppState();
    app.clearQueue();
    app.playList(const [
      Track(
        title: '测试歌曲',
        artist: '测试歌手',
        album: '测试专辑',
        cover: '',
        seconds: 200,
      ),
    ]);
  });

  Future<Rect> measureCover(WidgetTester t, Size window) async {
    t.view.physicalSize = window;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(appFor(app));
    app.openNowPlaying(NpTab.lyrics);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(t.takeException(), isNull);
    final cover = find.descendant(
      of: find.byType(NowPlayingPage),
      matching: find.byType(Cover),
    );
    expect(cover, findsOneWidget);
    return t.getRect(cover);
  }

  testWidgets('queue hover bounds include both sides of the cover', (t) async {
    addTearDown(app.dispose);
    setTestViewport(t, 1280, 800);
    app.playList([
      for (var i = 0; i < 24; i++)
        Track.of(
          m.Track(
            id: 'q$i',
            source: 'nosrc',
            name: 'Queue item $i',
            duration: 180000,
          ),
        ),
    ], shuffled: false);
    await t.pumpWidget(appFor(app));
    app.openNowPlaying(NpTab.queue);
    await pumpFrames(t);
    final cover = find
        .descendant(
          of: find.byType(NowPlayingPage),
          matching: find.byWidgetPredicate((w) => w is Cover && w.w == 45),
        )
        .first;
    expect(cover, findsOneWidget);
    final bounds = expectHoverRow(t, cover);
    expect(t.getRect(cover).left, closeTo(40, .01));
    expect(t.getRect(cover).left - bounds.left, closeTo(10, .01));
  });

  testWidgets('右侧封面随窗口宽高自适应且不侵入左侧歌词区，受限时垂直居中', (t) async {
    addTearDown(app.dispose);
    final r1280 = await measureCover(t, const Size(1280, 800));
    final r1440 = await measureCover(t, const Size(1440, 900));
    final r1920 = await measureCover(t, const Size(1920, 1080));
    final rNarrowTall = await measureCover(t, const Size(1280, 1200));

    // Grows with larger windows and shrinks at the minimum window size to stay clear of the lyrics area (x = 820)
    expect(r1280.width, lessThan(r1440.width));
    expect(r1440.width, lessThan(r1920.width));
    expect(r1280.left, greaterThan(820));
    expect(r1440.left, greaterThan(820));
    expect(r1920.left, greaterThan(820));

    // In a narrow, tall window it's width-constrained and can't grow, so it should be vertically centered within [80, H - 110] on the right
    expect(rNarrowTall.width, closeTo(r1280.width, 1.0));
    const expectedCenterY = 80.0 + (1200.0 - 80.0 - 110.0) / 2;
    expect(rNarrowTall.center.dy, closeTo(expectedCenterY, 2.0));
  });

  testWidgets(
    'full Now Playing progress is inside a dedicated repaint boundary',
    (t) async {
      addTearDown(app.dispose);
      setTestViewport(t, 1280, 800);

      await t.pumpWidget(appFor(app));
      app.openNowPlaying(NpTab.lyrics);
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(t.takeException(), isNull);

      final page = find.byType(NowPlayingPage);
      final scrubber = find.descendant(
        of: page,
        matching: find.byType(Scrubber),
      );
      expect(scrubber, findsOneWidget);

      Element? boundaryElement;
      scrubber.evaluate().single.visitAncestorElements((element) {
        if (element.widget is RepaintBoundary) {
          boundaryElement = element;
          return false;
        }
        return true;
      });
      expect(boundaryElement, isNotNull);
      final boundarySize = (boundaryElement!.renderObject as RenderBox).size;
      expect(boundarySize.height, closeTo(50, 0.01));
      expect(boundarySize.width, lessThan(1000));
    },
  );

  testWidgets(
    'position ticks within one lyric line do not rebuild lyric rows',
    (t) async {
      addTearDown(app.dispose);
      app.sources.add(_lyricsSource('[00:00.00]Line one\n[00:20.00]Line two'));
      app.playList(const [
        Track(
          title: 'Line Rebuild',
          artist: 'Artist',
          album: 'Album',
          cover: '',
          seconds: 60,
          ref: m.Track(
            id: 'line-rebuild',
            name: 'Line Rebuild',
            source: 'test',
            duration: 60000,
          ),
        ),
      ]);

      setTestViewport(t, 1440, 900);

      await t.pumpWidget(appFor(app));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await t.pump(const Duration(milliseconds: 350));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      expect(app.lyricLines, hasLength(2));

      app.openNowPlaying(NpTab.lyrics);
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(t.takeException(), isNull);

      final page = find.byType(NowPlayingPage);
      final lineOne = find.descendant(
        of: page,
        matching: find.byWidgetPredicate(
          (w) => w is KaraokeLyricText && w.text == 'Line one',
        ),
      );
      expect(lineOne, findsOneWidget);
      final lyricElement = lineOne.evaluate().single;
      final originalWidget = lyricElement.widget;

      Element? lyricsBoundaryElement;
      lyricElement.visitAncestorElements((element) {
        if (element.widget is RepaintBoundary) {
          lyricsBoundaryElement = element;
          return false;
        }
        return true;
      });
      expect(lyricsBoundaryElement, isNotNull);
      final lyricsBoundarySize =
          (lyricsBoundaryElement!.renderObject as RenderBox).size;
      // Reserve only the measured glow outside the 780px lyric column.
      // The 760px text width leaves 20px of the right gutter inside it.
      final bleed = app.karaokeGlowEnabled
          ? KaraokeLyricText.glowBleed(app.karaokeGlowRadius)
          : 0.0;
      final gutter = (bleed - 20).clamp(40.0, 124.0);
      // The shaped paragraph is only as wide as its text. Its row keeps
      // the full wrapping width and the same tap area for short lyrics.
      final row = find
          .ancestor(of: lineOne, matching: find.byType(AnimatedOpacity))
          .first;
      expect(t.getSize(row).width, 760);
      expect(t.getSize(lineOne).width, lessThan(t.getSize(row).width));
      expect(lyricsBoundarySize.width, 780 + 2 * gutter);
      expect(lyricsBoundarySize.width, lessThan(1440));
      expect(lyricsBoundarySize.height, greaterThan(200));

      app.position = 4;
      await t.pump();
      expect(app.lyricIndex, 0);
      expect(identical(lyricElement.widget, originalWidget), isTrue);
      expect(
        find.descendant(of: page, matching: find.text('0:04')),
        findsOneWidget,
      );

      app.position = 20;
      await t.pump();
      expect(app.lyricIndex, 1);
      // Crossing the cue replaces the active karaoke text with an inactive row.
      expect(lyricElement.mounted, isFalse);
      expect(lineOne, findsNothing);
      expect(
        find.descendant(
          of: page,
          matching: find.byWidgetPredicate(
            (w) => w is KaraokeLyricText && w.text == 'Line two',
          ),
        ),
        findsOneWidget,
      );
      await t.pump(const Duration(milliseconds: 2200));
    },
  );

  testWidgets('底部播放栏与正在播放页循环按钮支持三态切换并切换单曲循环图标', (t) async {
    addTearDown(app.dispose);
    setTestViewport(t, 1280, 800);

    app.playList([
      Track.of(
        const m.Track(
          id: 't1',
          name: '测试歌曲',
          source: 'nosrc',
          duration: 200000,
        ),
      ),
    ]);
    app.setLoopMode(LoopMode.off);

    await t.pumpWidget(appFor(app));
    await t.pump(const Duration(milliseconds: 400));

    Finder repeatIco(String name) =>
        find.byWidgetPredicate((w) => w is Ico && w.name == name);

    // 1. off -> all
    expect(repeatIco('repeat'), findsOneWidget);
    expect(repeatIco('repeat-one'), findsNothing);
    await t.tap(repeatIco('repeat'));
    await t.pump(const Duration(milliseconds: 100));
    expect(app.repeatMode, LoopMode.all);
    expect(repeatIco('repeat'), findsOneWidget);
    expect(repeatIco('repeat-one'), findsNothing);

    // 2. all -> one
    await t.tap(repeatIco('repeat'));
    await t.pump(const Duration(milliseconds: 100));
    expect(app.repeatMode, LoopMode.one);
    expect(repeatIco('repeat-one'), findsOneWidget);
    expect(repeatIco('repeat'), findsNothing);

    // NowPlaying page also shows repeat-one icon and cycles back to off
    app.openNowPlaying(NpTab.lyrics);
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    final npRepeatOne = find.descendant(
      of: find.byType(NowPlayingPage),
      matching: repeatIco('repeat-one'),
    );
    expect(npRepeatOne, findsOneWidget);

    // 3. one -> off
    await t.tap(npRepeatOne);
    await t.pump(const Duration(milliseconds: 100));
    expect(app.repeatMode, LoopMode.off);
    expect(
      find.descendant(
        of: find.byType(NowPlayingPage),
        matching: repeatIco('repeat'),
      ),
      findsOneWidget,
    );
    await t.pump(const Duration(milliseconds: 400));
  });

  testWidgets(
    'long track artist credits stay within left column and ellipsize',
    (t) async {
      addTearDown(app.dispose);
      setTestViewport(t, 1280, 800);

      final artists = [
        for (var i = 1; i <= 25; i++)
          m.Artist(id: 'a$i', name: 'Guest Artist $i'),
      ];
      final track = Track.of(
        m.Track(
          id: 't-many',
          name: '测试多歌手歌曲',
          source: 'nosrc',
          artists: artists,
          duration: 200000,
        ),
      );
      app.playList([track]);

      await t.pumpWidget(appFor(app));
      // Queue tab shows the compact _TrackInfo header at the top of the 780px left column
      app.openNowPlaying(NpTab.queue);
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }

      expect(t.takeException(), isNull);
      final artistText = find.descendant(
        of: find.byType(NowPlayingPage),
        matching: find.text(track.artist),
      );
      expect(artistText, findsOneWidget);
      // Left column is positioned at left: 40, width: 780 -> right edge <= 820
      expect(t.getTopRight(artistText).dx, lessThanOrEqualTo(820));
      final paragraph = t.renderObject<RenderParagraph>(artistText);
      expect(paragraph.maxLines, 1);
      expect(paragraph.overflow, TextOverflow.ellipsis);
      expect(paragraph.didExceedMaxLines, isTrue);
    },
  );

  testWidgets(
    'first lyric stays unhighlighted in Now Playing and hidden in mini-player before its timestamp',
    (t) async {
      addTearDown(app.dispose);
      // All tests in test/pages share one prefs.json; restore miniLyric when done.
      final prefsFile = File(p.join(AppState.supportDir(), 'prefs.json'));
      addTearDown(() {
        if (!prefsFile.existsSync()) return;
        final prefs = jsonDecode(prefsFile.readAsStringSync()) as Map;
        prefs.remove('miniLyric');
        prefsFile.writeAsStringSync(jsonEncode(prefs));
      });

      const firstLine = 'Twenty-five seconds in, first lyric line';
      const secondLine = 'At forty seconds, second lyric line';
      app.sources.add(
        _lyricsSource('[00:25.00]$firstLine\n[00:40.00]$secondLine'),
      );
      app.playList(const [
        Track(
          title: 'Intro Track',
          artist: 'Artist',
          album: 'Album',
          cover: '',
          seconds: 90,
          ref: m.Track(
            id: 'intro-1',
            name: 'Intro Track',
            source: 'test',
            duration: 90000,
          ),
        ),
      ]);
      app.miniLyric = true;

      setTestViewport(t, 1440, 900);

      await t.pumpWidget(appFor(app));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(app.lyricLines, hasLength(2));

      // Before the first timestamp (0:03 < 0:25): no active cue, mini-player hides the lyric.
      app.seekTo(3);
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(app.lyricIndex, -1);
      final miniLyricOpacity = t.widget<AnimatedOpacity>(
        find.descendant(
          of: find.byKey(const ValueKey('lyric')),
          matching: find.byType(AnimatedOpacity),
        ),
      );
      expect(miniLyricOpacity.opacity, 0);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('lyric')),
          matching: find.text(firstLine),
        ),
        findsNothing,
      );

      // Open Now Playing at 0:03: upcoming lines are shown dimmed and un-enlarged, and scrolling works.
      app.openNowPlaying(NpTab.lyrics);
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(t.takeException(), isNull);

      final firstText = find.descendant(
        of: find.byType(NowPlayingPage),
        matching: find.byWidgetPredicate(
          (w) => w is CjkText && w.data == firstLine,
        ),
      );
      expect(firstText, findsOneWidget);

      AnimatedOpacity rowOpacity() => t.widget<AnimatedOpacity>(
        find
            .ancestor(of: firstText, matching: find.byType(AnimatedOpacity))
            .first,
      );
      Transform rowTransform() => t.widget<Transform>(
        find.ancestor(of: firstText, matching: find.byType(Transform)).first,
      );

      expect(rowOpacity().opacity, closeTo(0.5, 0.01));
      expect(rowTransform().transform.storage[0], closeTo(0.55, 0.01));

      // Wheel scroll during the intro should browse without throwing.
      final center = t.getCenter(firstText);
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      t.binding.handlePointerEvent(pointer.hover(center));
      t.binding.handlePointerEvent(pointer.scroll(const Offset(0, 40)));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);

      // Tapping the first line seeks to its timestamp (0:25) and highlights/enlarges it.
      await t.tap(firstText);
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(app.position, closeTo(25, 0.01));
      expect(app.lyricIndex, 0);
      expect(rowOpacity().opacity, closeTo(1.0, 0.01));
      // Keep the karaoke state mounted but paint full-size glyphs directly.
      expect(rowTransform().transform.isIdentity(), isTrue);
      expect(rowTransform().filterQuality, isNull);

      // Closing Now Playing at 0:25 shows the active line in the mini-player.
      app.closeNowPlaying();
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      final activeMiniOpacity = t.widget<AnimatedOpacity>(
        find.descendant(
          of: find.byKey(const ValueKey('lyric')),
          matching: find.byType(AnimatedOpacity),
        ),
      );
      expect(activeMiniOpacity.opacity, 1);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('lyric')),
          matching: find.text(firstLine),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('long lyrics build only the visible window and remain scrollable', (
    t,
  ) async {
    addTearDown(app.dispose);
    String stamp(int seconds) =>
        '[${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}.00]';
    final lrc = [for (var i = 0; i < 160; i++) '${stamp(i)}Virtual line $i']
        .join('\n');
    app.sources.add(_lyricsSource(lrc));
    app.playList(const [
      Track(
        title: 'Virtualized Lyrics',
        artist: 'Artist',
        album: 'Album',
        cover: '',
        seconds: 240,
        ref: m.Track(
          id: 'virtualized-lyrics',
          name: 'Virtualized Lyrics',
          source: 'test',
          duration: 240000,
        ),
      ),
    ]);

    setTestViewport(t, 1440, 900);

    await t.pumpWidget(appFor(app));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump(const Duration(milliseconds: 350));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    expect(app.lyricLines, hasLength(160));

    app.openNowPlaying(NpTab.lyrics);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(t.takeException(), isNull);

    Finder lyricRow(String text) => find.byWidgetPredicate(
      (w) => w is CjkText && w.style?.fontSize == 40 && w.data == text,
    );
    int builtRows() => t
        .widgetList<CjkText>(find.byType(CjkText))
        .where(
          (w) =>
              w.style?.fontSize == 40 &&
              (w.data ?? '').startsWith('Virtual line '),
        )
        .length;
    expect(builtRows(), greaterThan(0));
    expect(builtRows(), lessThan(60));
    expect(lyricRow('Virtual line 100'), findsNothing);
    expect(lyricRow('Virtual line 0'), findsOneWidget);

    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    t.binding.handlePointerEvent(
      pointer.hover(t.getCenter(lyricRow('Virtual line 0'))),
    );
    bool line100InViewport() {
      final line = lyricRow('Virtual line 100');
      if (line.evaluate().isEmpty) return false;
      final y = t.getRect(line).center.dy;
      // The lyrics viewport is below the 232px header and above the bottom bar.
      return y > 240 && y < 790;
    }

    for (var i = 0; i < 60 && !line100InViewport(); i++) {
      t.binding.handlePointerEvent(pointer.scroll(const Offset(0, 50)));
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(line100InViewport(), isTrue);

    await t.tap(lyricRow('Virtual line 100'));
    for (var i = 0; i < 21; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(app.position, closeTo(100, 0.01));
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'lyricIndex returns -1 when empty and 0 at t=0 for [00:00.00] lyrics',
    (t) async {
      addTearDown(app.dispose);
      expect(app.lyricIndex, -1);

      app.sources.add(
        _lyricsSource('[00:00.00]Starts immediately\n[00:10.00]Next'),
      );
      app.playList(const [
        Track(
          title: 'Immediate',
          artist: 'Artist',
          album: 'Album',
          cover: '',
          seconds: 60,
          ref: m.Track(
            id: 'imm-1',
            name: 'Immediate',
            source: 'test',
            duration: 60000,
          ),
        ),
      ]);
      // Let audioCache.get settle, advance past the 300ms debounce, then let lyrics load.
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await t.pump(const Duration(milliseconds: 350));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      expect(app.lyricLines, hasLength(2));
      expect(app.position, 0);
      expect(app.lyricIndex, 0);
      app.seekTo(10);
      expect(app.lyricIndex, 1);
      await t.pump(const Duration(seconds: 2));
    },
  );

  testWidgets('blank LRC cues clear the highlight without adding rows', (
    t,
  ) async {
    addTearDown(app.dispose);
    // All tests in test/pages share one prefs.json; restore miniLyric when done.
    final prefsFile = File(p.join(AppState.supportDir(), 'prefs.json'));
    addTearDown(() {
      if (!prefsFile.existsSync()) return;
      final prefs = jsonDecode(prefsFile.readAsStringSync()) as Map;
      prefs.remove('miniLyric');
      prefsFile.writeAsStringSync(jsonEncode(prefs));
    });

    const before = 'Last line before the break';
    const after = 'First line after the break';
    app.sources.add(
      _lyricsSource(
        '[00:00.00]Opening line\n'
        '[00:05.00]$before\n'
        '[00:10.00]\n'
        '[00:12.00]   \n'
        '[00:15.00]$after\n'
        '[00:20.00]',
      ),
    );
    app.playList(const [
      Track(
        title: 'Interlude',
        artist: 'Artist',
        album: 'Album',
        cover: '',
        seconds: 60,
        ref: m.Track(
          id: 'interlude-1',
          name: 'Interlude',
          source: 'test',
          duration: 60000,
        ),
      ),
    ]);
    app.miniLyric = true;
    setTestViewport(t, 1440, 900);
    await t.pumpWidget(appFor(app));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump(const Duration(milliseconds: 350));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    expect(app.lyricLines.map((line) => line.text), [
      'Opening line',
      before,
      after,
    ]);

    app.seekTo(9.999);
    expect(app.lyricIndex, 1);
    app.openNowPlaying(NpTab.lyrics);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final beforeText = find.descendant(
      of: find.byType(NowPlayingPage),
      matching: find.byWidgetPredicate((w) => w is CjkText && w.data == before),
    );
    AnimatedOpacity rowOpacity() => t.widget<AnimatedOpacity>(
      find
          .ancestor(of: beforeText, matching: find.byType(AnimatedOpacity))
          .first,
    );
    expect(rowOpacity().opacity, 1);
    final anchor = t.getTopLeft(beforeText).dy;

    app.seekTo(10);
    expect(app.lyricIndex, -1);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(rowOpacity().opacity, 0.5);
    expect(t.getTopLeft(beforeText).dy, closeTo(anchor, 0.01));

    app.seekTo(14.999);
    expect(app.lyricIndex, -1);
    app.closeNowPlaying();
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final miniLyric = find.byKey(const ValueKey('lyric'));
    expect(
      find.descendant(of: miniLyric, matching: find.text(before)),
      findsNothing,
    );

    app.seekTo(15);
    expect(app.lyricIndex, 2);
    await t.pump();
    expect(
      find.descendant(of: miniLyric, matching: find.text(after)),
      findsOneWidget,
    );
    app.seekTo(20);
    expect(app.lyricIndex, -1);
    await t.pump(const Duration(seconds: 2));
  });
}
