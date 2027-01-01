import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/liquid_glass.dart' show LiquidGlass, LiquidGlassDebug;
import 'package:sonara/extensions/theme_controller.dart';
import 'package:sonara/pages/now_playing.dart';
import 'package:sonara/shell.dart' show MiniPlayer, VolumeSeg, Shell;
import 'package:sonara/state.dart' show NpTab;
import 'package:sonara/theme.dart';
import 'package:sonara/ui.dart' show Cover, Ico, Scrubber;
import 'package:sonara/ui/liquid_glass.dart' show GlassHost, GlassSurface;
import 'package:sonara/ui/native_glass.dart' show NativeGlass;
import 'package:sonara/ui/now_playing_glass.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../helpers/fakes.dart';
import 'pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);

  testWidgets('default player blurs only the background artwork', (t) async {
    setTestViewport(t, 1280, 800);
    final app = createTestApp()
      ..clearQueue()
      ..queue = [fakeTrack('Demo', cover: 'assets/app_icon.png')];
    final previous = activeTheme;
    addTearDown(() => activeTheme = previous);
    final artwork = find.descendant(
      of: find.byType(ImageFiltered),
      matching: find.byWidgetPredicate(
        (w) => w is Image && w.excludeFromSemantics && w.fit == BoxFit.cover,
      ),
    );
    for (final reduced in [false, true]) {
      await t.runAsync(
        () => app.themeEngine.updatePrefs(
          ThemeEnginePrefs(reducedBlurMode: reduced),
        ),
      );
      await t.pumpWidget(
        appFor(app, child: NowPlayingPage(key: ValueKey(reduced))),
      );
      await pumpFrames(t);
      expect(activeTheme.reducedBlurMode, reduced);
      expect(artwork, reduced ? findsNothing : findsOneWidget);
      await t.pumpWidget(const SizedBox());
      expect(t.takeException(), isNull);
    }
  });

  for (final mode in [GlassMode.off, GlassMode.ultra]) {
    testWidgets('Windows mini player follows theme corner radius in $mode', (
      t,
    ) async {
      setTestViewport(t, 1280, 800);
      final app = createTestApp()
        ..clearQueue()
        ..queue = [fakeTrack('mini')];
      app.themeEngine.prefs = ThemeEnginePrefs(glassMode: mode);
      final previous = activeTheme;
      addTearDown(() => activeTheme = previous);
      activeTheme = const ActiveThemeStyle(
        isDefault: false,
        cardRadius: 3,
        buttonRadius: 3,
        borderWidth: 1,
      );
      final capture = GlobalKey();
      await t.pumpWidget(
        appFor(
          app,
          child: RepaintBoundary(key: capture, child: const Shell()),
        ),
      );
      await pumpFrames(t);
      expect(t.takeException(), isNull);
      final player = find.byType(MiniPlayer);
      final surfaces = find.descendant(
        of: player,
        matching: find.byWidgetPredicate((w) {
          if (mode != GlassMode.off) return w is GlassSurface;
          if (w is! DecoratedBox || w.decoration is! ShapeDecoration) {
            return false;
          }
          final shape = (w.decoration as ShapeDecoration).shape;
          return shape is RoundedSuperellipseBorder ||
              shape is RoundedRectangleBorder;
        }),
      );
      final panels = <Rect>[];
      for (final element in surfaces.evaluate()) {
        final bounds = t.getRect(find.byElementPredicate((e) => e == element));
        if (element.widget case GlassSurface(:final cornerRadius)) {
          expect(cornerRadius, 3);
        }
        if (bounds.height == 52) panels.add(bounds);
      }
      final controls = panels.singleWhere((r) => r.width == 156);
      expect(
        panels.where((r) => r.width == 52 && !controls.contains(r.center)),
        hasLength(5),
      );
      expect(panels.where((r) => r.width == 300), hasLength(1));
      final info = panels.singleWhere((r) => r.width == 264);
      final art = t.getRect(
        find.descendant(of: player, matching: find.byType(Cover)),
      );
      expect(art.left - info.left, greaterThanOrEqualTo(10));
      expect(art.top - info.top, greaterThanOrEqualTo(6));
      expect(art.center.dy, closeTo(info.center.dy, .01));
      expect(panels.every((r) => r.center.dy == info.center.dy), isTrue);
      final volume = find.descendant(
        of: player,
        matching: find.byType(VolumeSeg),
      );
      final fill = t.widget<AnimatedContainer>(
        find.descendant(
          of: volume,
          matching: find.byWidgetPredicate(
            (w) => w is AnimatedContainer && w.decoration is BoxDecoration,
          ),
        ),
      );
      final color = (fill.decoration! as BoxDecoration).color;
      expect(color, t.widget<VolumeSeg>(volume).fill);
      expect(color!.a, inInclusiveRange(.08, .25));
      final mouse = await t.createGesture(kind: ui.PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      final lenses = find.descendant(
        of: player,
        matching: find.byWidgetPredicate(
          (w) =>
              w is AnimatedContainer &&
              w.decoration is BoxDecoration &&
              (w.decoration! as BoxDecoration).borderRadius != null &&
              w.margin == const EdgeInsets.all(6),
        ),
      );
      expect(lenses, findsNWidgets(3));
      for (var index = 0; index < 3; index++) {
        final spot = lenses.at(index);
        final center = t.getCenter(spot);
        expect(t.getSize(spot).height, greaterThanOrEqualTo(48));
        await mouse.moveTo(center);
        await t.pump();
        await t.pump(const Duration(milliseconds: 200));
        double alpha(int i) =>
            (t.widget<AnimatedContainer>(lenses.at(i)).decoration!
                    as BoxDecoration)
                .color!
                .a;
        expect(alpha(index), inExclusiveRange(0, .1));
        expect(alpha((index + 1) % 3), 0);
        if (const bool.fromEnvironment('GLASS_SCREENSHOTS') &&
            mode == GlassMode.ultra) {
          final boundary =
              capture.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final region = controls
              .shift(-boundary.localToGlobal(Offset.zero))
              .inflate(4);
          final image = (boundary.debugLayer! as OffsetLayer).toImageSync(
            region,
            pixelRatio: 2,
          );
          await t.runAsync(() async {
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await File('build/controls-hover-$index.png')
                .writeAsBytes(bytes!.buffer.asUint8List());
          });
          image.dispose();
        }
        await mouse.down(center);
        await t.pump();
        expect(alpha(index), inInclusiveRange(.1, .16));
        await mouse.cancel();
        await t.pump();
      }
      expect(t.takeException(), isNull);
    }, skip: !Platform.isWindows);
  }

  for (final light in [false, true]) {
    testWidgets('playback glass on a ${light ? "light" : "dark"} backdrop', (
      t,
    ) async {
      setTestViewport(t, 1575, 840);
      final app = createTestApp()
        ..clearQueue()
        ..queue = [fakeTrack('Demo', duration: 276000)]
        ..position = 171
        ..playing = true
        ..volume = .24
        ..muted = false;
      app.themeEngine.prefs = ThemeEnginePrefs(
        glassMode: light ? GlassMode.standard : GlassMode.ultra,
      );
      final previous = activeTheme;
      addTearDown(() => activeTheme = previous);
      activeTheme = ActiveThemeStyle(
        isDefault: false,
        paletteMixStrength: 0,
        userAccentColor: const Color(0xffae918a),
        scrubberStyle: light ? ThemeScrubberStyle.bar : ThemeScrubberStyle.pill,
      );
      final key = GlobalKey();
      await t.pumpWidget(
        appFor(
          app,
          locale: const Locale('en'),
          child: RepaintBoundary(key: key, child: const NowPlayingPage()),
        ),
      );
      await pumpFrames(t, count: 13);
      final glass = find.byType(NowPlayingGlass);
      expect(glass, findsNWidgets(9));
      final seek = find.byKey(const ValueKey('np-seek-panel'));
      final play = find.byKey(const ValueKey('np-desktop-play'));
      expect(
        find.byWidgetPredicate(
          (w) => w is NowPlayingGlass && !w.isPanel && w.volume == null,
        ),
        findsNothing,
      );
      final fill = find.byType(GlassSeekFill);
      expect(
        t.widget<GlassSeekFill>(fill).fraction,
        closeTo(171 / 276, .00001),
      );
      for (final pane in t.widgetList<LiquidGlass>(
        find.descendant(of: glass, matching: find.byType(LiquidGlass)),
      )) {
        expect(pane.style.tint.withValues(alpha: 1), const Color(0xff000000));
        expect(pane.style.tint.a, inInclusiveRange(.1, .4));
        expect(pane.style.contrast, lessThan(0));
      }
      const playSize = 50.0;
      expect(t.getSize(play), Size.square(playSize));
      final icons = t.widgetList<Ico>(
        find.descendant(of: play, matching: find.byType(Ico)),
      );
      expect(icons, hasLength(1));
      expect(icons.map((icon) => icon.color), everyElement(white));
      if (const bool.fromEnvironment('GLASS_SCREENSHOTS')) {
        final assets = t
            .widgetList<Image>(find.byType(Image))
            .map((w) => w.image)
            .whereType<AssetImage>()
            .toSet();
        await t.runAsync(
          () => Future.wait([
            for (final asset in assets)
              precacheImage(asset, key.currentContext!),
          ]),
        );
        await t.pump();
      }
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final rect = Offset.zero & boundary.size;
      final region = Rect.fromLTRB(
        0,
        rect.height - 132,
        rect.width,
        rect.height,
      );
      final image = (boundary.debugLayer! as OffsetLayer).toImageSync(region);
      addTearDown(image.dispose);
      final pixels = await t.runAsync(() async {
        if (const bool.fromEnvironment('GLASS_SCREENSHOTS')) {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final name = 'slim-desktop-${light ? "light" : "dark"}';
          await File('build/$name.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
        }
        return image.toByteData();
      });
      Color pixel(Offset p) {
        final i =
            ((p.dy - region.top).floor() * image.width + p.dx.floor()) * 4;
        return Color.fromARGB(
          255,
          pixels!.getUint8(i),
          pixels.getUint8(i + 1),
          pixels.getUint8(i + 2),
        );
      }

      void checkContrast(Offset p, Color ink) {
        final background = pixel(p);
        final ratio =
            (Color.alphaBlend(ink, background).computeLuminance() + .05) /
            (background.computeLuminance() + .05);
        expect(
          ratio > 1 ? ratio : 1 / ratio,
          greaterThanOrEqualTo(4.5),
          reason: '$ink on $background at $p',
        );
      }

      final bar = t.getRect(fill);
      expect(bar, t.getRect(seek));
      final head = bar.centerLeft + Offset(bar.width * 171 / 276, 0);
      for (final dy in [-16.0, 0.0, 16.0]) {
        final played = pixel(head + Offset(-4, dy));
        final remaining = pixel(head + Offset(4, dy));
        expect(
          played.computeLuminance() - remaining.computeLuminance(),
          greaterThan(.015),
          reason: 'The fill must reach the playhead across the full height',
        );
      }
      checkContrast(
        t.getCenter(play) - Offset(playSize / 3, 0),
        icons.first.color!,
      );
      expect(
        find.descendant(of: seek, matching: find.byType(CjkText)),
        findsNWidgets(2),
      );
      for (final time in ['2:51', '4:36']) {
        final label = find.descendant(
          of: seek,
          matching: find.byWidgetPredicate(
            (w) => w is CjkText && w.data == time,
          ),
        );
        final ink = t.widget<CjkText>(label).style!.color!;
        expect(t.getCenter(label).dy, closeTo(bar.center.dy, 1));
        checkContrast(
          t.getRect(label).center + Offset(time == '2:51' ? 22 : -22, 0),
          ink,
        );
      }
      final volume = find.byWidgetPredicate(
        (w) => w is NowPlayingGlass && w.volume != null,
      );
      expect(t.widget<NowPlayingGlass>(volume).volume, .24);
      final vol = t.getRect(volume);
      checkContrast(vol.bottomCenter - const Offset(0, 6), white);
      checkContrast(vol.topCenter + const Offset(0, 8), white);
      await t.tap(volume);
      await t.pump();
      expect(app.muted, isTrue);
      expect(t.widget<NowPlayingGlass>(volume).volume, 0);
      final target = t.getRect(find.byType(Scrubber));
      expect(target, bar);
      await t.tapAt(target.centerLeft + Offset(target.width * .983, 0));
      await t.pump();
      expect(t.widget<GlassSeekFill>(fill).fraction, closeTo(.983, .00001));
    }, skip: !Platform.isWindows);
  }

  testWidgets('Mac control shapes keep the compact layout and seek fill', (
    t,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    mockMethodChannel(
      t,
      SystemChannels.platform_views,
      onCall: (call) async {
        if (call.method != 'create') return null;
        final args = call.arguments as Map<Object?, Object?>;
        if (args['viewType'] == 'sonara/native-glass') {
          mockMethodChannel(
            t,
            MethodChannel('sonara/native-glass/${args['id']}'),
          );
        }
        return null;
      },
    );
    setTestViewport(t, 1280, 800);
    final app = createTestApp()
      ..clearQueue()
      ..queue = [fakeTrack('Demo', duration: 200000)]
      ..position = 50;
    app.themeEngine.prefs = const ThemeEnginePrefs(
      glassMode: GlassMode.standard,
    );
    await t.pumpWidget(
      appFor(
        app,
        child: const GlassHost(
          mode: GlassMode.standard,
          child: NowPlayingPage(),
        ),
      ),
    );
    await pumpFrames(t);

    Finder panel(String name) => find.byKey(ValueKey('np-$name-panel'));
    // Measure the actual glass. VolumeSeg reserves space for its expanded
    // height even while the visible control is collapsed.
    final panels =
        [
              panel('collapse'),
              panel('seek'),
              panel('shuffle'),
              panel('control'),
              panel('repeat'),
              panel('heart'),
              find.byType(VolumeSeg),
              panel('connect'),
              panel('more'),
            ]
            .map(
              (pane) =>
                  find.descendant(of: pane, matching: find.byType(NativeGlass)),
            )
            .toList();
    final original = panels.map(t.getRect).toList();
    for (final (i, rect) in original.indexed) {
      expect(rect.height, 50);
      if (i != 1 && i != 3) expect(rect.width, 50);
      if (i > 0) expect(rect.left - original[i - 1].right, closeTo(8, .01));
    }
    final icons = find.descendant(
      of: panel('control'),
      matching: find.byType(Ico),
    );
    final fill = find.byType(GlassSeekFill);
    for (final shape in [
      ControlShape.capsule,
      ControlShape.roundedRectangle,
      ControlShape.capsule,
    ]) {
      app.update(() {
        app.themeEngine.prefs = app.themeEngine.prefs.copyWith(
          controlShape: shape,
        );
      });
      await pumpFrames(t, count: 5);
      final radius = shape == ControlShape.capsule ? 25.0 : 16.0;
      expect(panels.map(t.getRect), original);
      for (final pane in panels) {
        expect(t.widget<NativeGlass>(pane).cornerRadius, radius);
      }
      expect(t.widgetList<Ico>(icons).map((icon) => icon.size), [24, 28, 24]);
      expect(t.getRect(fill), original[1]);
      expect(t.getRect(find.byType(Scrubber)), original[1]);
      expect(t.widget<GlassSeekFill>(fill).radius, radius);
      expect(t.widget<GlassSeekFill>(fill).fraction, closeTo(.25, .00001));
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('wheel volume cannot unmute with a downward scroll', (t) async {
    setTestViewport(t, 1280, 800);
    final app = createTestApp()
      ..clearQueue()
      ..queue = [fakeTrack('Demo')];
    app.themeEngine.prefs = const ThemeEnginePrefs(
      glassMode: GlassMode.standard,
    );
    app.setVolume(.84);
    app.toggleMute();
    await t.pumpWidget(appFor(app, child: const NowPlayingPage()));
    await pumpFrames(t);
    final control = find.byWidgetPredicate(
      (w) => w is NowPlayingGlass && w.volume != null,
    );
    final point = t.getCenter(control);
    Future<void> scroll(double dy) async {
      await t.sendEventToBinding(
        PointerScrollEvent(position: point, scrollDelta: Offset(0, dy)),
      );
      await t.pump();
    }

    await scroll(60);
    expect(app.effectiveVolume, 0);
    expect(app.volume, .84);
    await scroll(-60);
    expect(app.effectiveVolume, closeTo(.1, .0001));
  }, skip: !Platform.isWindows);

  testWidgets(
    'only transport shares a capsule and volume expands independently',
    (t) async {
      setTestViewport(t, 1280, 800);
      final app = createTestApp()
        ..clearQueue()
        ..queue = [fakeTrack('Demo', duration: 6600000)]
        ..position = 601;
      app.themeEngine.prefs = const ThemeEnginePrefs(
        glassMode: GlassMode.standard,
      );
      await t.pumpWidget(appFor(app, child: const NowPlayingPage()));
      await pumpFrames(t);
      Finder panel(String name) => find.byKey(ValueKey('np-$name-panel'));
      final volume = find.byWidgetPredicate(
        (w) => w is NowPlayingGlass && w.volume != null,
      );
      final mouse = await t.createGesture(kind: ui.PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      for (final width in [1280.0, 1575.0, 2560.0, 1024.0, 900.0]) {
        t.view.physicalSize = Size(width, 800);
        await pumpFrames(t);
        final shufflePanel = panel('shuffle');
        final controls = panel('control');
        final repeatPanel = panel('repeat');
        final shuffleRect = t.getRect(shufflePanel);
        final capsule = t.getRect(controls);
        final repeatRect = t.getRect(repeatPanel);
        expect(capsule.height, 50);
        expect(shuffleRect.size, Size.square(capsule.height));
        expect(repeatRect.size, Size.square(capsule.height));
        expect(capsule.width / capsule.height, greaterThan(2.4));
        expect(t.getRect(panel('seek')).height, capsule.height);
        final collapse = t.getRect(panel('collapse'));
        expect(collapse.size, Size.square(capsule.height));
        expect(collapse.left, greaterThanOrEqualTo(width * .075));
        expect(width - 2 * collapse.left, lessThanOrEqualTo(1360));
        if (width == 1575) {
          expect(collapse.left, closeTo(173, .5));
          expect(t.getSize(find.byType(GlassSeekFill)).width, greaterThan(460));
        }
        expect(t.getRect(panel('seek')).right, lessThan(shuffleRect.left));
        expect(shuffleRect.right, lessThan(capsule.left));
        expect(capsule.right, lessThan(repeatRect.left));
        expect(t.getRect(find.byType(GlassSeekFill)), t.getRect(panel('seek')));
        expect(t.getSize(panel('seek')).width, greaterThan(48));
        expect(
          find.descendant(
            of: shufflePanel,
            matching: find.byKey(const ValueKey('np-desktop-shuffle')),
          ),
          findsOneWidget,
        );
        for (final name in ['previous', 'play', 'next']) {
          expect(
            find.descendant(
              of: controls,
              matching: find.byKey(ValueKey('np-desktop-$name')),
            ),
            findsOneWidget,
          );
        }
        expect(
          find.descendant(
            of: repeatPanel,
            matching: find.byKey(const ValueKey('np-desktop-repeat')),
          ),
          findsOneWidget,
        );
        final circles = [
          panel('heart'),
          volume,
          panel('connect'),
          panel('more'),
        ];
        final rects = circles.map(t.getRect).toList();
        var right = repeatRect.right;
        for (final rect in rects) {
          expect(rect.left, greaterThan(right));
          expect(rect.width, rects.first.width);
          expect(rect.height, rect.width);
          expect(rect.center.dy, capsule.center.dy);
          right = rect.right;
        }
        expect(right, closeTo(width - collapse.left, .01));
        await mouse.moveTo(rects[1].center);
        await pumpFrames(t);
        final expanded = t.getRect(volume);
        expect(expanded.height, closeTo(160, .01));
        expect(expanded.bottomCenter, rects[1].bottomCenter);
        expect(t.getRect(controls), capsule);
        for (final i in [0, 2, 3]) {
          expect(t.getRect(circles[i]), rects[i]);
        }
        await mouse.moveTo(Offset.zero);
        await pumpFrames(t);
        expect(t.getRect(volume), rects[1]);
      }
      await mouse.removePointer();
    },
    skip: !Platform.isWindows,
  );

  testWidgets('position and clock changes reuse the static glass backdrop', (
    t,
  ) async {
    setTestViewport(t, 2560, 1600);
    t.view.devicePixelRatio = 2;
    final app = createTestApp()
      ..clearQueue()
      ..queue = [fakeTrack('Demo', duration: 276000)]
      ..position = 20;
    app.themeEngine.prefs = const ThemeEnginePrefs(glassMode: GlassMode.ultra);
    await t.pumpWidget(appFor(app, child: const NowPlayingPage()));
    await pumpFrames(t, count: 18);
    final fill = find.byType(GlassSeekFill);
    final old = t.widget<GlassSeekFill>(fill);
    final captures = LiquidGlassDebug.atlasRecorders;
    for (var i = 1; i <= 30; i++) {
      app.position = 20 + i / 10;
      await t.pump();
    }
    expect(t.widget<GlassSeekFill>(fill).fraction, greaterThan(old.fraction));
    expect(find.text('0:23'), findsOneWidget);
    // The fill ends within the sampling radius of the adjacent glass button.
    app.position = 275;
    await t.pump();
    expect(find.text('4:35'), findsOneWidget);
    expect(LiquidGlassDebug.atlasRecorders, captures);
  }, skip: !Platform.isWindows);

  testWidgets(
    'glass seek uses the full capsule for previews, dragging and cancellation',
    (t) async {
      setTestViewport(t, 1024, 768);
      final app = createTestApp()
        ..clearQueue()
        ..queue = [fakeTrack('Demo', duration: 6600000)]
        ..position = 599;
      app.themeEngine.prefs = const ThemeEnginePrefs(
        glassMode: GlassMode.standard,
      );
      await t.pumpWidget(appFor(app, child: const NowPlayingPage()));
      await pumpFrames(t);
      final fill = find.byType(GlassSeekFill);
      GlassSeekFill current() => t.widget<GlassSeekFill>(fill);
      final target = t.getRect(find.byType(Scrubber));
      final bounds = t.getRect(fill);
      Offset point(double f) => bounds.centerLeft + Offset(bounds.width * f, 0);
      expect(target, bounds);
      expect(bounds, t.getRect(find.byKey(const ValueKey('np-seek-panel'))));
      expect(target.height, greaterThanOrEqualTo(50));
      expect(find.text('9:59'), findsOneWidget);
      expect(find.text('110:00'), findsOneWidget);
      app.position = 600;
      await t.pump();
      expect(find.text('10:00'), findsOneWidget);
      expect(t.getRect(fill), bounds);
      final before = current();
      app.position = 600.00001;
      await t.pump();
      expect(current(), same(before));
      final mouse = await t.createGesture(kind: ui.PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(point(.36));
      await t.pump();
      await t.pump(const Duration(milliseconds: 160));
      expect(current().hover, closeTo(.36, .00001));
      expect(find.text('39:36'), findsOneWidget);
      expect(app.position, 600.00001);
      await mouse.removePointer();
      await t.pump();
      expect(current().hover, isNull);
      final drag = await t.startGesture(point(.62));
      await t.pump();
      expect(current().dragging, isTrue);
      expect(current().fraction, closeTo(.62, .00001));
      expect(app.position, closeTo(4092, .00001));
      expect(find.text('68:12'), findsOneWidget);
      await drag.moveTo(point(.37));
      await t.pump();
      expect(find.text('40:42'), findsOneWidget);
      for (final f in [-.1, 1.1]) {
        await drag.moveTo(point(f));
        await t.pump();
        expect(current().fraction, f.clamp(0.0, 1.0));
      }
      await drag.cancel();
      await t.pump();
      expect(current().dragging, isFalse);
      expect(app.position, 600.00001);
      expect(find.text('10:00'), findsOneWidget);
      for (final f in [.0001, .9999]) {
        await t.tapAt(point(f));
        await t.pump();
        expect(current().fraction, closeTo(f, .00001));
        expect(app.position, closeTo(6600 * f, .00001));
      }
      expect(current().hover, isNull, reason: 'A touch release has no hover');
      final dragMouse = await t.createGesture(kind: ui.PointerDeviceKind.mouse);
      await dragMouse.addPointer(location: point(.3));
      await dragMouse.down(point(.3));
      await t.pump();
      await dragMouse.moveTo(point(.42) - const Offset(0, 60));
      await t.pump();
      await dragMouse.up();
      await t.pump();
      expect(current().dragging, isFalse);
      expect(current().hover, isNull);
      expect(app.position, closeTo(6600 * .42, .00001));
      await dragMouse.removePointer();
    },
    skip: !Platform.isWindows,
  );

  testWidgets(
    'seek fill spans the capsule height and clips at the rounded corners',
    (t) async {
      final key = GlobalKey();
      for (final light in [false, true]) {
        for (final (hover, dragging) in [
          (null, false),
          (.75, false),
          (null, true),
        ]) {
          await t.pumpWidget(
            MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: TransportBackdrop(
                light: light,
                child: Center(
                  child: RepaintBoundary(
                    key: key,
                    child: SizedBox(
                      width: 240,
                      height: 24,
                      child: GlassSeekFill(
                        fraction: .5,
                        hover: hover,
                        dragging: dragging,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await t.pump();
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = boundary.toImageSync(pixelRatio: 2);
          final data = await t.runAsync(image.toByteData);
          int alpha(int x, int y) =>
              data!.getUint8((y * image.width + x) * 4 + 3);
          final played = alpha(64, 24);
          expect(played, inInclusiveRange(20, 80));
          expect(alpha(1, 1), 0);
          expect(alpha(1, 24), played);
          final preview = alpha(300, 24);
          expect(
            preview,
            hover == null ? equals(0) : inExclusiveRange(0, played),
          );
          for (final y in [1, 24, 46]) {
            expect(alpha(64, y), played);
            expect(alpha(235, y), played);
            expect(alpha(245, y), preview);
            expect(alpha(414, y), 0);
          }
          image.dispose();
        }
      }
    },
  );

  testWidgets('disabled and reduced blur keep the full seek area', (t) async {
    setTestViewport(t, 1280, 800);
    final app = createTestApp();
    for (final prefs in const [
      ThemeEnginePrefs(glassMode: GlassMode.off),
      ThemeEnginePrefs(glassMode: GlassMode.ultra, reducedBlurMode: true),
    ]) {
      app.themeEngine.prefs = prefs;
      await t.pumpWidget(appFor(app, child: const NowPlayingPage()));
      await pumpFrames(t);
      expect(find.byType(NowPlayingGlass), findsNothing);
      expect(find.byType(Scrubber), findsOneWidget);
      final panel = t.getRect(find.byKey(const ValueKey('np-seek-panel')));
      expect(t.getRect(find.byType(GlassSeekFill)), panel);
      expect(t.getRect(find.byType(Scrubber)), panel);
    }
  });

  testWidgets(
    'only the expanded player opts into the new glass and remote volume',
    (t) async {
      setTestViewport(t, 1280, 800);
      final app = createTestApp()..queue = [fakeTrack('local')];
      app.themeEngine.prefs = const ThemeEnginePrefs(
        glassMode: GlassMode.standard,
      );
      await t.pumpWidget(appFor(app));
      await pumpFrames(t);
      expect(find.byType(NowPlayingGlass, skipOffstage: false), findsNothing);

      Future<void> checkMiniClock(String halfway, String later) async {
        final mini = find.byType(Scrubber);
        final bounds = t.getRect(mini);
        final touch = await t.startGesture(bounds.center);
        await t.pump();
        expect(
          find.descendant(of: mini, matching: find.text(halfway)),
          findsOneWidget,
        );
        await touch.moveTo(bounds.centerLeft + Offset(bounds.width * .8, 0));
        await t.pump();
        expect(
          find.descendant(of: mini, matching: find.text(later)),
          findsOneWidget,
        );
        await touch.cancel();
        await t.pump();
        expect(
          find.descendant(of: mini, matching: find.text(later)),
          findsNothing,
        );
      }

      await checkMiniClock('1:30', '2:24');

      const peer = PairedDeviceRecord(
        deviceId: 'peer',
        deviceName: 'Living room desktop with a very long device name',
        hosts: ['127.0.0.1'],
        port: 37421,
        fingerprintSha256: 'abc',
        token: 'test',
        pairedAtMs: 1,
      );
      final c = app.connect;
      c.debugSetClientConnection(true, peer);
      final now = DateTime.now().millisecondsSinceEpoch;
      final snapshot = PlaybackSnapshot(
        originDeviceId: peer.deviceId,
        revision: 1,
        timestampMs: now,
        playing: true,
        positionMs: 5000,
        positionCapturedAtMs: now,
        durationMs: 210000,
        volume: .6,
        muted: false,
        shuffle: false,
        repeatMode: ConnectRepeatMode.off,
        currentTrack: const ConnectTrackRef(
          title: 'Remote',
          artist: 'Artist',
          durationMs: 210000,
        ),
      );
      await c.debugReceiveMessage(
        ConnectMessage(
          type: ConnectMessageType.stateUpdate,
          id: 'state',
          payload: {'snapshot': snapshot.toJson()},
        ),
        fromPeer: peer,
      );
      await t.pump();
      await checkMiniClock('1:45', '2:48');
      expect(c.remoteSnapshot!.positionMs, 5000);
      app.openNowPlaying(NpTab.queue);
      await pumpFrames(t);
      expect(c.shouldShowRemotePlayer, isTrue);
      expect(
        find.byType(NowPlayingGlass, skipOffstage: false),
        findsNWidgets(9),
      );
      final page = find.byType(NowPlayingPage);
      final progress = find.descendant(
        of: page,
        matching: find.byType(Scrubber),
      );
      final seekBounds = t.getRect(progress);
      Offset point(double f) =>
          seekBounds.centerLeft + Offset(f * seekBounds.width, 0);
      Finder readout(String text) => find.descendant(
        of: find.byKey(const ValueKey('np-elapsed-clock')),
        matching: find.text(text),
      );
      final queue = snapshot.copyWith(
        queueTotal: 1,
        queue: const [
          ConnectTrackRef(title: 'Queued remote', artist: 'Artist'),
        ],
      );
      await c.debugReceiveMessage(
        ConnectMessage(
          type: ConnectMessageType.queueResponse,
          id: 'queue',
          payload: {'snapshot': queue.toJson()},
        ),
        fromPeer: peer,
      );
      await pumpFrames(t);
      final row = find.text('Queued remote');
      final play = find.byKey(const ValueKey('np-desktop-play'));
      final previousRow = t.widget(row);
      final previousPlay = t.widget(play);
      // A fresh snapshot decodes new track objects, but only time changed.
      final tick = snapshot.copyWith(
        revision: 2,
        positionMs: snapshot.durationMs,
        queueTotal: 1,
      );
      await c.debugReceiveMessage(
        ConnectMessage(
          type: ConnectMessageType.stateUpdate,
          id: 'tick',
          payload: {'snapshot': tick.toJson()},
        ),
        fromPeer: peer,
      );
      await t.pump();
      expect(readout('3:30'), findsOneWidget);
      expect(t.widget(play), same(previousPlay));
      expect(t.widget(row), same(previousRow));
      final originalMs = c.remoteSnapshot!.positionMs;
      final seek = await t.startGesture(point(.4));
      await t.pump();
      expect(readout('1:24'), findsOneWidget);
      await seek.moveTo(point(.8));
      await t.pump(const Duration(milliseconds: 600));
      expect(readout('2:48'), findsOneWidget);
      expect(c.remoteSnapshot!.positionMs, originalMs);
      await seek.cancel();
      await t.pump();
      expect(readout('2:48'), findsNothing);
      expect(c.remoteSnapshot!.positionMs, originalMs);
      final commit = await t.startGesture(point(.2));
      await commit.moveTo(point(.6));
      await t.pump();
      expect(readout('2:06'), findsOneWidget);
      expect(c.remoteSnapshot!.positionMs, originalMs);
      await commit.up();
      await t.pump();
      expect(c.remoteSnapshot!.positionMs, 126000);
      expect(readout('2:06'), findsOneWidget);
      final local = (app.volume, app.muted);
      final lens = find.byWidgetPredicate(
        (w) => w is NowPlayingGlass && w.volume != null,
      );
      final center = t.getCenter(lens);
      Future<void> wheel(double dy) async {
        await t.sendEventToBinding(
          PointerScrollEvent(position: center, scrollDelta: Offset(0, dy)),
        );
        await t.pump();
      }

      expect(t.widget<NowPlayingGlass>(lens).volume, .6);
      await wheel(-60);
      expect(c.remoteVolume, closeTo(.7, .0001));
      expect(t.widget<NowPlayingGlass>(lens).volume, closeTo(.7, .0001));
      await t.tapAt(center);
      await t.pump();
      expect(t.widget<NowPlayingGlass>(lens).volume, 0);
      await wheel(60);
      expect(c.remoteMuted, isTrue);
      expect(c.remoteVolume, closeTo(.7, .0001));
      await wheel(-60);
      expect(c.remoteVolume, closeTo(.1, .0001));
      expect(t.widget<NowPlayingGlass>(lens).volume, closeTo(.1, .0001));
      expect((app.volume, app.muted), local);
      app.closeNowPlaying();
      await pumpFrames(t);
      expect(find.byType(NowPlayingGlass, skipOffstage: false), findsNothing);
      c.debugSetClientConnection(false, null);
    },
    skip: !Platform.isWindows,
  );

  for (final mode in [GlassMode.off, GlassMode.ultra]) {
    testWidgets('Now Playing bottom bar follows radiusScale=0 in $mode', (
      t,
    ) async {
      setTestViewport(t, 1280, 800);
      final app = createTestApp()
        ..clearQueue()
        ..queue = [fakeTrack('np-radius')];
      app.themeEngine.prefs = ThemeEnginePrefs(glassMode: mode);
      final previous = activeTheme;
      addTearDown(() => activeTheme = previous);
      activeTheme = const ActiveThemeStyle(isDefault: false, radiusScale: 0);
      await t.pumpWidget(
        appFor(app, locale: const Locale('en'), child: const NowPlayingPage()),
      );
      await pumpFrames(t, count: 6);
      final seek = find.byKey(const ValueKey('np-seek-panel'));
      expect(seek, findsOneWidget);
      if (mode == GlassMode.ultra && Platform.isWindows) {
        final glass = t.widget<NowPlayingGlass>(
          find.descendant(of: seek, matching: find.byType(NowPlayingGlass)),
        );
        expect(glass.radius, 0.0);
        final vol = t.widget<NowPlayingGlass>(
          find.byWidgetPredicate(
            (w) => w is NowPlayingGlass && w.volume != null,
          ),
        );
        expect(vol.radius, 0.0);
      } else if (mode == GlassMode.ultra && Platform.isMacOS) {
        // macOS passes the panel radius through GlassSurface to the renderer.
        for (final panel in [seek, find.byType(VolumeSeg)]) {
          final surface = t.widget<GlassSurface>(
            find.descendant(of: panel, matching: find.byType(GlassSurface)),
          );
          expect(surface.cornerRadius, 0.0);
        }
      } else {
        final box = t.widget<DecoratedBox>(
          find.descendant(of: seek, matching: find.byType(DecoratedBox)).first,
        );
        final shape =
            (box.decoration as ShapeDecoration).shape
                as RoundedSuperellipseBorder;
        expect(shape.borderRadius.resolve(TextDirection.ltr).topLeft.x, 0.0);
      }
    });
  }
}
