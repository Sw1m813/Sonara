import 'dart:convert';
import 'dart:io';

import '../source_protocol.dart';

/// The persisted path list keeps order, duplicates and missing files intact.
class LocalPlaylistStore {
  LocalPlaylistStore(this.path, {this.onReadError});
  final String path;
  final void Function(String message)? onReadError;

  List<LocalPlaylistRecord>? _localPlaylists;

  List<LocalPlaylistRecord> get records {
    final cached = _localPlaylists;
    if (cached != null) return cached;
    final f = File(path);
    if (!f.existsSync()) return _localPlaylists = [];
    try {
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is List) {
        final parsed = <LocalPlaylistRecord>[];
        for (final item in decoded) {
          if (item is! Map) {
            onReadError?.call(
              'local playlists: skipping non-map entry in $path',
            );
            continue;
          }
          final rec = LocalPlaylistRecord.tryFromJson(
            item.cast<String, Object?>(),
          );
          if (rec == null) {
            onReadError?.call(
              'local playlists: skipping malformed entry in $path',
            );
            continue;
          }
          parsed.add(rec);
        }
        return _localPlaylists = parsed;
      }
      onReadError?.call(
        'local playlists: unexpected root type ${decoded.runtimeType} in $path',
      );
    } catch (e) {
      onReadError?.call('local playlists: failed to read $path: $e');
    }
    // Leave the cache uninitialized so a repaired file is read on retry.
    return const [];
  }

  List<LocalPlaylistRecord> _recordsForWrite() {
    final list = records;
    if (_localPlaylists == null) {
      throw const SourceError(
        SourceErrorKind.failed,
        'Failed to read local playlists file; refusing to overwrite',
      );
    }
    return List.of(list);
  }

  void _savePlaylists(List<LocalPlaylistRecord> list) {
    final f = File(path);
    f.parent.createSync(recursive: true);
    final tmp = File('${f.path}.tmp');
    tmp.writeAsStringSync(
      jsonEncode([for (final x in list) x.toJson()]),
      flush: true,
    );
    tmp.renameSync(f.path);
    _localPlaylists = list;
  }

  LocalPlaylistRecord createPlaylist(String name) {
    final clean = name.trim();
    if (clean.isEmpty) {
      throw SourceError(SourceErrorKind.failed, 'Playlist name is empty');
    }
    final list = _recordsForWrite();
    final now = DateTime.now().toUtc().toIso8601String();
    final id = 'lpl_${DateTime.now().microsecondsSinceEpoch}_${list.length}';
    final rec = LocalPlaylistRecord(
      id: id,
      name: clean,
      createdAt: now,
      updatedAt: now,
      trackPaths: const [],
    );
    list.insert(0, rec);
    _savePlaylists(list);
    return rec;
  }

  void renamePlaylist(String id, String name) {
    final clean = name.trim();
    if (clean.isEmpty) return;
    final list = _recordsForWrite();
    final idx = list.indexWhere((x) => x.id == id);
    if (idx < 0) {
      throw SourceError(SourceErrorKind.failed, 'Playlist not found');
    }
    list[idx] = list[idx].copyWith(
      name: clean,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    );
    _savePlaylists(list);
  }

  void deletePlaylist(String id) {
    final list = _recordsForWrite();
    list.removeWhere((x) => x.id == id);
    _savePlaylists(list);
  }

  void addToPlaylist(String id, List<String> trackIds) {
    final list = _recordsForWrite();
    final idx = list.indexWhere((x) => x.id == id);
    if (idx < 0) {
      throw SourceError(SourceErrorKind.failed, 'Playlist not found');
    }
    final paths = [...list[idx].trackPaths, ...trackIds];
    list[idx] = list[idx].copyWith(
      trackPaths: paths,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    );
    _savePlaylists(list);
  }

  void removeFromPlaylist(String id, List<String> trackIds) {
    final list = _recordsForWrite();
    final idx = list.indexWhere((x) => x.id == id);
    if (idx < 0) {
      throw SourceError(SourceErrorKind.failed, 'Playlist not found');
    }
    // Remove the first occurrence per request, in one pass over the playlist.
    final remaining = <String, int>{};
    for (final id in trackIds) {
      remaining[id] = (remaining[id] ?? 0) + 1;
    }
    final paths = <String>[];
    for (final path in list[idx].trackPaths) {
      final count = remaining[path] ?? 0;
      if (count == 0) {
        paths.add(path);
      } else {
        remaining[path] = count - 1;
      }
    }
    list[idx] = list[idx].copyWith(
      trackPaths: paths,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    );
    _savePlaylists(list);
  }

  void movePlaylistTrack(String id, int from, int to) {
    final list = _recordsForWrite();
    final idx = list.indexWhere((x) => x.id == id);
    if (idx < 0) {
      throw SourceError(SourceErrorKind.failed, 'Playlist not found');
    }
    final paths = List.of(list[idx].trackPaths);
    if (from < 0 || from >= paths.length || to < 0 || to >= paths.length) {
      return;
    }
    final moved = paths.removeAt(from);
    paths.insert(to, moved);
    list[idx] = list[idx].copyWith(
      trackPaths: paths,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    );
    _savePlaylists(list);
  }
}

class LocalPlaylistRecord {
  const LocalPlaylistRecord({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    required this.trackPaths,
  });

  final String id;
  final String name;
  final String createdAt;
  final String updatedAt;
  final List<String> trackPaths;

  LocalPlaylistRecord copyWith({
    String? name,
    String? updatedAt,
    List<String>? trackPaths,
  }) => LocalPlaylistRecord(
    id: id,
    name: name ?? this.name,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    trackPaths: trackPaths ?? this.trackPaths,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
    'trackPaths': trackPaths,
  };

  static LocalPlaylistRecord? tryFromJson(Map<String, Object?> json) {
    final rawPaths = json['trackPaths'];
    if (rawPaths != null && rawPaths is! List) return null;
    final id = json['id'];
    final name = json['name'];
    if (id != null && id is! String) return null;
    if (name != null && name is! String) return null;
    return LocalPlaylistRecord(
      id: '${id ?? ''}',
      name: '${name ?? ''}',
      createdAt: '${json['createdAt'] ?? ''}',
      updatedAt: '${json['updatedAt'] ?? ''}',
      trackPaths: [
        for (final x in (rawPaths as List?) ?? const [])
          if (x is String) x,
      ],
    );
  }

  static LocalPlaylistRecord fromJson(Map<String, Object?> json) {
    final rawPaths = json['trackPaths'];
    return LocalPlaylistRecord(
      id: '${json['id'] ?? ''}',
      name: '${json['name'] ?? ''}',
      createdAt: '${json['createdAt'] ?? ''}',
      updatedAt: '${json['updatedAt'] ?? ''}',
      trackPaths: [
        if (rawPaths is List)
          for (final x in rawPaths) '$x',
      ],
    );
  }
}
