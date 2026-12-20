// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/extensions/folder_library.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/music/source.dart';
import 'package:yesplaymusic/plugin/plugin_source.dart';
import 'package:yesplaymusic/state.dart';
import 'package:yesplaymusic/updater.dart';

class _LyricsProvider extends Source {
  @override
  m.SourceInfo get info => const m.SourceInfo(id: 'plugin.lrc', name: 'Lyrics Plus');

  @override
  Set<String> get ops => const {Op.search, Op.lyrics};

  @override
  Future<m.SearchResult> search(
    String query,
    m.SearchKind kind, {
    int offset = 0,
  }) async => const m.SearchResult(
    tracks: [
      m.Track(
        id: 'lrc-99',
        name: 'Starlight',
        source: 'plugin.lrc',
        artists: [m.Artist(id: 'a1', name: 'Muse')],
        album: m.Album(id: 'al1', name: 'Black Holes'),
        duration: 240000,
      ),
    ],
  );

  @override
  Future<m.Lyrics> lyrics(String id) async =>
      const m.Lyrics(lrc: '[00:01.00]Hold you in my arms');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Phase A: ConnectController interpolation timer is strictly on-demand', () async {
    final app = AppState();
    try {
      await app.connect.init();
      await app.connect.setPort(0);
      await app.connect.startService();
      expect(app.connect.isInterpTimerRunning, isFalse);

      app.connect.attachProgressUi();
      expect(app.connect.isInterpTimerRunning, isTrue);

      app.connect.setAppBackgrounded(true);
      expect(app.connect.isInterpTimerRunning, isFalse);
      expect(app.connect.isDiscoveryLowPower, isTrue);

      app.connect.setAppBackgrounded(false);
      expect(app.connect.isInterpTimerRunning, isTrue);

      app.connect.detachProgressUi();
      expect(app.connect.isInterpTimerRunning, isFalse);
      await app.connect.stopService();
    } finally {
      app.dispose();
    }
  });

  test('Phase C: AudioStream expiresAt & expiresIn parsing and v3.2 followedArtists op', () {
    expect(PluginSource.knownOps.contains(Op.followedArtists), isTrue);
    expect(PluginSource.knownOps.contains(Op.library), isTrue);

    final now = DateTime.now().millisecondsSinceEpoch;
    final fromMs = m.AudioStream.fromJson({
      'url': 'https://example.com/a.flac',
      'type': 'flac',
      'expiresAt': now + 60000,
    });
    expect(fromMs.isExpiredAt(now), isFalse);
    expect(fromMs.isExpiredAt(now + 50000), isTrue);

    final fromSec = m.AudioStream.fromJson({
      'url': 'https://example.com/b.mp3',
      'type': 'mp3',
      'expiresAt': (now ~/ 1000) + 120,
    });
    expect(fromSec.expiresAt, greaterThan(100000000000));
    expect(fromSec.isExpiredAt(now), isFalse);

    final fromRel = m.AudioStream.fromJson({
      'url': 'https://example.com/c.mp3',
      'type': 'mp3',
      'expiresIn': 5,
    });
    expect(fromRel.isExpiredAt(now), isTrue);
  });

  test('Phase C: AppState tracks standalone lyrics plugin selection', () {
    final app = AppState();
    try {
      app.sources.add(_LyricsProvider());
      expect(app.lyricsCapablePlugins.map((s) => s.id), contains('plugin.lrc'));
      app.setLyricsSourceId('plugin.lrc');
      expect(app.lyricsSourceId, 'plugin.lrc');
      app.setLyricsSourceId('');
      expect(app.lyricsSourceId, '');
    } finally {
      app.dispose();
    }
  });

  test('Bonus: groupTracksByTopLevelFolder groups POSIX Android paths cleanly', () {
    Track localTrack(String path, String title, {String cover = ''}) => Track(
      title: title,
      artist: 'Artist',
      album: 'Album',
      cover: cover,
      seconds: 200,
      ref: m.Track(
        id: path,
        name: title,
        source: 'local',
      ),
    );

    final tracks = [
      localTrack('/storage/emulated/0/Music/OST/Disc1/01.flac', 'Track 1', cover: 'c1'),
      localTrack('/storage/emulated/0/Music/OST/Disc2/02.flac', 'Track 2'),
      localTrack('/storage/emulated/0/Music/Pop/01.mp3', 'Pop Song'),
      localTrack('/storage/emulated/0/Music/single.mp3', 'Single'),
    ];

    final groups = groupTracksByTopLevelFolder(
      tracks,
      const ['/storage/emulated/0/Music'],
    );
    expect(groups.map((g) => g.name).toList(), ['Music', 'OST', 'Pop']);
    final ost = groups.firstWhere((g) => g.name == 'OST');
    expect(ost.tracks.length, 2);
    expect(ost.cover, 'c1');
  });

  test('Bonus: compareReleaseTags handles stable and rc prerelease ordering', () {
    expect(compareReleaseTags('v1.1.0', 'v1.1.0-rc.1'), greaterThan(0));
    expect(compareReleaseTags('v1.1.0-rc.2', 'v1.1.0-rc.1'), greaterThan(0));
    expect(compareReleaseTags('v1.1.0-rc.1', 'v1.0.0-rc.3'), greaterThan(0));
    expect(compareReleaseTags('v1.1.0-rc.1', 'v1.1.0-rc.1'), 0);
    expect(compareReleaseTags('v1.0.0-rc.3', 'v1.1.0-rc.1'), lessThan(0));
  });
}
