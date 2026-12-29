import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart';
import 'package:sonara/extensions/karaoke_lyric_text.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart' show appRenderPause;
import 'package:sonara/ui/frame_clock.dart';

class _Player extends AppState {
  // Input samples come from the test instead of a native playback engine.
  @override
  bool get lyricClockRunning => playing;
}

void main() {
  const line = LyricLine('AB', '', 0, null, 4000, [
    LyricWordSpan('A', 1000, 1500),
    LyricWordSpan('B', 2200, 3200),
  ]);

  late _Player app;
  Future<void> mount(WidgetTester t, {bool visible = true}) async {
    await t.pumpWidget(
      AppScope(
        state: app,
        child: TickerMode(
          enabled: visible,
          child: const Directionality(
            textDirection: TextDirection.ltr,
            child: KaraokeLyricText(
              line: line,
              text: 'AB',
              style: TextStyle(fontSize: 24),
              activeColor: Color(0xFFFFFFFF),
              inactiveColor: Color(0x77FFFFFF),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> start(WidgetTester t) async {
    t.view.display.refreshRate = 120;
    addTearDown(t.view.display.resetRefreshRate);
    app = _Player()
      ..clearQueue()
      ..playing = true
      ..position = 1.1;
    addTearDown(app.dispose);
    await mount(t);
    expect(FrameClock.instance.running, isFalse);
    expect(t.binding.transientCallbackCount, 1);
  }

  testWidgets('120 Hz sweep follows vsync and stops 250 ms after a stall', (
    t,
  ) async {
    await start(t);
    await t.pump(const Duration(microseconds: 8333));
    expect(t.binding.transientCallbackCount, 1);
    await t.pump(const Duration(milliseconds: 242));
    expect(t.binding.transientCallbackCount, 0);
    app.position = 1.4;
    await t.pump();
    expect(t.binding.transientCallbackCount, 1);
    app.pause();
    await t.pump();
    expect(t.binding.transientCallbackCount, 0);
  });

  testWidgets('120 Hz sweep sleeps between words and after the line', (
    t,
  ) async {
    await start(t);
    app.position = 1.45;
    await t.pump(const Duration(milliseconds: 60));
    expect(t.binding.transientCallbackCount, 0);
    app.position = 1.7;
    expect(t.binding.hasScheduledFrame, isFalse);
    app.position = 2.1;
    await t.pump(const Duration(milliseconds: 95));
    expect(t.binding.hasScheduledFrame, isFalse);
    await t.pump(const Duration(milliseconds: 10));
    expect(t.binding.transientCallbackCount, 1);
    app.position = 3.3;
    await t.pump();
    expect(t.binding.transientCallbackCount, 0);
    app.position = 3.5;
    expect(t.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('120 Hz sweep stops when covered or minimized', (t) async {
    await start(t);
    await mount(t, visible: false);
    expect(t.binding.transientCallbackCount, 0);
    app.position = 1.3;
    await mount(t);
    expect(t.binding.transientCallbackCount, 1);
    addTearDown(() => appRenderPause.setWindowHidden(false));
    appRenderPause.setWindowHidden(true);
    await t.pump();
    expect(t.binding.transientCallbackCount, 0);
    appRenderPause.setWindowHidden(false);
    await t.pump();
    expect(t.binding.transientCallbackCount, 1);
  });
}
