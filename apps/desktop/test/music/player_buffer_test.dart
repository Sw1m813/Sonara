import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/music/player.dart';

void main() {
  test('network, removable and ambiguous inputs keep their defaults', () async {
    for (final path in [
      'https://example.invalid/a.flac',
      'file://nas/share/song.mp3',
      '//nas/share/song.wav',
      '/Volumes/External/song.flac',
      '/Network/Server/song.m4a',
      '/net/Server/song.ogg',
      'song.aac',
      '',
    ]) {
      expect(await AudioEngine.localBufferOptions(path), isEmpty, reason: path);
    }
  });

  test('only regular local audio gets file-scoped limits on macOS', () async {
    final dir = await Directory.systemTemp.createTemp('sonara_buffer_');
    addTearDown(() => dir.delete(recursive: true));
    final audio = await File(p.join(dir.path, '音 乐.FLAC')).create();
    final playlist = await File(p.join(dir.path, 'stream.m3u8')).create();
    final folder = await Directory(p.join(dir.path, 'folder.mp3')).create();
    final limits = await AudioEngine.localBufferOptions(audio.path);
    if (Platform.isMacOS) {
      expect(limits, {
        'file-local-options/cache-on-disk': 'no',
        'file-local-options/cache-secs': '4',
        'file-local-options/demuxer-readahead-secs': '4',
        'file-local-options/demuxer-max-bytes': '${4 << 20}',
        'file-local-options/demuxer-max-back-bytes': '${1 << 20}',
      });
      final link = await Link(p.join(dir.path, 'alias.mp3'))
          .create(playlist.path);
      expect(await AudioEngine.localBufferOptions(link.path), isEmpty);
    } else {
      expect(limits, isEmpty);
    }
    expect(await AudioEngine.localBufferOptions(playlist.path), isEmpty);
    expect(await AudioEngine.localBufferOptions(folder.path), isEmpty);
    expect(
      await AudioEngine.localBufferOptions('${dir.path}/gone.mp3'),
      isEmpty,
    );
    expect(
      await AudioEngine.localBufferOptions('https://example.invalid/b.mp3'),
      isEmpty,
    );
    expect(await AudioEngine.localBufferOptions(audio.path), limits);
  });
}
