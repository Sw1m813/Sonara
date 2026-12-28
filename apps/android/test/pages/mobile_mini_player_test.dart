import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/connect_controller.dart';
import 'package:sonara/shell.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';
import 'package:sonara/ui.dart' show Cover;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../helpers/fakes.dart';
import 'pages_smoke_test.dart' show appFor, prepareEnv;

class _Peer extends ConnectController {
  _Peer(super.app);
  String? device;
  double progress = .25;
  final commands = <ConnectCommandAction>[];

  @override
  String? get connectedPeerId => device;
  @override
  bool get isAnyPeerConnected => device != null;
  @override
  bool get isControllingRemote => device != null;
  @override
  bool get shouldShowRemotePlayer => device != null;
  @override
  ConnectTrackRef? get remoteTrack => device == null
      ? null
      : const ConnectTrackRef(title: 'Remote', artist: 'Artist', trackId: 'r');
  @override
  double get remoteProgress => progress;
  @override
  void sendRemoteCommand(
    ConnectCommandAction action, {
    Map<String, Object?> extra = const {},
  }) => commands.add(action);

  void moveTo(String? id) {
    device = id;
    notifyListeners();
  }
}

class _Player extends AppState {
  late final _peer = _Peer(this);
  @override
  _Peer get connect => _peer;

  final actions = <String>[];
  @override
  void togglePlay() => update(() {
    actions.add('toggle');
    playing = !playing;
  });
  @override
  void next({bool play = true}) => actions.add('next');
  @override
  void prev({bool play = true}) => actions.add('previous');
}

final _frame = find.byKey(const ValueKey('mini-preview'));
Finder _control(String key) => find.byKey(ValueKey('mmini-$key'));

Future<_Player> _mount(
  WidgetTester t, {
  ThemeMiniPlayerStyle style = ThemeMiniPlayerStyle.floating,
}) async {
  setTestViewport(t, 360, 800);
  t.view.devicePixelRatio = 3;
  t.view.physicalSize = const Size(1080, 2400);
  final cover = File('assets/app_icons/3.png').absolute;
  if (const bool.fromEnvironment('GLASS_SCREENSHOTS')) {
    const key = ValueKey('precache');
    await t.pumpWidget(const SizedBox(key: key));
    final context = t.element(find.byKey(key));
    await t.runAsync(
      () => precacheImage(
        ResizeImage.resizeIfNeeded(108, null, FileImage(cover)),
        context,
      ),
    );
  }
  final app = _Player()..clearQueue();
  addTearDown(app.dispose);
  app.queue = [
    fakeTrack(
      'track',
      title: 'Autumn Light',
      artist: 'The Coast',
      cover: cover.path,
    ),
  ];
  app.position = 124;
  final oldTheme = activeTheme;
  addTearDown(() => activeTheme = oldTheme);
  activeTheme = ActiveThemeStyle(
    isDefault: false,
    miniPlayerStyle: style,
    glassBlur: 12,
    glassOpacity: .38,
  );
  await t.pumpWidget(
    appFor(
      app,
      locale: const Locale('en'),
      child: const Center(
        child: RepaintBoundary(
          key: ValueKey('mini-preview'),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Color(0xff9e7153),
                  Color(0xff58202f),
                  Color(0xff272441),
                  Color(0xff535775),
                ],
              ),
            ),
            child: Padding(
              padding: EdgeInsets.only(top: 10, bottom: 2),
              child: MobileMiniPlayer(),
            ),
          ),
        ),
      ),
    ),
  );
  await pumpFrames(t);
  return app;
}

