import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/music/lyric_formats.dart';
import 'package:sonara/music/models.dart';
import 'package:sonara/music/scrobble.dart';
import 'package:sonara/version.dart';

void main() {
  final t0 = DateTime.utc(2026, 12, 23, 8);

  Track song(String id, int seconds) =>
      Track(id: id, name: id, source: 'x', duration: seconds * 1000);

  group('plugin API 3.2 level', () {
    test('plugins that require 3.2.0 are accepted, newer ones are not', () {
      expect(
        compareVersions(pluginApiVersion, '3.2.0'),
        greaterThanOrEqualTo(0),
      );
      expect(compareVersions(pluginApiVersion, '3.1.0'), greaterThan(0));
      expect(compareVersions(pluginApiVersion, '3.2.1'), lessThan(0));
    });
  });

  group('playEnded', () {
    late List<String> ended;
    late Scrobbler s;
    setUp(() {
      ended = [];
      s = Scrobbler(
        onNowPlaying: (_) {},
        onScrobble: (_, _, _) {},
        onPlayEnded: (t, at, ms) =>
            ended.add('${t.id} ${at.difference(t0).inSeconds} $ms'),
        now: () => t0,
      );
    });

    test(
      'is sent once per started play with the final time, even if short',
      () {
        final a = song('a', 100);
        for (var v = 0.0; v <= 10; v += 0.5) {
          s.position(a, v, playing: true);
        }
        expect(ended, isEmpty);
        s.reset();
        s.reset();
        expect(ended, ['a 0 10000']);
      },
    );

    test('a track change ends the previous play', () {
      final a = song('a', 100), b = song('b', 100);
      for (var v = 0.0; v <= 4; v += 0.5) {
        s.position(a, v, playing: true);
      }
      s.position(b, 0, playing: true);
      expect(ended, ['a 0 4000']);
      s.reset();
      expect(ended, ['a 0 4000', 'b 0 0']);
    });

    test('a play that never started is not reported', () {
      s.position(song('c', 100), 5, playing: false);
      s.reset();
      expect(ended, isEmpty);
    });
  });

  group('lookupLyrics results', () {
    test('null and unknown shapes are misses', () {
      expect(lyricsFromLookup(null), isNull);
      expect(lyricsFromLookup('x'), isNull);
      expect(lyricsFromLookup({'format': 'bin', 'text': 'x'}), isNull);
      expect(lyricsFromLookup({'format': 'lrc', 'text': '  '}), isNull);
    });

    test('lrc and elrc keep the text for the LRC parser', () {
      final l = lyricsFromLookup({
        'format': 'lrc',
        'text': '[00:01.00]<00:01.00>One <00:01.50>two',
        'translation': '[00:01.00]一二',
      })!;
      expect(l.lrc, contains('One'));
      expect(l.translation, contains('一二'));
      expect(
        lyricsFromLookup({'format': 'ELRC', 'text': '[00:01.00]a'}),
        isNotNull,
      );
    });

    test('existing {lrc} and {lines} shapes still work', () {
      expect(lyricsFromLookup({'lrc': '[00:01.00]a'})!.lrc, '[00:01.00]a');
      final l = lyricsFromLookup({
        'lines': [
          {'start': 1000, 'text': 'hi'},
        ],
      })!;
      expect(l.lines.single.text, 'hi');
    });

    test('plain text is untimed and never becomes the active line', () {
      final l = lyricsFromLookup({'format': 'text', 'text': 'a\n\n b \nc'})!;
      expect(l.lines.map((e) => e.text), ['a', 'b', 'c']);
      expect(l.lines.every((e) => e.start >= untimedLyricStart), isTrue);
    });

    test('yrc: word timings come before the text', () {
      final l = lyricsFromLookup({
        'format': 'yrc',
        'text': '{"t":0}\n[1000,2000](1000,500,0)Hel(1500,500,0)lo\n[4000,1000]plain',
      })!;
      expect(l.lines, hasLength(2));
      final a = l.lines.first;
      expect((a.start, a.end, a.text), (1000, 3000, 'Hello'));
      expect(a.words.map((w) => (w.start, w.end, w.text)), [
        (1000, 1500, 'Hel'),
        (1500, 2000, 'lo'),
      ]);
      expect(l.lines.last.text, 'plain');
    });

    test('qrc: word timings come after the text', () {
      final l = lyricsFromLookup({
        'format': 'qrc',
        'text': '[ti:x]\n[1000,2000]Hel(1000,500)lo(1500,500)',
      })!;
      final a = l.lines.single;
      expect((a.start, a.end, a.text), (1000, 3000, 'Hello'));
      expect(a.words.map((w) => (w.start, w.end, w.text)), [
        (1000, 1500, 'Hel'),
        (1500, 2000, 'lo'),
      ]);
    });

    test('ttml: clock times, translation and spacing between words', () {
      final l = lyricsFromLookup({
        'format': 'ttml',
        'text':
            '<?xml version="1.0"?>'
            '<tt xmlns="http://www.w3.org/ns/ttml" '
            'xmlns:ttm="http://www.w3.org/ns/ttml#metadata"><body><div>'
            '<p begin="00:01.000" end="00:03.000">'
            '<span begin="00:01.000" end="00:02.000">Hello</span> '
            '<span begin="00:02.000" end="00:03.000">world &amp; co</span>'
            '<span ttm:role="x-translation">你好</span>'
            '<span ttm:role="x-roman">ni hao</span></p>'
            '</div></body></tt>',
      })!;
      final a = l.lines.single;
      expect((a.start, a.end), (1000, 3000));
      expect(a.text, 'Hello world & co');
      expect(a.translation, '你好');
      expect(a.words.map((w) => w.text), ['Hello ', 'world & co']);
      expect(a.words.last.start, 2000);
    });

    test('ttml: offset times are relative to the parent', () {
      final a = lyricsFromLookup({
        'format': 'ttml',
        'text':
            '<tt><body><div><p begin="10s" end="12s">'
            '<span begin="500ms" end="1s">A</span></p></div></body></tt>',
      })!.lines.single;
      expect((a.start, a.end), (10000, 12000));
      expect((a.words.single.start, a.words.single.end), (10500, 11000));
    });

    test('ttml: entity and doctype declarations are rejected', () {
      expect(
        lyricsFromLookup({
          'format': 'ttml',
          'text': '<!DOCTYPE tt [<!ENTITY a "b">]><tt><body><p begin="1s">&a;</p></body></tt>',
        }),
        isNull,
      );
    });

    test('oversized results are misses', () {
      final many = List.generate(2049, (i) => '[${i * 10},5]x').join('\n');
      expect(lyricsFromLookup({'format': 'yrc', 'text': many}), isNull);
      expect(
        lyricsFromLookup({'format': 'text', 'text': 'a' * (256 * 1024 + 1)}),
        isNull,
      );
    });

    test('Album parses contentRating and propagates explicit flag', () {
      final a = Album.fromJson({
        'id': 'al1',
        'name': 'Explicit Album',
        'contentRating': 'explicit',
      });
      expect(a.contentRating, 'explicit');
      expect(a.explicit, isTrue);
      expect(a.toJson()['contentRating'], 'explicit');

      final b = Album.fromJson({
        'id': 'al2',
        'name': 'Clean',
        'explicit': true,
      });
      expect(b.explicit, isTrue);
    });
  });
}
