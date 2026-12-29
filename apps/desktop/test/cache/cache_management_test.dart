import 'dart:convert';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/cache/audio_cache.dart';
import 'package:sonara/cache/image_cache.dart';
import 'package:sonara/cache/swr.dart';
import 'package:sonara/cover_color.dart';
import 'package:sonara/music/models.dart' show AudioStream;
import 'package:sonara/state.dart';

File _prefsFile() => File(p.join(AppState.supportDir(), 'prefs.json'));

Future<void> _resetEnv() async {
  final prefs = _prefsFile();
  if (prefs.existsSync()) prefs.deleteSync();
  await AppState.clearManagedCacheDir(AppState.defaultCacheRoot());
  CoverColors.instance.resetForTest();
  ImageDiskCache.instance.setDir(null);
  ImageDiskCache.instance.maxBytes = AppState.defaultCacheLimitBytes;
}

File _writeFile(String path, List<int> bytes, {DateTime? modified}) {
  final f = File(path);
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(bytes, flush: true);
  if (modified != null) f.setLastModifiedSync(modified);
  return f;
}

File _writeAudioEntry(
  String audioDir,
  String stem,
  List<int> audioBytes, {
  required DateTime modified,
}) {
  final ns = p.join(audioDir, 'src@u1');
  final audio = _writeFile(
    p.join(ns, '$stem.mp3'),
    audioBytes,
    modified: modified,
  );
  _writeFile(
    p.join(ns, '$stem.json'),
    utf8.encode(
      jsonEncode({
        'v': 1,
        'key': 'src@u1/$stem',
        'at': DateTime.now().millisecondsSinceEpoch,
        'file': '$stem.mp3',
        'type': 'mp3',
        'quality': 'high',
        'bitRate': 320000,
        'size': audioBytes.length,
      }),
    ),
    modified: modified,
  );
  return audio;
}

