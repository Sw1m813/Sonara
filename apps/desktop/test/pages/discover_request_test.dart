import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/music/source.dart' show Op;
import 'package:sonara/pages/remote.dart' show RemoteHomePage;

import '../helpers/fakes.dart';
import 'pages_smoke_test.dart' show appFor, prepareEnv;

class _DiscoverSource extends StubSource {
  _DiscoverSource() : super(id: 'discover-test', ops: const {Op.browse});

  final pending = Completer<m.Browse>();
  final requests = <String>[];

  m.Browse result(String page) => m.Browse(
    tabs: [
      m.Choice(title: 'Featured', page: '', selected: page.isEmpty),
      m.Choice(title: 'Genres', page: 'genres', selected: page == 'genres'),
    ],
    sections: [
      m.Section(
        albums: [
          m.Album(
            id: 'a',
            name: page.isEmpty ? 'Featured album' : 'Late album',
          ),
        ],
      ),
    ],
  );

  @override
  Future<m.Browse> browse(String page) {
    requests.add(page);
    return page.isEmpty ? Future.value(result(page)) : pending.future;
  }
}

void main() {
  setUpAll(prepareEnv);

  for (final fail in [false, true]) {
    testWidgets(
      'a cached Discover tab wins over a late ${fail ? "error" : "result"}',
      (t) async {
        setTestViewport(t, 1280, 800);
        final source = _DiscoverSource();
        final app = createTestApp(sources: [source]);
        await t.pumpWidget(
          appFor(app, child: RemoteHomePage(source: source.id, discover: true)),
        );
        await pumpFrames(t);
        expect(find.text('Featured album'), findsOneWidget);

        await t.tap(find.text('Genres'));
        await t.pump();
        await t.tap(find.text('Featured'));
        await t.pump();
        expect(find.text('Featured album'), findsOneWidget);
        expect(source.requests, ['', 'genres']);

        if (fail) {
          source.pending.completeError(StateError('late request'));
        } else {
          source.pending.complete(source.result('genres'));
        }
        await pumpFrames(t);
        expect(find.text('Featured album'), findsOneWidget);
        expect(find.text('Late album'), findsNothing);
        expect(t.takeException(), isNull);
      },
    );
  }
}
