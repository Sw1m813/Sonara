import 'dart:typed_data';

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart';
import 'package:sonara/extensions/karaoke_lyric_text.dart';
import 'package:sonara/state.dart';

import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);

  for (final fallback in [false, true]) {
    testWidgets('sung glow has no rectangular edge (simulated: $fallback)', (
      t,
    ) async {
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      const line = LyricLine('M', '', 1000, null, 1500, [
        LyricWordSpan('M', 1000, 1500),
      ]);
      final key = GlobalKey();
      // Regular Ahem is a solid square. Inheriting the app's bold weight
      // would extend synthetic ink into the first pixel of our halo sample.
      // Use a fractional offset like a scaled and floating active line.
      await t.pumpWidget(
        appFor(
          app,
          child: Center(
            child: RepaintBoundary(
              key: key,
              child: SizedBox.square(
                dimension: 160,
                child: Center(
                  child: Transform.translate(
                    offset: const Offset(.4, .55),
                    child: SizedBox(
                      width: 42,
                      child: KaraokeLyricText(
                        line: line,
                        // Unmatched timing must fall back to the displayed text.
                        text: fallback ? 'N' : line.text,
                        style: const TextStyle(
                          fontFamily: 'Ahem',
                          fontWeight: FontWeight.w400,
                          fontSize: 42,
                          height: 1.2,
                          shadows: [
                            Shadow(color: Color(0xb872b9ff), blurRadius: 18),
                          ],
                        ),
                        activeColor: const Color(0xffffffff),
                        inactiveColor: const Color(0x66ffffff),
                        // Isolate the theme glow from time-dependent bloom.
                        overrideSimulateKaraoke: true,
                        overrideGlowEnabled: false,
                        overrideWordFloat: false,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      Future<ByteData> frame(int ms) async {
        app.position = ms / 1000;
        await t.pump();
        final image = boundary.toImageSync();
        try {
          expect(image.width, 160);
          return (await t.runAsync(image.toByteData))!;
        } finally {
          image.dispose();
        }
      }

      int blue(ByteData bytes, int x) => bytes.getUint8(4 * (80 * 160 + x) + 2);
      final before = await frame(900);
      final half = await frame(1250);
      final nearEnd = await frame(1490);
      final after = await frame(1600);
      // Verify the sweep still changes the sung portion of the word.
      expect(blue(half, 66), greaterThan(blue(half, 94) + 20));
      expect(blue(after, 94), greaterThan(blue(before, 94) + 20));
      // Pending ink has no shadow. Near the end the light has already
      // reached the far side, without a discontinuity at the old mask edge.
      expect(blue(before, 105), lessThan(2));
      expect(blue(nearEnd, 105), greaterThan(8));
      for (final x in [
        for (var i = 51; i <= 58; i++) i,
        for (var i = 102; i <= 109; i++) i,
      ]) {
        // At x=59.4..101.4, both x=59 and x=101 contain edge ink.
        // Compare outwards on either side to sample only the halo.
        final outside = x < 80 ? x - 1 : x + 1;
        expect(blue(before, x), 0, reason: 'Unexpected glyph ink at x=$x');
        expect(blue(nearEnd, x), closeTo(blue(after, x), 2), reason: 'x=$x');
        for (final current in [half, nearEnd, after]) {
          final gradient = (blue(current, x) - blue(current, outside)).abs();
          expect(gradient, lessThan(13), reason: 'Halo edge at x=$x');
        }
      }
    });
  }
}
