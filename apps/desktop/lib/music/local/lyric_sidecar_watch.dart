import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Watch only the playing song's directory. Some file providers cannot be
/// watched, so explicit library scans must also refresh the sidecar cache.
class LyricSidecarWatch {
  String? _song;
  StreamSubscription<FileSystemEvent>? _events;
  Timer? _settle;

  void follow(String? path, void Function() refresh) {
    if (_song == path) return;
    stop();
    if (path == null) return;
    _song = path;
    final stem = p.basenameWithoutExtension(path);
    bool matches(String file) {
      final name = p.basename(file);
      if (!name.startsWith(stem)) return false;
      final suffix = name.substring(stem.length).toLowerCase();
      return suffix == '.lrc' || suffix == '.trans.lrc';
    }

    try {
      _events = File(path).parent.watch().listen(
        (event) {
          if (_song != path || event.isDirectory) return;
          final destination = event is FileSystemMoveEvent
              ? event.destination
              : null;
          if (!matches(event.path) &&
              (destination == null || !matches(destination))) {
            return;
          }
          _settle?.cancel();
          _settle = Timer(const Duration(milliseconds: 300), () {
            if (_song == path) refresh();
          });
        },
        onError: (Object _) {
          if (_song == path) stop();
        },
        cancelOnError: true,
      );
    } on FileSystemException {
      stop();
    } on UnsupportedError {
      stop();
    }
  }

  void stop() {
    _song = null;
    _settle?.cancel();
    _events?.cancel().ignore();
    _events = null;
  }
}
