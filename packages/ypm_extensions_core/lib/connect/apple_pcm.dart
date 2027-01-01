// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'plugin_media.dart' show pcmWaveHeader;

const _rate = 48000;
const _fileLimit = 256 << 20;
const _headerBytes = 44;
const _chunkFrames = 8192;
const _lpcm = 0x6c70636d; // lpcm
const _signedPacked = 0x4 | 0x8; // signed integer, packed, little-endian

/// Decode one local source on the sending Mac or iPhone, off the UI isolate.
/// The caller provides a new path in its private transfer directory. Never
/// overwrite an existing destination or send the compressed source on error.
Future<void> decodeAppleWave(String inputPath, String outputPath) async {
  if (!Platform.isMacOS && !Platform.isIOS) {
    throw UnsupportedError('Apple PCM decoding requires macOS or iOS');
  }
  await Isolate.run(() => _decode(inputPath, outputPath));
}

// CoreAudioTypes.h: AudioStreamBasicDescription and an AudioBufferList with
// a single interleaved buffer. Let dart:ffi apply the target's ABI alignment.
final class _Format extends Struct {
  @Double()
  external double rate;
  @Uint32()
  external int format;
  @Uint32()
  external int flags;
  @Uint32()
  external int packetBytes;
  @Uint32()
  external int packetFrames;
  @Uint32()
  external int frameBytes;
  @Uint32()
  external int channels;
  @Uint32()
  external int bits;
  @Uint32()
  external int reserved;
}

final class _Buffer extends Struct {
  @Uint32()
  external int channels;
  @Uint32()
  external int bytes;
  external Pointer<Uint8> data;
}

final class _BufferList extends Struct {
  @Uint32()
  external int count;
  external _Buffer buffer;
}

// Only Apple system frameworks and the process allocator are required.
final _system = DynamicLibrary.process();
final _calloc = _system
    .lookupFunction<
      Pointer<Void> Function(Size, Size),
      Pointer<Void> Function(int, int)
    >('calloc');
final _free = _system
    .lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>(
      'free',
    );
final _cf = DynamicLibrary.open(
  '/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation',
);
final _newURL = _cf
    .lookupFunction<
      Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>, IntPtr, Uint8),
      Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>, int, int)
    >('CFURLCreateFromFileSystemRepresentation');
final _release = _cf
    .lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>(
      'CFRelease',
    );
final _audio = DynamicLibrary.open(
  '/System/Library/Frameworks/AudioToolbox.framework/AudioToolbox',
);
final _open = _audio
    .lookupFunction<
      Int32 Function(Pointer<Void>, Pointer<Pointer<Void>>),
      int Function(Pointer<Void>, Pointer<Pointer<Void>>)
    >('ExtAudioFileOpenURL');
final _get = _audio
    .lookupFunction<
      Int32 Function(Pointer<Void>, Uint32, Pointer<Uint32>, Pointer<Void>),
      int Function(Pointer<Void>, int, Pointer<Uint32>, Pointer<Void>)
    >('ExtAudioFileGetProperty');
final _set = _audio
    .lookupFunction<
      Int32 Function(Pointer<Void>, Uint32, Uint32, Pointer<Void>),
      int Function(Pointer<Void>, int, int, Pointer<Void>)
    >('ExtAudioFileSetProperty');
final _read = _audio
    .lookupFunction<
      Int32 Function(Pointer<Void>, Pointer<Uint32>, Pointer<_BufferList>),
      int Function(Pointer<Void>, Pointer<Uint32>, Pointer<_BufferList>)
    >('ExtAudioFileRead');
final _dispose = _audio
    .lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>(
      'ExtAudioFileDispose',
    );

void _check(int status) {
  if (status != 0) throw FormatException('AudioToolbox status $status');
}

