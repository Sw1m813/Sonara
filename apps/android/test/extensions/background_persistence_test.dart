import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/ext_settings_widgets.dart';
import 'package:sonara/extensions/theme_controller.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('cold start paints restored backgrounds without a resume', (
    t,
  ) async {
    final app = AppState();
    addTearDown(app.dispose);
    final previous = ThemeController(app);
    final image = File('android/app/src/main/res/mipmap-xhdpi/ic_launcher.png');
    await t.runAsync(() async {
      await previous.setBackgroundImage(image.path);
      await previous.setLyricsBackgroundImage(image.path);
    });
    previous.dispose();
    activeTheme = const ActiveThemeStyle();
    const viewport = Size(640, 480);
    await t.pumpWidget(
      AppScope(
        state: app,
        child: const MediaQuery(
          data: MediaQueryData(size: viewport),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Stack(
              fit: StackFit.expand,
              children: [ThemeBackdropLayer(), LyricsThemeBackdropLayer()],
            ),
          ),
        ),
      ),
    );
    expect(find.byType(Image), findsNothing);
    await t.runAsync(app.themeEngine.init);
    // Precache the same resized file keys both backdrops resolve at 1x.
    final providers = [
      for (final path in [
        activeTheme.backgroundImagePath!,
        activeTheme.lyricsBackgroundImagePath!,
      ])
        ResizeImage(FileImage(File(path)), width: viewport.width.round()),
    ];
    await t.runAsync(() async {
      for (final provider in providers) {
        await precacheImage(
          provider,
          t.element(find.byType(ThemeBackdropLayer)),
        ).timeout(const Duration(seconds: 5));
      }
    });
    await t.pump();
    expect(find.byType(Image), findsNWidgets(2));
    expect(
      t.widgetList<Image>(find.byType(Image)).map((w) => w.image),
      providers,
    );
    expect(
      t
          .widgetList<RawImage>(find.byType(RawImage))
          .where((w) => w.image != null),
      hasLength(2),
    );
    await t.pumpWidget(const SizedBox());
    await t.runAsync(app.themeEngine.resetToDefault);
  });
  test(
    'backgrounds survive picker cache deletion and a fresh controller',
    () async {
      final app = AppState();
      addTearDown(app.dispose);
      final cache = await Directory.systemTemp.createTemp('picker_');
      final source = await File('${cache.path}/照片.png').writeAsBytes([1, 2, 3]);
      final first = app.themeEngine;
      await first.init();
      await first.setBackgroundImage(source.path);
      await first.setLyricsBackgroundImage(source.path);
      await cache.delete(recursive: true);
      final second = ThemeController(app);
      addTearDown(second.dispose);
      await second.init();
      final home = File(activeTheme.backgroundImagePath!);
      final lyrics = File(activeTheme.lyricsBackgroundImagePath!);
      expect(await home.readAsBytes(), [1, 2, 3]);
      expect(await lyrics.readAsBytes(), [1, 2, 3]);
      await expectLater(
        second.setBackgroundImage(source.path),
        throwsA(isA<FileSystemException>()),
      );
      expect(second.prefs.backgroundImagePath, home.path);
      await second.setBackgroundImage(null);
      expect(await home.exists(), isFalse);
      expect(await lyrics.exists(), isTrue);
      await second.resetToDefault();
      expect(await lyrics.exists(), isFalse);
    },
  );

  test('migrates old paths without removing the source', () async {
    final app = AppState();
    addTearDown(app.dispose);
    final source = await File('${AppState.supportDir()}/original.jpg')
        .create(recursive: true);
    await source.writeAsBytes([4, 5]);
    await app.themeEngine.updatePrefs(
      ThemeEnginePrefs(backgroundImagePath: source.path),
    );
    final next = ThemeController(app);
    addTearDown(next.dispose);
    await next.init();
    final copy = File(next.prefs.backgroundImagePath!);
    expect(copy.path, isNot(source.path));
    expect(await copy.readAsBytes(), [4, 5]);
    await next.setBackgroundImage(null);
    expect(await source.exists(), isTrue);
  });
}
