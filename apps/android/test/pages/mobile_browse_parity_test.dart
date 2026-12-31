import 'dart:async';

// Run with --dart-define=SONARA_TEST_PHONE=true to exercise the Android layout.
import 'package:flutter/rendering.dart' show OffsetLayer, RenderRepaintBoundary;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/liquid_glass.dart' show LiquidGlassDebug;
import 'package:sonara/cache/requests.dart' show DataReq;
import 'package:sonara/extensions/theme_controller.dart' show GlassMode;
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/music/source.dart';
import 'package:sonara/pages/home_sections.dart'
    show CategoryCards, PlaysPill, Shelf;
import 'package:sonara/pages/remote.dart' show RemoteHomePage;
import 'package:sonara/shell.dart'
    show MobileMiniPlayer, MobileNavBar, PageHost, Shell;
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart' show ActiveThemeStyle, activeTheme;
import 'package:sonara/ui/liquid_glass.dart' show GlassHost, GlassSurface;
import 'package:sonara/ui/scroll_restoration.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart'
    show ThemeMobileNavStyle;

import '../helpers/fakes.dart'
    show createTestApp, fakeTrack, pumpFrames, setTestViewport;
import 'pages_smoke_test.dart' show appFor, prepareEnv;

class _GridSource extends Source {
  _GridSource({this.waitForOther, this.extraTabs = 0});
  final Completer<void>? waitForOther;
  final int extraTabs;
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
        for (var i = 0; i < extraTabs; i++)
          m.Choice(title: 'Category $i', page: 'category-$i'),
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
    'docked indicator starts at the current position even when reversing',
    (t) async {
      setTestViewport(t, 390, 844);
      final source = _GridSource();
      final app = createTestApp(sources: [source])
        ..setSource(source.id)
        ..open('/home');
      final original = activeTheme;
      addTearDown(() => activeTheme = original);
      await t.pumpWidget(
        appFor(
          app,
          child: Builder(
            builder: (context) {
              // Reapply the docked style after appFor updates the theme.
              context.app;
              activeTheme = const ActiveThemeStyle(
                isDefault: false,
                mobileNavStyle: ThemeMobileNavStyle.docked,
              );
              return const Align(
                alignment: Alignment.bottomCenter,
                child: MobileNavBar(),
              );
            },
          ),
        ),
      );
      final indicator = find.byKey(const ValueKey('mnav-indicator'));
      final discover = find.byKey(const ValueKey('mnav-compass'));
      double x() => t.getCenter(indicator).dx;
      final origin = x();
      final destination = t.getCenter(discover).dx;
      await t.tap(discover);
      await t.pump();
      expect(x(), closeTo(origin, .01));
      await t.pump(const Duration(milliseconds: 100));
      final mid = x();
      expect(mid, greaterThan(origin));
      expect(mid, lessThan(destination));
      await t.tap(find.byKey(const ValueKey('mnav-home')));
      await t.pump();
      expect(x(), closeTo(mid, .01));
      await t.pump(const Duration(milliseconds: 310));
      expect(x(), closeTo(origin, .01));
      expect(t.takeException(), isNull);
    },
    skip: !mobileLayout,
  );

  testWidgets(
    'Home and Discover keep the category scroller and player glass during a slide and reversal',
    (t) async {
      setTestViewport(t, 390, 844);
      final source = _GridSource(extraTabs: 8);
      final app = createTestApp(sources: [source])
        ..setSource(source.id)
        ..open('/home')
        ..queue = [fakeTrack('mini')];
      // Mount a populated, overflowing row on the very first Discover frame.
      await app.getData(DataReq.browse(source.id, ''));
      await t.pumpWidget(
        appFor(
          app,
          child: const GlassHost(mode: GlassMode.standard, child: Shell()),
        ),
      );
      await pumpFrames(t);
      expect(find.text('Home item 0'), findsOneWidget);
      final player = find
          .descendant(
            of: find.byType(MobileMiniPlayer),
            matching: find.byType(GlassSurface),
          )
          .first;
      final playerElement = t.element(player);
      final playerRect = t.getRect(player);
      final categories = find.descendant(
        of: find.byType(CategoryCards),
        matching: find.byType(Scrollable),
      );
      void expectGlass(Finder control) {
        final center = t.getCenter(control);
        expect(
          LiquidGlassDebug.lastCapture!.panes.any(
            (p) => p.pane.contains(center),
          ),
          isTrue,
        );
      }

      void expectPlayer() {
        expect(t.element(player), same(playerElement));
        expect(t.getRect(player), playerRect);
        expectGlass(player);
      }

      await t.tap(find.byKey(const ValueKey('mnav-compass')));
      await t.pump();
      final row = t.state<ScrollableState>(categories);
      expect(row.position.maxScrollExtent, greaterThan(0));
      // The edge mask first appears after layout. It must not replace the row.
      for (final ms in [16, 144]) {
        await t.pump(Duration(milliseconds: ms));
        expect(t.state<ScrollableState>(categories), same(row));
        expectGlass(find.text('First'));
        expectPlayer();
      }
      await t.tap(find.byKey(const ValueKey('mnav-home')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 48));
      expect(t.state<ScrollableState>(categories), same(row));
      expectGlass(find.text('First'));
      expectPlayer();
      await pumpFrames(t);
      expect(find.byType(CategoryCards), findsNothing);
      expect(find.text('Home item 0'), findsOneWidget);
      expectPlayer();
      expect(t.takeException(), isNull);
    },
    skip: !mobileLayout,
  );

  testWidgets(
    'Home and Discover paint content throughout repeated phone tab changes',
    (t) async {
      setTestViewport(t, 390, 844);
      final source = _GridSource(extraTabs: 8);
      final app = createTestApp(sources: [source])
        ..setSource(source.id)
        ..open('/home')
        ..queue = [fakeTrack('mini')];
      await app.getData(DataReq.browse(source.id, ''));
      final frame = GlobalKey();
      await t.pumpWidget(
        appFor(
          app,
          child: RepaintBoundary(
            key: frame,
            child: const GlassHost(mode: GlassMode.standard, child: Shell()),
          ),
        ),
      );
      await pumpFrames(t);
      final home = find.text('Home item 0');
      final discover = find.text('Picks item 0');

      // A mounted page can still be transparent. Sample the composited pixels
      // at each page's first caption, excluding the persistent player and tabs.
      Future<void> checkFrame(String phase) async {
        expect(t.takeException(), isNull, reason: phase);
        final boundary = t.renderObject<RenderRepaintBoundary>(
          find.byKey(frame),
        );
        final layer = boundary.debugLayer! as OffsetLayer;
        final viewport = t.getRect(find.byType(PageHost));
        var contrast = 0;
        for (final caption in [home, discover]) {
          if (caption.evaluate().isEmpty) continue;
          expect(caption, findsOneWidget, reason: phase);
          final rect = t.getRect(caption).intersect(viewport);
          if (rect.isEmpty) continue;
          final image = layer.toImageSync(
            rect.shift(-boundary.localToGlobal(Offset.zero)),
          );
          try {
            final bytes = (await t.runAsync(image.toByteData))!;
            var low = 255, high = 0;
            for (var i = 0; i < bytes.lengthInBytes; i += 4) {
              final value =
                  (bytes.getUint8(i) +
                      bytes.getUint8(i + 1) +
                      bytes.getUint8(i + 2)) ~/
                  3;
              if (value < low) low = value;
              if (value > high) high = value;
            }
            if (high - low > contrast) contrast = high - low;
          } finally {
            image.dispose();
          }
        }
        // Leave room for crossfading and font antialiasing while rejecting
        // uniform backgrounds and faint gradients behind missing captions.
        expect(contrast, greaterThan(40), reason: 'Blank page at $phase');
      }

      expect(home, findsOneWidget);
      await checkFrame('initial Home');
      for (final (tab, reverseEarly) in [
        ('compass', true),
        ('home', false),
        ('compass', false),
        ('home', false),
        ('compass', false),
      ]) {
        await t.tap(find.byKey(ValueKey('mnav-$tab')));
        await t.pump();
        expect(app.path, tab == 'home' ? '/home' : '/discover');
        await checkFrame('$tab tap');
        var elapsed = 0;
        for (final ms in [16, 80, 160, 240, 304, 336]) {
          await t.pump(Duration(milliseconds: ms - elapsed));
          await checkFrame('$tab at ${ms}ms');
          elapsed = ms;
          if (reverseEarly && ms == 160) break;
        }
        if (reverseEarly) continue;
        expect(tab == 'home' ? home : discover, findsOneWidget);
        expect(tab == 'home' ? discover : home, findsNothing);
      }

      if (const bool.fromEnvironment('SONARA_STRESS')) {
        final nav = find.byType(MobileNavBar, skipOffstage: false);
        final player = find.byType(MobileMiniPlayer, skipOffstage: false);
        final pages = find.byType(RemoteHomePage, skipOffstage: false);
        final fill = find.descendant(
          of: find.byKey(const ValueKey('mmini-progress')),
          matching: find.byType(FractionallySizedBox),
        );
        final originalNav = t.element(nav);
        final originalPlayer = t.element(player);
        final playerBounds = t.getRect(player);
        // Reverse before either endpoint of the 320 ms animation, then
        // let each destination settle once per cycle. The shortest gap is 8 ms.
        const settleMs = 336;
        const toHomeMs = [160, 16, 88, 144, 176, 248, 180, 112, settleMs];
        const toDiscoverMs = [
          32,
          8,
          240,
          64,
          104,
          256,
          128,
          96,
          176,
          32,
          settleMs,
        ];
        const holds = [...toHomeMs, ...toDiscoverMs];
        for (var i = 0; i < 100; i++) {
          final toHome = i.isEven;
          final tab = toHome ? 'home' : 'compass';
          final hold = holds[i % holds.length];
          final phase = 'tap ${i + 1} on $tab';
          await t.tap(find.byKey(ValueKey('mnav-$tab')));
          await t.pump();
          expect(app.path, toHome ? '/home' : '/discover', reason: phase);
          await checkFrame(phase);

          // Change the progress independently while both pages are moving.
          app.position = i + 1.0;
          await t.pump(Duration(milliseconds: hold));
          await checkFrame('$phase at ${hold}ms');
          expect(t.element(nav), same(originalNav), reason: phase);
          expect(t.element(player), same(originalPlayer), reason: phase);
          expect(t.getRect(player), playerBounds, reason: phase);
          expect(
            t.widget<FractionallySizedBox>(fill).widthFactor,
            closeTo((i + 1) / app.playbackDuration, 1e-9),
            reason: phase,
          );
          final settled = hold == settleMs;
          expect(pages, findsNWidgets(settled ? 1 : 2), reason: phase);
          expect(toHome ? home : discover, findsOneWidget, reason: phase);
          expect(
            toHome ? discover : home,
            settled ? findsNothing : findsOneWidget,
            reason: phase,
          );
        }
      }
    },
    skip: !mobileLayout,
  );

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
