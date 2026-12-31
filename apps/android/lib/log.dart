// Local log: debugPrint, Flutter framework errors and unhandled async errors all go to
// <data dir>/logs/app.log, so users can send this file when reporting issues.
//
// Written locally only, never uploaded. At each launch, over 1 MB rotates to app.1.log (only one old copy kept),
// and at most 5 MB is written per run so a repeating error can't fill the disk.
// Mask known credentials before writing. Review third-party messages before sharing.

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'system.dart';
import 'version.dart';

class AppLog {
  AppLog._();

  static const rotateBytes = 1 << 20;
  static const sessionBytes = 5 << 20;
  static const _exportBytes = 256 << 10;

  static RandomAccessFile? _file;
  static String? _path;
  static int _written = 0;
  static bool _capped = false;
  static DebugPrintCallback? _origPrint;
  static FlutterExceptionHandler? _origFlutterError;
  static ErrorCallback? _origPlatformError;

  /// Current log file; null when not initialized (or it couldn't be opened).
  static String? get path => _path;

  /// Folder holding the logs; null when not initialized.
  static String? get dir => _path == null ? null : p.dirname(_path!);

  /// Opens the log folder in the system file manager. Returns false when there are no logs.
  static bool openFolder() {
    final d = dir;
    if (d == null) return false;
    openExternal(d);
    return true;
  }

  static const _quotedValue = r'''(?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')''';
  static final _secretLine = RegExp(
    // A structured header ends at its closing quote. A raw header can
    // contain several credentials, so mask through the end of the line.
    r'''\b((?:set-)?cookie|(?:proxy-)?authorization)(?:(["'][ \t]*[:=][ \t]*)'''
    '$_quotedValue|'
    r'''(["']?[ \t]*[:=][ \t]*)[^\r\n]*)''',
    caseSensitive: false,
  );
  static const _key =
      r'\b(?:[\w-]{0,64}(?:token|password|passwd|secret|api[_-]?key)'
      r'|session[_-]?id|username|account|music_[ua]|__csrf|csrf|sid)';
  static final _secretParam = RegExp(
    '($_key)'
    r'(\s*[:=]\s*)(?:bearer[ \t]+)?'
    '(?:$_quotedValue|'
    r'[^&\s,;}]+)',
    caseSensitive: false,
  );
  static final _secretJson = RegExp(
    '''(["']$_key["']'''
    r'\s*:\s*)(?:bearer[ \t]+)?'
    '(?:$_quotedValue|'
    r'[^,\s}]+)',
    caseSensitive: false,
  );
  static final _rawToken = RegExp(
    r'''\bbearer[ \t]+[^&\s"',;}\]]+|\beyJ[\w-]+\.[\w-]+\.[\w-]+''',
    caseSensitive: false,
  );

  /// Headers, URL parameters, form fields and structured plugin messages.
  static String redact(String s) => s
      .replaceAllMapped(
        _secretLine,
        (m) => m[2] == null ? '${m[1]}${m[3]}***' : '${m[1]}${m[2]}"***"',
      )
      .replaceAllMapped(_secretParam, (m) => '${m[1]}${m[2]}***')
      .replaceAllMapped(_secretJson, (m) => '${m[1]}"***"')
      .replaceAll(_rawToken, '***');

  static final _privateData = RegExp(
    r'(?:file|content)://[^\r\n]*|/(?:private/var|var|Users|data|storage|sdcard|mnt|tmp)/[^\r\n]*'
    r'|https?://\S+|\b[\w.+-]+@[\w.-]+\b',
    caseSensitive: false,
  );

  static String exportFilename() {
    final stamp = DateTime.now().toUtc().toIso8601String().substring(0, 19);
    return 'Sonara-Logs-${stamp.replaceAll(RegExp('[T:]'), '-')}.txt';
  }

  /// Read and sanitize a bounded snapshot without pausing playback or closing
  /// the active log. Only the two files owned by this logger are eligible.
  static Future<String> exportText() async {
    final folder = dir;
    if (folder == null) throw StateError('Log unavailable');
    return Isolate.run(() => _snapshot(folder));
  }

