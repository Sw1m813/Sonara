import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/pages/common.dart' show RowIndex;
import 'package:sonara/pages/home_sections.dart' show SongGrid;
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/theme.dart' show accent;
import 'package:sonara/ui.dart' show Cover, Ico;

import '../helpers/fakes.dart';
import 'pages_smoke_test.dart' show appFor, prepareEnv;

Widget _twoRows({required int currentIndex, required bool playing}) {
  return Directionality(
    textDirection: TextDirection.ltr,
    child: Column(
      children: [
        for (var i = 0; i < 2; i++)
          SizedBox(
            key: ValueKey('row-$i'),
            height: 46,
            child: RowIndex(
              n: i + 1,
              hover: false,
              current: currentIndex == i,
              playing: playing,
            ),
          ),
      ],
    ),
  );
}

void main() {
  setUpAll(prepareEnv);
  testWidgets(
    'current rows keep their numbers and hover controls without bars',
    (tester) async {
      for (final current in [0, 1]) {
        await tester.pumpWidget(_twoRows(currentIndex: current, playing: true));
        await tester.pumpAndSettle();
        final active = tester.widget<Text>(find.text('${current + 1}'));
        expect(active.style?.color, accent);
        expect(tester.binding.hasScheduledFrame, isFalse);
        expect(find.text('1'), findsOneWidget);
        expect(find.text('2'), findsOneWidget);
      }
      var taps = 0;
      for (final playing in [true, false]) {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: RowIndex(
                n: 2,
                hover: true,
                current: true,
                playing: playing,
                onTap: () => taps++,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<Ico>(find.byType(Ico)).name,
          playing ? 'pause' : 'play',
        );
        await tester.tap(find.byType(Ico));
        await tester.pump();
      }
      expect(taps, 2);
    },
  );

  testWidgets('now-playing artwork stays clear in a song grid', (t) async {
    setTestViewport(t, 1080, 800);
    final track = fakeTrack('current', source: 'demo');
    final app = createTestApp()
      ..clearQueue()
      ..queue = [track]
      ..playing = true;
    await t.pumpWidget(
      appFor(
        app,
        child: SongGrid(
          src: 'demo',
          section: m.Section(
            title: 'Tracks',
            style: 'songs',
            tracks: [track.ref!],
          ),
        ),
      ),
    );
    await pumpFrames(t);
    final cover = find.descendant(
      of: find.byType(SongGrid),
      matching: find.byType(Cover),
    );
    final stack = t.element(cover).findAncestorWidgetOfExactType<Stack>();
    expect(stack!.children, hasLength(1));
    expect(stack.children.single, isA<Cover>());
    expect(t.takeException(), isNull);
  });
}
