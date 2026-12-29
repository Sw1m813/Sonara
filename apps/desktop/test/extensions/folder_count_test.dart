// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart' show Track;
import 'package:sonara/extensions/folder_library.dart';
import 'package:sonara/music/local/local_source.dart' show LocalEntry;
import 'package:sonara/music/models.dart' as m;

LocalEntry _entry(String path) => LocalEntry(
  path: path,
  title: 'Track',
  artists: const [],
  album: '',
  albumArtist: '',
  year: 0,
  disc: 1,
  number: 1,
  durationMs: 1000,
  cover: '',
  modified: DateTime.utc(2026),
);

void main() {
  test('folder counts match displayed groups across roots and separators', () {
    final entries = [
      _entry(r'C:\Music\Jazz\One\a.flac'),
      _entry('c:/music/JAZZ/Two/b.flac'),
      _entry('C:/Music/loose.mp3'),
      _entry('/Music/中文 专辑/CD1/01.flac'),
      _entry('/music/中文 专辑/CD2/02.flac'),
      _entry('/MusicBox/Other/Sub/03.wav'),
      _entry(''),
      _entry('standalone.mp3'),
      _entry('/no-parent.mp3'),
    ];
    final tracks = [
      for (final entry in entries)
        Track.of(m.Track(id: entry.path, name: entry.title, source: 'local')),
    ];
    void check(List<String> roots, int expected) {
      final groups = groupTracksByTopLevelFolder(tracks, roots);
      expect(groups.length, expected);
      expect(countLocalFolders(entries, roots), groups.length);
      expect(countLocalFolders(entries, List.of(roots)), expected);
    }

    check([], 6);
    check(['', '  '], 6);
    final roots = [' C:/music/// ', '/Music/'];
    check(roots, 4);
    roots.add('/music/中文 专辑');
    check(roots, 5);
    roots.last = '/unrelated';
    check(roots, 4);
    expect(countLocalFolders([], roots), 0);
    expect(countLocalFolders([entries.first], roots), 1);
  });
}
