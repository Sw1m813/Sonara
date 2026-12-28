// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

const _edge = 200;
const _maxBytes = 30 * 1024;
const maxAlbumCoverBytes = 12 * 1024 * 1024;

final _recent = <String, String>{};
final _pending = <String, Future<String?>>{};
final _waiting = Queue<Completer<void>>();
int _running = 0;

/// [cacheKey] identifies a cover resolved by the owning library. The caller
/// loads its bytes using the app's normal artwork cache and permissions.
/// Keep a short list of results and bound both downloads and decoder isolates.
Future<String?> cachedAlbumThumbnail(
  String cacheKey,
  Future<Uint8List> Function() load,
) {
  final hit = _recent.remove(cacheKey);
  if (hit != null) {
    _recent[cacheKey] = hit;
    return Future.value(hit);
  }
  final current = _pending[cacheKey];
  if (current != null) return current;
  if (_pending.length >= 10) return Future.value();
  return _pending[cacheKey] = _loadThumbnail(cacheKey, load).whenComplete(() {
    _pending.remove(cacheKey);
  });
}

Future<String?> _loadThumbnail(
  String key,
  Future<Uint8List> Function() load,
) async {
  if (_running < 2) {
    _running++;
  } else {
    final turn = Completer<void>();
    _waiting.add(turn);
    await turn.future;
  }
  try {
    final bytes = await load().timeout(const Duration(seconds: 5));
    final result = await albumThumbnail(bytes);
    if (result != null) {
      _recent[key] = result;
      if (_recent.length > 32) _recent.remove(_recent.keys.first);
    }
    return result;
  } catch (_) {
    return null;
  } finally {
    if (_waiting.isEmpty) {
      _running--;
    } else {
      _waiting.removeFirst().complete();
    }
  }
}

/// Produce a bounded JPEG without passing original files or metadata to a peer.
Future<String?> albumThumbnail(Uint8List bytes) async {
  if (bytes.isEmpty || bytes.length > maxAlbumCoverBytes) return null;
  try {
    return await Isolate.run(() => _encode(bytes));
  } catch (_) {
    return null;
  }
}

String? _encode(Uint8List bytes) {
  // This setting is local to the short-lived decoder isolate.
  img.Decoder.defaultMaxPixels = 16 * 1024 * 1024;
  final decoder = img.findDecoderForData(bytes);
  if (decoder == null) return null;
  img.Image? image;
  if (decoder is img.JpegDecoder) {
    final info = decoder.startDecode(bytes);
    if (info == null) return null;
    final size = math.max(info.width, info.height);
    final scale = const [
      8,
      4,
      2,
      1,
    ].firstWhere((n) => size >= _edge * n, orElse: () => 1);
    image = img.JpegDecoder(scale: scale).decode(bytes);
  } else if (decoder is img.PngDecoder ||
      decoder is img.WebPDecoder ||
      decoder is img.GifDecoder) {
    image = decoder.decode(bytes, frame: 0);
  }
  if (image == null) return null;
  if (image.exif.imageIfd.hasOrientation) image = img.bakeOrientation(image);
  final factor = math.min(1.0, _edge / math.max(image.width, image.height));
  final small =
      img.copyResize(
          image,
          width: math.max(1, (image.width * factor).round()),
          height: math.max(1, (image.height * factor).round()),
          interpolation: img.Interpolation.average,
        )
        ..exif = img.ExifData()
        ..iccProfile = null
        ..textData = null;
  for (final quality in const [84, 66, 45]) {
    final jpg = img.encodeJpg(
      small,
      quality: quality,
      chroma: img.JpegChroma.yuv420,
    );
    if (jpg.length <= _maxBytes) return base64Encode(jpg);
  }
  return null;
}
