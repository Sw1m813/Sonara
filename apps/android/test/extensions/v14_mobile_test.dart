import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/cache/swr.dart';
import 'package:sonara/music/local/local_source.dart';
import 'package:sonara/net/proxy.dart';
import 'package:sonara/ui/dialog.dart';
import 'package:sonara/ui/menu.dart';
import 'package:sonara/ui/modal_depth.dart';

void main() {
  group('BackDismissRegistry', () {
    test('invokes handlers in LIFO order and stops on first true', () {
      final calls = <String>[];
      final u1 = BackDismissRegistry.register(() {
        calls.add('h1');
        return true;
      });
      final u2 = BackDismissRegistry.register(() {
        calls.add('h2');
        return false;
      });
      final u3 = BackDismissRegistry.register(() {
        calls.add('h3');
        return true;
      });
      addTearDown(() {
        u1();
        u2();
        u3();
      });

      expect(BackDismissRegistry.dismissTop(), isTrue);
      expect(calls, ['h3']);

      u3();
      calls.clear();
      expect(BackDismissRegistry.dismissTop(), isTrue);
      expect(calls, ['h2', 'h1']);

      u1();
      u2();
      expect(BackDismissRegistry.dismissTop(), isFalse);
    });

    test('closeOpenMenu and closeDialogCard return false when none open', () {
      expect(closeOpenMenu(), isFalse);
      expect(closeDialogCard(), isFalse);
    });
  });

  group('Android HttpProxy <local> bypass', () {
    test('bypasses local hostname and loopback', () {
      const proxy = HttpProxy(
        '127.0.0.1',
        7890,
        exceptions: ['<local>', '192.168.*'],
      );
      expect(proxy.bypass('nas'), isTrue);
      expect(proxy.bypass('localhost'), isTrue);
      expect(proxy.bypass('192.168.10.2'), isTrue);
      expect(proxy.bypass('github.com'), isFalse);
    });
  });

  group('Android LocalSource custom playlists', () {
    test(
      'creates and persists playlists without modifying audio files',
      () async {
        final tmp = Directory.systemTemp.createTempSync('sonara_android_lpl_');
        addTearDown(() {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });
        final audio = p.join(tmp.path, 'track.flac');
        final plFile = p.join(tmp.path, 'local_playlists.json');
        final src =
            LocalSource(
              folders: [tmp.path],
              cacheDir: p.join(tmp.path, 'cache'),
              playlistsPath: plFile,
            )..hydrate([
              LocalEntry(
                path: audio,
                title: 'Track 1',
                artists: ['Artist'],
                album: 'Album',
                albumArtist: 'Artist',
                year: 2026,
                disc: 1,
                number: 1,
                durationMs: 120000,
                cover: '',
                modified: DateTime.utc(2026, 1, 1),
              ),
            ]);

        final pl = await src.createPlaylist('Commute');
        await src.addToPlaylist(pl.id, [audio]);
        final fetched = await src.playlist(pl.id);
        expect(fetched.tracks.single.id, audio);
        expect(File(plFile).existsSync(), isTrue);
      },
    );
  });

  group('Android SwrStore LRU cap', () {
    test('respects maxMemoryEntries', () async {
      final tmp = Directory.systemTemp.createTempSync('sonara_android_swr_');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      final store = SwrStore(dir: tmp.path, maxMemoryEntries: 2);
      const policy = CachePolicy(
        fresh: Duration(minutes: 5),
        maxAge: Duration(hours: 1),
        persist: false,
      );
      await store.fetch('k1', policy, () async => 'v1');
      await store.fetch('k2', policy, () async => 'v2');
      await store.fetch('k3', policy, () async => 'v3');
      expect(store.peek('k1', policy), isNull);
      expect(store.peek('k2', policy)?.data, 'v2');
      expect(store.peek('k3', policy)?.data, 'v3');
      store.dispose();
    });
  });
}
