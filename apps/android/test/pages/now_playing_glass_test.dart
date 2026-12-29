import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/liquid_glass.dart'
    show LiquidGlass, LiquidGlassDebug, LiquidGlassHost;
import 'package:sonara/data.dart' show LyricLine;
import 'package:sonara/extensions/connect_controller.dart';
import 'package:sonara/extensions/connect_ui.dart'
    show
        ConnectGlyph,
        ConnectVolumeSlider,
        MobileConnectVolume,
        showConnectModal;
import 'package:sonara/extensions/theme_controller.dart';
import 'package:sonara/pages/now_playing.dart';
import 'package:sonara/shell.dart' show Shell;
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';
import 'package:sonara/ui.dart'
    show Cover, GlassHost, GlassSurface, Ico, Scrubber;
import 'package:sonara/ui/dialog.dart' show closeDialogCard;
import 'package:sonara/ui/now_playing_glass.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../helpers/fakes.dart';
import 'pages_smoke_test.dart' show appFor, prepareEnv;

class _VolumePeer extends ConnectController {
  _VolumePeer(super.app);

  String device = 'first';
  final writes = <(String, double)>[];
  @override
  bool get isAnyPeerConnected => true;
  @override
  String get connectedPeerId => device;
  @override
  double get remoteVolume => writes.isEmpty ? .5 : writes.last.$2;

  @override
  void sendRemoteCommand(
    ConnectCommandAction action, {
    Map<String, Object?> extra = const {},
  }) {
    expect(action, ConnectCommandAction.setVolume);
    writes.add((device, extra['value']! as double));
  }
}

class _LyricTestApp extends AppState {
  _LyricTestApp(this._lines, this._activeIndex);
  final List<LyricLine> _lines;
  final int _activeIndex;

  @override
  List<LyricLine> get lyricLines => _lines;

  @override
  int get lyricIndex => _activeIndex;
}

