import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/music/source.dart';
import 'package:sonara/pages/album.dart';
import 'package:sonara/pages/artist.dart';
import 'package:sonara/pages/playlist.dart';
import 'package:sonara/pages/profile.dart';
import 'package:sonara/state.dart';
import 'package:sonara/ui.dart' show Cover;

import '../helpers/fakes.dart';
import '../helpers/hover_row.dart';
import 'pages_smoke_test.dart' show appFor, prepareEnv;

const _song = m.Track(
  id: 'row',
  name: 'Edge track',
  source: 'hover',
  duration: 181000,
);

class _ProfileSource extends Source {
  @override
  final info = const m.SourceInfo(id: 'hover', name: 'Hover');

  @override
  Set<String> get ops => {Op.profile};

  @override
  Future<m.Profile> profile() async =>
      const m.Profile(name: 'Test', topTracks: [(track: _song, plays: 5)]);
}

void main() {
  setUpAll(prepareEnv);
  group('desktop song hover margins', () {
    Future<void> check(
      WidgetTester t,
      AppState app,
      Widget page, {
      double? coverLeft,
    }) async {
      setTestViewport(t, 1440, 900);
      await t.pumpWidget(appFor(app, child: page));
      await pumpFrames(t);
      expect(t.takeException(), isNull);
      final title = find.text(_song.name);
      expect(title, findsOneWidget);
      final row = expectHoverRow(t, title);
      if (coverLeft != null) {
        final cover = find.descendant(
          of: find
              .ancestor(of: title, matching: find.byType(AnimatedContainer))
              .first,
          matching: find.byType(Cover),
        );
        final bounds = t.getRect(cover);
        expect(bounds.left, closeTo(coverLeft, .01));
        expect(bounds.left, greaterThan(row.left));
      }
    }

    for (final featured in [false, true]) {
      testWidgets('artist with featured release = $featured', (t) async {
        await check(
          t,
          createTestApp(),
          ArtistPage(
            data: ArtistData(
              name: 'Artist',
              avatar: '',
              latest: featured
                  ? const ArtistDisc(title: 'Latest', cover: '')
                  : null,
              hot: [Track.of(_song)],
            ),
          ),
          coverLeft: featured ? 540 : 84,
        );
      });
    }

    testWidgets('song in a playlist', (t) async {
      await check(
        t,
        createTestApp(),
        PlaylistPage(
          data: PlaylistData(
            name: 'Playlist',
            owner: 'Artist',
            description: '',
            cover: '',
            rows: [(track: Track.of(_song), added: '')],
          ),
        ),
        coverLeft: 456,
      );
    });

    testWidgets('most played song on the profile', (t) async {
      final app = createTestApp(sources: [_ProfileSource()])
        ..setSource('hover');
      await check(t, app, const ProfilePage(), coverLeft: 72);
    });

    testWidgets('album track', (t) async {
      final app = createTestApp();
      final id = app.putAlbum(
        'hover',
        const m.AlbumPage(
          album: m.Album(id: 'album', name: 'Album'),
          tracks: [_song],
        ),
      );
      await check(t, app, AlbumPage(id: id));
    });
  });
}
