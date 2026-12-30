import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/ios/storage.dart';

void main() {
  late Directory root;
  late IOSStorage storage;

  setUp(() {
    root = Directory.systemTemp.createTempSync('sonara-ios-storage-');
    storage = IOSStorage(root.path, p.join(root.path, 'Library', 'Support'));
    storage.prepare();
  });

  tearDown(() {
    root.deleteSync(recursive: true);
  });

  test('rebases only owned paths, including map keys and local track ids', () {
    const old = '/sandbox-before-update';
    storage.file('container.path').writeAsStringSync(old);
    const original = {
      'id': 'local:$old/Documents/Track.flac',
      'queue': [
        '$old/Documents/Track.flac',
        'file://$old/Library/Cache/cover.png',
        'file:$old/Library/test',
        '/sandbox-before-update-extra/file',
        'https://example.test$old/file',
      ],
      'offsets': {'local:$old/Documents/Track.flac': 350, 'remote:12': 400},
      'position': 1.25,
      'enabled': true,
      'optional': null,
    };
    for (final name in ['player.json', 'local_playlists.json', 'prefs.json']) {
      storage.file(name).writeAsStringSync(jsonEncode(original));
    }
    storage.file('unrelated.json').writeAsStringSync(jsonEncode(original));
    storage.prepare();
    final home = root.path;
    for (final name in ['player.json', 'local_playlists.json', 'prefs.json']) {
      final result = jsonDecode(storage.file(name).readAsStringSync()) as Map;
      expect(result['id'], 'local:$home/Documents/Track.flac');
      expect(result['queue'], [
        '$home/Documents/Track.flac',
        'file://$home/Library/Cache/cover.png',
        'file:$home/Library/test',
        '/sandbox-before-update-extra/file',
        'https://example.test$old/file',
      ]);
      expect(result['offsets'], {
        'local:$home/Documents/Track.flac': 350,
        'remote:12': 400,
      });
      expect(result['position'], 1.25);
      expect(result['enabled'], isTrue);
      expect(result['optional'], isNull);
    }
    expect(
      storage.file('unrelated.json').readAsStringSync(),
      jsonEncode(original),
    );
    expect(storage.file('container.path').readAsStringSync(), home);
  });

  test('preserves a malformed file and restores the other stores', () {
    storage.file('container.path').writeAsStringSync('/before');
    storage.file('prefs.json').writeAsStringSync('{"/before/a"');
    storage.favorites = ['local:/before/Documents/A.mp3'];
    storage.record('local:/before/Documents/B.mp3');
    storage.prepare();
    storage.read();
    final home = root.path;
    expect(storage.file('prefs.json').readAsStringSync(), '{"/before/a"');
    expect(storage.favorites.single, 'local:$home/Documents/A.mp3');
    expect(storage.recent.single, 'local:$home/Documents/B.mp3');
  });

  test('keeps at most 100 unique recent tracks and saves favorites', () {
    storage.favorites = ['local:keep'];
    storage.albums = ['@local/keep'];
    for (var i = 0; i < 105; i++) {
      storage.record('local:$i');
    }
    storage.record('local:6');
    storage.record('local:6');
    storage.record('');
    final restored = IOSStorage(root.path, storage.support)..read();
    expect(restored.favorites, ['local:keep']);
    expect(restored.albums, ['@local/keep']);
    expect(restored.recent, hasLength(100));
    expect(restored.recent.first, 'local:6');
    expect(restored.recent[1], 'local:104');
    expect(restored.recent.toSet(), hasLength(100));
    expect(restored.recent, isNot(contains('local:4')));
    expect(storage.file('ios-library.json.tmp').existsSync(), isFalse);
  });

  test('invalid UTF-8 file does not abort container migration (P1-16)', () {
    storage.file('container.path').writeAsStringSync('/old-container');
    storage.file('prefs.json').writeAsBytesSync(const [0xff, 0xfe, 0xfd]);
    storage.file('player.json').writeAsStringSync(
      jsonEncode({'id': 'local:/old-container/Documents/Keep.flac'}),
    );
    expect(() => storage.prepare(), returnsNormally);
    final player = jsonDecode(storage.file('player.json').readAsStringSync()) as Map;
    expect(player['id'], 'local:${root.path}/Documents/Keep.flac');
    expect(storage.file('container.path').readAsStringSync(), root.path);
  });

  test('corrupt recent field does not wipe favorites or albums (P1-17)', () {
    storage.file('ios-library.json').writeAsStringSync(
      jsonEncode({
        'favorites': ['local:fav1'],
        'albums': ['@local/alb1'],
        'recent': ['local:r1', 123, null],
      }),
    );
    final restored = IOSStorage(root.path, storage.support)..read();
    expect(restored.favorites, ['local:fav1']);
    expect(restored.albums, ['@local/alb1']);
    expect(restored.recent, ['local:r1']);
  });
}
