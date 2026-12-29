// Lyrics returned by an independent lyrics provider's `lookupLyrics` (plugin
// API 3.2). Converts `{format, text}` payloads (text, lrc, elrc, ttml, yrc,
// qrc) and the existing `{lrc, translation}` / `{lines}` shapes into [Lyrics].
//
// Anything malformed, oversized or unsupported is a miss (null): the caller
// then falls back to the song's own source.

import 'dart:convert';

import 'playback_models.dart';

/// Start time (ms) given to lines of untimed lyrics. It is larger than any
/// playback position, so such lines are never the active line.
const untimedLyricStart = 1 << 30;

const maxLyricBytes = 256 * 1024;
const maxLyricLines = 2048;
const maxLyricWords = 1024;
const _maxDepth = 64;

final _eol = RegExp(r'\r?\n');

/// Normalises a `lookupLyrics` result; null means no usable lyrics.
Lyrics? lyricsFromLookup(Object? v) {
  if (v is! Map) return null;
  final json = <String, dynamic>{
    for (final e in v.entries) '${e.key}': e.value,
  };
  final format = json['format'];
  final text = json['text'];
  Lyrics? out;
  if (format is String && text is String) {
    if (utf8.encode(text).length > maxLyricBytes) return null;
    switch (format.trim().toLowerCase()) {
      case 'lrc' || 'elrc':
        if (text.trim().isEmpty) return null;
        final tr = json['translation'];
        out = Lyrics(lrc: text, translation: tr is String ? tr : '');
      case 'text':
        out = _linesOf(_untimed(text));
      case 'ttml':
        out = _linesOf(parseTtml(text));
      case 'yrc':
        out = _linesOf(parseYrc(text));
      case 'qrc':
        out = _linesOf(parseQrc(text));
      default:
        return null;
    }
  } else if (json['lrc'] is String || json['lines'] is List) {
    if (utf8.encode(jsonEncode(json)).length > maxLyricBytes) return null;
    try {
      out = Lyrics.fromJson(json);
    } catch (_) {
      return null;
    }
    if (out.lines.length > maxLyricLines ||
        out.lines.any((l) => l.words.length > maxLyricWords)) {
      return null;
    }
  }
  return out == null || out.isEmpty ? null : out;
}

Lyrics? _linesOf(List<LyricLine> lines) {
  if (lines.isEmpty || lines.length > maxLyricLines) return null;
  if (lines.any((l) => l.words.length > maxLyricWords)) return null;
  return Lyrics(lines: lines);
}

List<LyricLine> _untimed(String text) {
  final out = <LyricLine>[];
  for (final row in text.split(_eol)) {
    final t = row.trim();
    if (t.isEmpty) continue;
    out.add(LyricLine(start: untimedLyricStart + out.length, text: t));
  }
  return out;
}

List<LyricLine> _sorted(List<LyricLine> l) {
  final idx = {for (var i = 0; i < l.length; i++) l[i]: i};
  l.sort((a, b) {
    final c = a.start.compareTo(b.start);
    return c != 0 ? c : idx[a]!.compareTo(idx[b]!);
  });
  return l;
}

// ── YRC: `[lineStart,lineDuration](wordStart,wordDuration,0)text…` ──

final _lineHead = RegExp(r'^\[(\d+),(\d+)\](.*)$');
final _yrcStamp = RegExp(r'\((\d+),(\d+),-?\d+\)');
final _qrcStamp = RegExp(r'\((\d+),(\d+)\)');

/// Parses YRC: word timings come before their text, in absolute milliseconds.
List<LyricLine> parseYrc(String src) {
  if (utf8.encode(src).length > maxLyricBytes) return const [];
  final out = <LyricLine>[];
  for (final raw in src.split(_eol)) {
    final h = _lineHead.firstMatch(raw.trim());
    if (h == null) continue;
    if (out.length >= maxLyricLines) return const [];
    final start = int.tryParse(h[1]!), dur = int.tryParse(h[2]!);
    if (start == null || dur == null) continue;
    final body = h[3]!;
    final stamps = _yrcStamp.allMatches(body).toList();
    if (stamps.length > maxLyricWords) return const [];
    final words = <LyricWord>[];
    for (var i = 0; i < stamps.length; i++) {
      final end = i + 1 < stamps.length ? stamps[i + 1].start : body.length;
      final text = body.substring(stamps[i].end, end);
      final ws = int.tryParse(stamps[i][1]!), wd = int.tryParse(stamps[i][2]!);
      if (text.isEmpty || ws == null || wd == null) continue;
      words.add(LyricWord(start: ws, end: ws + wd, text: text));
    }
    final text = stamps.isEmpty
        ? body.trim()
        : words.map((w) => w.text).join().trim();
    out.add(
      LyricLine(start: start, end: start + dur, text: text, words: words),
    );
  }
  return _sorted(out);
}

