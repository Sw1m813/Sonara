import 'dart:ui' show ImageByteFormat, PointerDeviceKind;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/liquid_glass.dart';
import 'package:sonara/data.dart';
import 'package:sonara/extensions/ext_settings_widgets.dart' show ExtActionChip;
import 'package:sonara/extensions/theme_controller.dart';
import 'package:sonara/extensions/theme_ui.dart' show ThemeGlyph;
import 'package:sonara/l10n/l10n.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/pages/home_sections.dart'
    show CategoryCards, CategoryChip;
import 'package:sonara/pages/now_playing.dart';
import 'package:sonara/pages/settings.dart';
import 'package:sonara/shell.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart'
    show ActiveThemeStyle, activeTheme, squircle, tx, wa, white;
import 'package:sonara/ui/buttons.dart' show Btn, IconBtn;
import 'package:sonara/ui/icons.dart';
import 'package:sonara/ui/liquid_glass.dart';
import 'package:sonara/ui/native_glass.dart';
import 'package:sonara/ui/scrubber.dart';
import 'package:sonara/ui/tags.dart' show CoverPill;
import 'package:sonara/ui/tap.dart' show TipScope;
import 'package:sonara/ui/toggle.dart' show Segmented, Toggle;
import 'package:ypm_extensions_core/ypm_extensions_core.dart' show ExtStrings;

