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
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/shell.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';
import 'package:sonara/ui.dart';

import 'pages/pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);
  int atlasPixels() {
    final atlases = LiquidGlassDebug.lastCapture!.panes
        .map((p) => p.atlas)
        .toSet();
    return atlases.fold<int>(0, (sum, img) => sum + img.width * img.height);
  }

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
}
