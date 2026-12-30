// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:sonara/music/models.dart';
import 'package:sonara/music/player.dart';

class _Streams extends mk.PlatformPlayer {
  _Streams() : super(configuration: const mk.PlayerConfiguration());
}

class _Output extends Fake implements mk.NativePlayer {
  final _streams = _Streams();
  @override
  mk.PlayerStream get stream => _streams.stream;
  @override
  final onLoadHooks = <Future<void> Function()>[];
  final events = <String>[];
  String ao = 'opensles';
  Completer<void>? initializing;
  bool rejectWrite = false;

  @override
  Future<String> getProperty(
    String name, {
    bool waitForInitialization = true,
  }) async {
    if (name != 'options/ao') throw UnsupportedError(name);
    if (waitForInitialization) await initializing?.future;
    return ao;
  }

  @override
  Future<void> setProperty(
    String name,
    String value, {
    bool waitForInitialization = true,
  }) async {
    if (name != 'options/ao') return;
    if (waitForInitialization) await initializing?.future;
    events.add('set $value');
    if (rejectWrite) throw StateError('unsupported output');
    ao = value;
  }

  @override
  Future<void> open(
    mk.Playable playable, {
    bool play = true,
    bool synchronized = true,
  }) async {
    events.add('open $ao');
  }

  @override
  Future<void> stop({
    bool open = false,
    bool notify = true,
    bool synchronized = true,
  }) async {
    events.add('stop');
  }

  @override
  Future<void> dispose({bool synchronized = true}) => _streams.dispose();
}

void main() {
  const audio = AudioStream(
    url: 'https://example.invalid/a.flac',
    type: 'flac',
  );
  AudioEngine engineFor(_Output output, {bool android = true}) {
    final engine = AudioEngine.withPlayer(
      mk.Player(platformPlayer: output),
      android: android,
    );
    addTearDown(engine.dispose);
    return engine;
  }

  test(
    'Android prefers AudioTrack before the first open, once per player',
    () async {
      final output = _Output()..initializing = Completer<void>();
      final engine = engineFor(output);
      final first = engine.open(audio, key: 'first', play: false);
      await pumpEventQueue();
      expect(output.events, isEmpty);
      output.initializing!.complete();
      await first;
      await engine.open(audio, key: 'next');
      expect(output.events, [
        'set audiotrack,opensles',
        'open audiotrack,opensles',
        'open audiotrack,opensles',
      ]);
    },
  );

  test('stopping during setup cancels the pending open', () async {
    final output = _Output()..initializing = Completer<void>();
    final engine = engineFor(output);
    final first = engine.open(audio, key: 'first');
    await engine.stop();
    output.initializing!.complete();
    await first;
    expect(output.events.where((e) => e.startsWith('open')), isEmpty);
  });

  test('keeps the existing output if the driver preference fails', () async {
    final output = _Output()..rejectWrite = true;
    await engineFor(output).open(audio, key: 'first');
    expect(output.events, ['set audiotrack,opensles', 'open opensles']);
  });

  test('leaves silent emulators and other platforms alone', () async {
    final silent = _Output()..ao = 'null';
    await engineFor(silent).open(audio, key: 'first');
    expect(silent.events, ['open null']);
    final other = _Output();
    await engineFor(other, android: false).open(audio, key: 'first');
    expect(other.events, ['open opensles']);
  });
}