import 'pages/pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepareEnv);

  test('Mac defaults use glass and retain explicit saved choices', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(ThemeEnginePrefs.fromJson({}).glassMode, GlassMode.standard);
    expect(
      ThemeEnginePrefs.fromJson({'glassMode': 'off'}).glassMode,
      GlassMode.off,
    );
    expect(
      ThemeEnginePrefs.fromJson({'glassMode': 'ultra'}).glassMode,
      GlassMode.ultra,
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(ThemeEnginePrefs.fromJson({}).glassMode, GlassMode.off);
  });

  test('control shape defaults to capsules and survives other edits', () {
    expect(ThemeEnginePrefs.fromJson({}).controlShape, ControlShape.capsule);
    expect(
      ThemeEnginePrefs.fromJson({'controlShape': 'future'}).controlShape,
      ControlShape.capsule,
    );
    for (final shape in ControlShape.values) {
      final prefs = const ThemeEnginePrefs()
          .copyWith(controlShape: shape)
          .copyWith(glassMode: GlassMode.ultra);
      expect(prefs.toJson()['controlShape'], shape.name);
      expect(ThemeEnginePrefs.fromJson(prefs.toJson()).controlShape, shape);
    }
  });

  testWidgets('glass fades only where it crosses the settings viewport', (
    tester,
  ) async {
    final fades = <Object?>[];
    _mockGlass(tester, fades: fades);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    Future<void> show(bool enabled) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: 300,
              height: 200,
              child: NativeGlassFade(
                controller: scroll,
                enabled: enabled,
                child: SingleChildScrollView(
                  controller: scroll,
                  child: const Column(
                    children: [
                      SizedBox(height: 20),
                      NativeGlass(
                        tint: Color(0xff202020),
                        dark: true,
                        cornerRadius: 16,
                        child: SizedBox(width: 250, height: 64),
                      ),
                      SizedBox(height: 600),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(true);
    final blur = find.byWidgetPredicate(
      (w) => w is AppKitView && w.viewType == 'sonara/scroll-blur',
    );
    expect(blur, findsNothing);
    expect(fades, isEmpty);
    scroll.jumpTo(12);
    await tester.pumpAndSettle();
    expect(fades.single, [8.0, .5]);
    expect(tester.getSize(blur).height, 20);
    scroll.jumpTo(48);
    await tester.pumpAndSettle();
    expect(fades.last, [-28.0, 1.0]);
    expect(tester.getSize(blur).height, 40);
    scroll.jumpTo(100);
    await tester.pumpAndSettle();
    expect(fades.last, isNull);
    scroll.jumpTo(20);
    await tester.pumpAndSettle();
    expect(fades.last, isNotNull);
    await show(false);
    expect(blur, findsNothing);
    expect(fades.last, isNull);
    await show(true);
    expect(fades.last, isNotNull);
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(fades.last, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('settings text fades within the top 40 pt over native glass', (
    tester,
  ) async {
    _mockGlass(tester, fades: []);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    const label = ValueKey('foreground');
    Future<void> show(bool enabled) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: NativeGlassFade(
            controller: scroll,
            enabled: enabled,
            child: SingleChildScrollView(
              controller: scroll,
              child: NativeGlass(
                tint: const Color(0xff202020),
                dark: true,
                cornerRadius: 16,
                child: Column(
                  children: [
                    const SizedBox(height: 50),
                    RepaintBoundary(
                      key: label,
                      child: tx('主题色 Accent', 15, c: white),
                    ),
                    const SizedBox(height: 800),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    // Sample only the Flutter glyphs, independent of AppKit and font metrics.
    Future<int> alphaAt(double top) async {
      scroll.jumpTo(50 - top);
      await tester.pumpAndSettle();
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(label),
      );
      return (await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final pixels = (await image.toByteData(
            format: ImageByteFormat.rawRgba,
          ))!;
          var sum = 0;
          for (var i = 3; i < pixels.lengthInBytes; i += 4) {
            sum += pixels.getUint8(i);
          }
          return sum;
        } finally {
          image.dispose();
        }
      }))!;
    }

    await show(true);
    final full = await alphaAt(50);
    final lower = await alphaAt(26);
    final middle = await alphaAt(13);
    final edge = await alphaAt(1);
    expect(lower, inExclusiveRange(0, full));
    expect(middle, inExclusiveRange(0, lower));
    expect(edge, lessThan(middle));
    expect(await alphaAt(50), full);
    await alphaAt(1);
    await show(false);
    expect(await alphaAt(1), full);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'native glass retains layout, taps and view identity across themes',
    (tester) async {
      final calls = <MethodCall>[];
      final configurations = <Map<Object?, Object?>>[];
      _mockGlass(tester, calls: calls, configurations: configurations);
      var taps = 0;
      Widget scene({bool dark = true, GlassMode mode = GlassMode.standard}) =>
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: GlassHost(
                mode: mode,
                child: Center(
                  child: GlassSurface(
                    tint: dark
                        ? const Color(0xff202020)
                        : const Color(0xffeeeeee),
                    dark: dark,
                    cornerRadius: 18,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => taps++,
                      child: const SizedBox(
                        width: 180,
                        height: 44,
                        child: Text('Play'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
      await tester.pumpWidget(scene());
      await tester.pumpAndSettle();
      expect(find.byType(AppKitView), findsOneWidget);
      expect(find.byType(LiquidGlass), findsNothing);
      expect(
        tester.widget<LiquidGlassHost>(find.byType(LiquidGlassHost)).enabled,
        isFalse,
      );
      expect(tester.getSize(find.byType(NativeGlass)), const Size(180, 44));
      expect(configurations.last['dark'], isTrue);
      await tester.tap(find.text('Play'));
      await tester.pumpAndSettle();
      expect(taps, 1);
      await tester.tapAt(
        tester.getTopLeft(find.byType(NativeGlass)) + const Offset(165, 30),
      );
      await tester.pumpAndSettle();
      expect(
        taps,
        2,
        reason: 'The material must not consume clicks in control padding',
      );
      await tester.pumpWidget(scene(dark: false));
      await tester.pumpAndSettle();
      expect(configurations.last['dark'], isFalse);
      expect(calls.where((call) => call.method == 'create'), hasLength(1));
      await tester.pumpWidget(scene(mode: GlassMode.off));
      await tester.pumpAndSettle();
      expect(find.byType(AppKitView), findsNothing);
      expect(calls.where((call) => call.method == 'dispose'), hasLength(1));
      expect(LiquidGlassDebug.heldCaptures, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );

  Future<AppState> player(WidgetTester tester, Widget child) async {
    _mockGlass(tester);
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = AppState();
    addTearDown(app.dispose);
    app.index = 0;
    app.queue = [
      Track.of(
        const m.Track(
          id: 'test',
          name: 'Sonara',
          source: 'local',
          duration: 200000,
        ),
      ),
    ];
    app.position = 50;
    await tester.pumpWidget(
      appFor(
        app,
        child: GlassHost(mode: GlassMode.standard, child: child),
      ),
    );
    await tester.pump();
    return app;
  }

  Future<void> setShape(
    WidgetTester tester,
    AppState app,
    ControlShape shape,
  ) async {
    app.update(() {
      app.themeEngine.prefs = app.themeEngine.prefs.copyWith(
        controlShape: shape,
      );
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  final glass = find.byType(NativeGlass);
  Finder iconPane(String name) => find.ancestor(
    of: find.byWidgetPredicate((w) => w is Ico && w.name == name),
    matching: glass,
  );

  test('large theme card radii do not override rounded buttons', () {
    final previous = activeTheme;
    addTearDown(() => activeTheme = previous);
    activeTheme = const ActiveThemeStyle(isDefault: false, cardRadius: 40);
    double radiusOf(ShapeDecoration decoration) =>
        (decoration.shape as RoundedSuperellipseBorder).borderRadius
            .resolve(TextDirection.ltr)
            .topLeft
            .x;
    expect(radiusOf(squircle(14)), 40);
    expect(radiusOf(controlDecoration(capsule: false, radius: 14)), 14);
  });

  testWidgets('Discovery tabs and shared controls switch shape in place', (
    tester,
  ) async {
    const labels = ['发现', '排行榜', '电台', '年度回顾'];
    var picked = -1;
    final controls = Column(
      children: [
        CategoryCards(
          items: [for (final label in labels) m.Choice(title: label)],
          selected: 0,
          onTap: (i) => picked = i,
          expanded: false,
          onExpand: (_) {},
        ),
        Row(
          children: [
            CategoryChip('分类', onTap: () {}),
            IconBtn('shuffle', onTap: () {}),
            Btn(label: '播放', onTap: () {}),
            Segmented(
              labels: const ['A', 'B'],
              selected: 0,
              onChanged: (_) {},
              width: 140,
            ),
            Toggle(value: true, onChanged: (_) {}),
          ],
        ),
      ],
    );
    final app = await player(tester, controls);
    final panes = <Finder, (double, double)>{
      for (final label in labels)
        find.ancestor(of: find.text(label), matching: glass): (24, 14),
      find.ancestor(of: find.text('分类'), matching: glass): (18, 12),
      iconPane('shuffle'): (20, 13),
      find.ancestor(of: find.text('播放'), matching: glass): (20, 13),
      find.descendant(of: find.byType(Segmented), matching: glass): (
        18,
        36 * .32,
      ),
      find.descendant(of: find.byType(Toggle), matching: glass): (13, 8),
    };
    final bounds = {for (final pane in panes.keys) pane: tester.getRect(pane)};
    for (final shape in [
      ControlShape.capsule,
      ControlShape.roundedRectangle,
      ControlShape.capsule,
    ]) {
      await setShape(tester, app, shape);
      for (final entry in panes.entries) {
        expect(tester.getRect(entry.key), bounds[entry.key]);
        expect(
          tester.widget<NativeGlass>(entry.key).cornerRadius,
          shape == ControlShape.capsule ? entry.value.$1 : entry.value.$2,
        );
      }
      picked = -1;
      await tester.tap(find.text('排行榜'));
      await tester.pumpAndSettle();
      expect(picked, 1);
    }

    // Recreate the overlay so its initial entry uses the non-glass host.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      appFor(
        app,
        child: GlassHost(mode: GlassMode.off, child: controls),
      ),
    );
    await tester.pumpAndSettle();
    expect(glass, findsNothing);
    final buttons = find.descendant(
      of: find.byType(GlassButton),
      matching: find.byType(AnimatedContainer),
    );
    for (final shape in ControlShape.values) {
      await setShape(tester, app, shape);
      expect(buttons, findsAtLeastNWidgets(labels.length + 3));
      for (final box in tester.widgetList<AnimatedContainer>(buttons)) {
        expect(
          (box.decoration! as ShapeDecoration).shape,
          shape == ControlShape.capsule
              ? isA<StadiumBorder>()
              : isA<RoundedSuperellipseBorder>(),
        );
      }
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Mini player changes shape without losing the progress fill', (
    tester,
  ) async {
    final app = await player(tester, const MiniPlayer());
    final shuffle = iconPane('shuffle');
    final controls = iconPane('previous');
    final track = find.ancestor(of: find.byType(Scrubber), matching: glass);
    final volume = find.descendant(of: find.byType(VolumeSeg), matching: glass);
    final fill = find.descendant(
      of: find.byType(Scrubber),
      matching: find.byType(ColoredBox),
    );
    void check(double width, double radius) {
      final cover = find.byType(Cover);
      final info = find.ancestor(of: cover, matching: glass);
      final capsule = width == 64;
      expect(tester.getSize(cover), Size.square(capsule ? 44 : 48));
      expect(
        tester.getTopLeft(cover) - tester.getTopLeft(info),
        capsule ? const Offset(14, 10) : const Offset(8, 8),
      );
      expect(tester.getSize(shuffle), Size(width, 64));
      final spacing = capsule ? 56.0 : 52.0;
      expect(tester.getSize(controls), Size(spacing * 3, 64));
      final center = tester.getCenter(controls);
      for (final (index, name) in ['previous', 'play', 'next'].indexed) {
        final icon = find.byWidgetPredicate((w) => w is Ico && w.name == name);
        expect(
          tester.getCenter(icon),
          center + Offset((index - 1) * spacing, 0),
        );
      }
      expect(tester.getSize(volume), Size(width, 64));
      expect(tester.getSize(fill), Size(tester.getSize(track).width / 4, 64));
      for (final surface in [shuffle, controls, track, volume]) {
        expect(tester.widget<NativeGlass>(surface).cornerRadius, radius);
      }
    }

    check(64, 32);
    await setShape(tester, app, ControlShape.roundedRectangle);
    check(52, 22);
    await setShape(tester, app, ControlShape.capsule);
    check(64, 32);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Now Playing keeps round glass controls and full-height fill', (
    tester,
  ) async {
    final app = await player(tester, const NowPlayingPage());
    final shuffle = iconPane('shuffle');
    final controls = iconPane('previous');
    final tabs = find.byType(CoverPill);
    expect(tester.getSize(tabs.first).height, 36);
    final panes = find.descendant(of: find.byType(TipScope), matching: glass);
    void checkLayout(double buttonWidth, double spacing) {
      final bounds = [
        for (final element in panes.evaluate())
          tester.getRect(find.byWidget(element.widget)),
      ]..sort((a, b) => a.left.compareTo(b.left));
      expect(bounds, hasLength(9));
      for (final (i, rect) in bounds.indexed) {
        expect(rect.height, 64);
        if (i > 0) expect(rect.left - bounds[i - 1].right, 6);
        if (i != 1 && i != 3) expect(rect.width, buttonWidth);
      }
      expect(tester.getSize(controls), Size(spacing * 3, 64));
      final center = tester.getCenter(controls);
      for (final (index, name) in ['previous', 'play', 'next'].indexed) {
        final icon = find.byWidgetPredicate((w) => w is Ico && w.name == name);
        expect(
          tester.getCenter(icon),
          center + Offset((index - 1) * spacing, 0),
        );
      }
    }

    checkLayout(64, 56);
    final transport = tester.widget<NativeGlass>(controls);
    expect(transport.dark, isTrue);
    expect(transport.tint, tester.widget<NativeGlass>(shuffle).tint);
    final icons = tester.widgetList<Ico>(
      find.descendant(of: controls, matching: find.byType(Ico)),
    );
    expect(icons.map((icon) => icon.name), ['previous', 'play', 'next']);
    expect(icons.map((icon) => icon.color), everyElement(white));
    expect(icons.map((icon) => icon.size), [24, 28, 24]);

    final track = find.descendant(of: find.byType(Scrubber), matching: glass);
    final fill = find.descendant(
      of: track,
      matching: find.byWidgetPredicate(
        (w) => w is ColoredBox && w.color == wa(.7),
      ),
    );
    final bounds = tester.getRect(track);
    expect(tester.getSize(fill), Size(bounds.width / 4, 64));
    final drag = await tester.startGesture(bounds.center);
    await drag.moveTo(bounds.centerRight);
    await tester.pump();
    expect(tester.getRect(fill), bounds);
    await drag.moveTo(bounds.centerLeft);
    await tester.pump();
    expect(tester.getSize(fill).width, 0);
    await drag.cancel();
    await tester.pump();
    expect(tester.getSize(fill), Size(bounds.width / 4, 64));

    final volume = find.descendant(of: find.byType(VolumeSeg), matching: glass);
    for (final surface in [shuffle, controls, track, volume]) {
      expect(tester.widget<NativeGlass>(surface).cornerRadius, 32);
    }
    expect(tester.getSize(volume), const Size.square(64));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(volume));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.getSize(volume), const Size(64, 160));
    expect(tester.widget<NativeGlass>(volume).cornerRadius, 32);
    await mouse.moveTo(Offset.zero);
    await setShape(tester, app, ControlShape.roundedRectangle);
    checkLayout(52, 52);
    expect(tester.getSize(fill), Size(tester.getSize(track).width / 4, 64));
    for (final surface in [shuffle, controls, track, volume]) {
      expect(tester.widget<NativeGlass>(surface).cornerRadius, 22);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('sidebar glass has round ends and circular navigation buttons', (
    tester,
  ) async {
    _mockGlass(tester);
    final app = AppState();
    addTearDown(app.dispose);
    await tester.pumpWidget(
      appFor(
        app,
        child: const Align(
          alignment: Alignment.centerLeft,
          child: GlassHost(
            mode: GlassMode.standard,
            child: SizedBox(width: 72, child: Rail()),
          ),
        ),
      ),
    );
    await tester.pump();
    final rail = find.descendant(
      of: find.byType(Rail),
      matching: find.byType(NativeGlass),
    );
    expect(
      tester.widget<NativeGlass>(rail).cornerRadius,
      tester.getSize(rail).width / 2,
    );
    for (final name in ['library', 'search', 'gear']) {
      final button = find
          .ancestor(
            of: find.byWidgetPredicate((w) => w is Ico && w.name == name),
            matching: find.byType(AnimatedContainer),
          )
          .first;
      final decoration =
          tester.widget<AnimatedContainer>(button).decoration as BoxDecoration;
      expect(decoration.shape, BoxShape.circle);
      expect(tester.getSize(button), const Size.square(48));
    }
    await setShape(tester, app, ControlShape.roundedRectangle);
    expect(tester.widget<NativeGlass>(rail).cornerRadius, 20);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Appearance keeps the shape switch and reshapes its buttons', (
    tester,
  ) async {
    final app = AppState();
    addTearDown(app.dispose);
    openSettings(app, SettingsTab.appearance);
    addTearDown(() => openSettings(app));
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(appFor(app, child: const SettingsPage()));
    await tester.pump();
    final l10n = tester.element(find.byType(ThemeGlyph).first).l10n;
    final strings = ExtStrings.of(l10n.localeName);
    expect(find.text(l10n.controlShape), findsOneWidget);
    expect(find.text(l10n.controlShapeCapsule), findsOneWidget);
    expect(find.text(l10n.controlShapeRoundedRectangle), findsOneWidget);
    expect(find.text(strings.cardShapeLayoutTitle), findsOneWidget);
    expect(find.textContaining('.ypmtheme'), findsNothing);
    expect(find.text(strings.appearanceSubtitle), findsOneWidget);

    final chips = find.byType(ExtActionChip);
    final boxes = find.descendant(
      of: chips,
      matching: find.byType(AnimatedContainer),
    );
    final steps = find.byWidgetPredicate(
      (w) => w is ExtActionChip && w.iconOnly,
    );
    for (final shape in [
      ControlShape.capsule,
      ControlShape.roundedRectangle,
      ControlShape.capsule,
    ]) {
      await setShape(tester, app, shape);
      final capsule = shape == ControlShape.capsule;
      expect(boxes, findsNWidgets(chips.evaluate().length));
      for (final box in tester.widgetList<AnimatedContainer>(boxes)) {
        final border = (box.decoration! as ShapeDecoration).shape;
        expect(
          border,
          capsule ? isA<StadiumBorder>() : isA<RoundedSuperellipseBorder>(),
        );
      }
      if (capsule) {
        expect(tester.getSize(steps.first), const Size.square(34));
      }
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Mac selection and transport hover keep their live backdrops', (
    tester,
  ) async {
    _mockGlass(tester);
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = AppState();
    addTearDown(app.dispose);
    app.index = 0;
    app.queue = [
      Track.of(const m.Track(id: 'fixture', source: 'local', name: 'Sonara')),
    ];
    openSettings(app);
    addTearDown(() => openSettings(app));
    final mode = ValueNotifier(GlassMode.standard);
    addTearDown(mode.dispose);
    await tester.pumpWidget(
      appFor(
        app,
        child: ValueListenableBuilder<GlassMode>(
          valueListenable: mode,
          builder: (_, value, child) => GlassHost(mode: value, child: child!),
          child: const Stack(
            children: [
              Positioned.fill(child: SettingsPage()),
              Positioned(left: 0, right: 0, bottom: 0, child: MiniPlayer()),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    Finder pane(Finder child) =>
        find.ancestor(of: child, matching: find.byType(NativeGlass));
    final appearance = find.byType(ThemeGlyph).first;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    expect(pane(appearance), findsNothing);
    await tester.tap(appearance);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(pane(appearance), findsOneWidget);
    expect(tester.getSize(pane(appearance)), const Size(200, 40));
    for (final name in ['previous', 'play', 'next']) {
      final icon = find.byWidgetPredicate((w) => w is Ico && w.name == name);
      await mouse.moveTo(tester.getCenter(icon));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(pane(icon), findsOneWidget);
      expect(tester.getSize(pane(icon)), const Size(168, 64));
      final surface = find
          .ancestor(of: icon, matching: find.byType(AnimatedContainer))
          .first;
      final decoration =
          tester.widget<AnimatedContainer>(surface).decoration
              as ShapeDecoration;
      expect(decoration.color!.a, inExclusiveRange(0, .3));
    }
    await mouse.moveTo(Offset.zero);
    mode.value = GlassMode.off;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(NativeGlass), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}

void _mockGlass(
  WidgetTester tester, {
  List<MethodCall>? calls,
  List<Object?>? fades,
  List<Map<Object?, Object?>>? configurations,
}) {
  debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  final messenger = tester.binding.defaultBinaryMessenger;
  final channels = <MethodChannel>[];
  messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
    call,
  ) async {
    calls?.add(call);
    if (call.method == 'create') {
      final args = call.arguments as Map<Object?, Object?>;
      if (args['viewType'] == 'sonara/scroll-blur' && fades != null) {
        return null;
      }
      expect(args['viewType'], 'sonara/native-glass');
      final channel = MethodChannel('sonara/native-glass/${args['id']}');
      channels.add(channel);
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'fade' && fades != null) {
          fades.add(call.arguments);
          return null;
        }
        expect(call.method, 'configure');
        configurations?.add(call.arguments as Map<Object?, Object?>);
        return null;
      });
    }
    return null;
  });
  addTearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
    for (final channel in channels) {
      messenger.setMockMethodCallHandler(channel, null);
    }
  });
}