// Observe the disk directly so polling cannot trigger a size check or a trim.
Future<void> _expectEvicted(File file) async {
  final elapsed = Stopwatch()..start();
  while (file.existsSync() && elapsed.elapsed < const Duration(seconds: 5)) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  expect(
    file.existsSync(),
    isFalse,
    reason: 'Expected eviction of ${file.path}',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(_resetEnv);
  tearDown(_resetEnv);

  group('Cache limit', () {
    test('defaults to 5 GB and persists across restarts', () async {
      final app1 = AppState();
      addTearDown(app1.dispose);

      expect(app1.cacheLimitBytes, 5 << 30);
      expect(app1.cache.maxBytes, 5 << 30);
      expect(ImageDiskCache.instance.maxBytes, 5 << 30);
      expect(app1.audioCache.maxBytes, 5 << 30);

      await app1.setCacheLimitBytes(10 << 30);
      expect(app1.cacheLimitBytes, 10 << 30);
      expect(app1.cache.maxBytes, 10 << 30);
      expect(ImageDiskCache.instance.maxBytes, 10 << 30);
      expect(app1.audioCache.maxBytes, 10 << 30);

      final raw = jsonDecode(_prefsFile().readAsStringSync()) as Map;
      expect(raw['cacheLimitBytes'], 10 << 30);

      // Restart: new AppState loads persisted limit
      final app2 = AppState();
      addTearDown(app2.dispose);
      expect(app2.cacheLimitBytes, 10 << 30);

      // Unlimited (0) persists too
      await app2.setCacheLimitBytes(0);
      final app3 = AppState();
      addTearDown(app3.dispose);
      expect(app3.cacheLimitBytes, 0);
    });

    test(
      'lowering cache limit immediately trims oldest files across caches',
      () async {
        final app = AppState();
        addTearDown(app.dispose);

        final oldImg = _writeFile(
          p.join(app.cacheRoot, 'images', 'aa', 'old.img'),
          List.filled(4000, 1),
          modified: DateTime(2025, 1, 1, 0, 0),
        );
        final midAudio = _writeAudioEntry(
          p.join(app.cacheRoot, 'audio'),
          'mid',
          List.filled(4000, 2),
          modified: DateTime(2025, 1, 2, 0, 0),
        );
        final newImg = _writeFile(
          p.join(app.cacheRoot, 'images', 'bb', 'new.img'),
          List.filled(4000, 3),
          modified: DateTime(2025, 1, 3, 0, 0),
        );

        final before = await app.cacheSizes();
        expect(before.images + before.audio, greaterThan(12000));

        // Lower total cap to 6000 bytes: oldest image & mid audio should be evicted, newest image kept
        await app.setCacheLimitBytes(6000);

        final after = await app.cacheSizes();
        expect(after.api + after.images + after.audio, lessThanOrEqualTo(6000));
        expect(oldImg.existsSync(), isFalse);
        expect(midAudio.existsSync(), isFalse);
        expect(newImg.existsSync(), isTrue);
      },
    );

    test(
      'an API write evicts older audio when only the total exceeds the cap',
      () async {
        final app = AppState();
        addTearDown(app.dispose);
        final audio = _writeAudioEntry(
          p.join(app.cacheRoot, 'audio'),
          'old',
          List.filled(3000, 1),
          modified: DateTime(2025, 1, 1),
        );
        final image = _writeFile(
          p.join(app.cacheRoot, 'images', 'aa', 'newer.img'),
          List.filled(1000, 2),
          modified: DateTime(2025, 1, 2),
        );
        await app.setCacheLimitBytes(5000);
        expect(audio.existsSync(), isTrue);

        const policy = CachePolicy(
          fresh: Duration(minutes: 5),
          maxAge: Duration(days: 1),
        );
        app.cache.put('src@u1/home', policy, {'data': 'x' * 1500});
        await app.cache.flush();

        await _expectEvicted(audio);
        final after = await app.cacheSizes();
        expect(after.total, lessThanOrEqualTo(app.cacheLimitBytes));
        expect(after.audio, 0);
        expect(after.api, greaterThanOrEqualTo(1500));
        expect(image.existsSync(), isTrue);
      },
    );

    test(
      'a completed audio download makes room by evicting older artwork',
      () async {
        final previous = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = previous);
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((request) async {
          request.response.headers.contentType = ContentType('audio', 'mpeg');
          request.response.add(List.filled(3000, 1));
          await request.response.close();
        });

        final app = AppState();
        addTearDown(app.dispose);
        final image = _writeFile(
          p.join(app.cacheRoot, 'images', 'aa', 'old.img'),
          List.filled(2500, 2),
          modified: DateTime(2025, 1, 1),
        );
        await app.setCacheLimitBytes(5000);
        expect(image.existsSync(), isTrue);
        await app.audioCache.cache(
          'src@u1/new',
          AudioStream(
            url: 'http://127.0.0.1:${server.port}/new.mp3',
            type: 'mp3',
          ),
        );

        await _expectEvicted(image);
        expect(await app.audioCache.get('src@u1/new'), isNotNull);
        expect((await app.cacheSizes()).total, lessThanOrEqualTo(5000));
      },
    );

    test('cover colors count towards the same limit as artwork', () async {
      final app = AppState();
      addTearDown(app.dispose);
      _writeFile(
        p.join(app.cacheRoot, 'images', 'aa', 'old.img'),
        List.filled(4000, 1),
        modified: DateTime(2025, 1, 1),
      );
      CoverColors.instance.initDiskCache(
        p.join(app.cacheRoot, 'cover_colors.json'),
      );
      CoverColors.instance.debugPut(
        'cover',
        CoverPalette.fromColor(const Color(0xFF4477EE)),
      );
      await CoverColors.instance.flush();

      await app.setCacheLimitBytes(4000);
      final after = await app.cacheSizes();
      expect(after.total, lessThanOrEqualTo(4000));
      expect(after.coverColors, greaterThan(0));
      expect(after.images, 0);
    });

    test('a stale eviction snapshot cannot remove a replaced image', () async {
      final app = AppState();
      addTearDown(app.dispose);
      final image = _writeFile(
        p.join(app.cacheRoot, 'images', 'aa', 'old.img'),
        List.filled(512, 1),
        modified: DateTime(2025, 1, 1),
      );
      final entry = (await ImageDiskCache.instance.evictableEntries()).single;
      image.writeAsBytesSync(List.filled(1024, 2));
      expect(await entry.evict(), 0);
      expect(image.lengthSync(), 1024);
    });

    test(
      'audio opened after a scan survives both eviction and expiry',
      () async {
        final audioDir = p.join(AppState.defaultCacheRoot(), 'audio');
        final file = _writeAudioEntry(
          audioDir,
          'active',
          List.filled(1024, 1),
          modified: DateTime(2025, 1, 1),
        );
        var protected = false;
        var now = DateTime.now();
        final audio = AudioDiskCache(
          dir: audioDir,
          now: () => now,
          inUse: (path) => protected && path == file.path,
        );
        addTearDown(audio.dispose);
        final entry = (await audio.evictableEntries(force: true)).single;
        protected = true;
        expect(await entry.evict(), 0);
        now = now.add(const Duration(days: 31));
        await audio.trim(expiredOnly: true);
        expect(file.existsSync(), isTrue);
        protected = false;
        await audio.trim(expiredOnly: true);
        expect(file.existsSync(), isFalse);
      },
    );

    test(
      'in-progress files neither count against the cap nor get evicted',
      () async {
        final app = AppState();
        addTearDown(app.dispose);
        final temporary = [
          for (final category in ['api', 'audio', 'images'])
            _writeFile(
              p.join(app.cacheRoot, category, 'sub', 'writing.tmp'),
              List.filled(2048, 1),
            ),
        ];
        final kept = _writeFile(
          p.join(app.cacheRoot, 'images', 'aa', 'kept.img'),
          List.filled(512, 2),
          modified: DateTime(2025, 1, 1),
        );

        await app.setCacheLimitBytes(1024);
        expect((await app.cacheSizes()).total, 512);
        expect(kept.existsSync(), isTrue);
        for (final file in temporary) {
          expect(file.existsSync(), isTrue);
        }
      },
    );

    test(
      'reselecting the same limit reconciles existing excess usage',
      () async {
        final app = AppState();
        addTearDown(app.dispose);
        await app.setCacheLimitBytes(5000);
        final old = _writeFile(
          p.join(app.cacheRoot, 'images', 'aa', 'old.img'),
          List.filled(3000, 1),
          modified: DateTime(2025, 1, 1),
        );
        final newer = _writeAudioEntry(
          p.join(app.cacheRoot, 'audio'),
          'new',
          List.filled(3000, 2),
          modified: DateTime(2025, 1, 2),
        );

        await app.setCacheLimitBytes(5000);
        expect(old.existsSync(), isFalse);
        expect(newer.existsSync(), isTrue);
        expect((await app.cacheSizes()).total, lessThanOrEqualTo(5000));
      },
    );

    test(
      'switching to unlimited preserves valid entries above the old cap',
      () async {
        final app = AppState();
        addTearDown(app.dispose);
        await app.setCacheLimitBytes(1024);
        final image = _writeFile(
          p.join(app.cacheRoot, 'images', 'aa', 'old.img'),
          List.filled(2048, 1),
          modified: DateTime(2025, 1, 1),
        );

        await app.setCacheLimitBytes(0);
        await app.trimCaches(force: true);
        expect(image.existsSync(), isTrue);
        expect((await app.cacheSizes()).total, 2048);
      },
    );
  });

  group('Selective cache clearing', () {
    test('clears only selected categories and preserves others', () async {
      final app = AppState();
      addTearDown(app.dispose);

      // Populate all 4 cache categories
      const pol = CachePolicy(
        fresh: Duration(minutes: 5),
        maxAge: Duration(days: 1),
      );
      app.cache.put('src@u1/home', pol, {'ok': true});
      await app.cache.flush();

      final imgFile = _writeFile(
        p.join(app.cacheRoot, 'images', '00', 'cover.img'),
        List.filled(1024, 7),
      );
      final audioFile = _writeAudioEntry(
        p.join(app.cacheRoot, 'audio'),
        'song1',
        List.filled(2048, 9),
        modified: DateTime(2025, 6, 1),
      );
      CoverColors.instance.initDiskCache(
        p.join(app.cacheRoot, 'cover_colors.json'),
      );
      CoverColors.instance.debugPut(
        'cover-1',
        CoverPalette.fromColor(const Color(0xFFCC3344)),
      );
      await CoverColors.instance.flush();

      final before = await app.cacheSizes();
      expect(before.api, greaterThan(0));
      expect(before.images, greaterThan(0));
      expect(before.audio, greaterThan(0));
      expect(before.coverColors, greaterThan(0));

      // Clear only images & audio (the default selection)
      await app.clearCache(
        categories: {CacheCategory.images, CacheCategory.audio},
      );

      expect(imgFile.existsSync(), isFalse);
      expect(audioFile.existsSync(), isFalse);
      expect(app.cache.peek('src@u1/home', pol), isNotNull);
      expect(CoverColors.instance.peek('cover-1'), isNotNull);

      final mid = await app.cacheSizes();
      expect(mid.images, 0);
      expect(mid.audio, 0);
      expect(mid.api, greaterThan(0));
      expect(mid.coverColors, greaterThan(0));

      // Clear cover colors only
      await app.clearCache(categories: {CacheCategory.coverColors});
      expect(CoverColors.instance.peek('cover-1'), isNull);
      expect((await app.cacheSizes()).coverColors, 0);
      expect((await app.cacheSizes()).api, greaterThan(0));

      // Clear API only
      await app.clearCache(categories: {CacheCategory.api});
      expect(app.cache.peek('src@u1/home', pol), isNull);
      expect((await app.cacheSizes()).api, 0);
    });

    test('empty category set is a no-op', () async {
      final app = AppState();
      addTearDown(app.dispose);

      final imgFile = _writeFile(
        p.join(app.cacheRoot, 'images', '01', 'keep.img'),
        List.filled(512, 4),
      );
      await app.clearCache(categories: const {});
      expect(imgFile.existsSync(), isTrue);
    });
  });

  group('Custom cache directory', () {
    test(
      'switches directory, clears only managed cache in old dir, and persists',
      () async {
        final dirA = Directory.systemTemp.createTempSync('ypm_cache_a_');
        final dirB = Directory.systemTemp.createTempSync('ypm_cache_b_');
        addTearDown(() {
          if (dirA.existsSync()) dirA.deleteSync(recursive: true);
          if (dirB.existsSync()) dirB.deleteSync(recursive: true);
        });

        final app = AppState();
        addTearDown(app.dispose);

        // First move to dirA (isolated inside SonaraCache) and seed both managed caches and unrelated user files
        final managedA = p.join(
          p.normalize(dirA.path),
          AppState.customCacheFolderName,
        );
        final managedB = p.join(
          p.normalize(dirB.path),
          AppState.customCacheFolderName,
        );
        expect(await app.setCacheDir(dirA.path), isTrue);
        expect(app.cacheRoot, managedA);
        expect(app.hasCustomCacheDir, isTrue);

        const pol = CachePolicy(
          fresh: Duration(minutes: 5),
          maxAge: Duration(days: 1),
        );
        app.cache.put('src@u1/test', pol, {'v': 1});
        await app.cache.flush();
        final oldImg = _writeFile(
          p.join(managedA, 'images', 'aa', 'a.img'),
          List.filled(256, 1),
        );
        final oldAudio = _writeAudioEntry(
          p.join(managedA, 'audio'),
          'track',
          List.filled(512, 2),
          modified: DateTime(2025, 5, 1),
        );
        CoverColors.instance.debugPut(
          'c1',
          CoverPalette.fromColor(const Color(0xFF1166CC)),
        );
        await CoverColors.instance.flush();

        // Unrelated user files in dirA (including same-named cache folders) MUST survive
        final userFile = _writeFile(
          p.join(dirA.path, 'important.txt'),
          utf8.encode('do not delete'),
        );
        final userSubFile = _writeFile(
          p.join(dirA.path, 'my_docs', 'keep.md'),
          utf8.encode('precious'),
        );
        final userAudio = _writeFile(
          p.join(dirA.path, 'audio', 'keep.mp3'),
          utf8.encode('song'),
        );
        final userImg = _writeFile(
          p.join(dirA.path, 'images', 'keep.png'),
          utf8.encode('pic'),
        );
        final userApi = _writeFile(
          p.join(dirA.path, 'api', 'keep.json'),
          utf8.encode('{}'),
        );
        final userColors = _writeFile(
          p.join(dirA.path, 'cover_colors.json'),
          utf8.encode('{"user":true}'),
        );

        // Trim/clear operations must not touch user folders outside SonaraCache
        await app.audioCache.trim(force: true);
        await app.clearCache();

        // Switch from dirA -> dirB
        expect(await app.setCacheDir(dirB.path), isTrue);

        // Managed caches in managedA were deleted
        expect(Directory(p.join(managedA, 'api')).existsSync(), isFalse);
        expect(oldImg.existsSync(), isFalse);
        expect(oldAudio.existsSync(), isFalse);
        expect(
          File(p.join(managedA, 'cover_colors.json')).existsSync(),
          isFalse,
        );
        expect(
          File(p.join(managedA, AppState.cacheMarkerFileName)).existsSync(),
          isFalse,
        );

        // Unrelated files in dirA are untouched
        expect(userFile.existsSync(), isTrue);
        expect(userFile.readAsStringSync(), 'do not delete');
        expect(userSubFile.existsSync(), isTrue);
        expect(userSubFile.readAsStringSync(), 'precious');
        expect(userAudio.existsSync(), isTrue);
        expect(userImg.existsSync(), isTrue);
        expect(userApi.existsSync(), isTrue);
        expect(userColors.readAsStringSync(), '{"user":true}');

        // All cache writers now point to managedB
        expect(app.cache.dir, p.join(managedB, 'api'));
        expect(ImageDiskCache.instance.dir, p.join(managedB, 'images'));
        expect(app.audioCache.dir, p.join(managedB, 'audio'));
        expect(
          CoverColors.instance.diskPath,
          p.join(managedB, 'cover_colors.json'),
        );

        // New writes go into managedB
        app.cache.put('src@u1/new', pol, {'v': 2});
        await app.cache.flush();
        expect(Directory(p.join(managedB, 'api')).existsSync(), isTrue);

        // Restart preserves managedB
        final app2 = AppState();
        addTearDown(app2.dispose);
        expect(app2.cacheRoot, managedB);
        expect(app2.hasCustomCacheDir, isTrue);

        // Reset restores defaultCacheRoot and clears managedB's managed cache
        expect(await app2.resetCacheDir(), isTrue);
        expect(app2.cacheRoot, AppState.defaultCacheRoot());
        expect(app2.hasCustomCacheDir, isFalse);
        expect(Directory(p.join(managedB, 'api')).existsSync(), isFalse);
        expect(userAudio.existsSync(), isTrue);
        expect(userImg.existsSync(), isTrue);
        expect(userApi.existsSync(), isTrue);
        expect(userColors.existsSync(), isTrue);
      },
    );

    test(
      'clearManagedCacheDir refuses to delete unmarked user directories',
      () async {
        final dir = Directory.systemTemp.createTempSync('ypm_cache_unmarked_');
        addTearDown(() {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        });

        final userAudio = _writeFile(
          p.join(dir.path, 'audio', 'keep.mp3'),
          utf8.encode('song'),
        );
        final userImg = _writeFile(
          p.join(dir.path, 'images', 'keep.png'),
          utf8.encode('pic'),
        );
        final userApi = _writeFile(
          p.join(dir.path, 'api', 'keep.json'),
          utf8.encode('{}'),
        );
        final userColors = _writeFile(
          p.join(dir.path, 'cover_colors.json'),
          utf8.encode('{}'),
        );

        await AppState.clearManagedCacheDir(dir.path);

        expect(userAudio.existsSync(), isTrue);
        expect(userImg.existsSync(), isTrue);
        expect(userApi.existsSync(), isTrue);
        expect(userColors.existsSync(), isTrue);
      },
    );

    test(
      'setCacheDir refuses to adopt non-empty unmarked SonaraCache folder',
      () async {
        final dir = Directory.systemTemp.createTempSync('ypm_cache_conflict_');
        addTearDown(() {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        });

        final preExisting = _writeFile(
          p.join(dir.path, AppState.customCacheFolderName, 'audio', 'keep.mp3'),
          utf8.encode('user file'),
        );

        final app = AppState();
        addTearDown(app.dispose);
        final prevRoot = app.cacheRoot;

        expect(await app.setCacheDir(dir.path), isFalse);
        expect(app.cacheRoot, prevRoot);
        expect(preExisting.existsSync(), isTrue);
        expect(preExisting.readAsStringSync(), 'user file');
      },
    );

    test(
      'switching to the same normalized path does not delete any cache',
      () async {
        final dir = Directory.systemTemp.createTempSync('ypm_cache_same_');
        addTearDown(() {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        });

        final app = AppState();
        addTearDown(app.dispose);

        final managed = p.join(
          p.normalize(dir.path),
          AppState.customCacheFolderName,
        );
        expect(await app.setCacheDir(dir.path), isTrue);
        final img = _writeFile(
          p.join(managed, 'images', 'ff', 'stay.img'),
          List.filled(256, 5),
        );

        // Same path with trailing separator / redundant segment
        final sameWithDot =
            '${dir.path}${Platform.pathSeparator}.${Platform.pathSeparator}';
        expect(await app.setCacheDir(sameWithDot), isFalse);
        expect(img.existsSync(), isTrue);

        // Case-insensitive match (Windows semantics)
        expect(
          await app.setCacheDir(dir.path.toUpperCase(), caseInsensitive: true),
          isFalse,
        );
        expect(img.existsSync(), isTrue);
      },
    );
  });
}
