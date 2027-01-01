// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math';

typedef _Json = Map<String, Object?>;
typedef SharedSong<T> = ({String title, String artist, T value});
typedef SharedSource<T> = ({
  String name,
  Object instance,
  Future<List<SharedSong<T>>> Function(String)? search,
});

/// One catalogue per negotiated connection. Only session-scoped handles leave
/// the host. A TV can ask for music, never arbitrary plugin methods or URLs.
class PluginCatalog<T> {
  final _random = Random.secure();
  final _sources = <String, Object>{};
  // Shortcuts survive a catalogue refresh, but never a new negotiation.
  final _shortcuts = <String, Object>{};

  String shortcut(Object instance) {
    _shortcuts.removeWhere((_, old) => identical(old, instance));
    if (_shortcuts.length >= 100) _shortcuts.remove(_shortcuts.keys.first);
    final key = _handle();
    _shortcuts[key] = instance;
    return key;
  }

  final _songs = <String, T>{};
  Object? _owner;
  bool _busy = false;

  String _handle() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  String _text(String s) {
    if (s.contains('://') || s.startsWith('/') || s.contains('\\')) return '';
    return String.fromCharCodes(s.trim().runes.take(120));
  }

  Future<_Json> request(
    _Json message, {
    required Iterable<SharedSource<T>> Function() available,
    required Future<void> Function(List<T>, int) play,
    required bool Function() connected,
  }) async {
    if (_busy) return {'error': 'busy'};
    _busy = true;
    try {
      if (!connected()) return {'error': 'expired'};
      SharedSource<T>? current(Object? source) =>
          available().where((s) => identical(s.instance, source)).firstOrNull;
      switch (message['action']) {
        case 'pluginList':
          _sources.clear();
          _songs.clear();
          _owner = null;
          final items = <_Json>[];
          for (final source in available().take(100)) {
            final key = _handle();
            _sources[key] = source.instance;
            items.add({
              'id': key,
              'title': _text(source.name),
              'search': source.search != null,
            });
          }
          return {'items': items};
        case 'pluginSearch':
          final source = current(
            _sources[message['source']] ?? _shortcuts[message['source']],
          );
          final search = source?.search;
          final raw = message['query'];
          if (source == null || search == null) return {'error': 'expired'};
          if (raw is! String || raw.trim().isEmpty || raw.length > 128) {
            return {'error': 'query'};
          }
          _songs.clear();
          _owner = null;
          final results = await search(raw.trim())
              .timeout(const Duration(seconds: 12));
          if (!connected() || current(source.instance) == null)
            return {'error': 'expired'};
          _owner = source.instance;
          final items = <_Json>[];
          for (final song in results.take(40)) {
            final title = _text(song.title);
            if (title.isEmpty) continue;
            final key = _handle();
            _songs[key] = song.value;
            items.add({
              'id': key,
              'title': title,
              'artist': _text(song.artist),
            });
          }
          return {'items': items};
        case 'pluginPlay':
          final key = message['song'];
          if (key is! String ||
              !_songs.containsKey(key) ||
              current(_owner) == null) {
            return {'error': 'expired'};
          }
          await play(_songs.values.toList(), _songs.keys.toList().indexOf(key));
          return {'accepted': true};
        default:
          return {'error': 'unsupported'};
      }
    } catch (_) {
      // Never send plugin exceptions or account information over Connect.
      return {'error': 'unavailable'};
    } finally {
      _busy = false;
    }
  }
}
