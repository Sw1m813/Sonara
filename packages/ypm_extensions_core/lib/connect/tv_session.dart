// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:path/path.dart' as p;

/// A matching id alone does not authorize sharing account data.
Future<void> verifyTVTree(String installed, String staged) async {
  Future<Map<String, String>> index(String root) async {
    final files = <String, String>{};
    await for (final entry in Directory(
      root,
    ).list(recursive: true, followLinks: false)) {
      if (entry is Directory) continue;
      if (entry is! File)
        throw const FormatException('Unsupported plugin entry');
      files[p.relative(entry.path, from: root)] =
          (await sha256.bind(entry.openRead()).first).toString();
    }
    return files;
  }

  final expected = await index(installed);
  final actual = await index(staged);
  if (actual.length != expected.length ||
      expected.entries.any((e) => actual[e.key] != e.value)) {
    throw const FormatException('Plugin mismatch');
  }
}

Future<Map<String, Object>> readTVState(String dataDir) async {
  final state = <String, Object>{};
  for (final key in ['settings', 'storage']) {
    final path = p.join(dataDir, '$key.json');
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) continue;
    final file = File(path);
    if (type != FileSystemEntityType.file || await file.length() > 2 << 20) {
      throw const FormatException('Invalid plugin state');
    }
    final values =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    state[key] = key == 'settings'
        ? values.map((k, v) => MapEntry(k, '$v'))
        : values;
  }
  return state;
}