/// Parses QRC: word timings come after their text, in absolute milliseconds.
/// The XML wrapper some servers add is not supported.
List<LyricLine> parseQrc(String src) {
  if (utf8.encode(src).length > maxLyricBytes) return const [];
  final out = <LyricLine>[];
  for (final raw in src.split(_eol)) {
    final h = _lineHead.firstMatch(raw.trim());
    if (h == null) continue;
    if (out.length >= maxLyricLines) return const [];
    final start = int.tryParse(h[1]!), dur = int.tryParse(h[2]!);
    if (start == null || dur == null) continue;
    final body = h[3]!;
    final words = <LyricWord>[];
    var pos = 0;
    for (final m in _qrcStamp.allMatches(body)) {
      if (words.length >= maxLyricWords) return const [];
      final text = body.substring(pos, m.start);
      pos = m.end;
      final ws = int.tryParse(m[1]!), wd = int.tryParse(m[2]!);
      if (text.isEmpty || ws == null || wd == null) continue;
      words.add(LyricWord(start: ws, end: ws + wd, text: text));
    }
    final text = words.isEmpty
        ? body.trim()
        : (words.map((w) => w.text).join() + body.substring(pos)).trim();
    out.add(
      LyricLine(start: start, end: start + dur, text: text, words: words),
    );
  }
  return _sorted(out);
}

// ── TTML ──

class _El {
  _El(this.name, this.attrs);
  final String name;
  final Map<String, String> attrs;
  final List<Object> kids = [];
}

final _xmlToken = RegExp(
  r'<!--[\s\S]*?-->|<\?[\s\S]*?\?>|<!\[CDATA\[([\s\S]*?)\]\]>'
  r'|<(/?)([A-Za-z_][\w:.\-]*)((?:\s+[^\s=>/]+\s*=\s*(?:"[^"]*"|'
  "'[^']*'"
  r'))*)\s*(/?)>',
);
final _xmlAttr = RegExp('([^\\s=]+)\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\')');

String _local(String n) => n.contains(':') ? n.split(':').last : n;

String _unescape(String s) => s.replaceAllMapped(
  RegExp(r'&(#x[0-9a-fA-F]+|#\d+|amp|lt|gt|quot|apos);'),
  (m) {
    final e = m[1]!;
    switch (e) {
      case 'amp':
        return '&';
      case 'lt':
        return '<';
      case 'gt':
        return '>';
      case 'quot':
        return '"';
      case 'apos':
        return "'";
    }
    final code = e.startsWith('#x')
        ? int.tryParse(e.substring(2), radix: 16)
        : int.tryParse(e.substring(1));
    return code == null || code <= 0 || code > 0x10FFFF
        ? m[0]!
        : String.fromCharCode(code);
  },
);

_El? _parseXml(String s) {
  // Entity and doctype declarations are not supported.
  if (RegExp(r'<!(DOCTYPE|ENTITY)', caseSensitive: false).hasMatch(s)) {
    return null;
  }
  final root = _El('#root', {});
  final stack = <_El>[root];
  var pos = 0;
  for (final m in _xmlToken.allMatches(s)) {
    if (m.start > pos) {
      stack.last.kids.add(_unescape(s.substring(pos, m.start)));
    }
    pos = m.end;
    final cdata = m[1];
    if (cdata != null) {
      stack.last.kids.add(cdata);
      continue;
    }
    final name = m[3];
    if (name == null) continue; // comment or processing instruction
    if (m[2] == '/') {
      final n = _local(name);
      final at = stack.lastIndexWhere((e) => e.name == n);
      if (at > 0) stack.removeRange(at, stack.length);
      continue;
    }
    final attrs = <String, String>{
      for (final a in _xmlAttr.allMatches(m[4] ?? ''))
        _local(a[1]!): _unescape(a[2] ?? a[3] ?? ''),
    };
    final el = _El(_local(name), attrs);
    stack.last.kids.add(el);
    if (m[5] != '/') {
      if (stack.length > _maxDepth) return null;
      stack.add(el);
    }
  }
  if (pos < s.length) stack.last.kids.add(_unescape(s.substring(pos)));
  return root;
}

final _clock = RegExp(r'^(?:(\d+):)?(\d+):(\d+(?:\.\d+)?)$');
final _offsetTime = RegExp(r'^(\d+(?:\.\d+)?)(ms|h|m|s)$');
final _plainTime = RegExp(r'^\d+(?:\.\d+)?$');

