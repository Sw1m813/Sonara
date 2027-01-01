import 'dart:convert';

import 'package:test/test.dart';
import 'package:ypm_extensions_core/connect/tv_lyrics.dart';
import 'package:ypm_extensions_core/music/playback_models.dart';

void main() {
  test('TV transfer preserves pauses and word boundaries', () {
    final encoded = tvLyrics(const [
      LyricLine(
        start: 0,
        text: 'A 字',
        translation: '示例',
        words: [
          LyricWord(start: 100, end: 400, text: 'A'),
          LyricWord(start: 700, end: 900, text: '字'),
        ],
      ),
    ]);
    final line = Lyrics.fromJson(jsonDecode(encoded)).lines.single;
    expect(line.text, 'A 字');
    expect(line.translation, '示例');
    expect(
      jsonDecode(
        tvLyrics([], lrc: '[00:01]A', translation: '[00:01]甲'),
      )['translation'],
      '[00:01]甲',
    );
    expect(line.words.first.end, 400);
    expect(line.words.last.start, 700);
  });
}
