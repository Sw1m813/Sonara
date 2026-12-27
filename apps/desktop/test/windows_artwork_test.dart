import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sonara/cover_color.dart';
import 'package:sonara/windows_artwork.dart';

Uint8List _solid(int r, int g, int b, int a) {
  final bitmap = img.Image(width: 8, height: 5, numChannels: 4);
  bitmap.clear(img.ColorRgba8(r, g, b, a));
  return img.encodePng(bitmap);
}

void main() {
  test(
    '48px samples are premultiplied and preserve alpha without a GPU',
    () async {
      final pixels = await windowsCoverPixels(_solid(220, 150, 50, 128));
      expect(pixels.length, 48 * 48 * 4);
      expect(pixels.take(4), [110, 75, 25, 128]);
      expect(pixels.sublist(pixels.length - 4), [110, 75, 25, 128]);
      final transparent = await windowsCoverPixels(_solid(255, 0, 0, 0));
      expect(
        CoverPalette.fromPixels(transparent).dominant,
        CoverPalette.fallback.dominant,
      );
    },
  );

  test('a failed decode releases its slot for queued covers', () async {
    final missing = windowsCoverPixels(Uint8List(0));
    final covers = List.generate(
      6,
      (i) => windowsCoverPixels(_solid(20 + i, 100, 200, 255)),
    );
    await expectLater(missing, throwsFormatException);
    final results = await Future.wait(covers);
    for (var i = 0; i < results.length; i++) {
      expect(results[i].take(4), [20 + i, 100, 200, 255]);
    }
  });

  test(
    'JPEG subsampling preserves palette and thumbnail aspect ratio',
    () async {
      final bitmap = img.Image(width: 1024, height: 512)
        ..clear(img.ColorRgb8(211, 46, 61));
      final source = img.encodeJpg(bitmap);
      final pixels = await windowsCoverPixels(source);
      expect(pixels.length, 48 * 48 * 4);
      for (final (i, value) in [211, 46, 61, 255].indexed) {
        expect(pixels[i], closeTo(value, 3));
      }
      final png = await windowsArtworkPng(source, maxEdge: 256);
      final result = img.decodePng(png!)!;
      expect((result.width, result.height), (256, 128));
    },
  );

  test('Windows loads and caches the original cover color from disk', () async {
    final cache = CoverColors.instance;
    addTearDown(cache.resetForTest);
    final temp = await Directory.systemTemp.createTemp('sonara-cover-pixels-');
    addTearDown(() => temp.delete(recursive: true));
    final file = File.fromUri(temp.uri.resolve('cover.png'));
    await file.writeAsBytes(_solid(220, 60, 30, 255));
    final key = file.uri.toString();
    final palette = await cache.load(key);
    expect(palette.dominant, const Color(0xffdc3c1e));
    await file.delete();
    expect(cache.peek(key), palette);
  }, skip: !Platform.isWindows);
}
