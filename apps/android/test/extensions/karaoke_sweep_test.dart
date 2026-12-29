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

  for (final simulated in [false, true]) {
    testWidgets(
      'sung words hold their lift until the line changes (simulated: $simulated)',
      (t) async {
        final app = AppState()..clearQueue();
        addTearDown(app.dispose);
        final key = GlobalKey();
        LyricLine lineAt(int start) =>
            LyricLine('A B', '', start, null, start + 2000, [
              if (!simulated) ...[
                LyricWordSpan('A', start, start + 700),
                LyricWordSpan('B', start + 1200, start + 1900),
              ],
            ]);
        final original = lineAt(1000);
        Future<void> mount({
          bool floating = true,
          bool reduced = false,
          int start = 1000,
          Color active = const Color(0xffffffff),
          Color inactive = const Color(0x66ffffff),
        }) async {
          final line = start == 1000 ? original : lineAt(start);
          await t.pumpWidget(
            AppScope(
              state: app,
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: MediaQuery(
                  data: MediaQueryData(disableAnimations: reduced),
                  child: Center(
                    child: RepaintBoundary(
                      key: key,
                      child: SizedBox(
                        width: 240,
                        height: 120,
                        child: Center(
                          child: KaraokeLyricText(
                            line: line,
                            text: line.text,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              inherit: false,
                              fontFamily: 'Ahem',
                              fontWeight: FontWeight.w400,
                              fontSize: 56,
                              height: 1.2,
                            ),
                            activeColor: active,
                            inactiveColor: inactive,
                            overrideSimulateKaraoke: simulated,
                            overrideWordFloat: floating,
                            overrideGlowEnabled: false,
                            overridePlaying: false,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        // Sample the top of each solid Ahem glyph, not the paragraph's
        // unchanged layout bounds. The gap between words is one em wide.
        Future<(int, int)> tops([int? ms, int? expectedAlpha]) async {
          if (ms != null) app.position = ms / 1000;
          await t.pump();
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = boundary.toImageSync();
          try {
            final bytes = (await t.runAsync(image.toByteData))!;
            if (expectedAlpha != null) {
              final alpha = bytes.getUint8(4 * (60 * image.width + 64) + 3);
              expect(alpha, closeTo(expectedAlpha, 1));
            }
            int top(int x) {
              // Compare the same coverage on antialiased glyph edges even
              // when the foreground and pending alpha values change.
              final solid = bytes.getUint8(4 * (60 * image.width + x) + 3);
              for (var y = 0; y < image.height; y++) {
                if (bytes.getUint8(4 * (y * image.width + x) + 3) >
                    solid * .5) {
                  return y;
                }
              }
              fail('No glyph at x=$x');
            }

            return (top(120 - 56), top(120 + 56));
          } finally {
            image.dispose();
          }
        }

        await mount();
        final baseline = await tops(900);
        final rising = await tops(1350);
        final gap = await tops(1900);
        expect(rising.$1, lessThan(baseline.$1));
        expect(gap.$1, lessThanOrEqualTo(rising.$1));
        expect(gap.$2, baseline.$2);
        final second = await tops(2550);
        expect(second.$1, gap.$1);
        expect(second.$2, lessThan(baseline.$2));
        await t.pump(const Duration(milliseconds: 500));
        expect(await tops(), second, reason: 'Paused text must stay still');
        final done = await tops(2980);
        expect(done.$1, gap.$1);
        expect(done.$2, gap.$1);
        expect(await tops(1900), gap, reason: 'Rewind resets pending words');
        expect(await tops(900), baseline);

        await mount(floating: false);
        expect(await tops(2550), baseline);
        expect(await tops(2980), baseline);
        await mount(reduced: true);
        expect(await tops(2550), baseline);
        await mount();
        expect(await tops(2980), done);
        await mount(start: 3100);
        expect(await tops(), baseline);

        // Match srcIn when the source is translucent and only the pending
        // color changes without a new line, a layout or a playback tick.
        await mount(
          active: const Color(0x80ffffff),
          inactive: const Color(0x80ffffff),
        );
        expect(await tops(900, 64), baseline);
        await mount(
          active: const Color(0x80ffffff),
          inactive: const Color(0xc0ffffff),
        );
        expect(await tops(null, 96), baseline);
      },
    );
  }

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
