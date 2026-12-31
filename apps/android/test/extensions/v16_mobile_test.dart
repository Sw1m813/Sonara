import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart';
import 'package:sonara/extensions/karaoke_lyric_text.dart';
import 'package:sonara/l10n/l10n.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/pages/settings.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';

import '../helpers/fakes.dart';

void _clearPrefs() => clearSupportFiles();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(_clearPrefs);
  tearDown(_clearPrefs);

  test('simulateKaraokeLrc defaults to true on Android', () {
    final app = createTestApp();
    expect(app.simulateKaraokeLrc, isTrue);
  });

  test('Lyrics.fromJson parses yrc fallback on Android', () {
    final yrc = m.Lyrics.fromJson({
      'yrc': '[1000,2000](1000,1000,0)你(2000,1000,0)好',
    });
    expect(yrc.lines, hasLength(1));
    expect(yrc.lines.first.words, hasLength(2));
  });

  testWidgets('Simulated karaoke preserves the original mobile CJK paragraph', (
    t,
  ) async {
    final app = createTestApp();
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
  });

  test('Android reserves microphone access for room capture', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    expect(manifest, contains('android.permission.RECORD_AUDIO'));
    final mainActivity = File(
      'android/app/src/main/kotlin/com/sw1m813/sonara/MainActivity.kt',
    ).readAsStringSync();
    expect(mainActivity, isNot(contains('Visualizer')));

    // Playback and library access must not request the calibration permission.
    const mic = 'Manifest.permission.RECORD_AUDIO';
    final start = mainActivity.indexOf('"sonara/room_capture"');
    expect(start, isNonNegative);
    final end = mainActivity.indexOf('else -> result.notImplemented()', start);
    expect(end, greaterThan(start));
    expect(
      mainActivity.replaceRange(start, end, ''),
      isNot(contains('RECORD_AUDIO')),
    );
    expect(
      mainActivity.substring(start, end),
      stringContainsInOrder([
        '"requestPermission"',
        'requestPermissions(arrayOf($mic)',
        '"recordRawPcm"',
        'checkSelfPermission($mic) !=',
        'PackageManager.PERMISSION_GRANTED',
        'permission_denied',
        'return@setMethodCallHandler',
        'RawAudioCapture.recordRawPcm(',
      ]),
    );
  });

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
