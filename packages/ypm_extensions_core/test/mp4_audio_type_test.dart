// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:ypm_extensions_core/connect/plugin_media.dart'
    show checkedAudioType;

List<int> _u32(int n) => (ByteData(4)..setUint32(0, n)).buffer.asUint8List();

List<int> _box(String type, [List<int> payload = const []]) => [
  ..._u32(payload.length + 8),
  ...latin1.encode(type),
  ...payload,
];

// Synthetic box headers only. No protected files, keys or playable source data.
List<int> mp4Fixture({
  String brand = 'M4A ',
  String handler = 'soun',
  String codec = 'mp4a',
  String title = 'Essence',
  int descriptions = 1,
  List<int> extensions = const [],
  List<int> extraMovie = const [],
  List<int> extraTable = const [],
  bool fastStart = false,
}) {
  final audio = _box(codec, [
    ...List.filled(7, 0),
    1,
    ...List.filled(8, 0),
    0,
    2,
    0,
    16,
    0,
    0,
    0,
    0,
    0xac,
    0x44,
    0,
    0,
    ...extensions,
  ]);
  final sampleTable = _box('stbl', [
    ..._box('stsd', [..._u32(0), ..._u32(descriptions), ...audio]),
    ...extraTable,
  ]);
  final media = _box('mdia', [
    ..._box('hdlr', [
      ..._u32(0),
      ..._u32(0),
      ...ascii.encode(handler),
      ...List.filled(12, 0),
    ]),
    ..._box('minf', sampleTable),
  ]);
  final metadata = _box('data', [
    ..._u32(1),
    ..._u32(0),
    ...utf8.encode(title),
  ]);
  final movie = _box('moov', [
    ..._box('trak', media),
    ..._box(
      'udta',
      _box('meta', [..._u32(0), ..._box('ilst', _box('©nam', metadata))]),
    ),
    ...extraMovie,
  ]);
  return [
    ..._box('ftyp', [
      ...ascii.encode(brand),
      ..._u32(0),
      ...ascii.encode('isom'),
    ]),
    if (fastStart) ...movie,
    ..._box('mdat', _u32(0)),
    if (!fastStart) ...movie,
  ];
}

void main() {
  late Directory folder;
  setUp(
    () async => folder = await Directory.systemTemp.createTemp('mp4-type-'),
  );
  tearDown(() => folder.delete(recursive: true));

  Future<String> probe(List<int> bytes) async {
    final file = await File('${folder.path}/input.m4a').writeAsBytes(bytes);
    final handle = await file.open();
    try {
      return await checkedAudioType(handle);
    } finally {
      expect(await handle.position(), 0);
      await handle.close();
    }
  }

  test(
    'ordinary metadata cannot masquerade as MP4 boxes or handlers',
    () async {
      for (final title in [
        'Essence',
        'encanto',
        'video edit',
        'sinf pssh tenc drms',
      ]) {
        expect(await probe(mp4Fixture(title: title)), 'audio/mp4');
        expect(
          await probe(mp4Fixture(title: title, fastStart: true, codec: 'alac')),
          'audio/mp4',
        );
      }
    },
  );

  test(
    'unsupported sample entries, signals and fragments fail closed',
    () async {
      for (final bytes in [
        mp4Fixture(brand: 'M4P '),
        mp4Fixture(codec: 'enca'),
        mp4Fixture(codec: 'drms'),
        mp4Fixture(codec: 'avc1'),
        mp4Fixture(handler: 'vide', title: 'soun'),
        mp4Fixture(extraMovie: _box('pssh')),
        mp4Fixture(extraMovie: _box('mvex')),
        mp4Fixture(extraTable: _box('senc')),
        mp4Fixture(
          extraTable: _box('sgpd', [..._u32(0), ...ascii.encode('seig')]),
        ),
        mp4Fixture(extensions: _box('sinf')),
        mp4Fixture(extensions: _box('wave', _box('tenc'))),
        [...mp4Fixture(), ..._box('moof')],
      ]) {
        await expectLater(probe(bytes), throwsFormatException);
      }
    },
  );

  test(
    'truncated boxes, forged markers and inconsistent counts fail closed',
    () async {
      for (final bytes in [
        mp4Fixture()..removeLast(),
        mp4Fixture(descriptions: 2),
        mp4Fixture(extraMovie: [1, 2]),
        mp4Fixture(extensions: [..._u32(1000), ...ascii.encode('esds')]),
        mp4Fixture(extraTable: [..._u32(1), ...ascii.encode('free')]),
        [...mp4Fixture(), ..._box('moov')],
        [
          ..._box('ftyp', [...ascii.encode('M4A '), ..._u32(0)]),
          ..._box('mdat', [1]),
          ..._box('moov', ascii.encode('sounmp4a')),
        ],
      ]) {
        await expectLater(probe(bytes), throwsFormatException);
      }
    },
  );
}
