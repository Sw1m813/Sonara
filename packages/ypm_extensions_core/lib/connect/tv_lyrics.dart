import 'dart:convert';

import '../music/playback_models.dart';

String tvLyrics(
  List<LyricLine> lines, {
  String lrc = '',
  String translation = '',
}) {
  if (lines.isEmpty && translation.isEmpty) return lrc;
  final data = jsonEncode({
    if (translation.isNotEmpty) 'translation': translation,
    if (lines.isEmpty) 'lrc': lrc,
    'lines': [
      for (final l in lines)
        {
          'start': l.start,
          'end': l.end,
          'text': l.text,
          if (l.translation.isNotEmpty) 'translation': l.translation,
          if (l.words.isNotEmpty)
            'words': [
              for (final w in l.words)
                {'text': w.text, 'start': w.start, 'end': w.end},
            ],
        },
    ],
  });
  if (utf8.encode(data).length <= 1 << 20) return data;
  if (lrc.isNotEmpty) return lrc;
  return lines.map((l) => l.text).join('\n');
}
