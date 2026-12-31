import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/liquid_glass.dart';
import 'package:sonara/data.dart';
import 'package:sonara/extensions/theme_controller.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/pages/now_playing.dart';
import 'package:sonara/pages/playlist.dart';
import 'package:sonara/pages/common.dart' show RoundBtn;
import 'package:sonara/pages/home_sections.dart';
import 'package:sonara/ui/buttons.dart';
import 'package:sonara/extensions/ext_settings_widgets.dart';
import 'package:sonara/extensions/theme_ui.dart';
import 'package:sonara/pages/settings.dart';
import 'package:sonara/pages/shortcuts_tab.dart';
import 'package:sonara/pages/source_switcher.dart';
import 'package:sonara/shell.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';
import 'package:sonara/ui/liquid_glass.dart';
import 'package:sonara/ui/dialog.dart';
import 'package:sonara/ui/menu.dart';
import 'package:sonara/ui/toggle.dart';

import 'helpers/fakes.dart' show createTestApp, setTestViewport;
import 'pages/pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);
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

  for (final mode in [GlassMode.standard, GlassMode.ultra]) {
    testWidgets(
      'a scrolling ${mode.name} grid reuses its backdrop while the fixed bar refreshes',
      (tester) async {
        setTestViewport(tester, 640, 480);
        final scroll = ScrollController();
        final background = ValueNotifier(const Color(0xff195481));
        addTearDown(scroll.dispose);
        addTearDown(background.dispose);
        final grid = SingleChildScrollView(
          controller: scroll,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < 9; i++)
                GlassCard(
                  width: 208,
                  height: 236,
                  decoration: squircle(22, color: P.surface),
                  // This artwork moves behind the bar, above the shared backdrop.
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: ColoredBox(
                      color: Color(0xff246688 + i * 52643),
                      child: const SizedBox(width: 160, height: 48),
                    ),
                  ),
                ),
            ],
          ),
        );
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: const MediaQueryData(),
              child: GlassHost(
                mode: mode,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    RepaintBoundary(
                      child: ValueListenableBuilder<Color>(
                        valueListenable: background,
                        builder: (_, color, _) => ColoredBox(color: color),
                      ),
                    ),
                    RepaintBoundary(child: LiquidGlassSiblings(child: grid)),
                    const Positioned(
                      left: 80,
                      right: 80,
                      bottom: 16,
                      height: 48,
                      child: GlassSurface(
                        tint: Color(0xff123456),
                        dark: true,
                        cornerRadius: 24,
                        child: SizedBox.expand(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final before = LiquidGlassDebug.lastCapture!.panes;
        expect(before, hasLength(7));
        final gridAtlas = before.first.atlas;
        expect(
          before.take(6).every((p) => identical(p.atlas, gridAtlas)),
          isTrue,
        );
        expect(before.last.atlas, isNot(same(gridAtlas)));

        // Bring a third row into view without changing the wallpaper.
        scroll.jumpTo(32);
        await tester.pump();
        final moved = LiquidGlassDebug.lastCapture!.panes;
        expect(moved, hasLength(10));
        expect(moved.first.pane.top, before.first.pane.top - 32);
        expect(
          moved.take(9).every((p) => identical(p.atlas, gridAtlas)),
          isTrue,
        );
        expect(moved.last.pane, before.last.pane);
        expect(moved.last.atlas, isNot(same(before.last.atlas)));

        background.value = const Color(0xffb34f71);
        await tester.pump();
        final changed = LiquidGlassDebug.lastCapture!.panes;
        expect(changed.first.atlas, isNot(same(gridAtlas)));
        expect(changed.last.atlas, isNot(same(moved.last.atlas)));
        await tester.pumpWidget(const SizedBox());
        expect(LiquidGlassDebug.heldCaptures, 0);
      },
    );
  }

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

      // Stopping a slide must not change the material or split the row.
      shift.value = 16;
      await tester.pump();
      final settled = LiquidGlassDebug.lastCapture!.panes;
      expect(settled.map((p) => p.place).toSet(), hasLength(1));
      expect(settled.first.pane.left, before.first.pane.left + 16);

      // Only the first two panes remain on screen at the edge of the page.
      final right =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      shift.value = right - before[2].pane.left + 1;
      await tester.pump();
      final pair = LiquidGlassDebug.lastCapture!.panes;
      expect(pair, hasLength(2));
      expect(pair.first.place, pair.last.place);
    },
  );
  testWidgets('glass pages retain the original slide, fade and reversal', (
    tester,
  ) async {
    final app = AppState();
    addTearDown(app.dispose);
    final page = ValueNotifier(0);
    addTearDown(page.dispose);
    await tester.pumpWidget(
      appFor(
        app,
        child: GlassHost(
          mode: GlassMode.ultra,
          child: ColoredBox(
            color: const Color(0xff1886b8),
            child: ValueListenableBuilder<int>(
              valueListenable: page,
              builder: (_, index, _) => PageTransitionSwitcher(
                back: false,
                isolatePageGlass: true,
                child: Center(
                  key: ValueKey(index),
                  child: const SizedBox(
                    width: 140,
                    height: 100,
                    child: GlassSurface(
                      tint: Color(0xff123456),
                      dark: true,
                      cornerRadius: 14,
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
    final held = LiquidGlassDebug.heldCaptures;
    expect(LiquidGlassDebug.lastCapture!.panes, hasLength(1));
    page.value = 1;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    void checkAt(int ms) {
      final t = ms / 320;
      final incoming = Curves.easeOutCubic.transform(t);
      final outgoing = Curves.easeInCubic.transform(1 - t);
      final panes = LiquidGlassDebug.lastCapture!.panes;
      expect(panes, hasLength(2));
      expect(
        panes.first.pane.center.dx,
        closeTo(400 - 24 * (1 - outgoing), .01),
      );
      expect(
        panes.last.pane.center.dx,
        closeTo(400 + 24 * (1 - incoming), .01),
      );
      for (final (index, alpha) in [outgoing, incoming].indexed) {
        final fade = find
            .ancestor(
              of: find.byKey(ValueKey(index)),
              matching: find.byType(Opacity),
            )
            .first;
        expect(tester.widget<Opacity>(fade).opacity, closeTo(alpha, .001));
      }
    }

    checkAt(40);
    await tester.pump(const Duration(milliseconds: 120));
    checkAt(160);
    page.value = 0;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    checkAt(100);
    await tester.pumpAndSettle();
    expect(LiquidGlassDebug.lastCapture!.panes, hasLength(1));
    expect(LiquidGlassDebug.heldCaptures, held);
  });
  testWidgets('playlist panel samples the background during page entry', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = AppState();
    addTearDown(app.dispose);
    final show = ValueNotifier(false);
    addTearDown(show.dispose);
    await tester.pumpWidget(
      appFor(
        app,
        child: GlassHost(
          mode: GlassMode.ultra,
          child: ColoredBox(
            color: const Color(0xff1886b8),
            child: ValueListenableBuilder<bool>(
              valueListenable: show,
              builder: (_, visible, _) => PageTransitionSwitcher(
                back: false,
                child: visible
                    ? const PlaylistPage(
                        key: ValueKey('playlist'),
                        data: PlaylistData(
                          name: 'Playlist',
                          owner: 'Owner',
                          description: '',
                          cover: '',
                          rows: [],
                        ),
                      )
                    : const SizedBox(key: ValueKey('start')),
              ),
            ),
          ),
        ),
      ),
    );
    show.value = true;
    await tester.pump();
    for (final ms in [40, 120, 240]) {
      await tester.pump(Duration(milliseconds: ms));
      final panel = find.byWidgetPredicate(
        (w) => w is GlassCard && w.width == 340,
      );
      expect(panel, findsOneWidget);
      expect(
        find.descendant(of: panel, matching: find.byType(GlassSurface)),
        findsOneWidget,
      );
      final slot = LiquidGlassDebug.lastCapture!.panes.singleWhere(
        (p) => p.pane.width == 340 && p.pane.height >= 600,
      );
      final bytes = await tester.runAsync(slot.atlas.toByteData);
      final point = slot.place.center;
      final offset =
          (point.dy.floor() * slot.atlas.width + point.dx.floor()) * 4;
      expect(
        bytes!.getUint8(offset + 3),
        greaterThan(245),
        reason: 'backdrop must already be opaque at $ms ms',
      );
      expect(bytes.getUint8(offset + 2), closeTo(184, 4));
    }
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('settings switches use one pane per track inside glass cards', (
    tester,
  ) async {
    var enabled = false;
    final key = GlobalKey();
    Widget scene(GlassMode mode) => Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: const MediaQueryData(),
        child: GlassHost(
          mode: mode,
          child: RepaintBoundary(
            key: key,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xff143540), Color(0xff805669)],
                ),
              ),
              child: Center(
                child: GlassCard(
                  decoration: squircle(24, color: P.surface),
                  padding: const EdgeInsets.all(20),
                  child: StatefulBuilder(
                    builder: (_, update) => Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 12,
                      children: [
                        Toggle(
                          value: enabled,
                          onChanged: (v) => update(() => enabled = v),
                        ),
                        Toggle(value: true, onChanged: (_) {}, compact: true),
                        const Toggle(value: false, onChanged: null),
                        Segmented(
                          labels: const ['A', 'B'],
                          selected: 0,
                          onChanged: (_) {},
                          width: 120,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(scene(GlassMode.ultra));
    await tester.pumpAndSettle();
    if (const bool.fromEnvironment('GLASS_SCREENSHOTS')) {
      final image =
          (key.currentContext!.findRenderObject()! as RenderRepaintBoundary)
              .toImageSync(pixelRatio: 2);
      await tester.runAsync(() async {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('build/glass-switches.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
      });
      image.dispose();
    }
    expect(find.byType(GlassSwitchTrack), findsNWidgets(3));
    expect(LiquidGlassDebug.lastCapture!.panes, hasLength(4));
    expect(tester.getSize(find.byType(Toggle).first), const Size(44, 26));
    expect(tester.getSize(find.byType(Toggle).at(1)), const Size(44, 24));
    await tester.tap(find.byType(Toggle).first);
    await tester.pumpAndSettle();
    expect(enabled, isTrue);
    expect(
      tester
          .widget<GlassSwitchTrack>(find.byType(GlassSwitchTrack).first)
          .amount,
      1,
    );
    await tester.pumpWidget(scene(GlassMode.off));
    await tester.pumpAndSettle();
    expect(find.byType(GlassSurface), findsNothing);
    expect(LiquidGlassDebug.heldCaptures, 0);
  });

  testWidgets(
    'dense atlas packs non-overlapping slots and downsamples large cards',
    (tester) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(),
            child: GlassHost(
              mode: GlassMode.ultra,
              child: Stack(
                children: [
                  const Positioned.fill(
                    child: ColoredBox(color: Color(0xff457893)),
                  ),
                  for (int i = 0; i < 24; i++)
                    Positioned(
                      left: 80.0 + (i % 8) * 80,
                      top: 20.0 + (i ~/ 8) * 60,
                      width: 54,
                      height: 40,
                      child: const GlassSurface(
                        tint: Color(0xff123456),
                        dark: true,
                        cornerRadius: 14,
                        child: SizedBox.expand(),
                      ),
                    ),
                  const Positioned(
                    left: 80,
                    top: 210,
                    width: 660,
                    height: 52,
                    child: GlassSurface(
                      tint: Color(0xff123456),
                      dark: true,
                      cornerRadius: 14,
                      child: SizedBox.expand(),
                    ),
                  ),
                  Positioned(
                    left: 80,
                    top: 300,
                    width: 240,
                    height: 240,
                    child: GlassCard(
                      decoration: squircle(22, color: P.surface),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final panes = LiquidGlassDebug.lastCapture!.panes;
      expect(panes, hasLength(26));
      expect(panes.last.scale, .5);
      final atlas = panes.first.atlas;
      expect(atlas.width * atlas.height, lessThan(700 * 1000));
      for (final (i, p) in panes.indexed) {
        expect(p.place.right, lessThanOrEqualTo(atlas.width));
        expect(p.place.bottom, lessThanOrEqualTo(atlas.height));
        for (final other in panes.take(i)) {
          expect(p.place.overlaps(other.place), isFalse);
        }
      }
      await tester.pumpWidget(const SizedBox());
      expect(atlas.debugDisposed, isTrue);
    },
  );
  testWidgets('discover and album controls capture glass and forward taps', (
    tester,
  ) async {
    if (const bool.fromEnvironment('GLASS_SCREENSHOTS') && Platform.isWindows) {
      final font = File('${Platform.environment['WINDIR']}/Fonts/msyh.ttc');
      if (font.existsSync()) {
        final loader = FontLoader('Microsoft YaHei')
          ..addFont(Future.value(ByteData.sublistView(font.readAsBytesSync())));
        await tester.runAsync(loader.load);
      }
    }
    final app = AppState();
    addTearDown(app.dispose);
    final key = GlobalKey();
    final tapped = <String>[];
    await tester.pumpWidget(
      appFor(
        app,
        child: Center(
          child: RepaintBoundary(
            key: key,
            child: GlassHost(
              mode: GlassMode.ultra,
              child: Container(
                width: 700,
                height: 250,
                padding: const EdgeInsets.all(24),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Color(0xff153037),
                      Color(0xff875379),
                      Color(0xff183641),
                    ],
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    CategoryCards(
                      items: const [
                        m.Choice(title: '推荐'),
                        m.Choice(title: '新歌'),
                        m.Choice(title: '新专辑'),
                        m.Choice(title: '排行榜'),
                      ],
                      selected: 0,
                      onTap: (i) => tapped.add('$i'),
                      expanded: false,
                      onExpand: (_) => tapped.add('expand'),
                    ),
                    Row(
                      spacing: 10,
                      children: [
                        BackBtn(onTap: () => tapped.add('back')),
                        PlayPill(onTap: () => tapped.add('play')),
                        for (final icon in ['shuffle', 'heart', 'more'])
                          RoundBtn(
                            icon: icon,
                            tip: icon,
                            onTap: (_) => tapped.add(icon),
                          ),
                      ],
                    ),
                    Row(
                      spacing: 10,
                      children: [
                        for (final label in [
                          '清除背景图',
                          '重置界面主题',
                          '重置歌词主题',
                          '重置全部外观',
                        ])
                          ExtActionChip(
                            label: label,
                            danger: true,
                            onTap: () {},
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(GlassSurface), findsNWidgets(10));
    expect(LiquidGlassDebug.lastCapture!.panes, hasLength(10));
    if (const bool.fromEnvironment('GLASS_SCREENSHOTS')) {
      final assets = tester
          .widgetList<Image>(find.byType(Image))
          .map((w) => w.image)
          .whereType<AssetImage>()
          .toSet();
      await tester.runAsync(
        () => Future.wait([
          for (final asset in assets) precacheImage(asset, key.currentContext!),
        ]),
      );
      await tester.pump();
      final image =
          (key.currentContext!.findRenderObject()! as RenderRepaintBoundary)
              .toImageSync();
      await tester.runAsync(() async {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('build/glass-buttons.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
      });
      image.dispose();
    }
    await tester.tap(find.text('新歌'));
    await tester.tap(find.byType(PlayPill));
    await tester.tap(find.byType(RoundBtn).last);
    expect(tapped, ['1', 'play', 'more']);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('card opacity scales tint without changing popup contrast', (
    tester,
  ) async {
    final saved = activeTheme;
    addTearDown(() => activeTheme = saved);
    Future<List<double>> sample(double opacity) async {
      activeTheme = ActiveThemeStyle(
        isDefault: false,
        surfaceOpacity: opacity,
        glassOpacity: .8,
      );
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(),
            child: GlassHost(
              mode: GlassMode.standard,
              child: Row(
                children: [
                  for (final popup in [false, true])
                    GlassCard(
                      dark: true,
                      popup: popup,
                      decoration: squircle(20, color: P.surface),
                      child: const SizedBox.square(dimension: 100),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      return tester
          .widgetList<GlassSurface>(find.byType(GlassSurface))
          .map((w) => w.style!.tint.a)
          .toList();
    }

    final full = await sample(1);
    final half = await sample(.5);
    expect(half.first, closeTo(full.first / 2, .005));
    expect(half.last, full.last);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('rail, root overlays and nested menus sample the same host', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = AppState();
    addTearDown(app.dispose);
    app.themeEngine.prefs = const ThemeEnginePrefs(glassMode: GlassMode.ultra);
    await tester.pumpWidget(appFor(app));
    Future<void> frames() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await frames();
    final rail = find.byType(Rail);
    expect(
      find.descendant(of: rail, matching: find.byType(GlassSurface)),
      findsOneWidget,
    );
    final ctx = tester.element(rail);
    final popup = find.byWidgetPredicate((w) => w is GlassCard && w.popup);
    final panes = find.descendant(
      of: popup,
      matching: find.byType(GlassSurface),
    );
    showSourceSwitcher(ctx);
    await frames();
    expect(panes, findsOneWidget);
    await tester.tapAt(const Offset(1100, 400));
    await frames();
    expect(popup, findsNothing);
    final close = showDialogCard(
      ctx,
      title: 'Glass',
      body: (_) => const SizedBox(height: 90),
    );
    await frames();
    expect(panes, findsOneWidget);
    close();
    await frames();
    final before = LiquidGlassDebug.lastCapture!.panes.length;
    showMenu(
      ctx,
      const Offset(360, 240),
      const MenuSpec(
        groups: [
          [
            MenuItem('', 'Parent', sub: [MenuItem('', 'Child')]),
          ],
        ],
      ),
    );
    await frames();
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('Parent')));
    await frames();
    expect(find.text('Child'), findsOneWidget);
    expect(panes, findsNWidgets(2));
    expect(LiquidGlassDebug.lastCapture!.panes.length, before + 2);
    closeMenu();
    await tester.pumpWidget(const SizedBox());
    expect(LiquidGlassDebug.heldCaptures, 0);
  }, skip: !Platform.isWindows);
  testWidgets('settings cards share glass and keep their controls mounted', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = AppState();
    addTearDown(app.dispose);
    await tester.pumpWidget(
      appFor(
        app,
        child: const GlassHost(
          mode: GlassMode.ultra,
          child: ColoredBox(color: Color(0xff176888), child: SettingsPage()),
        ),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(GlassCard), findsWidgets);
    expect(find.byType(GlassSurface), findsWidgets);
    // Selected left settings nav pill uses Liquid Glass on non-macOS too.
    final appearanceTab = find.byType(ThemeGlyph).first;
    expect(
      find.ancestor(of: appearanceTab, matching: find.byType(GlassSurface)),
      findsNothing,
    );
    await tester.tap(appearanceTab);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(
      find.ancestor(of: appearanceTab, matching: find.byType(GlassSurface)),
      findsOneWidget,
    );
    // Chips and steppers inside Settings cards do not use Liquid Glass, while
    // section header actions outside the card keep it.
    openSettings(app, SettingsTab.lyrics);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    final cardChip = find
        .descendant(
          of: find.byType(GlassCard),
          matching: find.byType(ExtActionChip),
        )
        .first;
    expect(
      find.descendant(of: cardChip, matching: find.byType(GlassSurface)),
      findsNothing,
    );
    expect(LiquidGlassDebug.lastCapture!.panes, isNotEmpty);
    await tester.pumpWidget(const SizedBox());
    expect(LiquidGlassDebug.heldCaptures, 0);
  });
  testWidgets('Windows shell draws the floating player and handles resizing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = AppState();
    addTearDown(app.dispose);
    final previous = activeTheme;
    addTearDown(() {
      activeTheme = previous;
      app.applyTheme();
    });
    activeTheme = const ActiveThemeStyle(isDefault: false);
    app.themeEngine.prefs = const ThemeEnginePrefs(glassMode: GlassMode.ultra);
    app.queue = [
      Track.of(const m.Track(id: 'fixture', source: 'local', name: 'Sonara')),
    ];
    app.open('/library/albums');
    final key = GlobalKey();
    await tester.pumpWidget(
      appFor(
        app,
        locale: const Locale('en'),
        child: RepaintBoundary(key: key, child: const Shell()),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final railGlass = find.descendant(
      of: find.byType(Rail),
      matching: find.byType(GlassSurface),
    );
    expect(railGlass, findsOneWidget);
    expect(
      tester.widget<GlassSurface>(railGlass).cornerRadius,
      resolveRadius(24, isCard: true),
    );
    final miniGlass = find.descendant(
      of: find.byType(MiniPlayer),
      matching: find.byType(GlassSurface),
    );
    expect(miniGlass, findsAtLeastNWidgets(6));
    for (final s in tester.widgetList<GlassSurface>(miniGlass)) {
      expect(s.cornerRadius, resolveRadius(24, isCard: true).clamp(0.0, 26.0));
    }
    expect(LiquidGlassDebug.lastCapture!.panes.map((p) => p.level).toSet(), {
      0,
    });
    // Navigation must never switch the stationary rail and player to frost.
    for (final path in ['/settings', '/library/albums']) {
      app.open(path);
      await tester.pump();
      for (final ms in [32, 110, 140, 100]) {
        await tester.pump(Duration(milliseconds: ms));
        final panes = LiquidGlassDebug.lastCapture!.panes;
        expect(
          panes.any((p) => p.pane.height > 700 && p.pane.left < 50),
          isTrue,
        );
        expect(
          panes.where((p) => p.pane.bottom > 710).length,
          greaterThanOrEqualTo(6),
        );
      }
    }
    if (const bool.fromEnvironment('GLASS_SCREENSHOTS')) {
      final assets = tester
          .widgetList<Image>(find.byType(Image))
          .map((w) => w.image)
          .whereType<AssetImage>()
          .toSet();
      await tester.runAsync(
        () => Future.wait([
          for (final asset in assets) precacheImage(asset, key.currentContext!),
        ]),
      );
      await tester.pump();
      final image =
          (key.currentContext!.findRenderObject()! as RenderRepaintBoundary)
              .toImageSync();
      await tester.runAsync(() async {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('build/glass-player.png')
            .writeAsBytes(png!.buffer.asUint8List());
      });
      image.dispose();
    }
    tester.view.physicalSize = const Size(1360, 720);
    await tester.pump();
    void expectLiveTransport() {
      final bar = tester.getRect(find.byKey(const ValueKey('np-seek-panel')));
      final panes = LiquidGlassDebug.lastCapture!.panes;
      expect(
        panes.any((p) => p.pane.contains(bar.center) && p.pane.width > 300),
        isTrue,
        reason: 'Visible progress must not fall back to a dark tint mid-slide',
      );
    }

    app.openNowPlaying(NpTab.lyrics);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expectLiveTransport();
    await tester.pump(const Duration(milliseconds: 150));
    expectLiveTransport();
    await tester.pump(const Duration(milliseconds: 80));
    expectLiveTransport();
    expect(find.byType(NowPlayingPage), findsOneWidget);
    for (final tab in [NpTab.lyrics, NpTab.queue]) {
      app.setNpTab(tab);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        find.descendant(
          of: find.byType(NowPlayingPage),
          matching: find.byType(GlassSurface),
        ),
        findsAtLeastNWidgets(10),
      );
      expect(
        LiquidGlassDebug.lastCapture!.panes.length,
        greaterThanOrEqualTo(10),
      );
    }
    app.closeNowPlaying();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 5));
    expectLiveTransport();
    await tester.pump(const Duration(milliseconds: 115));
    app.openNowPlaying();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    expect(
      LiquidGlassDebug.lastCapture!.panes.length,
      greaterThanOrEqualTo(10),
    );
    app.closeNowPlaying();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(NowPlayingPage), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    expect(LiquidGlassDebug.heldCaptures, 0);
  }, skip: !Platform.isWindows);
  test('glass preference survives unrelated edits and unknown values', () {
    for (final mode in GlassMode.values) {
      final prefs = ThemeEnginePrefs(glassMode: mode)
          .copyWith(reducedBlurMode: true);
      expect(ThemeEnginePrefs.fromJson(prefs.toJson()).glassMode, mode);
    }
    expect(
      ThemeEnginePrefs.fromJson({'glassMode': 'future'}).glassMode,
      GlassMode.off,
    );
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

  testWidgets('glass bends the grid, follows motion and releases its atlas', (
    tester,
  ) async {
    final key = GlobalKey();
    const clear = LiquidGlassStyle(
      tint: Color(0x00000000),
      blur: 0,
      saturation: 1,
      rim: 0,
    );
    Widget scene(
      GlassMode mode, {
      LiquidGlassStyle? style,
      double shift = 0,
      double dpi = 1,
      bool dark = true,
    }) {
      return MediaQuery(
        data: MediaQueryData(devicePixelRatio: dpi),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: key,
              child: SizedBox(
                width: 440,
                height: 210,
                child: GlassHost(
                  mode: mode,
                  child: Stack(
                    children: [
                      const Positioned.fill(
                        child: ColoredBox(color: Color(0xff245791)),
                      ),
                      const Positioned(
                        right: 0,
                        top: 0,
                        child: Image(
                          image: AssetImage('assets/app_icon.png'),
                          width: 210,
                          height: 210,
                        ),
                      ),
                      for (int x = 0; x < 440; x += 24)
                        Positioned(
                          left: x + shift,
                          top: 0,
                          bottom: 0,
                          width: 5,
                          child: const ColoredBox(color: Color(0xffffaa44)),
                        ),
                      for (int y = 0; y < 210; y += 24)
                        Positioned(
                          top: y.toDouble(),
                          left: 0,
                          right: 0,
                          height: 3,
                          child: const ColoredBox(color: Color(0xff80ffff)),
                        ),
                      const Positioned(
                        left: 70,
                        top: 49,
                        child: Text(
                          'Sonara 123',
                          style: TextStyle(
                            fontFamily: 'Archivo',
                            fontSize: 19,
                            color: Color(0xffffffff),
                          ),
                        ),
                      ),
                      if (mode != GlassMode.off)
                        for (final (x, width) in [
                          (40.0, 240.0),
                          (300.0, 100.0),
                        ])
                          Positioned(
                            left: x,
                            top: 55,
                            width: width,
                            height: 100,
                            child: GlassSurface(
                              tint: dark
                                  ? const Color(0xff202028)
                                  : const Color(0xfffafafa),
                              dark: dark,
                              cornerRadius: width == 100 ? 50 : 26,
                              style: style,
                              child: const Center(
                                child: SizedBox.square(
                                  dimension: 12,
                                  child: ColoredBox(color: Color(0xffff00ff)),
                                ),
                              ),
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
    }

    Future<ByteData> render(Widget widget, String name) async {
      await tester.pumpWidget(widget);
      await tester.pumpAndSettle();
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = boundary.toImageSync();
      final bytes = await tester.runAsync(() async {
        if (const bool.fromEnvironment('GLASS_SCREENSHOTS')) {
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('build/glass-$name.png')
              .writeAsBytes(png!.buffer.asUint8List());
        }
        return image.toByteData();
      });
      image.dispose();
      return bytes!;
    }

    int pixel(ByteData data, int x, int y) => data.getUint32((440 * y + x) * 4);
    await tester.pumpWidget(scene(GlassMode.off));
    await tester.runAsync(
      () => precacheImage(
        const AssetImage('assets/app_icon.png'),
        key.currentContext!,
        size: const Size.square(210),
      ),
    );
    final flat = await render(
      scene(GlassMode.ultra, style: clear.copyWith(refraction: 0)),
      'flat',
    );
    final bent = await render(scene(GlassMode.ultra, style: clear), 'bent');
    // Reuse the same layers across both shader layouts and back again.
    final frosted = await render(
      scene(GlassMode.ultra, style: clear.copyWith(rimBlur: 4)),
      'rim-frost',
    );
    final restored = await render(
      scene(GlassMode.ultra, style: clear),
      'restored',
    );
    expect([
      for (int x = 41; x < 55; x++) pixel(frosted, x, 100),
    ], isNot([for (int x = 41; x < 55; x++) pixel(bent, x, 100)]));
    expect(restored.buffer.asUint8List(), bent.buffer.asUint8List());
    expect(pixel(bent, 96, 100), pixel(flat, 96, 100));
    expect(pixel(bent, 160, 105), 0xff00ffff); // RGBA magenta
    expect(
      [
        for (int x = 41; x < 55; x++)
          if (pixel(flat, x, 100) != pixel(bent, x, 100)) x,
      ].length,
      greaterThan(2),
    );
    final bakes = LiquidGlassDebug.contrastBakes;
    final standard = await render(scene(GlassMode.standard), 'standard');
    final ultra = await render(scene(GlassMode.ultra), 'ultra');
    expect(LiquidGlassDebug.contrastBakes, bakes);
    expect(pixel(standard, 96, 100), isNot(pixel(ultra, 96, 100)));
    final panes = LiquidGlassDebug.lastCapture!.panes;
    expect(panes, hasLength(2));
    expect(panes.first.atlas, same(panes.last.atlas));
    final recordings = LiquidGlassDebug.atlasRecorders;
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    boundary.toImageSync().dispose();
    expect(LiquidGlassDebug.atlasRecorders, recordings);
    final light = await render(scene(GlassMode.ultra, dark: false), 'light');
    expect(pixel(light, 96, 100), isNot(pixel(ultra, 96, 100)));
    final moved = await render(
      scene(GlassMode.ultra, shift: 9, dpi: 1.5),
      'moved',
    );
    expect(pixel(moved, 96, 100), isNot(pixel(ultra, 96, 100)));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(GlassSurface).first),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<AnimatedScale>(find.byType(AnimatedScale).first).scale,
      lessThan(1),
    );
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
    for (var i = 0; i < 12; i++) {
      await tester.pumpWidget(scene(GlassMode.ultra, shift: i.toDouble()));
      expect(LiquidGlassDebug.heldCaptures, 2);
      await tester.pumpWidget(scene(GlassMode.off));
      expect(LiquidGlassDebug.heldCaptures, 0);
    }
    await tester.pumpWidget(scene(GlassMode.off));
    await tester.pumpAndSettle();
    expect(LiquidGlassDebug.heldCaptures, 0);
  });

  testWidgets(
    'ExtGlassPanel keeps Liquid Glass while buttons and keycaps inside cards do not',
    (tester) async {
      setTestViewport(tester, 1280, 900);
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
      // ExtGlassPanel and cards keep LiquidGlass; buttons and keycaps inside
      // cards stay flat.
      expect(find.byType(LiquidGlass), findsWidgets);
      expect(
        find.descendant(
          of: find.byType(ExtActionChip),
          matching: find.byType(LiquidGlass),
        ),
        findsNothing,
      );
      expect(find.byType(LiquidGlassSiblings), findsWidgets);

      mode.value = GlassMode.off;
      await tester.pumpAndSettle();
      expect(find.byType(LiquidGlass), findsNothing);
      await tester.pumpWidget(const SizedBox());
      expect(LiquidGlassDebug.heldCaptures, 0);
    },
  );

  testWidgets('GlassSwitchTrack follows radiusScale=0 on Toggle', (
    tester,
  ) async {
    setTestViewport(tester, 400, 200);
    final app = createTestApp();
    final previous = activeTheme;
    addTearDown(() => activeTheme = previous);
    activeTheme = const ActiveThemeStyle(isDefault: false, radiusScale: 0);
    await tester.pumpWidget(
      appFor(
        app,
        child: GlassHost(
          mode: GlassMode.ultra,
          child: Center(child: Toggle(value: true, onChanged: (_) {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final surface = tester.widget<GlassSurface>(
      find.descendant(
        of: find.byType(GlassSwitchTrack),
        matching: find.byType(GlassSurface),
      ),
    );
    expect(surface.cornerRadius, 0.0);
    await tester.pumpWidget(const SizedBox());
    expect(LiquidGlassDebug.heldCaptures, 0);
  });

  testWidgets(
    'radiusScale=0 squares controls while Discover categories stay pills',
    (tester) async {
      setTestViewport(tester, 800, 300);
      final app = createTestApp();
      final previous = activeTheme;
      addTearDown(() => activeTheme = previous);
      activeTheme = const ActiveThemeStyle(isDefault: false, radiusScale: 0);
      await tester.pumpWidget(
        appFor(
          app,
          child: GlassHost(
            mode: GlassMode.ultra,
            child: Column(
              children: [
                IconBtn('chevron-left', onTap: () {}),
                RoundBtn(icon: 'more', tip: 'More', onTap: (_) {}),
                CategoryCards(
                  items: const [
                    m.Choice(title: 'All'),
                    m.Choice(title: 'Pop'),
                  ],
                  selected: 0,
                  onTap: (_) {},
                  expanded: false,
                  onExpand: (_) {},
                ),
                ExtGlassPanel(
                  radius: 10,
                  fallbackColor: P.ground,
                  child: const SizedBox(width: 80, height: 36),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final pills = {
        for (final label in ['All', 'Pop'])
          tester.widget<GlassSurface>(
            find.ancestor(
              of: find.text(label),
              matching: find.byType(GlassSurface),
            ),
          ),
      };
      expect(pills, hasLength(2));
      final surfaces = tester.widgetList<GlassSurface>(
        find.byType(GlassSurface),
      );
      expect(surfaces.length, greaterThan(pills.length));
      for (final s in surfaces) {
        expect(s.cornerRadius, pills.contains(s) ? CategoryCards.h / 2 : 0.0);
      }
      await tester.pumpWidget(const SizedBox());
      expect(LiquidGlassDebug.heldCaptures, 0);
    },
  );

  testWidgets('GlassCard coverTint keeps rich alpha when opacity is lowered', (
    tester,
  ) async {
    final saved = activeTheme;
    addTearDown(() => activeTheme = saved);
    activeTheme = const ActiveThemeStyle(
      isDefault: false,
      glassOpacity: 0.35,
      surfaceOpacity: 0.2,
    );
    await tester.pumpWidget(
      appFor(
        createTestApp(),
        child: GlassHost(
          mode: GlassMode.ultra,
          child: Center(
            child: GlassCard(
              coverTint: true,
              dark: false,
              decoration: squircle(18, color: const Color(0xFFE6C896)),
              child: const SizedBox(width: 120, height: 120),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final surface = tester.widget<GlassSurface>(find.byType(GlassSurface));
    expect(surface.style!.tint.a, greaterThanOrEqualTo(0.45));
    await tester.pumpWidget(const SizedBox());
    expect(LiquidGlassDebug.heldCaptures, 0);
  });

  test('ThemeEnginePrefs glassIntensity round-trips, clamps, and migrates', () {
    final custom = ThemeEnginePrefs.fromJson(
      const ThemeEnginePrefs(
        glassMode: GlassMode.ultra,
        glassIntensity: 0.45,
      ).toJson(),
    );
    expect(custom.glassIntensity, closeTo(0.45, 0.001));
    expect(custom.effectiveGlassIntensity, closeTo(0.45, 0.001));
    expect(
      custom.copyWith(reducedBlurMode: true).effectiveGlassIntensity,
      0.0,
    );
    expect(
      custom.copyWith(glassIntensity: 9.0).glassIntensity,
      maxGlassIntensity,
    );
    expect(
      custom.copyWith(glassIntensity: -1.0).glassIntensity,
      minGlassIntensity,
    );
    expect(
      ThemeEnginePrefs.fromJson({'glassMode': 'ultra'}).glassIntensity,
      1.0,
    );
    expect(
      ThemeEnginePrefs.fromJson({'glassMode': 'standard'}).glassIntensity,
      0.50,
    );
    expect(
      ThemeEnginePrefs.fromJson({'glassMode': 'off'}).glassIntensity,
      defaultGlassIntensity,
    );
  });

  testWidgets('GlassHost intensity continuously scales LiquidGlass style', (
    tester,
  ) async {
    final intensity = ValueNotifier<double>(0.2);
    addTearDown(intensity.dispose);
    await tester.pumpWidget(
      appFor(
        createTestApp(),
        child: ValueListenableBuilder<double>(
          valueListenable: intensity,
          builder: (_, v, child) =>
              GlassHost(mode: GlassMode.ultra, intensity: v, child: child!),
          child: const Center(
            child: GlassSurface(
              tint: Color(0xFFFFFFFF),
              dark: true,
              cornerRadius: 18,
              child: SizedBox(width: 80, height: 40),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final low = tester.widget<LiquidGlass>(find.byType(LiquidGlass)).style;
    intensity.value = 1.0;
    await tester.pumpAndSettle();
    final high = tester.widget<LiquidGlass>(find.byType(LiquidGlass)).style;
    expect(low.refraction, lessThan(high.refraction));
    expect(low.dispersion, lessThan(high.dispersion));
    expect(low.rim, lessThan(high.rim));
    await tester.pumpWidget(const SizedBox());
    expect(LiquidGlassDebug.heldCaptures, 0);
  });

  testWidgets(
    'SettingsPage Liquid Glass uses a Toggle and intensity slider instead of 3 tier chips',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = AppState();
      addTearDown(app.dispose);
      app.themeEngine.prefs = const ThemeEnginePrefs(glassMode: GlassMode.off);
      openSettings(app, SettingsTab.appearance);
      await tester.pumpWidget(
        appFor(
          app,
          locale: const Locale('en'),
          child: const GlassHost(
            mode: GlassMode.off,
            child: ColoredBox(color: Color(0xff176888), child: SettingsPage()),
          ),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      final row = find.widgetWithText(ExtSettingRow, 'Liquid Glass');
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.byType(ExtActionChip)),
        findsNothing,
      );
      expect(
        find.byWidgetPredicate((w) => w is ExtActionChip && w.label == 'Ultra'),
        findsNothing,
      );
      final toggle = find.descendant(of: row, matching: find.byType(Toggle));
      expect(toggle, findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is ExtSliderRow && w.label == 'Liquid Glass Intensity',
        ),
        findsNothing,
      );

      await tester.runAsync(
        () => app.themeEngine.updatePrefs(
          app.themeEngine.prefs.copyWith(glassMode: GlassMode.ultra),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      final slider = find.byWidgetPredicate(
        (w) => w is ExtSliderRow && w.label == 'Liquid Glass Intensity',
      );
      expect(slider, findsOneWidget);
      await tester.runAsync(
        () => app.themeEngine.updatePrefs(
          app.themeEngine.prefs.copyWith(glassIntensity: 0.35),
        ),
      );
      await tester.pump();
      expect(app.themeEngine.prefs.glassIntensity, closeTo(0.35, 0.001));
      await tester.pumpWidget(const SizedBox());
    },
  );
}
