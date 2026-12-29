import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/pages/plugin_ui.dart';
import 'package:sonara/ui/icons.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'all bundled icon grids, variants and plugin marks draw vector paths',
    () async {
      final assets = (await AssetManifest.loadFromAssetBundle(rootBundle))
          .listAssets()
          .toSet();
      // Flutter's tester includes all platform-specific assets, even the
      // Windows launcher PNG. The desktop icon directories must be SVG-only.
      final bitmapIcons = assets.where(
        (path) =>
            path.endsWith('.png') &&
            (path.startsWith('assets/icons/') ||
                path.startsWith('assets/plugins/') ||
                path.startsWith('assets/app_icons/') ||
                path.startsWith('assets/macos_app_icons/')),
      );
      expect(bitmapIcons, isEmpty);
      final symbols = assets
          .where((path) => RegExp(r'^assets/icons/[^/]+\.svg$').hasMatch(path))
          .map((path) => path.split('/').last.split('.').first)
          .toSet();
      expect(symbols, hasLength(60));
      final paths = {
        for (final name in symbols)
          for (final size in [16.0, 20.0, 24.0]) iconAsset(name, size),
        'assets/app_icon.svg',
        'assets/app_icons/svg/monochrome.svg',
        'assets/app_icons/svg/sidebar.svg',
        for (var i = 1; i <= 12; i++) 'assets/app_icons/svg/$i.svg',
        if (Platform.isMacOS)
          for (var i = 1; i <= 12; i++) 'assets/macos_app_icons/svg/$i.svg',
        for (final plugin in officialPlugins)
          'assets/plugins/svg/${plugin.id}.svg',
      };
      for (final path in paths) {
        expect(assets, contains(path), reason: path);
        final source = await rootBundle.loadString(path);
        expect(
          source,
          isNot(contains(RegExp(r'<image\b|data:image', caseSensitive: false))),
          reason: path,
        );
        final info = await vg.loadPicture(SvgAssetLoader(path), null);
        try {
          final image = await info.picture.toImage(
            info.size.width.ceil(),
            info.size.height.ceil(),
          );
          try {
            final pixels = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            var visible = false;
            for (int i = 3; i < pixels.lengthInBytes; i += 4) {
              if (pixels.getUint8(i) > 0) {
                visible = true;
                break;
              }
            }
            expect(visible, isTrue, reason: path);
          } finally {
            image.dispose();
          }
        } finally {
          info.picture.dispose();
        }
      }
    },
  );

  testWidgets('rail mark preserves geometry and contrast at both sizes', (
    tester,
  ) async {
    for (final size in [34.0, 40.0]) {
      for (final color in [const Color(0xFF000000), const Color(0xFFFFFFFF)]) {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: SidebarLogo(size: size, ink: color, circular: true),
            ),
          ),
        );
        final mark = find.byType(SidebarLogo);
        expect(tester.getSize(mark), Size.square(size));
        final svg = tester.widget<SvgPicture>(find.byType(SvgPicture));
        expect(
          svg.bytesLoader,
          const SvgAssetLoader('assets/app_icons/svg/sidebar.svg'),
        );
        expect(svg.width, size * 2);
        expect(svg.height, size * 2);
        expect(
          svg.colorFilter,
          color == const Color(0xFF000000) ? isNull : isNotNull,
        );
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('built-in controls stay vector at normal and fractional sizes', (
    tester,
  ) async {
    const sizes = [16.0, 18.5, 20.0, 24.0, 47.5];
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Row(
          children: [
            Ico('play', size: 16),
            Ico('play', size: 18.5),
            Ico('play', size: 20),
            Ico('play', size: 24),
            Ico('play', size: 47.5),
            Ico('logo', size: 16),
            PluginIcon(id: 'yesplaymusic.plex', name: 'Plex', bundled: true),
          ],
        ),
      ),
    );
    final icons = tester
        .widgetList<SvgPicture>(find.byType(SvgPicture))
        .toList();
    expect(icons, hasLength(7));
    expect(icons.take(5).map((w) => w.width), sizes);
    expect(icons.map((w) => (w.bytesLoader as SvgAssetLoader).assetName), [
      'assets/icons/16/play.svg',
      'assets/icons/20/play.svg',
      'assets/icons/20/play.svg',
      'assets/icons/play.svg',
      'assets/icons/play.svg',
      'assets/icons/logo.svg',
      'assets/plugins/svg/yesplaymusic.plex.svg',
    ]);
    expect(find.byType(Image), findsNothing);
  });
}
