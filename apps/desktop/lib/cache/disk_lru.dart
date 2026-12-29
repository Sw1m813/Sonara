import 'dart:io';

/// A logical entry may own multiple files. Only count bytes actually removed.
typedef DiskLruEntry = ({DateTime modified, Future<int> Function() evict});

/// Size measurement and eviction must see the same set of committed files.
Stream<File> cacheFiles(String? dir) async* {
  if (dir == null) return;
  final root = Directory(dir);
  try {
    if (!await root.exists()) return;
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is File && !entity.path.endsWith('.tmp')) yield entity;
    }
  } on FileSystemException {
    // The cache may be cleared or moved while this scan is in progress.
  }
}

Future<int> cacheFileBytes(String? dir) async {
  var total = 0;
  await for (final file in cacheFiles(dir)) {
    try {
      total += await file.length();
    } on FileSystemException {
      // Removed during the scan.
    }
  }
  return total;
}

/// Skip files that have been read or replaced since the LRU snapshot.
Future<int> evictUnchanged(
  File file,
  FileStat snapshot,
  bool Function() busy,
) async {
  try {
    final current = await file.stat();
    if (current.type != FileSystemEntityType.file ||
        current.modified != snapshot.modified ||
        current.size != snapshot.size ||
        busy()) {
      return 0;
    }
    await file.delete();
    return snapshot.size;
  } on FileSystemException {
    return 0;
  }
}

/// Image and API cache entries each consist of one file.
Future<List<DiskLruEntry>> singleFileEntries(
  String? dir, {
  required bool Function(String path) writing,
  required void Function() onEvicted,
}) async {
  final entries = <DiskLruEntry>[];
  await for (final file in cacheFiles(dir)) {
    final snapshot = await file.stat();
    if (snapshot.type != FileSystemEntityType.file) continue;
    entries.add((
      modified: snapshot.modified,
      evict: () async {
        final bytes = await evictUnchanged(
          file,
          snapshot,
          () => writing(file.path),
        );
        if (bytes > 0) onEvicted();
        return bytes;
      },
    ));
  }
  return entries;
}
