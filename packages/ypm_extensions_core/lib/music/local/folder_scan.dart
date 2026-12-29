import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import 'local_entry.dart';

/// Worker → main isolate: the finished folder.
class FolderScan {
  const FolderScan(this.entries, this.parsedCount);
  final List<LocalEntry> entries;
  final int parsedCount;
}

/// Scans one folder in its own isolate. Returns null when it fails or makes no progress for [stall];
/// the isolate is killed then, since a call blocked on IO can't be interrupted any other way.
Future<FolderScan?> scanFolder<T>(
  void Function(T) worker,
  T Function(SendPort) message,
  Duration stall,
  Stream<void> cancel,
  void Function() onFile,
) async {
  final port = ReceivePort();
  final result = Completer<FolderScan?>();
  Isolate? iso;
  Timer? watchdog;
  late final StreamSubscription<void> cancellation;
  void finish(FolderScan? r) {
    if (result.isCompleted) return;
    watchdog?.cancel();
    unawaited(cancellation.cancel());
    port.close();
    iso?.kill(priority: Isolate.immediate);
    result.complete(r);
  }

  // Progress can arrive thousands of times per second. Keep one timer and
  // check the elapsed time since the last message when it actually fires.
  final idle = Stopwatch()..start();
  void checkProgress() {
    final remaining = stall - idle.elapsed;
    if (remaining <= Duration.zero) {
      finish(null);
    } else {
      watchdog = Timer(remaining, checkProgress);
    }
  }

  // Unsubscribe at completion so the source does not retain previous scans.
  cancellation = cancel.listen(null, onDone: () => finish(null));
  watchdog = Timer(stall, checkProgress);
  port.listen((msg) {
    switch (msg) {
      case final FolderScan done:
        finish(done);
      case 1:
        onFile();
        idle.reset();
      case 0:
        idle.reset();
      default:
        finish(null); // uncaught error (a [message, stack] list) or exit without a result (null)
    }
  });
  try {
    iso = await Isolate.spawn(
      worker,
      message(port.sendPort),
      onError: port.sendPort,
      onExit: port.sendPort,
    );
    if (result.isCompleted) iso.kill(priority: Isolate.immediate);
  } catch (_) {
    finish(null);
  }
  return result.future;
}

/// Images in a folder treated as the album cover (case-insensitive).
const _coverNames = ['cover', 'folder', 'front', 'album', 'albumart'];
const _coverExts = ['.jpg', '.jpeg', '.png', '.webp'];

bool _coverName(String path, String ext) =>
    _coverExts.contains(ext) &&
    _coverNames.contains(p.basenameWithoutExtension(path).toLowerCase());

/// Find audio and covers in a single directory listing. Avoid following
/// directory links and retain support for file links used as album covers.
void collectAudioFiles(
  Directory root,
  List<File> files,
  Map<String, String> covers,
  void Function() onDir, {
  bool skipInbox = false,
}) {
  void visit(Directory dir, {bool isRoot = false}) {
    final List<FileSystemEntity> items;
    try {
      items = dir.listSync(followLinks: false);
    } on FileSystemException {
      if (isRoot) rethrow;
      return;
    }
    onDir();
    var cover = '';
    for (final item in items) {
      if (item is Directory) {
        final name = p.basename(item.path);
        // The iOS importer stages files under Documents/Inbox.
        if (name.startsWith('.') || (isRoot && skipInbox && name == 'Inbox')) {
          continue;
        }
        visit(item);
        continue;
      }
      final path = item.path;
      final ext = p.extension(path).toLowerCase();
      if (item is File && audioTypes.containsKey(ext)) {
        if (!p.basename(path).startsWith('._')) files.add(item);
      } else if (cover.isEmpty &&
          _coverName(path, ext) &&
          (item is File || File(path).existsSync())) {
        cover = path;
      }
    }
    covers[dir.path] = cover;
  }

  visit(Directory(p.normalize(root.absolute.path)), isRoot: true);
}

/// Used for unlisted MediaStore directories and parents of multi-disc roots.
String findFolderCover(String dir) {
  try {
    for (final f in Directory(dir).listSync().whereType<File>()) {
      if (_coverName(f.path, p.extension(f.path).toLowerCase())) return f.path;
    }
  } on FileSystemException {
    // No permission or similar: treat as no cover.
  }
  return '';
}
