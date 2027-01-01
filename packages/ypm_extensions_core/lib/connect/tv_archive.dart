// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

const maxTVArchive = 50 << 20;

/// File-picker ZIPs are never decoded/re-encoded for transmission.
Future<Uint8List> tvArchive(String path, {required bool installed}) async {
  if (!installed) {
    final file = File(path);
    if (await file.length() > maxTVArchive)
      throw const FormatException('ZIP exceeds 50 MiB');
    return file.readAsBytes();
  }
  final archive = Archive();
  var total = 0;
  await for (final entry in Directory(
    path,
  ).list(recursive: true, followLinks: false)) {
    final name = p.split(p.relative(entry.path, from: path)).join('/');
    if (archive.length >= 5000) throw const FormatException('Too many entries');
    if (entry is Directory) {
      archive.addFile(ArchiveFile.directory('$name/'));
    } else if (entry is File) {
      total += await entry.length();
      if (total > 200 << 20) throw const FormatException('Plugin too large');
      archive.addFile(ArchiveFile.bytes(name, await entry.readAsBytes()));
    } else {
      throw const FormatException('Unsupported file type');
    }
  }
  return ZipEncoder().encodeBytes(archive);
}

String tvDigest(List<int> bytes) => sha256.convert(bytes).toString();

Iterable<Map<String, Object>> tvFrames(Uint8List bytes) sync* {
  const size = 192 << 10;
  for (int i = 0; i < bytes.length; i += size) {
    yield {
      'action': 'zipPart',
      'offset': i,
      'length': bytes.length,
      'bytes': base64Encode(
        Uint8List.sublistView(bytes, i, (i + size).clamp(0, bytes.length)),
      ),
    };
  }
}