Future<void> _preview(WidgetTester t) async {
  if (!const bool.fromEnvironment('GLASS_SCREENSHOTS')) return;
  final assets = t
      .widgetList<Image>(find.byType(Image))
      .map((i) => i.image)
      .whereType<AssetImage>()
      .toSet();
  await t.runAsync(
    () => Future.wait([
      for (final asset in assets) precacheImage(asset, t.element(_frame)),
    ]),
  );
  await t.pump();
  final boundary = t.renderObject<RenderRepaintBoundary>(_frame);
  final image = (boundary.debugLayer! as OffsetLayer).toImageSync(
    Offset.zero & boundary.size,
    pixelRatio: 3,
  );
  await t.runAsync(() async {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('build/slim-phone-mini.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
  });
  image.dispose();
}

void main() {
  setUpAll(prepareEnv);
  group('floating phone mini player', () {
    testWidgets('artwork clears both the end cap and the progress line', (
      t,
    ) async {
      await _mount(t);
      await _preview(t);
      for (final width in [320.0, 360.0, 390.0, 720.0]) {
        t.view.physicalSize = Size(width * 3, 2400);
        await t.pump();
        final bar = t.getRect(_control('swipe'));
        final art = t.getRect(find.byType(Cover));
        expect(art.left - bar.left, 23);
        expect(art.height, width < 360 ? 32 : 36);
        expect(art.center.dy, bar.center.dy);
        expect(bar.bottom - art.bottom, greaterThanOrEqualTo(11));
        expect(_control('play'), findsOneWidget);
        expect(_control('connect'), findsOneWidget);
        expect(_control('previous'), findsNothing);
        expect(_control('next'), findsNothing);
        expect(t.getSize(_control('play')).width, greaterThanOrEqualTo(44));
        expect(t.takeException(), isNull);
      }
    });

    testWidgets(
      'the floating progress uses a full-height desktop-style translucent fill',
      (t) async {
        final app = await _mount(t);
        final bar = t.getRect(_control('swipe'));
        final track = t.getRect(_control('progress'));
        expect(track, bar);
        final clip = t.widget<ClipRRect>(
          find.descendant(
            of: _control('progress'),
            matching: find.byType(ClipRRect),
          ),
        );
        expect(clip.borderRadius, BorderRadius.circular(bar.height / 2));

        final fillFinder = find.descendant(
          of: _control('progress'),
          matching: find.byType(ColoredBox),
        );
        void verify(double fraction, Color expectedColor) {
          expect(fillFinder, findsOneWidget);
          final box = t.widget<ColoredBox>(fillFinder);
          expect(box.color, expectedColor);
          final fill = t.getRect(fillFinder);
          expect(fill.left, track.left);
          expect(fill.top, track.top);
          expect(fill.height, track.height);
          expect(fill.width, closeTo(track.width * fraction, .001));
        }

        verify(app.progress, P.dark ? wa(0.18) : ba(0.08));
        expect(find.text('2:04'), findsNothing);
        final peer = app.connect;
        for (final fraction in [0.0, .001, .25, 1.0]) {
          peer.progress = fraction;
          peer.moveTo('remote');
          await t.pump();
          verify(fraction, accent.withValues(alpha: 0.25));
        }
      },
    );

    testWidgets(
      'swiping either the title or buttons skips once, taps stay separate',
      (t) async {
        final app = await _mount(t);
        await t.drag(_control('now'), const Offset(-100, 3));
        await t.drag(_control('play'), const Offset(64, -6));
        await t.pump();
        expect(app.actions, ['next', 'previous']);
        expect(app.npOpen, isFalse);
        await t.tap(_control('play'));
        await t.pump();
        expect(_control('pause'), findsOneWidget);
        await t.tap(_control('pause'));
        await t.tap(_control('now'));
        await t.pump();
        expect(app.actions, ['next', 'previous', 'toggle', 'toggle']);
        expect(app.npOpen, isTrue);
      },
    );

    testWidgets(
      'short, reversed and cancelled gestures do not skip; upward fling opens',
      (t) async {
        final app = await _mount(t);
        final bar = _control('swipe');
        await t.timedDrag(
          bar,
          const Offset(-30, 2),
          const Duration(milliseconds: 400),
        );
        expect(app.actions, isEmpty);
        final drag = await t.startGesture(t.getCenter(bar));
        await drag.moveBy(const Offset(-82, 0));
        await drag.moveBy(const Offset(76, 0));
        await drag.up();
        expect(app.actions, isEmpty);
        final cancelled = await t.startGesture(t.getCenter(bar));
        await cancelled.moveBy(const Offset(82, 0));
        await cancelled.cancel();
        await t.pump();
        expect(app.actions, isEmpty);
        expect(app.npOpen, isFalse);
        await t.fling(bar, const Offset(5, -150), 1050);
        await t.pump();
        expect(app.npOpen, isTrue);
        expect(app.actions, isEmpty);
      },
    );

    testWidgets('Connect skips stay remote and stop when the device changes', (
      t,
    ) async {
      final app = await _mount(t);
      final remote = app.connect..moveTo('first');
      await t.pump();
      final title = t.widget(_control('now'));
      remote.progress = .75;
      remote.moveTo('first');
      await t.pump();
      expect(t.widget(_control('now')), same(title));
      final bar = _control('swipe');
      await t.drag(bar, const Offset(-80, 0));
      await t.drag(bar, const Offset(80, 0));
      await t.tap(_control('play'));
      final drag = await t.startGesture(t.getCenter(bar));
      await drag.moveBy(const Offset(-96, 0));
      remote.moveTo('second');
      await t.pump();
      await drag.up();
      await t.pump();
      final disconnect = await t.startGesture(t.getCenter(bar));
      await disconnect.moveBy(const Offset(84, 0));
      remote.moveTo(null);
      // The gesture ends in the same frame as the disconnection.
      await disconnect.up();
      await t.pump();
      expect(remote.commands, [
        ConnectCommandAction.next,
        ConnectCommandAction.prev,
        ConnectCommandAction.toggle,
      ]);
      expect(app.actions, isEmpty);
    });

    for (final style in [
      ThemeMiniPlayerStyle.docked,
      ThemeMiniPlayerStyle.compact,
    ]) {
      testWidgets('$style retains its original controls', (t) async {
        final app = await _mount(t, style: style);
        expect(_control('swipe'), findsNothing);
        expect(t.getRect(find.byType(Cover)).left - t.getRect(_frame).left, 8);
        expect(
          find.descendant(
            of: _control('progress'),
            matching: find.byType(ClipRRect),
          ),
          findsNothing,
        );
        await t.tap(_control('next'));
        await t.tap(_control('previous'));
        expect(app.actions, ['next', 'previous']);
      });
    }
  }, skip: !mobileLayout);
}
