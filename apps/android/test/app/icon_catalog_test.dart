import 'dart:io';

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/pages/settings.dart';
import 'package:sonara/state.dart';

import '../helpers/fakes.dart';
import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepareEnv);

  test(
    'all Android launcher aliases have matching legacy and adaptive artwork',
    () async {
      const main = 'android/app/src/main';
      final manifest = File('$main/AndroidManifest.xml').readAsStringSync();
      for (var id = 1; id <= 12; id++) {
        final name = id == 3 ? 'ic_launcher' : 'ic_sonara_$id';
        expect(
          manifest,
          matches(
            RegExp(
              'android:name="\\.Icon$id"[^>]*android:icon="@mipmap/$name"',
            ),
          ),
        );
        final preview = await rootBundle.load('assets/app_icons/$id.png');
        final launcher = File('$main/res/mipmap-xxxhdpi/$name.png');
        expect(
          launcher.readAsBytesSync(),
          orderedEquals(Uint8List.sublistView(preview)),
        );
        for (final api in [26, 33]) {
          final xml = File('$main/res/mipmap-anydpi-v$api/$name.xml')
              .readAsStringSync();
          expect(xml, contains('@drawable/pulse_$id"'));
          expect(xml, contains('@drawable/pulse_bg_$id"'));
        }
        for (final drawable in ['pulse_$id', 'pulse_bg_$id']) {
          expect(
            File('$main/res/drawable/$drawable.xml').lengthSync(),
            greaterThan(0),
          );
        }
      }
    },
  );

  testWidgets('selecting icon 10 paints every preview inside its ring', (
    t,
  ) async {
    setTestViewport(t, mobileLayout ? 390 : 1440, mobileLayout ? 844 : 960);
    mockMethodChannel(t, const MethodChannel('yesplaymusic/window'));
    final app = createTestApp();
    openSettings(app, SettingsTab.appearance);
    final key = GlobalKey();
    await t.pumpWidget(
      appFor(
        app,
        child: RepaintBoundary(key: key, child: const SettingsPage()),
      ),
    );
    await pumpFrames(t);
    final context = key.currentContext!;
    final icons = [
      for (var id = 1; id <= 12; id++)
        ResizeImage(AssetImage('assets/app_icons/$id.png'), width: 48),
    ];
    await t.runAsync(
      () =>
          Future.wait([for (final icon in icons) precacheImage(icon, context)]),
    );
    await t.pump();

    await t.tap(find.image(icons[9]));
    await t.pump();
    expect(app.appIcon, 10);
    final boundary = context.findRenderObject()! as RenderRepaintBoundary;
    final snapshot = boundary.toImageSync();
    try {
      final pixels = (await t.runAsync(snapshot.toByteData))!;
      for (final icon in icons) {
        final option = find.image(icon);
        final original = t
            .widget<RawImage>(
              find.descendant(of: option, matching: find.byType(RawImage)),
            )
            .image!;
        expect(original.width, 48);
        expect(original.height, 48);
        final center = boundary.globalToLocal(t.getCenter(option));
        final source = (await t.runAsync(original.toByteData))!;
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
              reason: '$icon, offset $dy, colour channel $channel',
            );
          }
        }
      }
    } finally {
      snapshot.dispose();
      await app.setAppIcon(3);
      await t.pumpWidget(const SizedBox.shrink());
    }
  });
}
