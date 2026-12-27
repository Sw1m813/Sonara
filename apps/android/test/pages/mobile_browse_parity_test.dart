import 'dart:async';

// Run with --dart-define=SONARA_TEST_PHONE=true to exercise the Android layout.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/music/source.dart';
import 'package:sonara/pages/home_sections.dart' show PlaysPill, Shelf;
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

class _ShelfSource extends Source {
  static const sections = 12;
  static const cards = 120;

  @override
  final info = const m.SourceInfo(id: 'discovershelves', name: 'Shelves');

  @override
  Set<String> get ops => const {Op.browse};

  static String title(int row, int i) =>
      'Mix $row-$i · A very long playlist title that spans several lines';

  @override
  Future<m.Browse> browse(String page) async => m.Browse(
    sections: [
      for (var row = 0; row < sections; row++)
        m.Section(
          title: 'Shelf $row',
          style: 'shelf',
          playlists: [
            for (var i = 0; i < cards; i++)
              m.Playlist(
                id: 'p$row-$i',
                name: title(row, i),
                subtitle: 'A long subtitle with a contributor and an album',
                plays: 987654321012 + row * cards + i,
              ),
          ],
        ),
    ],
  );
}

Future<AppState> _boot(
  WidgetTester t, {
  Source? source,
  double width = 390,
  double textScale = 1,
  String page = '/home',
}) async {
  setTestViewport(t, mobileLayout ? width : 1280, mobileLayout ? 844 : 800);
  final app = AppState()..clearQueue();
  addTearDown(app.dispose);
  final src = source ?? _GridSource();
  app.sources.add(src);
  app.setSource(src.id);
  app.open(page);
  await t.pumpWidget(
    appFor(
      app,
      child: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: const PageHost(),
        ),
      ),
    ),
  );
  await pumpFrames(t);
  return app;
}

ScrollController _gridScroll(WidgetTester t, {required int columns}) {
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
          w.delegate.estimatedChildCount == (201 / columns).ceil(),
    ),
  );
  expect(rows, findsOneWidget);

  return scroll.controller!;
}

Finder _shelfList() => find.descendant(
  of: find.byWidgetPredicate((w) => w is Shelf && w.section.title == 'Shelf 0'),
  matching: find.byWidgetPredicate(
    (w) => w is ListView && w.scrollDirection == Axis.horizontal,
  ),
);

void _expectVisibleShelf(WidgetTester t, int columns) {
  final list = _shelfList();
  expect(
    t.widget<ListView>(list).childrenDelegate,
    isA<SliverChildBuilderDelegate>(),
  );
  final bounds = t.getRect(list).inflate(0.5);
  final pills = find.descendant(
    of: list,
    matching: find.byWidgetPredicate((w) => w is PlaysPill && w.compact),
  );
  // The builder can lay out cached columns beyond the viewport. Count only
  // badges that fit fully within the horizontal viewport.
  final visible = [
    for (final element in pills.evaluate())
      if (element.renderObject case final RenderBox box)
        if (bounds.contains(box.localToGlobal(Offset.zero)) &&
            bounds.contains(
              box.localToGlobal(box.size.bottomRight(Offset.zero)),
            ))
          box,
  ];
  expect(visible, hasLength(columns * 2));
  expect(pills.evaluate().length, lessThan(_ShelfSource.cards));
  expect(
    find.text(
      _ShelfSource.title(0, _ShelfSource.cards - 1),
      skipOffstage: false,
    ),
    findsNothing,
  );
  expect(
    find.text(
      _ShelfSource.title(_ShelfSource.sections - 1, 0),
      skipOffstage: false,
    ),
    findsNothing,
  );
  expect(t.takeException(), isNull);
}

void main() {
  setUpAll(prepareEnv);

  testWidgets('home builds grid rows on demand through the partial last row', (
    t,
  ) async {
    await _boot(t);
    final scroll = _gridScroll(t, columns: 2);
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
      final app = await _boot(t, width: 360);
      app.open('/discover');
      await pumpFrames(t);
      expect(find.text('Picks item 0'), findsOneWidget);
      await t.tap(find.text('Other'));
      await pumpFrames(t);
      expect(find.text('Picks item 0'), findsNothing);
      expect(find.text('Genres item 0'), findsOneWidget);
      final scroll = _gridScroll(t, columns: 3);
      scroll.jumpTo(1600);
      await pumpFrames(t);
      app.open('/home');
      await pumpFrames(t);
      expect(_gridScroll(t, columns: 2).offset, 0);
      app.back();
      await pumpFrames(t);
      expect(_gridScroll(t, columns: 3).offset, closeTo(1600, 0.5));
      _gridScroll(t, columns: 3).jumpTo(0);
      await t.pump();
      expect(find.text('Genres item 0'), findsOneWidget);
      t.view.physicalSize = const Size(320, 844);
      await pumpFrames(t);
      expect(_gridScroll(t, columns: 2).offset, 0);
      expect(find.text('Genres item 0'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
    skip: !mobileLayout,
  );

  testWidgets(
    'Discover shows six compact shelf cards and builds distant columns only on scroll',
    (t) async {
      final app = await _boot(
        t,
        source: _ShelfSource(),
        width: 360,
        page: '/discover',
      );
      _expectVisibleShelf(t, 3);
      final list = _shelfList();
      final position = t
          .state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)),
          )
          .position;
      expect(position.pixels, 0);
      await t.drag(list, const Offset(-220, 0));
      await pumpFrames(t);
      expect(position.pixels, greaterThan(0));
      final offset = position.pixels;
      app.open('/home');
      await pumpFrames(t);
      app.back();
      await pumpFrames(t);
      final restored = t.widget<ListView>(_shelfList()).controller!;
      expect(restored.offset, closeTo(offset, 0.5));
      restored.jumpTo(restored.position.maxScrollExtent);
      await t.pump();
      expect(
        find.text(_ShelfSource.title(0, _ShelfSource.cards - 1)),
        findsOneWidget,
      );
      expect(
        find.text(_ShelfSource.title(0, 0), skipOffstage: false),
        findsNothing,
      );
      expect(
        find.text(
          _ShelfSource.title(_ShelfSource.sections - 1, 0),
          skipOffstage: false,
        ),
        findsNothing,
      );
      expect(t.takeException(), isNull);
    },
    skip: !mobileLayout,
  );

  for (final (width, scale) in [(320.0, 1.0), (360.0, 1.5)]) {
    testWidgets(
      'Discover uses two columns with long titles and large counts at width $width and scale $scale',
      (t) async {
        await _boot(
          t,
          source: _ShelfSource(),
          width: width,
          textScale: scale,
          page: '/discover',
        );
        _expectVisibleShelf(t, 2);
      },
      skip: !mobileLayout,
    );
  }

  testWidgets('a late Discover result cannot replace a cached selection', (
    t,
  ) async {
    final pending = Completer<void>();
    final source = _GridSource(waitForOther: pending);
    final app = await _boot(t, source: source);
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
