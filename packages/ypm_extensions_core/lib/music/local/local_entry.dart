import 'package:path/path.dart' as p;

/// Extensions the local source can play → Stream.type.
const audioTypes = {
  '.mp3': 'mp3',
  '.flac': 'flac',
  '.m4a': 'm4a',
  '.mp4': 'm4a',
  '.aac': 'aac',
  '.ogg': 'ogg',
  '.opus': 'opus',
  '.wav': 'wav',
  '.aif': 'aiff',
  '.aiff': 'aiff',
  '.aifc': 'aiff',
  '.ape': 'ape',
};

final _whitespace = RegExp(r'\s+');

/// Folding for search and grouping: lowercase, trim, collapse whitespace.
String fold(String s) => s.toLowerCase().trim().replaceAll(_whitespace, ' ');

/// A song in the scan results. Only primitive types, so it can cross isolates.
class LocalEntry {
  LocalEntry({
    required this.path,
    required this.title,
    required this.artists,
    required this.album,
    required this.albumArtist,
    required this.year,
    required this.disc,
    required this.number,
    required this.durationMs,
    required this.cover,
    required this.modified,
    this.size = 0,
    String? tagAlbumArtist,
  }) : tagAlbumArtist = tagAlbumArtist ?? albumArtist;

  final String path, title, album, cover;

  /// Raw album artist from the file's tags (empty when absent). Kept separate from
  /// [albumArtist] so [fillAlbumArtists] can recompute fallbacks after incremental scans.
  final String tagAlbumArtist;

  /// Filled in by [fillAlbumArtists] after the scan when the tags don't have it.
  String albumArtist;
  final List<String> artists;
  final int year, disc, number, durationMs, size;
  final DateTime modified;
}

final _discFolder = RegExp(r'^(?:cd|disc|disk)\s*(\d+)$', caseSensitive: false);

({String folder, int? disc}) albumLocation(String dir) {
  final number = _discFolder.firstMatch(p.basename(dir))?.group(1);
  return number == null
      ? (folder: dir, disc: null)
      : (folder: p.dirname(dir), disc: int.tryParse(number));
}

LocalEntry cloneEntry(LocalEntry e, {String? path, String? cover}) =>
    LocalEntry(
      path: path ?? e.path,
      title: e.title,
      artists: List.of(e.artists),
      album: e.album,
      albumArtist: e.tagAlbumArtist,
      tagAlbumArtist: e.tagAlbumArtist,
      year: e.year,
      disc: e.disc,
      number: e.number,
      durationMs: e.durationMs,
      cover: cover ?? e.cover,
      modified: e.modified,
      size: e.size,
    );

/// The folder an album lives in. Per-disc subfolders like CD1 or Disc 2 count as the parent,
/// so multi-disc albums aren't split.
String albumDir(String path) => albumLocation(p.dirname(path)).folder;

/// Fill missing album artists from an unambiguous tag in the same folder and album.
/// Otherwise, use the most frequent track artist among the untagged tracks so compilations stay together.
void fillAlbumArtists(List<LocalEntry> entries) {
  final groups = <(String, String), List<LocalEntry>>{};
  for (final e in entries) {
    e.albumArtist = e.tagAlbumArtist;
    if (e.album.isEmpty) continue;
    (groups[(albumDir(e.path), fold(e.album))] ??= []).add(e);
  }
  for (final g in groups.values) {
    final tagged = <String, String>{};
    final untagged = <LocalEntry>[];
    final counts = <String, int>{};
    for (final e in g) {
      if (e.albumArtist.isNotEmpty) {
        tagged.putIfAbsent(fold(e.albumArtist), () => e.albumArtist);
      } else {
        untagged.add(e);
        if (e.artists.isNotEmpty) {
          counts[e.artists.first] = (counts[e.artists.first] ?? 0) + 1;
        }
      }
    }
    final artist = tagged.length == 1
        ? tagged.values.single
        : counts.isEmpty
        ? ''
        : counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
    for (final e in untagged) {
      e.albumArtist = artist;
    }
  }
}

/// Take one metadata snapshot per cached path, even for nested roots.
/// Each worker receives a private copy through its isolate's send port.
Map<String, Map<String, LocalEntry>> folderCachesFor(
  Set<String> folders,
  Iterable<LocalEntry> entries,
) {
  final caches = <String, Map<String, LocalEntry>>{
    for (final folder in folders) folder: {},
  };
  for (final entry in entries) {
    final path = p.normalize(entry.path);
    LocalEntry? snapshot;
    for (final folder in folders) {
      if (path == folder || p.isWithin(folder, path)) {
        caches[folder]![path] = snapshot ??= cloneEntry(entry, path: path);
      }
    }
  }
  return caches;
}

final _trackPrefix = RegExp(r'^\d{1,3}[\s.\-_]+');
final _artistSeparator = RegExp(r'[;、\x00]|(?<=\s)/(?=\s)');

/// Guesses from the file name when there are no tags: "01. Artist - Title" → (artist, title).
(String, String) artistAndTitle(String name) {
  final n = name.replaceFirst(_trackPrefix, '');
  final i = n.indexOf(' - ');
  if (i <= 0) return ('', n.trim());
  return (n.substring(0, i).trim(), n.substring(i + 3).trim());
}

/// Splits multiple artists. A slash only separates names when surrounded by whitespace.
List<String> splitArtists(String s) => s.isEmpty
    ? <String>[]
    : [
        for (final part in s.split(_artistSeparator))
          if (part.trim().isNotEmpty) part.trim(),
      ];

/// 64-bit FNV-1a, used to give cache files stable names.
String fnv1a(String s) {
  var h = 0xcbf29ce484222325;
  for (final c in s.codeUnits) {
    h ^= c;
    h *= 0x100000001b3; // wraps at 64 bits
  }
  // Dart ints are signed; output high and low 32 bits separately to avoid a minus sign.
  String hex(int v) => v.toRadixString(16).padLeft(8, '0');
  return hex((h >>> 32) & 0xFFFFFFFF) + hex(h & 0xFFFFFFFF);
}
