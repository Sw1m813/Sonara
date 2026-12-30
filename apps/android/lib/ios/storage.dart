// iOS changes the app container UUID on updates and simulator installs.
// Rebase only paths owned by this app, never plugin data or user documents.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

class IOSStorage {
  IOSStorage(this.home, this.support);

  final String home;
  final String support;
  File file(String name) => File(p.join(support, name));

  void prepare() {
    Directory(support).createSync(recursive: true);
    final marker = file('container.path');
    final previous = marker.existsSync() ? marker.readAsStringSync() : '';
    if (previous == home) return;
    if (previous.isNotEmpty && p.isAbsolute(previous) && previous != '/') {
      for (final name in const [
        'player.json',
        'local_playlists.json',
        'local_index.json',
        'prefs.json',
        'search_history.json',
        'ios-library.json',
        'themes/prefs.json',
      ]) {
        final target = file(name);
        if (!target.existsSync()) continue;
        final String input;
        try {
          input = target.readAsStringSync();
        } catch (_) {
          // Leave unreadable or non-UTF-8 files intact for the owning store.
          continue;
        }
        if (!input.contains('$previous/')) continue;
        // Restrict changes to path prefixes. Keys may also be local track IDs.
        String relocate(String value) {
          for (final prefix in ['', 'local:', 'file://', 'file:']) {
            final stem = '$prefix$previous/';
            if (value.startsWith(stem)) {
              return '$prefix$home/${value.substring(stem.length)}';
            }
          }
          return value;
        }

        Object? visit(Object? value) => switch (value) {
          String s => relocate(s),
          List xs => xs.map(visit).toList(),
          Map xs => {
            for (final e in xs.entries)
              relocate(e.key as String): visit(e.value),
          },
          _ => value,
        };
        try {
          atomicWrite(target, jsonEncode(visit(jsonDecode(input))));
        } on FormatException {
          // Leave malformed files intact. Each owning store handles recovery.
        }
      }
    }
    atomicWrite(marker, home);
  }

  static void atomicWrite(File file, String text) {
    final tmp = File('${file.path}.tmp');
    tmp.writeAsStringSync(text, flush: true);
    tmp.renameSync(file.path);
  }

  List<String> favorites = [];
  List<String> albums = [];
  List<String> recent = [];

  static List<String> _stringList(Object? raw) {
    if (raw is! List) return [];
    return [for (final x in raw) if (x is String) x];
  }

  void read() {
    final f = file('ios-library.json');
    if (!f.existsSync()) {
      favorites = [];
      albums = [];
      recent = [];
      return;
    }
    try {
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! Map) {
        favorites = [];
        albums = [];
        recent = [];
        return;
      }
      favorites = _stringList(decoded['favorites']);
      albums = _stringList(decoded['albums']);
      recent = _stringList(decoded['recent']);
    } catch (_) {
      favorites = [];
      albums = [];
      recent = [];
    }
  }

  void record(String key) {
    if (key.isEmpty || recent.firstOrNull == key) return;
    recent = [key, ...recent.where((x) => x != key).take(99)];
    save();
  }

  void save() {
    atomicWrite(
      file('ios-library.json'),
      jsonEncode({'favorites': favorites, 'albums': albums, 'recent': recent}),
    );
  }
}
