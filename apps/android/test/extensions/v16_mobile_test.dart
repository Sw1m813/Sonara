import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/data.dart';
import 'package:sonara/extensions/karaoke_lyric_text.dart';
import 'package:sonara/l10n/l10n.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/pages/settings.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';

void _clearPrefs() {
  final f = File(p.join(AppState.supportDir(), 'prefs.json'));
  if (f.existsSync()) f.deleteSync();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(_clearPrefs);
  tearDown(_clearPrefs);

  test('simulateKaraokeLrc defaults to true on Android', () {
    final app = AppState();
    addTearDown(app.dispose);
    expect(app.simulateKaraokeLrc, isTrue);
  });

  test('Lyrics.fromJson parses yrc fallback on Android', () {
    final yrc = m.Lyrics.fromJson({
      'yrc': '[1000,2000](1000,1000,0)你(2000,1000,0)好',
    });
    expect(yrc.lines, hasLength(1));
    expect(yrc.lines.first.words, hasLength(2));
  });

  testWidgets(
    'KaraokeLyricText renders smart pseudo-karaoke via CjkText.rich',
    (t) async {
      final app = AppState();
      addTearDown(app.dispose);
      await t.pumpWidget(
        AppScope(
          state: app,
          child: Localizations(
            locale: const Locale('zh'),
            delegates: AppLocalizations.localizationsDelegates,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: KaraokeLyricText(
                line: const LyricLine('手机端逐字测试歌词', '', 1000, null, 5000),
                text: '手机端逐字测试歌词',
                style: ts(18),
                activeColor: P.ink,
                inactiveColor: P.muted,
              ),
            ),
          ),
        ),
      );
      await t.pump();
      expect(find.byType(CjkText), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  test('SettingsTab includes audio and lyrics tabs on Android', () {
    expect(
      SettingsTab.values,
      containsAll([
        SettingsTab.general,
        SettingsTab.appearance,
        SettingsTab.audio,
        SettingsTab.lyrics,
        SettingsTab.connect,
        SettingsTab.plugins,
        SettingsTab.about,
      ]),
    );
  });
}
