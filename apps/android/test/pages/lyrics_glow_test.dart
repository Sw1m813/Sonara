import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart';
import 'package:sonara/extensions/karaoke_lyric_text.dart';
import 'package:sonara/pages/now_playing.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';
import 'package:sonara/ui/frame_clock.dart';
import 'package:sonara/ui/tap.dart';

import '../helpers/fakes.dart';
import 'pages_smoke_test.dart' show appFor, prepareEnv;

class _LyricsApp extends AppState {
  // This fixture has no native engine to report its first playback sample.
  @override
  bool get lyricClockRunning => playing;

  @override
  List<LyricLine> get lyricLines => const [
    LyricLine('作曲', '', 0, null, 5000, [
      LyricWordSpan('作', 1000, 3000),
      LyricWordSpan('曲', 3000, 5000),
    ]),
    LyricLine('编曲', 'Arrangement', 5000, null, 9000, [
      LyricWordSpan('编', 5000, 7000),
      LyricWordSpan('曲', 7000, 9000),
    ]),
  ];
}

class _WrappedLyricsApp extends AppState {
  static const subtitle = '第一行翻译\nSecond translated line';

  @override
  List<LyricLine> get lyricLines => const [
    LyricLine('作曲与编曲\nSecond line\nThird line', subtitle, 0),
    LyricLine('Next', '下一句', 9000),
  ];
}

class _LongLastLine extends AppState {
  _LongLastLine(int lines)
    : lyricLines = [
        LyricLine('原文\n第二行\n第三行\n第四行', List.filled(lines, '翻译').join('\n'), 0),
      ];

  @override
  final List<LyricLine> lyricLines;
}

