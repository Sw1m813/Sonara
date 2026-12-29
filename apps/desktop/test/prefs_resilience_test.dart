import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late File prefsFile;
  String? originalPrefs;

  setUp(() {
    prefsFile = File(p.join(AppState.supportDir(), 'prefs.json'));
    originalPrefs = prefsFile.existsSync()
        ? prefsFile.readAsStringSync()
        : null;
  });

  tearDown(() {
    final tmp = File('${prefsFile.path}.tmp');
    if (tmp.existsSync()) tmp.deleteSync();
    if (originalPrefs != null) {
      prefsFile.parent.createSync(recursive: true);
      prefsFile.writeAsStringSync(originalPrefs!);
    } else if (prefsFile.existsSync()) {
      prefsFile.deleteSync();
    }
  });

  test(
    'AppState initializes cleanly when prefs.json contains wrong-typed fields and saves atomically',
    () {
      prefsFile.parent.createSync(recursive: true);
      prefsFile.writeAsStringSync(
        jsonEncode({
          'source': 42,
          'musicFolders': 'bad',
          'homeLayout': 123,
          'accountIds': ['not-a-map'],
          'volume': 'loud',
          'lang': 99,
          'start': true,
          'cacheDir': 123,
          'dynamicIsland': 'yes',
          'trackChangeNotification': 1,
          'dockArt': 'on',
          'karaokeGlowRadius': 'big',
          'karaokeGlowIntensity': double.nan.toString(),
          'lyricsSourceId': 7,
          'pluginPermissionPolicies': 'bad',
          'allowPrograms': 'bad',
          'disabledPlugins': 123,
          'pluginOrigins': 'bad',
          'pluginLocalSources': 456,
          'autoUpdatePlugins': {'bad': true},
        }),
      );

      final app = AppState();
      addTearDown(app.dispose);

      expect(app.sourceId, 'local');
      expect(app.volume, 0.72);
      expect(app.lang, 'system');
      expect(app.trackChangeNotification, isTrue);
      expect(app.island, isTrue);
      expect(app.dockArt, isTrue);
      expect(app.karaokeGlowRadius, 16.0);
      expect(app.karaokeGlowIntensity, 0.70);
      expect(app.lyricsSourceId, isEmpty);
      expect(app.allowPrograms, isEmpty);
      expect(app.pluginOrigins, isEmpty);
      expect(app.pluginLocalSources, isEmpty);
      expect(app.autoUpdatePlugins, isEmpty);
      expect(app.hasCustomCacheDir, isFalse);

      // Trigger a pref save and verify atomic replacement leaves no .tmp file.
      app.setTrackChangeNotification(false);
      expect(File('${prefsFile.path}.tmp').existsSync(), isFalse);
      final saved = jsonDecode(prefsFile.readAsStringSync()) as Map;
      expect(saved['trackChangeNotification'], isFalse);
    },
  );
}
