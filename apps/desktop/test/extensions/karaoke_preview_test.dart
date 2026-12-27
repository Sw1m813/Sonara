import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/ext_settings_widgets.dart';
import 'package:sonara/extensions/karaoke_lyric_text.dart';
import 'package:sonara/ui/frame_clock.dart';

import '../helpers/fakes.dart';
import '../pages/pages_smoke_test.dart' show appFor;

void main() {
  testWidgets('lyrics preview only ticks inside the settings viewport', (
    tester,
  ) async {
    setTestViewport(tester, 480, 240);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      appFor(
        createTestApp(),
        child: SingleChildScrollView(
          controller: scroll,
          child: const Column(
            children: [
              SizedBox(height: 320),
              KaraokeEffectPreview(),
              SizedBox(height: 800),
            ],
          ),
        ),
      ),
    );

    Future<void> check(bool playing) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      // Let the preview register with the shared frame clock after layout.
      await tester.pump(const Duration(milliseconds: 16));
      final text = tester.widget<KaraokeLyricText>(
        find.byType(KaraokeLyricText),
      );
      expect(text.overridePlaying, playing);
      expect(FrameClock.instance.running, playing);
    }

    await check(false);
    scroll.jumpTo(100); // Only the top of the card is visible.
    await check(true);
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await check(false);
    scroll.jumpTo(320);
    await check(true);
    scroll.jumpTo(0);
    await check(false);

    tester.view.physicalSize = const Size(480, 600);
    await check(true);
    tester.view.physicalSize = const Size(480, 240);
    await check(false);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}
