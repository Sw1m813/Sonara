import 'dart:async';
import 'dart:collection';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

// Impeller's ANGLE readback can fail inside readPixels on Windows. Decode
// the first frame from the original bytes without creating a GPU texture.
// Bound CPU and memory independently of the cover download queue.
int _busy = 0;
final _waiting = Queue<Completer<void>>();

Future<T> _decodeOffscreen<T>(T Function() work) async {
  if (_busy >= 2) {
    final slot = Completer<void>();
    _waiting.addLast(slot);
    await slot.future;
  } else {
    _busy++;
  }
  try {
    return await Isolate.run(work, debugName: 'Sonara artwork');
  } finally {
    if (_waiting.isEmpty) {
      _busy--;
    } else {
      _waiting.removeFirst().complete();
    }
  }
}

img.Image _decode(Uint8List bytes, int target) {
  // Each job has its own isolate. Limit the uncompressed allocation before
  // decoding, and sample large JPEGs directly at a lower DCT resolution.
  img.Decoder.defaultMaxPixels = 32 * 1024 * 1024;
  img.Image? first;
  if (bytes.length >= 2 && bytes[0] == 0xff && bytes[1] == 0xd8) {
    final info = img.JpegDecoder().startDecode(bytes);
    if (info != null) {
      final longest = math.max(info.width, info.height);
      var scale = 1;
      while (scale < 8 && longest >= target * scale * 2) {
        scale *= 2;
      }
      first = img.JpegDecoder(scale: scale).decode(bytes, frame: 0);
    }
  } else {
    first = img.decodeImage(bytes, frame: 0);
  }
  if (first == null) throw const FormatException('Invalid artwork');
  return first;
}

Uint8List _rgba(img.Image source, int width, int height) {
  final scaled = img.copyResize(
    source,
    width: width,
    height: height,
    interpolation: img.Interpolation.average,
  );
  final pixels =
      scaled.format == img.Format.uint8 &&
          scaled.numChannels == 4 &&
          !scaled.hasPalette
      ? scaled
      : scaled.convert(format: img.Format.uint8, numChannels: 4);
  return pixels.getBytes(order: img.ChannelOrder.rgba);
}

/// Match the premultiplied RGBA samples used by the cover color picker.
Future<Uint8List> windowsCoverPixels(Uint8List bytes) => _decodeOffscreen(() {
  const size = 48;
  final pixels = _rgba(_decode(bytes, size), size, size);
  for (var i = 0; i < pixels.length; i += 4) {
    final alpha = pixels[i + 3];
    if (alpha == 255) continue;
    for (var c = i; c < i + 3; c++) {
      pixels[c] = (pixels[c] * alpha + 127) ~/ 255;
    }
  }
  return pixels;
});

/// Encode just the resized pixels, without forwarding source metadata.
/// A smaller second attempt can reuse the decoded first frame.
Future<Uint8List?> windowsArtworkPng(
  Uint8List bytes, {
  required int maxEdge,
  int? fallbackEdge,
  int? maxBytes,
}) => _decodeOffscreen(() {
  final image = _decode(bytes, maxEdge);
  final orientation = image.exif.imageIfd.orientation ?? 1;
  final rotated = orientation >= 5 && orientation <= 8;
  final w = rotated ? image.height : image.width;
  final h = rotated ? image.width : image.height;
  for (final edge in [maxEdge, ?fallbackEdge]) {
    final scale = math.min(1.0, edge / math.max(w, h));
    final width = math.max(1, (w * scale).round());
    final height = math.max(1, (h * scale).round());
    final pixels = _rgba(image, width, height);
    final png = img.encodePng(
      img.Image.fromBytes(
        width: width,
        height: height,
        bytes: pixels.buffer,
        bytesOffset: pixels.offsetInBytes,
        numChannels: 4,
      ),
    );
    if (maxBytes == null || png.length <= maxBytes) return png;
  }
  return null;
});
