import 'dart:async';

// Run with --dart-define=SONARA_TEST_PHONE=true to exercise the Android layout.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/music/source.dart';
import 'package:sonara/shell.dart' show PageHost;
import 'package:sonara/state.dart';
import 'package:sonara/ui/scroll_restoration.dart';

import '../helpers/fakes.dart' show pumpFrames, setTestViewport;
import 'pages_smoke_test.dart' show appFor, prepareEnv;

class _GridSource extends Source {
  _GridSource({this.waitForOther});
  final Completer<void>? waitForOther;
  int firstRequests = 0, otherRequests = 0;

  @override
  final info = const m.SourceInfo(id: 'gridrows', name: 'Grid');

  @override
  Set<String> get ops => const {Op.home, Op.browse};

  m.Section _grid(String name) => m.Section(
    title: name,
    style: 'grid',
    playlists: [
      for (var i = 0; i < (waitForOther == null ? 199 : 3); i++)
        m.Playlist(id: 'p$i', name: '$name item $i'),
    ],
    albums: [m.Album(id: 'al', name: '$name album')],
    artists: [m.Artist(id: 'ar', name: '$name artist')],
  );

  @override
  Future<m.Browse> home() async => m.Browse(sections: [_grid('Home')]);

  @override
  Future<m.Browse> browse(String page) async {
    if (page == 'other') {
      otherRequests++;
      if (waitForOther != null) await waitForOther!.future;
    } else {
      firstRequests++;
    }
    return m.Browse(
      tabs: [
        m.Choice(title: 'First', page: '', selected: page != 'other'),
        m.Choice(title: 'Other', page: 'other', selected: page == 'other'),
      ],
      sections: [_grid(page == 'other' ? 'Genres' : 'Picks')],
    );
  }
}

Future<AppState> _boot(WidgetTester t, [_GridSource? source]) async {
  setTestViewport(t, mobileLayout ? 390 : 1280, mobileLayout ? 844 : 800);
  final app = AppState()..clearQueue();
  addTearDown(app.dispose);
  app.sources.add(source ?? _GridSource());
  app.setSource('gridrows');
  app.open('/home');
  await t.pumpWidget(appFor(app, child: const PageHost()));
  await pumpFrames(t);
  return app;
}

ScrollController _gridScroll(WidgetTester t) {
  final view = find.byWidgetPredicate(
    (w) =>
        w is ScrollView &&
        w.scrollDirection == Axis.vertical &&
        w.controller is RestoredScrollController,
  );
  final scroll = t.widget<ScrollView>(view);

  // A ListView with one preallocated Builder per row also mounts only a few
  // cards. Check the delegate itself to catch that allocation regression.
  expect(scroll, isA<CustomScrollView>());
  final rows = find.descendant(
    of: view,
    matching: find.byWidgetPredicate(
      (w) =>
          w is SliverList &&
          w.delegate is SliverChildBuilderDelegate &&
          w.delegate.estimatedChildCount == 101,
    ),
  );
  expect(rows, findsOneWidget);

  return scroll.controller!;
}

void main() {
  setUpAll(prepareEnv);

  testWidgets('home builds grid rows on demand through the partial last row', (
    t,
  ) async {
    await _boot(t);
    final scroll = _gridScroll(t);
    expect(find.text('Home item 0'), findsOneWidget);
    expect(find.text('Home artist'), findsNothing);
    // Variable-height rows refine the scroll extent as they become visible.
    for (var i = 0; i < 4; i++) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await t.pump();
    }
    expect(find.text('Home item 0'), findsNothing);
    expect(find.text('Home item 198'), findsOneWidget);
    expect(find.text('Home album'), findsOneWidget);
    expect(find.text('Home artist'), findsOneWidget);
    expect(t.takeException(), isNull);
  }, skip: !mobileLayout);

  testWidgets(
    'discover changes grids and restores its selected tab and offset',
    (t) async {
      final app = await _boot(t);
      app.open('/discover');
      await pumpFrames(t);
      expect(find.text('Picks item 0'), findsOneWidget);
      await t.tap(find.text('Other'));
      await pumpFrames(t);
      expect(find.text('Picks item 0'), findsNothing);
      expect(find.text('Genres item 0'), findsOneWidget);
      final scroll = _gridScroll(t);
      scroll.jumpTo(1600);
      await pumpFrames(t);
      app.open('/home');
      await pumpFrames(t);
      expect(_gridScroll(t).offset, 0);
      app.back();
      await pumpFrames(t);
      expect(_gridScroll(t).offset, closeTo(1600, 0.5));
      _gridScroll(t).jumpTo(0);
      await t.pump();
      expect(find.text('Genres item 0'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
    skip: !mobileLayout,
  );

  testWidgets('a late Discover result cannot replace a cached selection', (
    t,
  ) async {
    final pending = Completer<void>();
    final source = _GridSource(waitForOther: pending);
    final app = await _boot(t, source);
    app.open('/discover');
    await pumpFrames(t);
    expect(find.text('Picks item 0'), findsOneWidget);
    await t.tap(find.text('Other'));
    await t.pump();
    expect(source.otherRequests, 1);
    await t.tap(find.text('First'));
    await pumpFrames(t);
    expect(source.firstRequests, 1);
    expect(find.text('Picks item 0'), findsOneWidget);
    pending.complete();
    await pumpFrames(t);
    expect(find.text('Picks item 0'), findsOneWidget);
    expect(find.text('Genres item 0'), findsNothing);
    expect(t.takeException(), isNull);
  });
}
