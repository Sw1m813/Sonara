import 'dart:io';

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sonara/pages/settings.dart';
import 'package:sonara/state.dart';

import '../helpers/fakes.dart';
import '../helpers/icon_previews.dart';
import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepareEnv);

  test('all Windows launcher icons match their bundled artwork', () async {
    final resources = File('windows/runner/Runner.rc')
        .readAsStringSync()
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(r'\\', '/');
    final colours = <(num, num, num)>{};
    for (var id = 1; id <= 12; id++) {
      final file = id == 3 ? 'app_icon.ico' : 'app_icon_$id.ico';
      final resource = id == 3 ? 'IDI_APP_ICON' : (200 + id).toString();
      expect(resources, contains('$resource ICON "resources/$file"'));
      final ico = img.decodeIco(
        File('windows/runner/resources/$file').readAsBytesSync(),
      )!;
      for (final size in [16, 32, 256]) {
        final frame = ico.frames.firstWhere((f) => f.width == size);
        expect(frame.getPixel(size ~/ 2, size ~/ 2).a, 255, reason: file);
      }
      // The reference PNGs are kept in the source tree for native launchers.
      final preview = img.decodePng(
        File('assets/app_icons/$id.png').readAsBytesSync(),
      )!;
      final ink = preview.getPixel(preview.width ~/ 2, preview.height ~/ 2);
      final native = ico.frames
          .firstWhere((f) => f.width == 256)
          .getPixel(128, 128);
      expect(ink.a, 255);
      expect((native.r, native.g, native.b), (ink.r, ink.g, ink.b));
      final vector = await iconPixels('assets/app_icons/svg/$id.svg', 256);
      final center = 4 * (128 * 256 + 128);
      expect(Uint8List.sublistView(vector, center, center + 4), [
        ink.r,
        ink.g,
        ink.b,
        ink.a,
      ], reason: file);
      colours.add((ink.r, ink.g, ink.b));
    }
    expect(colours, hasLength(12));
  });

  testWidgets('selecting icon 10 paints every preview inside its ring', (
    t,
  ) async {
    setTestViewport(t, 1440, 960);
    mockMethodChannel(t, const MethodChannel('yesplaymusic/window'));
    final app = createTestApp();
    openSettings(app, SettingsTab.appearance);
    final key = GlobalKey();
    final originals = (await t.runAsync(
      () => Future.wait([
        for (var id = 1; id <= 12; id++)
          iconPixels(AppState.appIconAsset(id), 48),
      ]),
    ))!;
    await t.pumpWidget(
      appFor(
        app,
        child: RepaintBoundary(key: key, child: const SettingsPage()),
      ),
    );
    await pumpFrames(t);
    final context = key.currentContext!;
    await selectIcon(t, app, 10);
    final boundary = context.findRenderObject()! as RenderRepaintBoundary;
    final snapshot = boundary.toImageSync();
    try {
      final pixels = (await t.runAsync(snapshot.toByteData))!;
      for (var id = 1; id <= 12; id++) {
        final option = iconPreview(id);
        expect(t.getSize(option), const Size.square(48));
        final center = boundary.globalToLocal(t.getCenter(option));
        final source = originals[id - 1];
        // Check the painted waveform and the coloured background. A selected
        // outline alone must not satisfy the test.
        for (final dy in [0, -17]) {
          final painted =
              4 *
              ((center.dy.round() + dy) * snapshot.width + center.dx.round());
          final expected = 4 * ((24 + dy) * 48 + 24);
          for (var channel = 0; channel < 4; channel++) {
            expect(
              pixels.getUint8(painted + channel),
              closeTo(source.getUint8(expected + channel), 8),
              reason: 'icon $id, offset $dy, colour channel $channel',
            );
          }
        }
      }
    } finally {
      snapshot.dispose();
      await t.runAsync(() => app.setAppIcon(3));
      await t.pumpWidget(const SizedBox.shrink());
    }
  });
}