/// Returns the time in ms and whether it is an offset relative to the parent.
/// Clock times (`01:02.5`) are media time. Frame and tick clocks are not
/// supported.
(int, bool)? _ttTime(String? raw) {
  final s = raw?.trim();
  if (s == null || s.isEmpty) return null;
  final c = _clock.firstMatch(s);
  if (c != null) {
    final h = int.tryParse(c[1] ?? '0') ?? 0;
    final mi = int.tryParse(c[2]!) ?? 0;
    final sec = double.tryParse(c[3]!) ?? 0;
    return ((((h * 60 + mi) * 60 + sec) * 1000).round(), false);
  }
  final o = _offsetTime.firstMatch(s);
  if (o != null) {
    final n = double.parse(o[1]!);
    final ms = switch (o[2]!) {
      'h' => n * 3600000,
      'm' => n * 60000,
      's' => n * 1000,
      _ => n,
    };
    return (ms.round(), true);
  }
  if (_plainTime.hasMatch(s)) return ((double.parse(s) * 1000).round(), false);
  return null;
}

String _textOf(_El e) {
  final b = StringBuffer();
  for (final k in e.kids) {
    if (k is String) {
      b.write(k);
    } else if (k is _El) {
      b.write(k.name == 'br' ? ' ' : _textOf(k));
    }
  }
  return b.toString();
}

int _abs(_El e, String attr, int base) {
  final t = _ttTime(e.attrs[attr]);
  if (t == null) return -1;
  return t.$2 ? base + t.$1 : t.$1;
}

/// Parses TTML paragraphs (`p`) and timed spans. Clock times are media time;
/// offset times (`1.5s`, `120ms`) are relative to the parent. Spans with the
/// `x-translation` role become the line's translation and `x-roman` spans are
/// ignored. TTML styling, frame/tick clocks and XML entities are unsupported.
List<LyricLine> parseTtml(String src) {
  if (utf8.encode(src).length > maxLyricBytes) return const [];
  final root = _parseXml(src);
  if (root == null) return const [];
  final out = <LyricLine>[];

  void walk(_El e, int base) {
    final b = _abs(e, 'begin', base);
    final here = b >= 0 ? b : base;
    if (e.name == 'p') {
      final line = _paragraph(e, here, base, b >= 0);
      if (line != null) out.add(line);
      return;
    }
    for (final k in e.kids) {
      if (k is _El) walk(k, here);
    }
  }

  for (final k in root.kids) {
    if (k is _El) walk(k, 0);
  }
  if (out.length > maxLyricLines ||
      out.any((l) => l.words.length > maxLyricWords)) {
    return const [];
  }
  return _sorted(out);
}

LyricLine? _paragraph(_El p, int base, int parentBase, bool timed) {
  final words = <LyricWord>[];
  final loose = StringBuffer();
  var translation = '';

  void collect(_El e, int parentBase) {
    for (final k in e.kids) {
      if (k is String) {
        if (words.isNotEmpty && k.trim().isEmpty) {
          final w = words.removeLast();
          words.add(LyricWord(start: w.start, end: w.end, text: w.text + k));
        } else {
          loose.write(k);
        }
      } else if (k is _El) {
        if (k.name == 'br') {
          loose.write(' ');
          continue;
        }
        final role = (k.attrs['role'] ?? '').toLowerCase();
        if (role.contains('translation')) {
          translation = _textOf(k).trim();
          continue;
        }
        if (role.contains('roman')) continue;
        final b = _abs(k, 'begin', parentBase);
        if (b >= 0) {
          var end = _abs(k, 'end', parentBase);
          if (end < 0) {
            final d = _ttTime(k.attrs['dur']);
            end = d == null ? b : b + d.$1;
          }
          final t = _textOf(k);
          if (t.isNotEmpty) words.add(LyricWord(start: b, end: end, text: t));
        } else {
          collect(k, parentBase);
        }
      }
    }
  }

  collect(p, base);
  final start = timed ? base : (words.isNotEmpty ? words.first.start : -1);
  if (start < 0) return null;
  var end = _abs(p, 'end', parentBase);
  if (end < 0) end = words.isNotEmpty ? words.last.end : 0;
  final raw = words.isNotEmpty ? words.map((w) => w.text).join() : '$loose';
  return LyricLine(
    start: start,
    end: end,
    text: raw.replaceAll(RegExp(r'\s+'), ' ').trim(),
    translation: translation,
    words: words,
  );
}