void main() {
  setUpAll(prepareEnv);
  testWidgets('translation stays inside the lyric row during playback', (
    t,
  ) async {
    final app = _WrappedLyricsApp()..clearQueue();
    addTearDown(app.dispose);
    setTestViewport(t, mobileLayout ? 390 : 1280, mobileLayout ? 844 : 800);
    await t.pumpWidget(appFor(app, child: const NowPlayingPage()));
    if (mobileLayout) {
      await t.drag(find.byType(PageView), const Offset(-300, 0));
    }
    await pumpFrames(t);
    final sub = find.text(_WrappedLyricsApp.subtitle);
    final row = find.ancestor(of: sub, matching: find.byType(Tap)).first;
    expect(
      t.getRect(row).bottom,
      greaterThanOrEqualTo(t.getRect(sub).bottom - .1),
    );
    expect(sub.hitTestable(), findsOneWidget);
  });

  testWidgets(
    'large multiline lyrics and translation fit above the lower fade',
    (t) async {
      final app = _WrappedLyricsApp()..clearQueue();
      addTearDown(app.dispose);
      final original = activeTheme;
      addTearDown(() => activeTheme = original);
      activeTheme = const ActiveThemeStyle(
        hasLyricsFontSizeOverride: true,
        lyricsFontSize: 56,
        translationScale: .5,
      );
      setTestViewport(t, 1280, 720);
      await t.pumpWidget(appFor(app, child: const NowPlayingPage()));
      await pumpFrames(t);
      final top = t.getRect(find.byType(KaraokeLyricText)).top;
      final sub = t.getRect(find.text(_WrappedLyricsApp.subtitle));
      const viewport = 720 - 232 - 110;
      expect(top, greaterThanOrEqualTo(232 + viewport * .08));
      expect(sub.bottom, lessThanOrEqualTo(232 + viewport * .86 + .1));
      expect(t.takeException(), isNull);
    },
    skip: mobileLayout,
  );

  for (final manyLines in [false, true]) {
    testWidgets('oversized final lyric can be read (scroll = $manyLines)', (
      t,
    ) async {
      final app = _LongLastLine(manyLines ? 14 : 3)
        ..clearQueue()
        ..simulateKaraokeLrc = false;
      addTearDown(app.dispose);
      final original = activeTheme;
      addTearDown(() => activeTheme = original);
      activeTheme = const ActiveThemeStyle(
        hasLyricsFontSizeOverride: true,
        lyricsFontSize: 56,
        translationScale: .5,
      );
      setTestViewport(t, 1280, 720);
      await t.pumpWidget(appFor(app, child: const NowPlayingPage()));
      await pumpFrames(t);
      final translation = find.text(app.lyricLines.single.trans);
      const bottom = 232 + (720 - 232 - 110) * .86;
      final before = t.getRect(translation);
      if (manyLines) {
        expect(before.height, greaterThan(350));
        await t.sendEventToBinding(
          const PointerScrollEvent(
            position: Offset(220, 390),
            scrollDelta: Offset(0, 1800),
          ),
        );
        await pumpFrames(t);
        expect(t.getRect(translation).bottom, greaterThan(bottom - 20));
      }
      expect(t.getRect(translation).bottom, lessThanOrEqualTo(bottom + .1));
      if (!manyLines) {
        // A taller window must restore the chosen font size. Shrinking
        // back should fit again without accumulating scale or drift.
        t.view.physicalSize = const Size(1280, 1024);
        await pumpFrames(t);
        final expanded = t.getRect(translation);
        expect(expanded.height, greaterThan(before.height));
        expect(
          expanded.bottom,
          lessThanOrEqualTo(232 + (1024 - 232 - 110) * .86),
        );
        t.view.physicalSize = const Size(1280, 720);
        await pumpFrames(t);
        expect(t.getRect(translation).height, closeTo(before.height, .1));
        expect(t.getRect(translation).bottom, closeTo(before.bottom, .1));
      }
      expect(t.takeException(), isNull);
    }, skip: mobileLayout);
  }

  testWidgets(
    'stalled playback stops requesting karaoke frames until a new position',
    (t) async {
      final app = _LyricsApp()
        ..clearQueue()
        ..playing = true
        ..position = 1.1;
      addTearDown(app.dispose);
      final line = app.lyricLines.first;
      await t.pumpWidget(
        appFor(
          app,
          child: KaraokeLyricText(
            line: line,
            text: line.text,
            style: ts(24),
            activeColor: white,
            inactiveColor: wa(0.4),
          ),
        ),
      );
      await t.pump(const Duration(milliseconds: 100));
      expect(FrameClock.instance.running, isTrue);
      await t.pump(const Duration(milliseconds: 260));
      await t.pump();
      expect(FrameClock.instance.running, isFalse);
      app.position = 1.6;
      await t.pump();
      expect(FrameClock.instance.running, isTrue);
      app.position = 1.2;
      await t.pump(const Duration(milliseconds: 100));
      expect(FrameClock.instance.running, isTrue);
      app.pause();
      await t.pump();
      await t.pump();
      expect(FrameClock.instance.running, isFalse);
    },
  );

  testWidgets(
    '200 Hz karaoke uses the shared 60 Hz clock and stops when hidden',
    (t) async {
      t.view.display.refreshRate = 200;
      addTearDown(t.view.display.resetRefreshRate);
      final app = _LyricsApp()..clearQueue();
      addTearDown(app.dispose);
      final line = app.lyricLines.first;
      var reads = 0;
      final mode = ValueNotifier((visible: true, playing: true));
      addTearDown(mode.dispose);
      final lyrics = ValueListenableBuilder(
        valueListenable: mode,
        builder: (_, state, _) => TickerMode(
          enabled: state.visible,
          child: KaraokeLyricText(
            line: line,
            text: line.text,
            style: ts(24),
            activeColor: white,
            inactiveColor: wa(0.4),
            overridePlaying: state.playing,
            overridePositionMs: () {
              reads++;
              return 1200;
            },
          ),
        ),
      );

      await t.pumpWidget(appFor(app, child: lyrics));
      await t.pump();
      final initial = reads;
      expect(initial, greaterThan(0));
      await t.pump(const Duration(milliseconds: 5));
      expect(reads, initial);
      await t.pump(const Duration(milliseconds: 15));
      expect(reads, greaterThan(initial));

      mode.value = (visible: false, playing: true);
      await t.pump();
      final hidden = reads;
      await t.pump(const Duration(milliseconds: 50));
      expect(reads, hidden);
      mode.value = (visible: true, playing: true);
      await t.pump();
      final resumed = reads;
      await t.pump(const Duration(milliseconds: 20));
      expect(reads, greaterThan(resumed));
      mode.value = (visible: true, playing: false);
      await t.pump();
      final paused = reads;
      await t.pump(const Duration(milliseconds: 50));
      expect(reads, paused);
      mode.value = (visible: true, playing: true);
      await t.pump();
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(milliseconds: 50));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('line scaling keeps karaoke and translation widgets alive', (
    t,
  ) async {
    final app = _LyricsApp()..clearQueue();
    addTearDown(app.dispose);
    setTestViewport(t, mobileLayout ? 390 : 1280, mobileLayout ? 844 : 800);
    await t.pumpWidget(appFor(app, child: const NowPlayingPage()));
    if (mobileLayout) {
      await t.drag(find.byType(PageView), const Offset(-300, 0));
    }
    await pumpFrames(t);
    app.position = 5.2;
    await t.pump();
    final current = find.byType(KaraokeLyricText);
    final translated = find.byWidgetPredicate(
      (w) => w is CjkText && w.data == 'Arrangement',
    );
    final text = t.widget<KaraokeLyricText>(current);
    final translation = t.widget<CjkText>(translated);
    final state = t.state(current);
    expect(text.text, '编曲');
    final small = t.getRect(current).width;
    await t.pump(const Duration(milliseconds: 160));
    final moving = t.getRect(current).width;
    expect(moving, greaterThan(small));
    expect(t.widget(current), same(text));
    expect(t.widget(translated), same(translation));
    await t.pump(const Duration(milliseconds: 600));
    expect(t.getRect(current).width, greaterThan(moving));
    expect(t.state(current), same(state));
    expect(t.widget(current), same(text));
    expect(t.widget(translated), same(translation));
  });

  for (final align in [TextAlign.left, TextAlign.right]) {
    testWidgets('karaoke glow extends past the ${align.name} edge', (t) async {
      final app = _LyricsApp()
        ..clearQueue()
        ..karaokeGlowEnabled = true
        ..karaokeWordFloat = true;
      addTearDown(app.dispose);
      final previous = activeTheme;
      addTearDown(() => activeTheme = previous);
      activeTheme = ActiveThemeStyle(
        hasLyricsAlignOverride: true,
        lyricsAlign: align,
      );
      setTestViewport(t, mobileLayout ? 390 : 1280, mobileLayout ? 844 : 800);
      final key = GlobalKey();
      await t.pumpWidget(
        appFor(
          app,
          child: RepaintBoundary(key: key, child: const NowPlayingPage()),
        ),
      );
      if (mobileLayout) {
        await t.drag(find.byType(PageView), const Offset(-300, 0));
      }
      await pumpFrames(t);
      final karaoke = find.byType(KaraokeLyricText);
      final row = t.getRect(
        find.ancestor(of: karaoke, matching: find.byType(Tap)).first,
      );
      expect(row.left, mobileLayout ? 24 : 40);
      expect(row.width, mobileLayout ? 342 : 760);

      // The shaped paragraph is narrower than the row. Its aligned edge
      // must still reach the original margin, with light beyond it.
      final ink = t.getRect(karaoke);
      final left = align == TextAlign.left;
      expect(
        left ? ink.left : ink.right,
        closeTo(left ? row.left : row.right, .01),
      );
      final x = (left ? ink.left - 6 : ink.right + 6).round();
      final y = ink.center.dy.round() - 5;
      Future<int> sample() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = boundary.toImageSync();
        try {
          final bytes = await t.runAsync(image.toByteData);
          return bytes!.getUint8(4 * (y * image.width + x));
        } finally {
          image.dispose();
        }
      }

      final before = await sample();
      app.position = left ? 2 : 4;
      await t.pump();
      final halfway = await sample();
      if (left) {
        expect(halfway, greaterThan(before + 3));
      } else {
        // At 4s only the left half of the last word is lit. Let the sweep
        // reach the rightmost strokes while the note is still glowing.
        app.position = 4.5;
        await t.pump();
        final nearEnd = await sample();
        expect(nearEnd, greaterThan(halfway));
        expect(nearEnd, greaterThan(before + 3));
      }
    });
  }
}
