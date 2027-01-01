import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/theme_controller.dart';
import 'package:sonara/extensions/theme_ui.dart';
import 'package:sonara/l10n/l10n.dart';
import 'package:sonara/pages/settings.dart';
import 'package:sonara/theme.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../helpers/fakes.dart';
import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);

  test('old and unknown shapes fall back without changing glass settings', () {
    for (final fields in <Map<String, Object?>>[
      {},
      {'controlShape': 'future'},
      {'controlShape': 7},
    ]) {
      final prefs = ThemeEnginePrefs.fromJson({
        ...fields,
        'glassMode': 'standard',
        'reducedBlurMode': true,
      });
      expect(prefs.controlShape, ControlShape.capsule);
      expect(prefs.capsuleControls, isTrue);
      expect(prefs.glassMode, GlassMode.standard);
      expect(prefs.effectiveGlassMode, GlassMode.off);
    }
  });

  test(
    'shape survives a restart and stays independent of reduced blur',
    () async {
      final oldTheme = activeTheme;
      addTearDown(() => activeTheme = oldTheme);
      final controller = createTestApp().themeEngine;
      await controller.updatePrefs(
        const ThemeEnginePrefs(
          glassMode: GlassMode.ultra,
          glassIntensity: 0.63,
          reducedBlurMode: true,
          controlShape: ControlShape.roundedRectangle,
        ),
      );
      await controller.updatePrefs(
        controller.prefs.copyWith(radiusScaleOverride: 0.8),
      );

      final restored = createTestApp().themeEngine;
      await restored.init();
      expect(restored.prefs.controlShape, ControlShape.roundedRectangle);
      expect(restored.prefs.capsuleControls, isFalse);
      expect(restored.prefs.radiusScaleOverride, 0.8);
      expect(restored.prefs.glassMode, GlassMode.ultra);
      expect(restored.prefs.glassIntensity, 0.63);
      expect(restored.prefs.effectiveGlassMode, GlassMode.off);
      final enabled = restored.prefs.copyWith(reducedBlurMode: false);
      expect(enabled.effectiveGlassMode, GlassMode.ultra);
      expect(enabled.controlShape, ControlShape.roundedRectangle);

      await restored.resetToDefault();
      expect(restored.prefs.capsuleControls, isTrue);
      expect(restored.prefs.reducedBlurMode, isTrue);
    },
  );

  testWidgets('appearance lists only supported shapes without theme packages', (
    t,
  ) async {
    setTestViewport(t, 1080, 850);
    final app = createTestApp();
    openSettings(app, SettingsTab.appearance);
    addTearDown(() => openSettings(app));
    final s = ExtStrings.of('zh');
    await t.pumpWidget(
      appFor(app, locale: const Locale('zh'), child: const SettingsPage()),
    );
    await t.pump();
    expect(t.takeException(), isNull);
    final l10n = t.element(find.byType(ThemeSettingsSection)).l10n;
    for (final text in [
      s.appearanceSubtitle,
      s.cardShapeLayoutTitle,
      s.radiusScaleLabel,
      l10n.controlShape,
      l10n.controlShapeHint,
      l10n.controlShapeCapsule,
      l10n.controlShapeRoundedRectangle,
    ]) {
      expect(find.text(text), findsOneWidget);
    }
    final round = find.text(l10n.controlShapeCapsule);
    final rectangle = find.text(l10n.controlShapeRoundedRectangle);
    expect(
      t.getTopLeft(round).dy,
      lessThan(t.getTopLeft(find.text(s.reducedBlurLabel)).dy),
    );
    await t.tap(rectangle);
    await t.pump();
    expect(app.themeEngine.prefs.controlShape, ControlShape.roundedRectangle);
    await t.tap(round);
    await t.pump();
    expect(app.themeEngine.prefs.controlShape, ControlShape.capsule);
    for (final text in [
      '直角',
      '圆角轮廓风格',
      '超椭圆',
      '标准圆角',
      '胶囊圆润',
      'Minimal Glass',
      'Warm Paper',
      'Editorial Sharp',
      '进阶主题包（.ypmtheme）',
      '导入 .ypmtheme 主题包',
      '导出总主题（全部）',
      '已导入的主题（界面与歌词）',
      '界面主题槽（仅覆盖主界面与控件）',
      '歌词界面主题槽（仅覆盖播放页与歌词）',
    ]) {
      expect(find.text(text), findsNothing);
    }
  });
}
