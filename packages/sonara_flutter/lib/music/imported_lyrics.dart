import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:ypm_extensions_core/music/lyric_formats.dart';
import 'package:ypm_extensions_core/music/playback_models.dart';

import 'lrc.dart';

/// Explicit choices belong to the profile, separate from the source cache,
/// the audio files and any existing sidecars.
class ImportedLyrics {
  ImportedLyrics(String support, {this.documents})
    : _directory = Directory(p.join(support, 'imported-lyrics'));

  static const maxBytes = 2 * 1024 * 1024;
  final Directory _directory;
  final String? documents;
  (String, String)? _lastTrack;
  late String _lastKey;
  String? _checkedKey;
  bool _exists = false;
  int _revision = 0;

  String keyFor(String source, String id) {
    final track = (source, id);
    if (_lastTrack != track) {
      // The iOS container UUID can change when an update is installed.
      final root = documents;
      final relative =
          source == 'local' && root != null && p.isWithin(root, id);
      final identity = jsonEncode([
        source,
        relative,
        relative ? p.relative(id, from: root) : id,
      ]);
      _lastKey = sha256.convert(utf8.encode(identity)).toString();
      _lastTrack = track;
    }
    return _lastKey;
  }

  static final _digest = RegExp(r'^[0-9a-f]{64}$');

  File _file(String key) {
    if (!_digest.hasMatch(key)) throw ArgumentError.value(key, 'key');
    return File(p.join(_directory.path, '$key.lrc'));
  }

  // The player queries this on every snapshot. Only stat a new track once.
  bool contains(String key) {
    if (_checkedKey != key) {
      _checkedKey = key;
      _exists = _file(key).existsSync();
    }
    return _exists;
  }

  Future<Lyrics?> read(String key) async {
    final file = _file(key);
    try {
      if (await file.length() > maxBytes) return null;
      return decode(await file.readAsBytes());
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<Lyrics> save(
    String key,
    List<int> bytes, {
    required bool Function() stillCurrent,
  }) async {
    final lyrics = decode(bytes);
    final revision = ++_revision;
    await _directory.create(recursive: true);
    final staging = await _directory.createTemp('.import-');
    try {
      final next = File(p.join(staging.path, 'lyrics.lrc'));
      await next.writeAsString(lyrics.lrc, flush: true);
      // Do not yield between checking the selection and committing the file.
      if (revision != _revision || !stillCurrent()) {
        throw StateError('Song or lyric selection changed');
      }
      next.renameSync(_file(key).path);
      _checkedKey = null;
      return lyrics;
    } finally {
      try {
        staging.deleteSync(recursive: true);
      } on FileSystemException {
        // A temporary file cleanup failure must not mask a successful import.
      }
    }
  }

  void remove(String key) {
    _revision++;
    final file = _file(key);
    if (file.existsSync()) file.deleteSync();
    _checkedKey = null;
  }

  static Lyrics decode(List<int> bytes) {
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException('Invalid LRC size');
    }
    final text = _text(bytes).replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (text.contains('\u0000') || utf8.encode(text).length > maxBytes) {
      throw const FormatException('Invalid LRC text');
    }
    // Bound repeated timestamps before parsing. Each expands into another
    // copy of the line and its word timings.
    var cues = 0;
    var expanded = 0;
    for (final row in LineSplitter.split(text)) {
      if (row.length > 8192) throw const FormatException('LRC line too long');
      final stamps = _time.allMatches(row).length;
      cues += stamps;
      expanded += stamps * row.length;
      if (cues > maxLyricLines ||
          expanded > maxBytes ||
          '<'.allMatches(row).length > maxLyricWords) {
        throw const FormatException('Too many LRC cues');
      }
    }
    final lines = lyricLines(Lyrics(lrc: text));
    if (!lines.any((line) => line.text.isNotEmpty)) {
      throw const FormatException('No timed lyrics');
    }
    return Lyrics(lrc: text, lines: lines);
  }

  static final _time = RegExp(r'\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\]');

  static String _text(List<int> bytes) {
    if (bytes.length >= 2 &&
        ((bytes[0] == 0xff && bytes[1] == 0xfe) ||
            (bytes[0] == 0xfe && bytes[1] == 0xff))) {
      if (bytes.length.isOdd) throw const FormatException('Truncated UTF-16');
      final order = bytes[0] == 0xff ? Endian.little : Endian.big;
      final data = ByteData.sublistView(Uint8List.fromList(bytes));
      return String.fromCharCodes([
        for (var i = 2; i < bytes.length; i += 2) data.getUint16(i, order),
      ]);
    }
    return utf8.decode(bytes);
  }
}
