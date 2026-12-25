import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/liquid_glass.dart';
import 'package:sonara/extensions/theme_controller.dart';
import 'package:sonara/ui/liquid_glass.dart';
import 'package:sonara/ui/native_glass.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Mac defaults use glass and retain explicit saved choices', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(ThemeEnginePrefs.fromJson({}).glassMode, GlassMode.standard);
    expect(
      ThemeEnginePrefs.fromJson({'glassMode': 'off'}).glassMode,
      GlassMode.off,
    );
    expect(
      ThemeEnginePrefs.fromJson({'glassMode': 'ultra'}).glassMode,
      GlassMode.ultra,
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(ThemeEnginePrefs.fromJson({}).glassMode, GlassMode.off);
  });

  testWidgets(
    'native glass retains layout, taps and view identity across themes',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      final configurations = <Map<Object?, Object?>>[];
      final channels = <MethodChannel>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
        call,
      ) async {
        calls.add(call);
        if (call.method == 'create') {
          final args = call.arguments as Map<Object?, Object?>;
          expect(args['viewType'], 'sonara/native-glass');
          final channel = MethodChannel('sonara/native-glass/${args['id']}');
          channels.add(channel);
          messenger.setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'configure');
            configurations.add(call.arguments as Map<Object?, Object?>);
            return null;
          });
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
        for (final channel in channels) {
          messenger.setMockMethodCallHandler(channel, null);
        }
      });
      var taps = 0;
      Widget scene({bool dark = true, GlassMode mode = GlassMode.standard}) =>
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: GlassHost(
                mode: mode,
                child: Center(
                  child: GlassSurface(
                    tint: dark
                        ? const Color(0xff202020)
                        : const Color(0xffeeeeee),
                    dark: dark,
                    cornerRadius: 18,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => taps++,
                      child: const SizedBox(
                        width: 180,
                        height: 44,
                        child: Text('Play'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
      await tester.pumpWidget(scene());
      await tester.pumpAndSettle();
      expect(find.byType(AppKitView), findsOneWidget);
      expect(find.byType(LiquidGlass), findsNothing);
      expect(
        tester.widget<LiquidGlassHost>(find.byType(LiquidGlassHost)).enabled,
        isFalse,
      );
      expect(tester.getSize(find.byType(NativeGlass)), const Size(180, 44));
      expect(configurations.last['dark'], isTrue);
      await tester.tap(find.text('Play'));
      await tester.pumpAndSettle();
      expect(taps, 1);
      await tester.tapAt(
        tester.getTopLeft(find.byType(NativeGlass)) + const Offset(165, 30),
      );
      await tester.pumpAndSettle();
      expect(
        taps,
        2,
        reason: 'The material must not consume clicks in control padding',
      );
      await tester.pumpWidget(scene(dark: false));
      await tester.pumpAndSettle();
      expect(configurations.last['dark'], isFalse);
      expect(calls.where((call) => call.method == 'create'), hasLength(1));
      await tester.pumpWidget(scene(mode: GlassMode.off));
      await tester.pumpAndSettle();
      expect(find.byType(AppKitView), findsNothing);
      expect(calls.where((call) => call.method == 'dispose'), hasLength(1));
      expect(LiquidGlassDebug.heldCaptures, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
