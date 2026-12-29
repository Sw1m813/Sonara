import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/theme_ui.dart';
import 'package:sonara/state.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../helpers/fakes.dart';
import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);

  testWidgets('appearance lists only supported shapes without theme packages', (
    t,
  ) async {
    setTestViewport(t, mobileLayout ? 390 : 1080, 850);
    final app = createTestApp();
    final s = ExtStrings.of('zh');
    await t.pumpWidget(
      appFor(
        app,
        locale: const Locale('zh'),
        child: SingleChildScrollView(
          child: ThemeSettingsSection(controller: app.themeEngine),
        ),
      ),
    );
    await t.pump();
    expect(t.takeException(), isNull);
    expect(find.text(s.radiusScaleLabel), findsOneWidget);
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
