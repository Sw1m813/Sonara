import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/extensions/theme_controller.dart';
import 'package:sonara/extensions/theme_ui.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';
import 'package:sonara/ui/icons.dart';
import 'package:sonara/ui/scroll_edge_fade.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../helpers/fakes.dart';
import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

// Capture the exact font slot without opening a native file picker or saving
// a font preference outside the widget test.
class _Fonts extends ThemeController {
  _Fonts(super.app);

  ({bool lyrics, bool cjk, String? family})? selection;
  ({bool lyrics, bool cjk})? imported;

  @override
  Future<bool> setCustomFont({
    required bool forLyrics,
    bool forCjk = false,
    String? family,
    String? filePath,
  }) async {
    selection = (lyrics: forLyrics, cjk: forCjk, family: family);
    return true;
  }

  @override
  Future<String?> pickCustomFont({
    required bool forLyrics,
    bool forCjk = false,
  }) async {
    imported = (lyrics: forLyrics, cjk: forCjk);
    return 'Custom.ttf';
  }
}

void main() {
  setUpAll(prepareEnv);

  for (final lang in ['en', 'zh']) {
    testWidgets('font rows only open the requested slot ($lang)', (t) async {
      setTestViewport(t, mobileLayout ? 360 : 846, mobileLayout ? 760 : 800);
      final preview =
          const bool.fromEnvironment('GLASS_SCREENSHOTS') && lang == 'zh';
      if (preview && Platform.isWindows) {
        final font = File('${Platform.environment['WINDIR']}/Fonts/msyh.ttc');
        if (font.existsSync()) {
          final loader = FontLoader('FontPickerPreview')
            ..addFont(
              Future.value(ByteData.sublistView(font.readAsBytesSync())),
            );
          await t.runAsync(loader.load);
          // Ahem includes solid test rectangles for a few common CJK glyphs.
          final previous = activeTheme;
          addTearDown(() => activeTheme = previous);
          activeTheme = const ActiveThemeStyle(
            uiFontFamily: 'FontPickerPreview',
          );
        }
      }
      final app = createTestApp();
      final fonts = _Fonts(app)
        ..prefs = ThemeEnginePrefs(
          customUiFontFamily: 'Roboto',
          customUiCjkFontPath: 'KaiTi.ttf',
          customLyricsFontFamily: lang == 'en'
              ? 'Imported font with a very long name'
              : 'Noto Serif CJK SC',
        );
      addTearDown(fonts.dispose);
      expect(
        fonts.customFontName(
          p.join(AppState.supportDir(), 'themes', 'fonts', 'ui-123456789.ttf'),
        ),
        isNull,
      );
      final s = ExtStrings.of(lang);
      final notices = <String>[];
      final key = GlobalKey();
      await t.pumpWidget(
        RepaintBoundary(
          key: key,
          child: appFor(
            app,
            locale: Locale(lang),
            child: ColoredBox(
              color: P.ground,
              child: Align(
                alignment: mobileLayout
                    ? Alignment.center
                    : const Alignment(-.8, 0),
                child: SizedBox(
                  width: mobileLayout ? 320 : 426,
                  child: SingleChildScrollView(
                    child: ThemeFontSettings(
                      controller: fonts,
                      onNotice: notices.add,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await pumpFrames(t, count: 3);
      final card = find.byType(ThemeFontSettings);
      Future<void> capture(String state) async {
        if (!preview) return;
        final assets = t
            .widgetList<Image>(find.byType(Image))
            .map((w) => w.image)
            .whereType<AssetImage>()
            .toSet();
        await t.runAsync(
          () => Future.wait([
            for (final asset in assets) precacheImage(asset, t.element(card)),
          ]),
        );
        await t.pump();
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        var rect = t.getRect(card);
        if (state == 'open') {
          rect = rect.expandToInclude(t.getRect(find.byType(ScrollEdgeFade)));
        }
        final image = (boundary.debugLayer! as OffsetLayer).toImageSync(
          rect.inflate(20).intersect(Offset.zero & boundary.size),
        );
        await t.runAsync(() async {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
            'build/fonts-${mobileLayout ? "phone" : "desktop"}-$state.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
        });
        image.dispose();
      }

      await capture('closed');
      expect(t.getSize(card).height, lessThan(320));
      expect(find.text('Roboto'), findsOneWidget);
      expect(find.text('KaiTi.ttf'), findsOneWidget);
      expect(find.text(s.pickFontFile), findsNothing);
      final noto = ExtConfig.cjkSystemFonts.firstWhere(
        (f) => f.id == 'noto_sans',
      );
      final desktop = ExtConfig.systemFonts.firstWhere((f) => f.desktopOnly);
      expect(find.text(noto.label(lang)), findsNothing);
      Future<void> tap(String label) async {
        await t.tap(find.text(label));
        await pumpFrames(t, count: 3);
      }

      await tap(s.uiFontLabel);
      await capture('open');
      expect(
        find.text(desktop.label(lang)),
        mobileLayout ? findsNothing : findsOneWidget,
      );
      expect(
        find.byWidgetPredicate((w) => w is Ico && w.name == 'check'),
        findsOneWidget,
      );
      await tap(s.resetFont);
      expect(fonts.selection, (lyrics: false, cjk: false, family: null));
      expect(find.text(s.pickFontFile), findsNothing);

      await tap(s.uiCjkFontLabel);
      expect(find.text(s.fontPresetCustom), findsOneWidget);
      await tap(noto.label(lang));
      expect(fonts.selection, (lyrics: false, cjk: true, family: noto.family));

      await tap(s.lyricsFontLabel);
      await tap(s.pickFontFile);
      expect(fonts.imported, (lyrics: true, cjk: false));
      expect(notices, [s.fontLoadedToast('Custom.ttf')]);

      await tap(s.lyricsCjkFontLabel);
      await tap(noto.label(lang));
      expect(fonts.selection, (lyrics: true, cjk: true, family: noto.family));
      expect(find.text(s.pickFontFile), findsNothing);
      t.view.physicalSize = Size(t.view.physicalSize.width, 300);
      await t.pump();
      await tap(s.lyricsFontLabel);
      final last = ExtConfig.systemFonts.lastWhere(
        (f) => !mobileLayout || !f.desktopOnly,
      );
      await t.ensureVisible(find.text(last.label(lang)));
      await t.pump();
      await tap(last.label(lang));
      expect(fonts.selection, (lyrics: true, cjk: false, family: last.family));
      expect(t.takeException(), isNull);
    });
  }
}
