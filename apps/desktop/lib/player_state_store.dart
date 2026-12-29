import 'dart:convert';

import 'music/models.dart' as m;

export 'package:ypm_extensions_core/async_atomic_state_store.dart';

class PlayerStateSnapshot {
  const PlayerStateSnapshot({
    required this.tracks,
    required this.index,
    required this.position,
    required this.from,
    required this.name,
    required this.shuffle,
    required this.repeat,
    this.unshuffled,
  });

  final List<m.Track> tracks;
  final List<int>? unshuffled;
  final int index;
  final double position;
  final String from;
  final String name;
  final bool shuffle;
  final String repeat;
}

String encodePlayerStateSnapshot(PlayerStateSnapshot snapshot) => jsonEncode({
  'tracks': [for (final t in snapshot.tracks) t.toJson()],
  if (snapshot.unshuffled != null) 'unshuffled': snapshot.unshuffled,
  'index': snapshot.index,
  'position': snapshot.position,
  'from': snapshot.from,
  'name': snapshot.name,
  'shuffle': snapshot.shuffle,
  'repeat': snapshot.repeat,
});
