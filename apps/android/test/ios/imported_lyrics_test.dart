import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara_flutter/music/imported_lyrics.dart';
import 'package:ypm_extensions_core/music/lyric_formats.dart';

const _sample = '[00:01.25]测试 🎵\n[00:02.30]Second';
const _replacement = '[00:03.00]Replacement';

Uint8List _utf16(String text, Endian order) {
  final units = [0xfeff, ...text.codeUnits];
  final bytes = ByteData(units.length * 2);
  for (final (index, unit) in units.indexed) {
    bytes.setUint16(index * 2, unit, order);
  }
  return bytes.buffer.asUint8List();
}

void main() {
  group('Imported LRC decoding', () {
    test(
      'normalizes UTF-8 with and without a BOM and UTF-16 in both orders',
      () {
        for (final bytes in [
          utf8.encode(_sample),
          utf8.encode('\ufeff$_sample'.replaceAll('\n', '\r\n')),
          _utf16(_sample.replaceAll('\n', '\r'), Endian.little),
          _utf16(_sample, Endian.big),
        ]) {
          final lyrics = ImportedLyrics.decode(bytes);
          expect(lyrics.lrc, _sample);
          expect(lyrics.lines.map((l) => l.start), [1250, 2300]);
          expect(lyrics.lines.first.text, '测试 🎵');
        }
      },
    );

    test('retains multiple timestamps, translations and offsets', () {
      final lyrics = ImportedLyrics.decode(
        utf8.encode('[offset:+50]\n[00:01][00:03]One\n[00:01]一'),
      );
      expect(lyrics.lines.map((l) => l.start), [950, 2950]);
      expect(lyrics.lines.first.translation, '一');
      expect(lyrics.lines.last.text, 'One');
    });

    test('rejects untimed, empty, corrupt and oversized input', () {
      for (final bytes in <List<int>>[
        [],
        utf8.encode('[ti:Metadata]\nUntimed'),
        utf8.encode('[00:01]   '),
        utf8.encode('[00:01]Null\u0000byte'),
        [...utf8.encode(_sample), 0xff],
        [..._utf16(_sample, Endian.big), 0],
        Uint8List(ImportedLyrics.maxBytes + 1),
      ]) {
        expect(() => ImportedLyrics.decode(bytes), throwsFormatException);
      }
    });

    test(
      'rejects excessive cue counts and short files that expand too far',
      () {
        for (final text in [
          '[00:01]One\n' * (maxLyricLines + 1),
          '${'[00:01]' * 600}One',
          '[00:01]${'x' * 8192}',
          '[00:01]${'<0:1>x' * (maxLyricWords + 1)}',
        ]) {
          expect(
            () => ImportedLyrics.decode(utf8.encode(text)),
            throwsFormatException,
          );
        }
      },
    );
  });

  group('Per-track lyric imports', () {
    late Directory root;
    late ImportedLyrics store;
    late String key;

    setUp(() {
      root = Directory.systemTemp.createTempSync('sonara-imported-lyrics-');
      store = ImportedLyrics(root.path);
      key = store.keyFor('plugin', '42');
    });

    tearDown(() => root.deleteSync(recursive: true));

    test(
      'survives container relocation without merging songs or sources',
      () async {
        final before = ImportedLyrics(root.path, documents: '/old/Documents');
        final after = ImportedLyrics(root.path, documents: '/new/Documents');
        final original = before.keyFor('local', '/old/Documents/A/Track.flac');
        await before.save(
          original,
          utf8.encode(_sample),
          stillCurrent: () => true,
        );
        final moved = after.keyFor('local', '/new/Documents/A/Track.flac');
        expect(moved, original);
        expect((await after.read(moved))?.lrc, _sample);
        for (final other in [
          after.keyFor('local', '/new/Documents/B/Track.flac'),
          after.keyFor('local', '/new/Documents-extra/A/Track.flac'),
          after.keyFor('provider', '/new/Documents/A/Track.flac'),
          after.keyFor('local', 'A/Track.flac'),
        ]) {
          expect(other, isNot(original));
          expect(await after.read(other), isNull);
        }
        expect(after.keyFor('another-plugin', '42'), isNot(key));
      },
    );

    test(
      'replacement persists across restarts and removal clears the cache',
      () async {
        expect(store.contains(key), isFalse);
        await store.save(key, utf8.encode(_sample), stillCurrent: () => true);
        expect(store.contains(key), isTrue);
        await store.save(
          key,
          _utf16(_replacement, Endian.big),
          stillCurrent: () => true,
        );
        final reopened = ImportedLyrics(root.path);
        expect((await reopened.read(key))?.lrc, _replacement);
        expect(reopened.contains(key), isTrue);
        reopened.remove(key);
        expect(reopened.contains(key), isFalse);
        expect(await ImportedLyrics(root.path).read(key), isNull);
      },
    );

    test(
      'a malformed replacement or track change keeps the original intact',
      () async {
        await store.save(key, utf8.encode(_sample), stillCurrent: () => true);
        await expectLater(
          store.save(key, utf8.encode('Invalid'), stillCurrent: () => true),
          throwsFormatException,
        );
        await expectLater(
          store.save(key, utf8.encode(_replacement), stillCurrent: () => false),
          throwsStateError,
        );
        expect((await ImportedLyrics(root.path).read(key))?.lrc, _sample);
        expect(root.listSync(recursive: true).whereType<File>(), hasLength(1));
      },
    );

    test('a removal supersedes a pending write', () async {
      final pending = store.save(
        key,
        utf8.encode(_sample),
        stillCurrent: () => true,
      );
      store.remove(key);
      await expectLater(pending, throwsStateError);
      expect(await store.read(key), isNull);
    });

    test('a damaged stored file allows fallback to source lyrics', () async {
      await store.save(key, utf8.encode(_sample), stillCurrent: () => true);
      final file = File(p.join(root.path, 'imported-lyrics', '$key.lrc'));
      file.writeAsBytesSync([0xff]);
      expect(await ImportedLyrics(root.path).read(key), isNull);
    });
  });
}