void _decode(String inputPath, String outputPath) {
  if (inputPath.contains('\x00') ||
      outputPath.contains('\x00') ||
      FileSystemEntity.typeSync(inputPath, followLinks: false) !=
          FileSystemEntityType.file) {
    throw const FormatException('Expected a local audio file');
  }
  if (File(inputPath).lengthSync() > _fileLimit) {
    throw RangeError('Source exceeds 256 MiB');
  }
  final memory = <Pointer<Void>>[];
  Pointer<T> allocate<T extends NativeType>(int bytes) {
    final pointer = _calloc(1, bytes);
    if (pointer == nullptr) throw OutOfMemoryError();
    memory.add(pointer);
    return pointer.cast<T>();
  }

  try {
    final path = utf8.encode(File(inputPath).absolute.path);
    final raw = allocate<Uint8>(path.length);
    raw.asTypedList(path.length).setAll(0, path);
    final handle = allocate<Pointer<Void>>(sizeOf<Pointer<Void>>());
    final url = _newURL(nullptr, raw, path.length, 0);
    if (url == nullptr) throw const FormatException('Invalid source path');
    try {
      _check(_open(url, handle));
    } finally {
      _release(url);
    }
    final file = handle.value;
    if (file == nullptr) throw const FormatException('Failed to open audio');
    try {
      final size = allocate<Uint32>(sizeOf<Uint32>());
      final source = allocate<_Format>(sizeOf<_Format>());
      size.value = sizeOf<_Format>();
      _check(_get(file, 0x66666d74 /* ffmt */, size, source.cast()));
      final channels = source.ref.channels;
      final inputRate = source.ref.rate;
      if (channels < 1 ||
          channels > 2 ||
          !inputRate.isFinite ||
          inputRate <= 0) {
        throw const FormatException('Expected mono or stereo audio');
      }
      final bytesPerFrame = channels * 2;
      final frames = allocate<Int64>(sizeOf<Int64>());
      size.value = sizeOf<Int64>();
      // Some codecs provide only an estimate. Always enforce the actual
      // output bound as well, even when the frame count is unavailable.
      if (_get(file, 0x2366726d /* #frm */, size, frames.cast()) == 0 &&
          frames.value > 0 &&
          frames.value * (_rate / inputRate) * bytesPerFrame >
              _fileLimit - _headerBytes) {
        throw RangeError('PCM exceeds 256 MiB');
      }

      final client = allocate<_Format>(sizeOf<_Format>());
      client.ref
        ..rate = _rate.toDouble()
        ..format = _lpcm
        ..flags = _signedPacked
        ..channels = channels
        ..frameBytes = bytesPerFrame
        ..packetBytes = bytesPerFrame
        ..packetFrames = 1
        ..bits = 16;
      _check(
        _set(file, 0x63666d74 /* cfmt */, sizeOf<_Format>(), client.cast()),
      );

      final buffers = allocate<_BufferList>(sizeOf<_BufferList>());
      final pcm = allocate<Uint8>(_chunkFrames * bytesPerFrame);
      final destination = File(outputPath);
      destination.createSync(exclusive: true);
      try {
        final output = destination.openSync(mode: FileMode.writeOnly);
        try {
          _writeSamples(file, channels, buffers, pcm, size, output);
        } finally {
          output.closeSync();
        }
      } catch (_) {
        if (FileSystemEntity.typeSync(outputPath, followLinks: false) ==
            FileSystemEntityType.file) {
          destination.deleteSync();
        }
        rethrow;
      }
    } finally {
      _dispose(file);
    }
  } finally {
    for (final pointer in memory) {
      _free(pointer);
    }
  }
}

void _writeSamples(
  Pointer<Void> file,
  int channels,
  Pointer<_BufferList> buffers,
  Pointer<Uint8> pcm,
  Pointer<Uint32> frames,
  RandomAccessFile output,
) {
  final bytesPerFrame = channels * 2;
  output.writeFromSync(pcmWaveHeader(channels, 0));
  final block = pcm.asTypedList(_chunkFrames * bytesPerFrame);
  var written = 0;
  while (true) {
    buffers.ref.count = 1;
    buffers.ref.buffer
      ..channels = channels
      ..bytes = block.length
      ..data = pcm;
    frames.value = _chunkFrames;
    _check(_read(file, frames, buffers));
    if (frames.value == 0) break;
    final n = frames.value * bytesPerFrame;
    if (frames.value > _chunkFrames ||
        n != buffers.ref.buffer.bytes ||
        buffers.ref.buffer.data != pcm) {
      throw const FormatException('Invalid decoded PCM buffer');
    }
    if (_headerBytes + written + n > _fileLimit) {
      throw RangeError('PCM exceeds 256 MiB');
    }
    output.writeFromSync(block, 0, n);
    written += n;
  }
  if (written == 0) throw const FormatException('Empty audio');
  output.setPositionSync(0);
  output.writeFromSync(pcmWaveHeader(channels, written));
}
