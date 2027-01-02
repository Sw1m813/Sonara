// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:ypm_extensions_core/connect/apple_pcm.dart';
import 'package:ypm_extensions_core/connect/desktop_pcm.dart';
import 'package:ypm_extensions_core/connect/plugin_media.dart'
    show pcmWaveHeader;

typedef _Decoder = Future<void> Function(String input, String output);

void main() {
  _suite(
    'AudioToolbox',
    decodeAppleWave,
    enabled: Platform.isMacOS,
    mono: true,
  );
  _suite('FFmpeg', decodeDesktopWave, enabled: hasDesktopDecoder, mono: false);
}

void _suite(
  String name,
  _Decoder decode, {
  required bool enabled,
  required bool mono,
}) {
  final bundled = File(p.absolute('../../apps/tvos/SonaraTV/AfterTheTide.mp3'));
  group(name, () {
    late Directory work;
    late File input;
    late File output;
    setUp(() async {
      work = await Directory.systemTemp.createTemp('sonara-decoder-test-');
      input = File(p.join(work.path, '音源 01.wav'));
      output = File(p.join(work.path, 'output.wav'));
    });
    tearDown(() => work.delete(recursive: true));

    test('bundled MP3 yields 48 seconds of non-silent stereo PCM', () async {
      await decode(bundled.path, output.path);
      _checkWave(output, 2, 48 * 48000);
    }, skip: bundled.existsSync() ? null : 'Bundled MP3 unavailable');

    test('resamples a 44.1 kHz diagnostic signal', () async {
      final source = _tone();
      await input.writeAsBytes(source);
      await decode(input.path, output.path);
      _checkWave(output, mono ? 1 : 2, 48000);
      expect(await input.readAsBytes(), source);
    });

    test('never overwrites the source or a pre-existing output', () async {
      final source = _tone();
      await input.writeAsBytes(source);
      await output.writeAsString('keep');
      await expectLater(
        decode(input.path, output.path),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        decode(input.path, input.path),
        throwsA(isA<FileSystemException>()),
      );
      expect(await output.readAsString(), 'keep');
      expect(await input.readAsBytes(), source);
    });

    test('rejects invalid files and cleans up failed decodes', () async {
      for (final data in [
        ascii.encode('#EXTM3U\n#EXT-X-ENDLIST\n'),
        ascii.encode('ID3unsupported-source'),
        [0, 0, 0, 16, ...ascii.encode('ftypM4P '), 0, 0, 0, 0],
      ]) {
        await input.writeAsBytes(data);
        await expectLater(
          decode(input.path, output.path),
          throwsFormatException,
        );
        expect(await output.exists(), isFalse);
      }
    });

    test('rejects oversized sources before decoding', () async {
      final sparse = await input.open(mode: FileMode.writeOnly);
      try {
        await sparse.truncate((256 << 20) + 1);
      } finally {
        await sparse.close();
      }
      await expectLater(decode(input.path, output.path), throwsRangeError);
      expect(await output.exists(), isFalse);
    });
  }, skip: !enabled);
}

Uint8List _tone() {
  const hz = 44100;
  final data = Uint8List(44 + 2 * hz)..setAll(0, pcmWaveHeader(1, 2 * hz));
  final fields = ByteData.sublistView(data)
    ..setUint32(24, hz, Endian.little)
    ..setUint32(28, hz * 2, Endian.little);
  for (var i = 0; i < hz; i++) {
    fields.setInt16(
      44 + i * 2,
      (6000 * sin(2 * pi * i * 1000 / hz)).round(),
      Endian.little,
    );
  }
  return data;
}

void _checkWave(File wave, int channels, int expectedFrames) {
  final bytes = wave.readAsBytesSync();
  final h = ByteData.sublistView(bytes);
  int u16(int at) => h.getUint16(at, Endian.little);
  int u32(int at) => h.getUint32(at, Endian.little);
  expect(ascii.decode(bytes.sublist(0, 4)), 'RIFF');
  expect(u32(4), bytes.length - 8);
  expect(ascii.decode(bytes.sublist(8, 16)), 'WAVEfmt ');
  expect([u32(16), u16(20), u16(22), u32(24)], [16, 1, channels, 48000]);
  expect([u32(28), u16(32), u16(34)], [channels * 96000, channels * 2, 16]);
  expect(ascii.decode(bytes.sublist(36, 40)), 'data');
  expect(u32(40), bytes.length - 44);
  expect(u32(40) % (channels * 2), 0);
  expect(u32(40) ~/ (channels * 2), closeTo(expectedFrames, 1));
  for (var channel = 0; channel < channels; channel++) {
    var peak = 0;
    var power = 0.0;
    for (var i = 44 + 2 * channel; i < bytes.length; i += channels * 2) {
      final sample = h.getInt16(i, Endian.little);
      peak = max(peak, sample.abs());
      power += sample * sample;
    }
    expect(peak, greaterThan(1000));
    expect(sqrt(power / expectedFrames), greaterThan(100));
  }
}
