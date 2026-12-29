// Shared streaming and timed lyrics models. All times are in milliseconds.

import 'dart:convert';

import 'lyric_formats.dart';

typedef Json = Map<String, dynamic>;

String _s(Object? v) => v == null ? '' : '$v';
int _i(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
double _d(Object? v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

List<T> _list<T>(Object? v, T Function(Json) f) => v is List
    ? [
        for (final e in v)
          if (e is Map) f(e.cast<String, dynamic>()),
      ]
    : <T>[];

/// Audio handed to the player.
class AudioStream {
  const AudioStream({
    required this.url,
    required this.type,
    this.quality = '',
    this.bitRate = 0,
    this.size = 0,
    this.peak = 0,
    this.gain = 0,
    this.albumPeak = 0,
    this.albumGain = 0,
    this.headers = const {},
    this.expiresAt = 0,
  });

  /// http(s):// or file://.
  final String url;

  /// mp3, flac, ogg, wav, m4a, aac…
  final String type;
  final String quality;
  final int bitRate, size;

  /// ReplayGain: track / album gain (dB) and peak (linear, 1 = 0 dBFS). 0 means none.
  /// ReplayGain tags in the file take precedence; these are for streams whose tags
  /// were lost, e.g. when the server transcodes.
  final double peak, gain, albumPeak, albumGain;
  final Map<String, String> headers;

  /// Optional expiry timestamp in Unix epoch milliseconds (0 = no expiry).
  final int expiresAt;

  /// Returns true when the stream URL has expired or is within [safetyMarginMs] of expiry.
  bool isExpiredAt(int nowMs, {int safetyMarginMs = 15000}) =>
      expiresAt > 0 && nowMs + safetyMarginMs >= expiresAt;

  factory AudioStream.fromJson(Json j) {
    var exp = _i(j['expiresAt']);
    // Support seconds-based epoch or relative expiresIn seconds from v3.2 plugins.
    if (exp > 0 && exp < 100000000000) {
      exp *= 1000;
    } else if (exp == 0) {
      final relSec = _i(j['expiresIn']);
      if (relSec > 0) {
        exp = DateTime.now().millisecondsSinceEpoch + relSec * 1000;
      }
    }
    return AudioStream(
      url: _s(j['url']),
      type: _s(j['type']),
      quality: _s(j['quality']),
      bitRate: _i(j['bitRate']),
      size: _i(j['size']),
      peak: _d(j['peak']),
      gain: _d(j['gain']),
      albumPeak: _d(j['albumPeak']),
      albumGain: _d(j['albumGain']),
      headers: j['headers'] is Map
          ? {
              for (final e in (j['headers'] as Map).entries)
                '${e.key}': '${e.value}',
            }
          : const {},
      expiresAt: exp,
    );
  }
}

/// Lyrics: either LRC text or line-by-line (optionally per-word) [lines]; lines take precedence when present.
class Lyrics {
  const Lyrics({this.lrc = '', this.translation = '', this.lines = const []});
  final String lrc, translation;
  final List<LyricLine> lines;

  bool get isEmpty => lrc.isEmpty && lines.isEmpty;

  factory Lyrics.fromJson(Json j) {
    var lines = _list(j['lines'], LyricLine.fromJson);
    if (lines.length > maxLyricLines ||
        lines.any((l) => l.words.length > maxLyricWords)) {
      lines = const [];
    }
    if (lines.isEmpty) {
      final yrc = _s(j['yrc']);
      final qrc = _s(j['qrc']);
      final ttml = _s(j['ttml']);
      if (yrc.isNotEmpty) {
        lines = parseYrc(yrc);
      } else if (qrc.isNotEmpty) {
        lines = parseQrc(qrc);
      } else if (ttml.isNotEmpty) {
        lines = parseTtml(ttml);
      }
    }
    final rawLrc = _s(j['lrc']);
    final rawTranslation = _s(j['translation']);
    return Lyrics(
      lrc: utf8.encode(rawLrc).length <= maxLyricBytes ? rawLrc : '',
      translation: utf8.encode(rawTranslation).length <= maxLyricBytes
          ? rawTranslation
          : '',
      lines: lines,
    );
  }
}

class LyricLine {
  const LyricLine({
    required this.start,
    this.end = 0,
    this.text = '',
    this.translation = '',
    this.words = const [],
  });
  final int start, end;
  final String text, translation;
  final List<LyricWord> words;

  factory LyricLine.fromJson(Json j) {
    final words = _list(j['words'], LyricWord.fromJson);
    final text = _s(j['text']);
    return LyricLine(
      start: _i(j['start']),
      end: _i(j['end']),
      text: text.isEmpty ? words.map((w) => w.text).join() : text,
      translation: _s(j['translation']),
      words: words,
    );
  }
}

class LyricWord {
  const LyricWord({required this.start, required this.end, required this.text});
  final int start, end;
  final String text;

  factory LyricWord.fromJson(Json j) =>
      LyricWord(start: _i(j['start']), end: _i(j['end']), text: _s(j['text']));
}
