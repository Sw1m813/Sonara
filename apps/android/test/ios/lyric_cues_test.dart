import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart';
import 'package:sonara/extensions/connect_controller.dart';
import 'package:sonara/ios/lyric_cues.dart';
import 'package:sonara/music/lyric_formats.dart';
import 'package:sonara/state.dart';

const _timed = LyricLine('灯  blink', ' 灯る ', 1000, null, 3000, [
  LyricWordSpan('灯', 1150, 1300),
  LyricWordSpan('blink', 2100, 0),
]);

class _Remote extends Fake implements ConnectController {
  @override
  bool shouldShowRemotePlayer = false;
  @override
  double get remotePositionSec => 9.125;
  @override
  double get remoteDurationSec => 50;
}

class _Player extends Fake implements AppState {
  @override
  final _Remote connect = _Remote();
  @override
  List<LyricLine> lyricLines = const [_timed];
  @override
  LyricMode lyricMode = LyricMode.both;
  @override
  bool simulateKaraokeLrc = false;
  @override
  double playbackDuration = 10;
  @override
  double position = 1.25;
  @override
  int lyricIndex = 0;
  @override
  int lyricAnchorIndex = -1;
  @override
  int lyricOffsetMs = 0;
  @override
  bool lyricClockRunning = true;
  @override
  int get effectiveLyricPositionMs => (position * 1000).round() + lyricOffsetMs;
}

List<LyricCue> _cues(LyricLine line, {bool simulate = false}) =>
    lyricCues(line, text: line.text, simulate: simulate, trackEndMs: 9000);