void main() {
  setUpAll(prepareEnv);

  void expectFlatControls(WidgetTester t, {required bool playing}) {
    expect(
      find.descendant(
        of: find.byType(NowPlayingPage),
        matching: find.byWidgetPredicate(
          (w) => w is GlassSurface || w is LiquidGlass,
        ),
      ),
      findsNothing,
    );
    final play = find.byKey(const ValueKey('np-phone-play'));
    expect(t.getSize(play), const Size.square(60));
    expect(
      find.descendant(of: play, matching: find.byType(DecoratedBox)),
      findsNothing,
    );
    final icon = find.descendant(of: play, matching: find.byType(Ico));
    expect(t.widget<Ico>(icon).name, playing ? 'pause' : 'play');
  }

  testWidgets(
    'mobile volume coalesces writes, flushes the last one and isolates devices',
    (t) async {
      setTestViewport(t, 390, 844);
      final app = createTestApp();
      final peer = _VolumePeer(app);
      addTearDown(peer.dispose);
      await t.pumpWidget(
        appFor(
          app,
          child: Center(
            child: SizedBox(
              width: 260,
              child: MobileConnectVolume(connect: peer),
            ),
          ),
        ),
      );
      final slider = find.byType(ConnectVolumeSlider);
      final rect = t.getRect(slider);
      Offset at(double f) => rect.centerLeft + Offset(rect.width * f, 0);
      final finger = await t.startGesture(at(.1));
      await finger.moveTo(at(.4));
      await t.pump();
      expect(peer.writes, hasLength(1));
      for (var i = 1; i <= 10; i++) {
        await finger.moveTo(at(.4 + i * .04));
        await t.pump(const Duration(milliseconds: 2));
      }
      expect(peer.writes, hasLength(1));
      expect(find.text('80%'), findsOneWidget);
      await t.pump(const Duration(milliseconds: 31));
      expect(peer.writes, hasLength(2));
      expect(peer.writes.last.$2, closeTo(.8, .001));
      await finger.moveTo(at(.31));
      await finger.up();
      await t.pump(const Duration(milliseconds: 200));
      expect(peer.writes, hasLength(3));
      expect(peer.writes.last.$2, closeTo(.31, .001));

      final second = await t.startGesture(at(.3));
      await second.moveTo(at(.7));
      await t.pump();
      expect(peer.writes, hasLength(4));
      peer.device = 'second';
      await second.moveTo(at(.1));
      await t.pump(const Duration(milliseconds: 60));
      await second.up();
      await t.pump(const Duration(milliseconds: 200));
      expect(peer.writes, hasLength(4));
      expect(peer.writes.map((w) => w.$1), everyElement('first'));
      await t.tapAt(at(.55));
      await t.pump();
      expect(peer.writes.last.$1, 'second');
      expect(peer.writes.last.$2, closeTo(.55, .001));
    },
    skip: !mobileLayout,
  );

  testWidgets(
    'remote seek and volume gestures stay local to the selected peer',
    (t) async {
      setTestViewport(t, 390, 844);
      final app = createTestApp()..queue = [fakeTrack('local')];
      app.themeEngine.prefs = const ThemeEnginePrefs(
        glassMode: GlassMode.standard,
      );
      await t.pumpWidget(appFor(app));
      await pumpFrames(t);
      expect(find.byType(PhoneSliderTrack, skipOffstage: false), findsNothing);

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
      Future<void> receive(PlaybackSnapshot snapshot) => c.debugReceiveMessage(
        ConnectMessage(
          type: ConnectMessageType.stateUpdate,
          id: 'state-${snapshot.revision}',
          payload: {'snapshot': snapshot.toJson()},
        ),
        fromPeer: peer,
      );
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
      await receive(snapshot);
      app.openNowPlaying();
      await pumpFrames(t);
      expect(c.shouldShowRemotePlayer, isTrue);
      expectFlatControls(t, playing: true);
      final page = find.byType(NowPlayingPage);
      final progress = find.descendant(
        of: page,
        matching: find.byType(Scrubber),
      );
      final seekRect = t.getRect(progress);
      Offset point(Rect rect, double f) =>
          rect.centerLeft + Offset(f * rect.width, 0);
      Finder readout(String value) =>
          find.descendant(of: progress, matching: find.text(value));
      showQueueSheet(t.element(page));
      await pumpFrames(t);
      await receive(
        snapshot.copyWith(
          revision: 2,
          queueTotal: 1,
          queue: const [
            ConnectTrackRef(title: 'Queued remote', artist: 'Artist'),
          ],
        ),
      );
      await pumpFrames(t);
      final row = find.text('Queued remote');
      final play = find.byKey(const ValueKey('np-phone-play'));
      final previousRow = t.widget(row);
      final previousPlay = t.widget(play);
      await receive(
        snapshot.copyWith(
          revision: 3,
          positionMs: snapshot.durationMs,
          queueTotal: 1,
        ),
      );
      await t.pump();
      expect(readout('3:30'), findsOneWidget);
      expect(readout('-0:00'), findsOneWidget);
      expect(t.widget(play), same(previousPlay));
      expect(t.widget(row), same(previousRow));
      expect(closeQueueSheet(), isTrue);
      await pumpFrames(t);
      final originalMs = c.remoteSnapshot!.positionMs;
      final localPosition = app.position;
      final localVolume = app.volume;
      final seek = await t.startGesture(point(seekRect, .4));
      await t.pump();
      expect(readout('1:24'), findsOneWidget);
      expect(readout('-2:06'), findsOneWidget);
      await seek.moveTo(point(seekRect, .8));
      await t.pump(const Duration(milliseconds: 600));
      expect(readout('2:48'), findsOneWidget);
      expect(readout('-0:42'), findsOneWidget);
      expect(c.remoteSnapshot!.positionMs, originalMs);
      await seek.cancel();
      await t.pump();
      expect(readout('2:48'), findsNothing);
      expect(readout('-0:42'), findsNothing);
      expect(c.remoteSnapshot!.positionMs, originalMs);
      final commit = await t.startGesture(point(seekRect, .2));
      await commit.moveTo(point(seekRect, .6));
      await t.pump();
      expect(readout('2:06'), findsOneWidget);
      expect(readout('-1:24'), findsOneWidget);
      expect(c.remoteSnapshot!.positionMs, originalMs);
      await commit.up();
      await t.pump();
      expect(c.remoteSnapshot!.positionMs, 126000);
      expect(readout('2:06'), findsOneWidget);
      expect(readout('-1:24'), findsOneWidget);

      final slider = find.byType(ConnectVolumeSlider);
      final pages = find.descendant(of: page, matching: find.byType(PageView));
      final initialPages = t.widget<PageView>(pages);
      final rect = t.getRect(slider);
      expect(rect.width, greaterThanOrEqualTo(110));
      expect(rect.height, greaterThanOrEqualTo(44));
      final rail = find.descendant(
        of: slider,
        matching: find.byType(PhoneSliderTrack),
      );
      expect(t.getSize(rail).width, rect.width);
      expect(t.widget<PhoneSliderTrack>(rail).fraction, .6);
      c.remoteToggleMute();
      await t.pump();
      expect(t.widget<PhoneSliderTrack>(rail).fraction, 0);
      expect(find.text('0%'), findsOneWidget);
      expect(c.remoteVolume, .6);
      c.remoteToggleMute();
      await t.pump();
      expect(t.widget<PhoneSliderTrack>(rail).fraction, .6);
      await t.tapAt(point(rect, .33));
      await t.pump();
      expect(c.remoteVolume, closeTo(.33, .0001));
      final drag = await t.startGesture(point(rect, .33));
      await drag.moveTo(point(rect, .76));
      await t.pump(const Duration(milliseconds: 80));
      expect(c.remoteVolume, closeTo(.76, .0001));
      expect(t.widget<PhoneSliderTrack>(rail).dragging, isTrue);

      // A delayed device update must not move the preview away from the finger.
      await receive(snapshot.copyWith(revision: 4, volume: .33));
      await t.pump();
      expect(c.remoteVolume, .33);
      expect(t.widget<PhoneSliderTrack>(rail).fraction, closeTo(.76, .0001));
      expect(find.text('76%'), findsOneWidget);
      for (final f in [-.1, 1.1, .83, .42]) {
        await drag.moveTo(point(rect, f));
        await t.pump(const Duration(milliseconds: 4));
        final expected = f.clamp(0.0, 1.0);
        expect(
          t.widget<PhoneSliderTrack>(rail).fraction,
          closeTo(expected, .0001),
        );
        expect(find.text('${(expected * 100).round()}%'), findsOneWidget);
      }
      await drag.up();
      await t.pump(const Duration(milliseconds: 100));
      expect(c.remoteVolume, closeTo(.42, .0001));
      expect(t.widget<PhoneSliderTrack>(rail).dragging, isFalse);
      expect(t.widget<PageView>(pages), same(initialPages));

      final pager = t.state(pages);
      await receive(
        c.remoteSnapshot!.copyWith(
          revision: 5,
          currentTrack: const ConnectTrackRef(
            title: 'Next remote song',
            artist: 'Another artist',
            coverUrl: 'assets/app_icon.png',
            durationMs: 210000,
          ),
        ),
      );
      await t.pump();
      expect(
        find.descendant(of: page, matching: find.text('Next remote song')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: pages,
          matching: find.byWidgetPredicate(
            (w) => w is Cover && w.id == 'assets/app_icon.png',
          ),
        ),
        findsOneWidget,
      );
      expect(t.state(pages), same(pager));
      app.closeNowPlaying();
      await pumpFrames(t);
      expect(find.byType(PhoneSliderTrack, skipOffstage: false), findsNothing);
      showConnectModal(t.element(find.byType(Shell)), app);
      await pumpFrames(t);
      expect(slider, findsNothing);
      expect(closeDialogCard(), isTrue);
      await pumpFrames(t);
      expect(app.volume, localVolume);
      expect(app.position, localPosition);
      c.debugSetClientConnection(false, null);
    },
    skip: !mobileLayout,
  );

  testWidgets('phone controls stay flat across glass quality changes', (
    t,
  ) async {
    setTestViewport(t, 390, 844);
    final app = createTestApp()..queue = [fakeTrack('Demo')];
    app.themeEngine.prefs = const ThemeEnginePrefs(glassMode: GlassMode.off);
    final mode = ValueNotifier(GlassMode.ultra);
    addTearDown(mode.dispose);
    await t.pumpWidget(
      appFor(
        app,
        child: ValueListenableBuilder<GlassMode>(
          valueListenable: mode,
          child: const NowPlayingPage(),
          builder: (_, quality, child) =>
              GlassHost(mode: quality, child: child!),
        ),
      ),
    );
    await pumpFrames(t);
    final page = t.state(find.byType(PageView));
    for (final quality in [
      GlassMode.ultra,
      GlassMode.off,
      GlassMode.standard,
    ]) {
      mode.value = quality;
      await pumpFrames(t);
      expect(find.byType(LiquidGlassHost), findsOneWidget);
      expect(t.state(find.byType(PageView)), same(page));
      expect(find.byType(PhoneSliderTrack), findsOneWidget);
      expectFlatControls(t, playing: false);
      expect(t.takeException(), isNull);
    }
  }, skip: !mobileLayout);

  for (final light in [false, true]) {
    testWidgets('phone controls follow the backdrop contrast, light=$light', (
      t,
    ) async {
      setTestViewport(t, 390, 844);
      final app = createTestApp()
        ..clearQueue()
        ..queue = [fakeTrack('Demo', duration: 276000)]
        ..position = 171;
      app.themeEngine.prefs = ThemeEnginePrefs(
        glassMode: light ? GlassMode.standard : GlassMode.ultra,
      );
      final previous = activeTheme;
      addTearDown(() => activeTheme = previous);
      activeTheme = ActiveThemeStyle(
        isDefault: false,
        lyricsBackgroundColor: light ? white : const Color(0xff20171b),
        paletteMixStrength: 0,
      );
      await t.pumpWidget(
        appFor(app, locale: const Locale('en'), child: const NowPlayingPage()),
      );
      await pumpFrames(t);
      expect(find.byType(LiquidGlassHost), findsOneWidget);
      expectFlatControls(t, playing: false);
      final rail = find.byType(PhoneSliderTrack);
      expect(t.widget<PhoneSliderTrack>(rail).height, 4);
      expect(
        t.widget<PhoneSliderTrack>(rail).fraction,
        closeTo(171 / 276, .00001),
      );
      expect(t.getCenter(find.text('2:51')).dx, lessThan(t.getCenter(rail).dx));
      expect(
        t.getCenter(find.text('-1:45')).dx,
        greaterThan(t.getCenter(rail).dx),
      );
      final ink = light ? darkInk : white;
      expect(t.widget<ConnectGlyph>(find.byType(ConnectGlyph)).color, ink);
      for (final label in [
        'This device',
        app.track.title,
        app.track.artist,
        'Signal Path',
      ]) {
        final text = t.widget<CjkText>(
          find.byWidgetPredicate((w) => w is CjkText && w.data == label),
        );
        expect(text.style!.color!.withValues(alpha: 1), ink, reason: label);
      }
      for (final name in ['previous', 'play', 'next', 'queue', 'more']) {
        final icon = t.widget<Ico>(
          find.descendant(
            of: find.byKey(ValueKey('np-phone-$name')),
            matching: find.byType(Ico),
          ),
        );
        expect(icon.color!.withValues(alpha: 1), ink, reason: name);
      }
    }, skip: !mobileLayout);
  }

  testWidgets('position and clock changes avoid new glass captures', (t) async {
    setTestViewport(t, 740, 1640);
    t.view.devicePixelRatio = 2;
    final app = createTestApp()
      ..clearQueue()
      ..queue = [fakeTrack('Demo', duration: 276000)]
      ..position = 20;
    app.themeEngine.prefs = const ThemeEnginePrefs(glassMode: GlassMode.ultra);
    await t.pumpWidget(appFor(app, child: const NowPlayingPage()));
    await pumpFrames(t, count: 18);
    final rail = find.byType(PhoneSliderTrack);
    final old = t.widget<PhoneSliderTrack>(rail);
    final captures = LiquidGlassDebug.atlasRecorders;
    for (var i = 1; i <= 30; i++) {
      app.position = 20 + i / 10;
      await t.pump();
    }
    expect(
      t.widget<PhoneSliderTrack>(rail).fraction,
      greaterThan(old.fraction),
    );
    expect(find.text('0:23'), findsOneWidget);
    expect(find.text('-4:13'), findsOneWidget);
    expect(LiquidGlassDebug.atlasRecorders, captures);
  }, skip: !mobileLayout);

  testWidgets(
    'phone seek previews both clocks and restores them on cancellation',
    (t) async {
      setTestViewport(t, 360, 800);
      final app = createTestApp()
        ..clearQueue()
        ..queue = [fakeTrack('Demo', duration: 6600000)]
        ..position = 599;
      app.themeEngine.prefs = const ThemeEnginePrefs(
        glassMode: GlassMode.standard,
      );
      await t.pumpWidget(appFor(app, child: const NowPlayingPage()));
      await pumpFrames(t);
      final rail = find.byType(PhoneSliderTrack);
      PhoneSliderTrack current() => t.widget<PhoneSliderTrack>(rail);
      final target = t.getRect(find.byType(Scrubber));
      final bounds = t.getRect(rail);
      Offset point(double f) => bounds.centerLeft + Offset(bounds.width * f, 0);
      expect(target.left, bounds.left);
      expect(target.right, bounds.right);
      expect(target.height, greaterThanOrEqualTo(36));
      expect(find.text('9:59'), findsOneWidget);
      expect(find.text('-100:01'), findsOneWidget);
      // Subtract displayed seconds so the two clocks still sum to 110:00.
      app.position = 600.5;
      await t.pump();
      expect(find.text('10:01'), findsOneWidget);
      expect(find.text('-99:59'), findsOneWidget);
      app.position = 600;
      await t.pump();
      expect(find.text('10:00'), findsOneWidget);
      expect(find.text('-100:00'), findsOneWidget);
      expect(t.getRect(rail), bounds);
      final before = current();
      app.position = 600.00001;
      await t.pump();
      expect(current(), same(before));
      final drag = await t.startGesture(point(.62));
      await t.pump();
      expect(current().dragging, isTrue);
      expect(current().fraction, closeTo(.62, .00001));
      expect(app.position, closeTo(4092, .00001));
      expect(find.text('68:12'), findsOneWidget);
      expect(find.text('-41:48'), findsOneWidget);
      await drag.moveTo(point(.37));
      await t.pump();
      expect(find.text('40:42'), findsOneWidget);
      expect(find.text('-69:18'), findsOneWidget);
      for (final f in [-.1, 1.1]) {
        await drag.moveTo(point(f));
        await t.pump();
        expect(current().fraction, f.clamp(0.0, 1.0));
        expect(find.text(f < 0 ? '-110:00' : '-0:00'), findsOneWidget);
      }
      await drag.cancel();
      await t.pump();
      expect(current().dragging, isFalse);
      expect(app.position, 600.00001);
      expect(find.text('10:00'), findsOneWidget);
      expect(find.text('-100:00'), findsOneWidget);
      for (final f in [.0001, .9999]) {
        await t.tapAt(point(f));
        await t.pump();
        expect(current().fraction, closeTo(f, .00001));
        expect(app.position, closeTo(6600 * f, .00001));
      }
      expect(current().hover, isNull, reason: 'A touch release has no hover');
    },
    skip: !mobileLayout,
  );

  testWidgets(
    'phone slider uses flat, handle-free colors during hover and drag',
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
                      child: PhoneSliderTrack(
                        fraction: .5,
                        height: 5,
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
          int pixel(int x, int y) => data!.getUint32((y * image.width + x) * 4);
          int alpha(int x, int y) => pixel(x, y) & 0xff;
          final played = alpha(64, 24);
          final remaining = alpha(414, 24);
          expect(played, greaterThan(remaining));
          expect(remaining, closeTo((light ? .20 : .25) * 255, 1));
          final preview = alpha(300, 24);
          expect(
            preview,
            hover == null
                ? equals(remaining)
                : inExclusiveRange(remaining, played),
          );
          for (final y in [20, 24, 27]) {
            expect(pixel(64, y), pixel(64, 24));
            expect(pixel(220, y), pixel(64, 24));
            expect(pixel(414, y), pixel(414, 24));
          }
          final halfHeight =
              5 +
              (dragging
                  ? 2
                  : hover != null
                  ? 1
                  : 0);
          for (final x in [236, 239, 240, 360]) {
            expect(alpha(x, 24 - halfHeight - 2), 0);
            expect(alpha(x, 24 + halfHeight + 1), 0);
          }
          image.dispose();
        }
      }
    },
  );

  testWidgets('disabled and reduced blur keep the same flat controls', (
    t,
  ) async {
    setTestViewport(t, 390, 844);
    final app = createTestApp();
    for (final prefs in const [
      ThemeEnginePrefs(glassMode: GlassMode.off),
      ThemeEnginePrefs(glassMode: GlassMode.ultra, reducedBlurMode: true),
    ]) {
      app.themeEngine.prefs = prefs;
      await t.pumpWidget(appFor(app, child: const NowPlayingPage()));
      await pumpFrames(t);
      expectFlatControls(t, playing: false);
      expect(find.byType(Scrubber), findsOneWidget);
      expect(find.byType(PhoneSliderTrack), findsOneWidget);
    }
  }, skip: !mobileLayout);

  testWidgets(
    'cover page lyric peek blurs upper and lower lines while keeping center line sharp',
    (t) async {
      setTestViewport(t, 390, 844);
      final app =
          _LyricTestApp(const [
              LyricLine('Previous lyric line', '', 0, null, 3000),
              LyricLine('Current active lyric line', '', 3000, null, 6000),
              LyricLine('Next upcoming lyric line', '', 6000, null, 9000),
            ], 1)
            ..clearQueue()
            ..queue = [fakeTrack('blur-peek')]
            ..index = 0;
      addTearDown(app.dispose);
      await t.pumpWidget(appFor(app, child: const NowPlayingPage()));
      await pumpFrames(t);

      final prevText = find.text('Previous lyric line');
      final curText = find.text('Current active lyric line');
      final nextText = find.text('Next upcoming lyric line');
      expect(prevText, findsOneWidget);
      expect(curText, findsOneWidget);
      expect(nextText, findsOneWidget);

      expect(
        find.ancestor(of: prevText, matching: find.byType(ImageFiltered)),
        findsOneWidget,
      );
      expect(
        find.ancestor(of: nextText, matching: find.byType(ImageFiltered)),
        findsOneWidget,
      );
      expect(
        find.ancestor(of: curText, matching: find.byType(ImageFiltered)),
        findsNothing,
      );
    },
    skip: !mobileLayout,
  );
}