  static String _snapshot(String folder) {
    final header =
        'Sonara $appVersion\n'
        'Platform: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}\n'
        'Exported: ${DateTime.now().toUtc().toIso8601String()}\n\n';
    const marker = '[Earlier entries omitted]\n';
    // Reserve room for the truncation marker and the iOS build number.
    var remaining = _exportBytes - utf8.encode(header).length - 96;
    final newestFirst = <String>[];
    var truncated = false;
    for (final name in ['app.log', 'app.1.log']) {
      final path = p.join(folder, name);
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.file) {
        continue;
      }
      final file = File(path).openSync();
      try {
        final length = file.lengthSync();
        if (length > _exportBytes) {
          truncated = true;
          file.setPositionSync(length - _exportBytes);
        }
        final bytes = file.readSync(_exportBytes);
        // Never export a partial line: its missing prefix might identify a secret.
        final start = truncated ? bytes.indexOf(10) + 1 : 0;
        if (truncated && start == 0) break;
        final lines = const LineSplitter().convert(
          utf8.decode(bytes.sublist(start), allowMalformed: true),
        );
        for (final line in lines.reversed) {
          final safe = line.length > 8192
              ? '[Long line omitted]'
              : redact(line).replaceAll(_privateData, '***');
          remaining -= utf8.encode(safe).length + 1;
          if (remaining < 0) {
            truncated = true;
            break;
          }
          newestFirst.add('$safe\n');
        }
      } finally {
        file.closeSync();
      }
      if (truncated) break;
    }
    return header + (truncated ? marker : '') + newestFirst.reversed.join();
  }

  static void start(String dir) {
    init(dir);
    captureErrors();
    write(
      'I',
      'Sonara $appVersion starting (${Platform.operatingSystem} ${Platform.operatingSystemVersion})',
    );
  }

  /// Opens [dir]/app.log. If it can't be opened, only prints without writing a file.
  static void init(String dir) {
    close();
    try {
      Directory(dir).createSync(recursive: true);
      final f = File(p.join(dir, 'app.log'));
      if (f.existsSync() && f.lengthSync() > rotateBytes) {
        f.renameSync(p.join(dir, 'app.1.log'));
      }
      _file = f.openSync(mode: FileMode.append);
      _path = f.path;
    } on FileSystemException catch (e) {
      debugPrint('log: $e');
    }
  }

  /// Takes over debugPrint, FlutterError.onError and PlatformDispatcher.onError.
  static void captureErrors() {
    if (_origPrint == null) {
      _origPrint = debugPrint;
      _origFlutterError = FlutterError.onError;
      _origPlatformError = PlatformDispatcher.instance.onError;
    }
    final orig = _origPrint!;
    debugPrint = (String? message, {int? wrapWidth}) {
      orig(message, wrapWidth: wrapWidth);
      if (message != null) write('I', message);
    };
    FlutterError.onError = (details) {
      write('E', '${details.exceptionAsString()}\n${details.stack ?? ''}');
      FlutterError.presentError(details);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      orig('Uncaught exception: $error\n$stack');
      write('E', '$error\n$stack');
      // Already logged; don't let the engine treat it as fatal
      return true;
    };
  }

  /// Writes one line. [level] is I / W / E.
  static void write(String level, String message) {
    final f = _file;
    if (f == null || _capped) return;
    final line =
        '${DateTime.now().toIso8601String()} $level ${redact(message)}\n';
    // Write synchronously so the last lines before a crash reach the disk
    try {
      final bytes = utf8.encode(line);
      if (_written + bytes.length > sessionBytes) {
        _capped = true;
        f.writeStringSync(
          '${DateTime.now().toIso8601String()} W Log limit reached for this run, nothing more will be recorded\n',
        );
        return;
      }
      f.writeFromSync(bytes);
      _written += bytes.length;
    } on FileSystemException {
      // Disk full or similar: stop writing
      _capped = true;
    }
  }

  /// Closes the file and restores the callbacks from before takeover (for tests).
  static void close() {
    try {
      _file?.closeSync();
    } on FileSystemException {
      // Ignore
    }
    _file = null;
    _path = null;
    _written = 0;
    _capped = false;
    if (_origPrint case final o?) {
      debugPrint = o;
      FlutterError.onError = _origFlutterError;
      PlatformDispatcher.instance.onError = _origPlatformError;
      _origPrint = null;
    }
  }
}
