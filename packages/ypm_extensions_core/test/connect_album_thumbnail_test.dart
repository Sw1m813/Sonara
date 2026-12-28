// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:test/test.dart';
import 'package:ypm_extensions_core/connect/album_thumbnail.dart';

void main() {
  test('bounds JPEG dimensions and bytes, and never forwards EXIF', () async {
    final random = Random(87);
    final original = img.Image(width: 720, height: 480);
    for (final pixel in original) {
      pixel.setRgb(
        random.nextInt(256),
        random.nextInt(256),
        random.nextInt(256),
      );
    }
    original.exif.imageIfd.imageDescription = 'private metadata';
    for (final source in [img.encodeJpg(original), img.encodePng(original)]) {
      final result = await albumThumbnail(source);
      expect(result, isNotNull);
      final bytes = base64Decode(result!);
      expect(bytes.length, lessThanOrEqualTo(30 * 1024));
      final preview = img.decodeJpg(bytes)!;
      expect(preview.width, 200);
      expect(preview.height, 133);
      expect(preview.exif.isEmpty, isTrue);
    }
  });

  test('ignores malformed and oversized inputs', () async {
    expect(await albumThumbnail(Uint8List.fromList([0xff, 0xd8])), isNull);
    expect(await albumThumbnail(Uint8List(maxAlbumCoverBytes + 1)), isNull);
  });

  test(
    'coalesces requests, reuses previews, and loads two originals at a time',
    () async {
      final source = img.encodePng(img.Image(width: 8, height: 8));
      final gate = Completer<void>();
      var loads = 0;
      Future<Uint8List> load() async {
        loads++;
        await gate.future;
        return source;
      }

      final first = cachedAlbumThumbnail('first', load);
      final second = cachedAlbumThumbnail('second', load);
      final duplicate = cachedAlbumThumbnail('first', load);
      final third = cachedAlbumThumbnail('third', load);
      expect(loads, 2);
      gate.complete();
      final results = await Future.wait([first, second, duplicate, third]);
      expect(results, everyElement(isNotNull));
      expect(await cachedAlbumThumbnail('first', load), results.first);
      expect(loads, 3);
    },
  );
}
