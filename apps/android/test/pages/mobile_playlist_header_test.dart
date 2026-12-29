// Run with --dart-define=SONARA_TEST_PHONE=true to exercise the Android layout.
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/theme_controller.dart' show GlassMode;
import 'package:sonara/pages/common.dart' show InputBox;
import 'package:sonara/pages/playlist.dart';
import 'package:sonara/state.dart' show mobileLayout;
import 'package:sonara/ui.dart'
    show GlassHost, RestoredScrollController, TextTabs;

import '../helpers/fakes.dart';
import 'pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);

  Future<ScrollController> open(
    WidgetTester t, {
    int count = 30,
    String name = 'Playlist with a long title',
    String description = 'The first line of the description.\nAnother line.',
    GlassMode mode = GlassMode.standard,
  }) async {
    setTestViewport(t, 360, 740);
    final app = createTestApp()..clearQueue();
    final data = PlaylistData(
      name: name,
      owner: 'Owner',
      description: description,
      tags: const [('Genre', '4'), ('Year', '2')],
      cover: '',
      rows: [
        for (var i = 0; i < count; i++)
          (track: fakeTrack('$i', title: 'Song $i'), added: ''),
      ],
    );
    await t.pumpWidget(
      appFor(
        app,
        child: GlassHost(
          mode: mode,
          child: PlaylistPage(data: data, restorationKey: 'phone-test'),
        ),
      ),
    );
    await pumpFrames(t);
    return t
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
  }

  final search = find.byType(InputBox);
  final tabs = find.byType(TextTabs);

  testWidgets(
    'a pinned name uses the space to the right and stays on one line',
    (t) async {
      const name = 'RSw1m的2026年度歌单';
      await open(t, name: name, description: '');
      final title = find.text(name).last;
      expect(t.renderObject<RenderParagraph>(title).maxLines, 2);
      await t.dragFrom(const Offset(150, 320), const Offset(0, -75));
      await pumpFrames(t);
      final paragraph = t.renderObject<RenderParagraph>(title);
      expect(paragraph.maxLines, 1);
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(t.getTopRight(title).dx, closeTo(340, .5));
      expect(t.getCenter(title).dy, closeTo(28, 1));
    },
    skip: !mobileLayout,
  );

  testWidgets('an oversized pinned name ellipsizes above its description', (
    t,
  ) async {
    const name = 'An extra long playlist title that cannot fit in the bar';
    const description = 'Playlist description';
    await open(t, name: name, description: description);
    await t.dragFrom(const Offset(150, 320), const Offset(0, -75));
    await pumpFrames(t);
    final title = find.text(name).last;
    final paragraph = t.renderObject<RenderParagraph>(title);
    expect(paragraph.maxLines, 1);
    expect(paragraph.overflow, TextOverflow.ellipsis);
    expect(paragraph.didExceedMaxLines, isTrue);
    expect(
      t.getBottomLeft(title).dy,
      lessThan(t.getTopLeft(find.text(description).last).dy),
    );
  }, skip: !mobileLayout);

  testWidgets(
    'a partial playlist drag pins the tools and a reverse drag expands the header',
    (t) async {
      final scroll = await open(t);
      final initial = t.getTopLeft(search).dy;
      await t.dragFrom(const Offset(150, 320), const Offset(0, -75));
      await pumpFrames(t);
      final pinned = scroll.offset;
      expect(pinned, greaterThan(200));
      expect(t.getTopLeft(search).dy, closeTo(initial - pinned, 0.5));
      expect(
        t.getTopLeft(find.text('Song 0')).dy,
        greaterThan(t.getBottomLeft(tabs).dy + 12),
      );

      final fixed = t.getRect(tabs);
      await t.dragFrom(const Offset(200, 380), const Offset(0, -150));
      await pumpFrames(t);
      expect(scroll.offset, greaterThan(pinned + 100));
      expect(t.getRect(tabs), fixed);
      scroll.jumpTo(pinned);
      await t.pump();
      await t.dragFrom(const Offset(190, 380), const Offset(0, 70));
      await pumpFrames(t);
      expect(scroll.offset, 0);
      expect(t.getTopLeft(search).dy, closeTo(initial, .5));
    },
    skip: !mobileLayout,
  );

  testWidgets(
    'restored offsets stay put and a fast fling continues into the tracks',
    (t) async {
      final scroll = await open(t) as RestoredScrollController;
      scroll.store.writeOffset(scroll.restorationKey, 70);
      scroll.restoreAgain();
      // In the app the restore callback runs after the page's layout.
      t.binding.scheduleFrame();
      await pumpFrames(t);
      expect(scroll.offset, 70);
      final searchTop = t.getTopLeft(search).dy;
      await t.flingFrom(const Offset(180, 530), const Offset(0, -260), 2200);
      await pumpFrames(t, count: 25);
      expect(scroll.offset, greaterThan(70 + searchTop));
      expect(t.getTopLeft(search).dy, lessThan(100));
      expect(scroll.position.isScrollingNotifier.value, isFalse);
    },
    skip: !mobileLayout,
  );

  testWidgets(
    'a track scrolled into the sort strip is clipped and cannot be tapped',
    (t) async {
      final scroll = await open(t, mode: GlassMode.off);
      await t.dragFrom(const Offset(160, 350), const Offset(0, -90));
      await pumpFrames(t);
      final first = find.text('Song 0');
      final fixed = t.getRect(tabs);
      final overlap = t.getCenter(first).dy - fixed.bottom - 4;
      expect(overlap, greaterThan(0));
      scroll.jumpTo(scroll.offset + overlap);
      await pumpFrames(t);
      expect(t.getCenter(first).dy, closeTo(fixed.bottom + 4, .5));
      expect(first.hitTestable(), findsNothing);
      expect(find.text('Song 1').hitTestable(), findsOneWidget);
      expect(t.getRect(tabs), fixed);
    },
    skip: !mobileLayout,
  );

  testWidgets('short and filtered playlists can stay fully collapsed', (
    t,
  ) async {
    final scroll = await open(t, count: 2);
    await t.dragFrom(const Offset(160, 350), const Offset(0, -80));
    await pumpFrames(t);
    final pinned = t.getTopLeft(search);
    expect(pinned.dy, lessThan(100));
    expect(scroll.offset, closeTo(scroll.position.maxScrollExtent, .5));
    await t.enterText(find.byType(EditableText), 'ong 1');
    await pumpFrames(t);
    expect(t.getTopLeft(search), pinned);
    expect(find.text('Song 0'), findsNothing);
    expect(find.text('Song 1').hitTestable(), findsOneWidget);
    await t.enterText(find.byType(EditableText), 'none');
    await pumpFrames(t);
    expect(t.getTopLeft(search), pinned);
    expect(t.takeException(), isNull);
  }, skip: !mobileLayout);
}
