import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/liquid_glass.dart';
import 'package:sonara/data.dart';
import 'package:sonara/extensions/theme_controller.dart';
import 'package:sonara/extensions/theme_ui.dart';
import 'package:sonara/extensions/ext_settings_widgets.dart';
import 'package:sonara/pages/now_playing.dart';
import 'package:sonara/pages/home_sections.dart';
import 'package:sonara/pages/shortcuts_tab.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/shell.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';
import 'package:sonara/ui.dart';

import 'helpers/fakes.dart' show createTestApp, setTestViewport;
import 'pages/pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);
  int atlasPixels() {
    final atlases = LiquidGlassDebug.lastCapture!.panes
        .map((p) => p.atlas)
        .toSet();
    return atlases.fold<int>(0, (sum, img) => sum + img.width * img.height);
  }

  testWidgets('a moving clip only skips fully covered glass', (tester) async {
    final app = createTestApp();
    final shift = ValueNotifier<double>(0);
    addTearDown(shift.dispose);
    await tester.pumpWidget(
      appFor(
        app,
        child: GlassHost(
          mode: GlassMode.ultra,
          child: Center(
            child: Transform.translate(
              offset: const Offset(71, -80),
              child: ClipRect(
                child: ValueListenableBuilder<double>(
                  valueListenable: shift,
                  builder: (_, dy, child) =>
                      Transform.translate(offset: Offset(0, dy), child: child),
                  child: const SizedBox(
                    width: 120,
                    height: 60,
                    child: GlassSurface(
                      tint: Color(0xff123456),
                      dark: true,
                      cornerRadius: 24,
                      child: SizedBox.expand(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(LiquidGlassDebug.lastCapture!.panes, hasLength(1));
    for (final dy in [59.0, 60.0, 120.0, -70.0, -59.0, 0.0]) {
      shift.value = dy;
      await tester.pump();
      expect(
        LiquidGlassDebug.lastCapture!.panes,
        hasLength(dy.abs() < 60 ? 1 : 0),
        reason: 'translation $dy',
      );
    }
    await tester.pumpWidget(const SizedBox());
    expect(LiquidGlassDebug.heldCaptures, 0);
  });

  testWidgets(
    'sliding cards share the theme but keep distinct sample positions',
    (tester) async {
      final app = AppState();
      addTearDown(app.dispose);
      final shift = ValueNotifier<double>(0);
      addTearDown(shift.dispose);
      await tester.pumpWidget(
        appFor(
          app,
          child: GlassHost(
            mode: GlassMode.standard,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xff000000), Color(0xffffffff)],
                ),
              ),
              child: ValueListenableBuilder<double>(
                valueListenable: shift,
                builder: (_, x, child) => Transform.translate(
                  offset: Offset(x, 0),
                  child: LiquidGlassPage(moving: x <= 12, child: child!),
                ),
                child: LiquidGlassSiblings(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: 12,
                    children: [
                      for (var i = 0; i < 4; i++)
                        const SizedBox(
                          width: 140,
                          height: 120,
                          child: GlassSurface(
                            tint: Color(0xff123456),
                            dark: true,
                            cornerRadius: 14,
                            child: SizedBox.expand(),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final before = LiquidGlassDebug.lastCapture!.panes;
      expect(before, hasLength(4));
      expect(before.map((p) => p.place).toSet(), hasLength(1));
      shift.value = 12;
      await tester.pump();
      final after = LiquidGlassDebug.lastCapture!.panes;
      expect(after.map((p) => p.place).toSet(), hasLength(1));
      final pixels = await tester.runAsync(after.first.atlas.toByteData);
      int red(int i) {
        final p = after[i];
        expect(p.pane.left, before[i].pane.left + 12);
        final point =
            p.place.topLeft + (p.pane.center - p.slot.topLeft) * p.scale;
        return pixels!.getUint8(
          (point.dy.floor() * p.atlas.width + point.dx.floor()) * 4,
        );
      }

      expect(red(3) - red(0), greaterThan(100));

      // Stop moving. Each category returns to its own slot as on main.
      shift.value = 16;
      await tester.pump();
      final settled = LiquidGlassDebug.lastCapture!.panes;
      expect(settled.map((p) => p.place).toSet(), hasLength(4));
      expect(settled.first.pane.left, before.first.pane.left + 16);
    },
  );
  testWidgets('a stationary glass rail follows atlas updates and repacking', (
    tester,
  ) async {
    setTestViewport(tester, 480, 940);
    final key = GlobalKey();
    const red = Color(0xffdc3020), blue = Color(0xff2050dc);
    const glass = GlassSurface(
      tint: Color(0xff222222),
      dark: true,
      cornerRadius: 20,
      interactive: false,
      child: SizedBox.expand(),
    );

    Future<void> frame(Color color, {bool card = false}) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RepaintBoundary(
            key: key,
            child: GlassHost(
              mode: GlassMode.ultra,
              child: Stack(
                children: [
                  Positioned.fill(child: ColoredBox(color: color)),
                  const Positioned(
                    left: 12,
                    top: 12,
                    bottom: 12,
                    width: 72,
                    child: RepaintBoundary(child: glass),
                  ),
                  if (card)
                    const Positioned(
                      left: 120,
                      top: 100,
                      width: 320,
                      height: 160,
                      child: glass,
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Check the composited rail, since the atlas itself can be up to date
      // while a cached shader is still sampling the previous one.
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = boundary.toImageSync();
      final pixels = await tester.runAsync(image.toByteData);
      image.dispose();
      for (var y = 48; y < 900; y += 16) {
        final i = (480 * y + 48) * 4;
        final delta = pixels!.getUint8(i) - pixels.getUint8(i + 2);
        expect(color == red ? delta : -delta, greaterThan(60), reason: 'y=$y');
        // A hole in the rail would still have the right hue. Compare with
        // the bare backdrop in the gap between the rail and the card.
        final outside = (480 * y + 100) * 4;
        var difference = 0;
        for (var c = 0; c < 3; c++) {
          difference += (pixels.getUint8(i + c) - pixels.getUint8(outside + c))
              .abs();
        }
        expect(difference, greaterThan(8), reason: 'missing glass at y=$y');
      }
    }

    await frame(red);
    final width = LiquidGlassDebug.lastCapture!.panes.single.atlas.width;
    await frame(blue, card: true);
    expect(
      LiquidGlassDebug.lastCapture!.panes.first.atlas.width,
      greaterThan(width),
    );
    await frame(red, card: true);
    await frame(blue);
  });

  testWidgets('scrolling behind a fixed capsule invalidates the atlas', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: GlassHost(
          mode: GlassMode.standard,
          child: Stack(
            children: [
              ListView.builder(
                controller: scroll,
                itemCount: 60,
                itemExtent: 48,
                itemBuilder: (_, i) => ColoredBox(
                  color: i.isEven
                      ? const Color(0xff17304a)
                      : const Color(0xffcc7777),
                ),
              ),
              const Positioned(
                left: 40,
                top: 64,
                width: 180,
                height: 48,
                child: GlassSurface(
                  tint: Color(0xff222222),
                  dark: true,
                  cornerRadius: 24,
                  child: SizedBox.expand(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final first = LiquidGlassDebug.lastCapture!.panes.single;
    expect(first.scale, lessThan(tester.view.devicePixelRatio));
    scroll.jumpTo(36);
    await tester.pump();
    final second = LiquidGlassDebug.lastCapture!.panes.single;
    expect(second.pane, first.pane);
    expect(second.atlas, isNot(same(first.atlas)));
    expect(first.atlas.debugDisposed, isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(second.atlas.debugDisposed, isTrue);
  });

  testWidgets('pausing offstage releases captures and resumes the same pane', (
    tester,
  ) async {
    final key = GlobalKey();
    Widget scene(bool paused) => Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery.fromView(
        view: tester.view,
        child: Offstage(
          offstage: paused,
          child: LiquidGlassHost(
            enabled: true,
            paused: paused,
            child: Stack(
              children: [
                const Positioned.fill(
                  child: RepaintBoundary(
                    child: ColoredBox(color: Color(0xff5177b4)),
                  ),
                ),
                Center(
                  child: LiquidGlass(
                    key: key,
                    style: const LiquidGlassStyle(
                      tint: Color(0x55000000),
                      contrast: -.5,
                    ),
                    child: const SizedBox(width: 160, height: 48),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.pumpWidget(scene(false));
    await tester.pumpAndSettle();
    final pane = key.currentContext;
    final first = LiquidGlassDebug.lastCapture!.panes.single.atlas;
    final recorders = LiquidGlassDebug.atlasRecorders;
    await tester.pumpWidget(scene(false));
    expect(LiquidGlassDebug.atlasRecorders, recorders);
    expect(LiquidGlassDebug.lastCapture!.panes.single.atlas, same(first));

    final captures = LiquidGlassDebug.captures;
    await tester.pumpWidget(scene(true));
    await tester.pump(const Duration(milliseconds: 400));
    expect(first.debugDisposed, isTrue);
    expect(LiquidGlassDebug.heldCaptures, 0);
    expect(LiquidGlassDebug.captures, captures);

    await tester.pumpWidget(scene(false));
    await tester.pumpAndSettle();
    expect(key.currentContext, same(pane));
    expect(LiquidGlassDebug.heldCaptures, 1);
    final resumed = LiquidGlassDebug.lastCapture!.panes.single.atlas;
    expect(resumed, isNot(same(first)));
    expect(resumed.debugDisposed, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(resumed.debugDisposed, isTrue);
    expect(LiquidGlassDebug.heldCaptures, 0);
  });

  test('quality survives serialization and reduced blur takes precedence', () {
    for (final mode in GlassMode.values) {
      final prefs = ThemeEnginePrefs.fromJson(
        ThemeEnginePrefs(glassMode: mode).toJson(),
      );
      expect(prefs.effectiveGlassMode, mode);
      expect(
        prefs.copyWith(reducedBlurMode: true).effectiveGlassMode,
        GlassMode.off,
      );
    }
    for (final value in [null, 'future', 42]) {
      expect(
        ThemeEnginePrefs.fromJson({'glassMode': value}).glassMode,
        GlassMode.off,
      );
    }
  });

  Future<void> frames(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> shot(WidgetTester tester, GlobalKey key, String name) async {
    if (!const bool.fromEnvironment('GLASS_SCREENSHOTS')) return;
    final image =
        (key.currentContext!.findRenderObject()! as RenderRepaintBoundary)
            .toImageSync(pixelRatio: 1.5);
    await tester.runAsync(() async {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('build/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    });
    image.dispose();
  }

  AppState setup(WidgetTester t) {
    t.view.physicalSize = const Size(1170, 2532);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final app = AppState();
    addTearDown(app.dispose);
    app.clearQueue();
    app.playList(const [
      Track(
        title: 'Midnight',
        artist: 'Sonara',
        album: 'Glass',
        cover: '',
        seconds: 180,
      ),
    ]);
    return app;
  }

  testWidgets(
    'phone bars and switch share captures and release when disabled',
    (t) async {
      final app = setup(t);
      final key = GlobalKey();
      final quality = ValueNotifier(GlassMode.standard);
      addTearDown(quality.dispose);
      var selected = false;
      await t.pumpWidget(
        appFor(
          app,
          locale: const Locale('en'),
          child: ValueListenableBuilder<GlassMode>(
            valueListenable: quality,
            builder: (_, mode, _) => GlassHost(
              mode: mode,
              child: RepaintBoundary(
                key: key,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xff125d73), Color(0xffb28aa1)],
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      GlassCard(
                        decoration: squircle(20, color: P.surface),
                        padding: const EdgeInsets.all(12),
                        child: StatefulBuilder(
                          builder: (_, update) => Toggle(
                            value: selected,
                            onChanged: (v) => update(() => selected = v),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      const MobileMiniPlayer(),
                      const MobileNavBar(bottomInset: 24),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await frames(t);
      expect(t.getSize(find.byType(MobileNavBar)), const Size(390, 94));
      final search = find.byKey(const ValueKey('mnav-search'));
      expect(t.getSize(search), const Size.square(62));
      expect(t.getBottomRight(search), const Offset(376, 812));
      expect(find.byType(GlassSurface), findsNWidgets(5));
      expect(LiquidGlassDebug.lastCapture!.panes, hasLength(5));
      await t.tap(find.byType(Toggle));
      await frames(t);
      expect(selected, isTrue);
      quality.value = GlassMode.ultra;
      await frames(t);
      final context = t.element(search);
      await t.runAsync(() async {
        await Future.wait([
          for (final name in ['library', 'gear'])
            precacheImage(AssetImage('assets/icons/png/24/$name.png'), context),
        ]);
      });
      await frames(t);
      await shot(t, key, 'android-glass-bars');
      expect(LiquidGlassDebug.lastCapture!.panes, hasLength(5));
      await t.tap(search);
      await frames(t);
      expect(app.path, startsWith('/search'));
      await t.tap(find.byKey(const ValueKey('mnav-gear')));
      await frames(t);
      expect(app.path, startsWith('/settings'));
      quality.value = GlassMode.off;
      await frames(t);
      expect(find.byType(GlassSurface), findsNothing);
      expect(LiquidGlassDebug.heldCaptures, 0);
      t.view.physicalSize = const Size(960, 1920);
      await frames(t);
      expect(t.getSize(search), const Size.square(62));
      await shot(t, key, 'android-floating-small');
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('appearance exposes glass quality on a narrow screen', (t) async {
    final app = setup(t);
    final controller = app.themeEngine;
    final key = GlobalKey();
    await t.pumpWidget(
      appFor(
        app,
        locale: const Locale('en'),
        child: ListenableBuilder(
          listenable: controller,
          builder: (_, child) => GlassHost(
            mode: controller.prefs.effectiveGlassMode,
            child: child!,
          ),
          child: RepaintBoundary(
            key: key,
            child: SingleChildScrollView(
              child: ThemeSettingsSection(controller: controller),
            ),
          ),
        ),
      ),
    );
    await frames(t);
    final ultra = find.byWidgetPredicate(
      (w) => w is ExtActionChip && w.label == 'Ultra',
    );
    await Scrollable.ensureVisible(t.element(ultra), alignment: .35);
    await frames(t);
    await t.runAsync(() async {
      final done = Completer<void>();
      controller.addListener(done.complete);
      try {
        t.widget<ExtActionChip>(ultra).onTap();
        await done.future.timeout(const Duration(seconds: 5));
      } finally {
        controller.removeListener(done.complete);
      }
    });
    await frames(t);
    expect(controller.prefs.effectiveGlassMode, GlassMode.ultra);
    expect(find.byType(GlassSurface), findsWidgets);
    await Scrollable.ensureVisible(t.element(ultra), alignment: .35);
    await frames(t);
    await shot(t, key, 'android-glass-settings');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('dense grid samples only visible cards and updates on scroll', (
    t,
  ) async {
    final app = setup(t);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final key = GlobalKey();
    await t.pumpWidget(
      appFor(
        app,
        locale: const Locale('en'),
        child: GlassHost(
          mode: GlassMode.ultra,
          child: RepaintBoundary(
            key: key,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xff174457), Color(0xff493454)],
                ),
              ),
              child: CustomScrollView(
                controller: scroll,
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.all(16),
                    sliver: CardGrid(
                      src: 'demo',
                      section: m.Section(
                        playlists: List.generate(
                          40,
                          (i) => m.Playlist(
                            id: '$i',
                            name: 'Playlist $i',
                            owner: 'Sonara',
                          ),
                        ),
                      ),
                    ).sliver(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await frames(t);
    final built = find.byType(GlassArtworkCard).evaluate().length;
    expect(built, inInclusiveRange(2, 16));
    debugPrint('grid built=$built');
    final first = LiquidGlassDebug.lastCapture!.panes;
    expect(first.length, inInclusiveRange(2, 12));
    debugPrint('grid visible=${first.length} pixels=${atlasPixels()}');
    scroll.jumpTo(175);
    await frames(t);
    expect(
      LiquidGlassDebug.lastCapture!.panes.first.pane.top,
      isNot(first.first.pane.top),
    );
    await shot(t, key, 'android-glass-grid');
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await frames(t);
    expect(find.text('Playlist 39'), findsOneWidget);
    expect(find.text('Playlist 0'), findsNothing);
    await t.pumpWidget(const SizedBox());
    expect(LiquidGlassDebug.heldCaptures, 0);
  }, skip: !mobileLayout);

  testWidgets('phone shell opens the glass playback controls', (t) async {
    final app = setup(t);
    final key = GlobalKey();
    await t.pumpWidget(
      MediaQuery.fromView(
        view: t.view,
        child: GlassHost(
          mode: GlassMode.ultra,
          child: appFor(
            app,
            locale: const Locale('en'),
            child: RepaintBoundary(key: key, child: const Shell()),
          ),
        ),
      ),
    );
    await frames(t);
    expect(find.byType(MobileNavBar), findsOneWidget);
    final context = t.element(find.byType(MobileNavBar));
    await t.runAsync(() async {
      await Future.wait([
        for (final name in ['repeat', 'queue'])
          precacheImage(AssetImage('assets/icons/png/20/$name.png'), context),
      ]);
    });
    await shot(t, key, 'android-glass-home');
    final before = LiquidGlassDebug.lastCapture!.panes.length;
    app.openNowPlaying();
    await frames(t);
    final play = find.byKey(const ValueKey('np-phone-play'));
    expect(
      find.descendant(of: play, matching: find.byType(GlassSurface)),
      findsOneWidget,
    );
    await shot(t, key, 'android-glass-player');
    final during = LiquidGlassDebug.lastCapture!.panes.length;
    debugPrint('player visible=$during pixels=${atlasPixels()}');
    expect(find.byType(MobileNavBar), findsNothing);
    expect(during, find.byType(GlassSurface).evaluate().length);
    await t.tap(find.byKey(const ValueKey('np-phone-queue')));
    await frames(t);
    expect(
      find.byWidgetPredicate((w) => w is GlassCard && w.popup),
      findsOneWidget,
    );
    expect(closeQueueSheet(), isTrue);
    await frames(t);
    expect(LiquidGlassDebug.lastCapture!.panes, hasLength(during));
    app.closeNowPlaying();
    await frames(t);
    expect(LiquidGlassDebug.lastCapture!.panes, hasLength(before));
    t.view.viewInsets = const FakeViewPadding(bottom: 900);
    await frames(t);
    expect(find.byType(MobileNavBar), findsNothing);
    expect(LiquidGlassDebug.lastCapture!.panes.length, lessThan(before));
    t.view.resetViewInsets();
    await frames(t);
    expect(find.byType(MobileNavBar), findsOneWidget);
    final close = showDialogCard(
      t.element(find.byType(MobileNavBar)),
      title: 'Options',
      body: (_) => GlassArtworkCard(child: const SizedBox(height: 80)),
    );
    await frames(t);
    expect(LiquidGlassDebug.lastCapture!.panes, hasLength(before + 1));
    close();
    await frames(t);
    await t.pumpWidget(const SizedBox());
    expect(LiquidGlassDebug.heldCaptures, 0);
  }, skip: !mobileLayout);

  testWidgets(
    'ExtGlassPanel, ExtActionChip, and ShortcutsTab keycaps use Liquid Glass when enabled',
    (tester) async {
      setTestViewport(tester, mobileLayout ? 390 : 1280, 900);
      final app = createTestApp();
      final mode = ValueNotifier<GlassMode>(GlassMode.ultra);
      addTearDown(mode.dispose);
      await tester.pumpWidget(
        appFor(
          app,
          child: ValueListenableBuilder<GlassMode>(
            valueListenable: mode,
            builder: (_, currentMode, child) =>
                GlassHost(mode: currentMode, child: child!),
            child: SingleChildScrollView(
              child: Column(
                children: [
                  ExtSectionCard(
                    title: 'Signal',
                    child: ExtGlassPanel(
                      fallbackColor: P.raised,
                      child: ExtActionChip(label: 'Refresh', onTap: () {}),
                    ),
                  ),
                  const ShortcutsTab(supportsMediaKeys: true),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LiquidGlass).evaluate().length, greaterThan(15));
      expect(find.byType(LiquidGlassSiblings), findsWidgets);

      mode.value = GlassMode.off;
      await tester.pumpAndSettle();
      expect(find.byType(LiquidGlass), findsNothing);
      await tester.pumpWidget(const SizedBox());
      expect(LiquidGlassDebug.heldCaptures, 0);
    },
  );
}