void main() {
  test(
    'native JSON preserves delayed starts, pauses and missing word ends',
    () {
      final app = _Player();
      final timeline = IOSLyricTimeline();
      for (final simulate in [false, true]) {
        app.simulateKaraokeLrc = simulate;
        expect(jsonDecode(jsonEncode(timeline.update(app))), [
          {
            'text': '灯  blink',
            'translation': ' 灯る ',
            'start': 1000,
            'end': 3000,
            'timed': true,
            'cues': [
              [0, 1, 1150, 1300],
              [3, 8, 2100, 3000],
            ],
          },
        ]);
      }
    },
  );

  test('provider YRC keeps absolute timings and splits long CJK tokens', () {
    final src = parseYrc('[2000,3100](2200,900,0)青い灯(4100,500,0) map').single;
    final line = LyricLine(src.text, '', src.start, null, src.end, [
      for (final word in src.words)
        LyricWordSpan(word.text, word.start, word.end),
    ]);
    expect(_cues(line), [
      (from: 0, to: 1, startMs: 2200, endMs: 2500),
      (from: 1, to: 2, startMs: 2500, endMs: 2800),
      (from: 2, to: 3, startMs: 2800, endMs: 3100),
      (from: 4, to: 7, startMs: 4100, endMs: 4600),
    ]);
  });

  test('UTF-16 boundaries enclose complete accents, emoji and CJK glyphs', () {
    const text = 'e\u0301 🛠️👩‍🔬星';
    const line = LyricLine(text, '', 0, null, 4000, [
      LyricWordSpan('e', 0, 220),
      LyricWordSpan('\u0301', 220, 350),
      LyricWordSpan('🛠', 500, 1400),
      LyricWordSpan('\ufe0f', 1400, 1500),
      LyricWordSpan('👩', 1600, 2000),
      LyricWordSpan('\u200d🔬', 2000, 3000),
      LyricWordSpan('星', 3200, 4000),
    ]);
    for (final source in [line, const LyricLine(text, '', 0, null, 4000)]) {
      final cues = _cues(source, simulate: true);
      expect(cues.map((c) => text.substring(c.from, c.to)), [
        'e\u0301',
        '🛠️',
        '👩‍🔬',
        '星',
      ]);
      expect(cues.every((c) => c.endMs > c.startMs), isTrue);
    }
    expect(_cues(line)[2], (from: 6, to: 11, startMs: 1600, endMs: 3000));
  });

  test('curly, missing and out-of-order apostrophes join spoken letters', () {
    const text = '北  it’s red';
    for (final contraction in const [
      [LyricWordSpan("it's", 450, 1200)],
      [LyricWordSpan('its', 450, 1200)],
      [LyricWordSpan('it', 450, 670), LyricWordSpan('s', 800, 1200)],
      [
        LyricWordSpan('it', 450, 670),
        LyricWordSpan('＇', 2700, 2900),
        LyricWordSpan('s', 800, 1200),
      ],
    ]) {
      final words = [
        const LyricWordSpan('北', 80, 190),
        ...contraction,
        const LyricWordSpan('red', 2100, 2400),
      ];
      final line = LyricLine(text, '', 80, null, 3000, words);
      for (final simulate in [true, false]) {
        expect(_cues(line, simulate: simulate), [
          (from: 0, to: 1, startMs: 80, endMs: 190),
          (from: 3, to: 7, startMs: 450, endMs: 1200),
          (from: 8, to: 11, startMs: 2100, endMs: 2400),
        ]);
      }
      for (final mismatch in ['北 ’its red', '北 it’s rose', '北 it’s red’']) {
        expect(_cues(LyricLine(mismatch, '', 80, null, 3000, words)), isEmpty);
      }
    }
  });

  test('translation uses its own untrimmed text, never original timings', () {
    final app = _Player()..lyricMode = LyricMode.trans;
    final timeline = IOSLyricTimeline();
    expect(timeline.update(app)!.single['cues'], isEmpty);
    app.simulateKaraokeLrc = true;
    final translated = timeline.update(app)!.single['cues'] as List<List<int>>;
    expect(translated.map((c) => c.take(2)), [
      [1, 2],
      [2, 3],
    ]);
    expect(translated.first[2], greaterThanOrEqualTo(1000));
    expect(translated.last[3], lessThanOrEqualTo(3000));
    app.simulateKaraokeLrc = false;
    app.lyricLines = const [
      LyricLine('芽', '芽', 200, null, 800, [LyricWordSpan('芽', 220, 750)]),
      LyricLine('雾', '  ', 900, null, 1500, [LyricWordSpan('雾', 915, 1410)]),
    ];
    final rows = timeline.update(app)!;
    expect(rows.first['cues'], isEmpty);
    expect(rows.last['cues'], [
      [0, 1, 915, 1410],
    ]);
    app.lyricMode = LyricMode.original;
    expect(timeline.update(app)!.first['cues'], [
      [0, 1, 220, 750],
    ]);
  });

  test('simulation respects inter-line timing and skips untimed text', () {
    const line = LyricLine('灯 it’s ゆき', '', 3500, null, 5100);
    expect(_cues(line), isEmpty);
    final cues = _cues(line, simulate: true);
    expect(cues.map((c) => line.text.substring(c.from, c.to)), [
      '灯',
      'it’s',
      'ゆ',
      'き',
    ]);
    expect(cues.first.startMs, 3500);
    expect(cues.last.endMs, lessThanOrEqualTo(5100));
    for (final start in [-1, untimedLyricStart, untimedLyricStart + 10]) {
      expect(_cues(LyricLine('灯', '', start), simulate: true), isEmpty);
    }
  });

  test('duration only invalidates a timeline with a dependent open end', () {
    final timeline = IOSLyricTimeline();
    final app = _Player()..simulateKaraokeLrc = true;
    expect(timeline.update(app), isNotNull);
    app.playbackDuration = 30;
    expect(timeline.update(app), isNull);
    app.lyricLines = const [
      LyricLine('风', '', 3000, null, 0, [LyricWordSpan('风', 3150, 3500)]),
    ];
    expect(timeline.update(app)!.single['cues'], [
      [0, 1, 3150, 3500],
    ]);
    app.playbackDuration = 0;
    expect(timeline.update(app), isNull);
    app.lyricLines = const [LyricLine('风', '', 3000)];
    expect(timeline.update(app)!.single['cues'], [
      [0, 1, 3000, 6840],
    ]);
    app.playbackDuration = 2;
    expect(timeline.update(app), isNull);
    app.playbackDuration = 5;
    expect(timeline.update(app)!.single['cues'], [
      [0, 1, 3000, 4920],
    ]);
    app.simulateKaraokeLrc = false;
    expect(timeline.update(app)!.single['cues'], isEmpty);
    app.playbackDuration = 8;
    expect(timeline.update(app), isNull);
    app.lyricLines = const [
      LyricLine('风', '', 3000, null, 0, [LyricWordSpan('风', 3150, 0)]),
    ];
    expect(timeline.update(app)!.single['cues'], [
      [0, 1, 3150, 8000],
    ]);
    app.playbackDuration = 8.5;
    expect(timeline.update(app)!.single['cues'], [
      [0, 1, 3150, 8500],
    ]);
  });

  test('clock changes do not resend lyrics and remote clears local state', () {
    final timeline = IOSLyricTimeline();
    final app = _Player();
    const codec = StandardMethodCodec();
    List sample() {
      final call = MethodCall('position', iosPlaybackPosition(app));
      final decoded = codec.decodeMethodCall(codec.encodeMethodCall(call));
      final values = decoded.arguments as List;
      expect(values.take(2), everyElement(isA<double>()));
      expect(values.skip(2), everyElement(isA<int>()));
      return values;
    }

    expect(timeline.update(app), isNotNull);
    expect(sample(), [1.25, 10.0, 0, 1250, 1, 0]);
    app.lyricClockRunning = false;
    expect(sample(), [1.25, 10.0, 0, 1250, 0, 0]);
    app.lyricIndex = -1;
    app.lyricAnchorIndex = 0;
    expect(sample(), [1.25, 10.0, -1, 1250, 0, 0]);
    app.position = 0.1;
    app.lyricOffsetMs = -500;
    app.lyricAnchorIndex = -1;
    expect(sample(), [0.1, 10.0, -1, -400, 0, -1]);
    expect(timeline.update(app), isNull);
    app.lyricClockRunning = true;
    app.connect.shouldShowRemotePlayer = true;
    expect(sample(), [9.125, 50.0, -1, 0, 0, -1]);
    expect(timeline.update(app), isEmpty);
    expect(timeline.update(app), isNull);
    app.connect.shouldShowRemotePlayer = false;
    expect(timeline.update(app), hasLength(1));
    app.lyricLines = const [
      LyricLine('灯  blink', '', 6300, null, 7100, [
        LyricWordSpan('灯', 6450, 6550),
        LyricWordSpan('blink', 6800, 7000),
      ]),
    ];
    expect(timeline.update(app)!.single['cues'], [
      [0, 1, 6450, 6550],
      [3, 8, 6800, 7000],
    ]);
  });
}
