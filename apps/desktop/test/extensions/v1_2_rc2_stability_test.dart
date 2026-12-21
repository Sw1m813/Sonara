// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/analytics.dart';
import 'package:yesplaymusic/player_state_store.dart';
import 'package:yesplaymusic/ui/frame_clock.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  test('FrameClock.setPaused stops and resumes timer while listeners stay attached', () {
    final clock = FrameClock(watchLifecycle: false);
    void listener(Duration now, double dt) {}

    clock.add(listener);
    expect(clock.running, isTrue);

    clock.setPaused(true);
    expect(clock.running, isFalse);

    clock.setPaused(false);
    expect(clock.running, isTrue);

    clock.remove(listener);
    expect(clock.running, isFalse);
  });

  test('AsyncAtomicStateStore cleans up .tmp files when commit fails', () async {
    final dir = await Directory.systemTemp.createTemp('ypm_store_tmp_');
    try {
      final target = p.join(dir.path, 'player.json');
      final store = AsyncAtomicStateStore<String>(
        path: target,
        encode: (v) => v,
        encodeInIsolate: false,
        beforeCommit: (_) async => throw const FileSystemException('boom'),
      );
      await store.flush('{"ok":true}');
      final leftovers = dir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    } finally {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  });

  test('Analytics defaults to disabled in MusicPlayerNext', () {
    expect(Analytics.instance.enabled, isFalse);
  });

  test('ExtConfig throttles player.json writes to 15s and ExtStrings covers new Connect keys', () {
    expect(ExtConfig.playerStateSaveIntervalSeconds, 15);
    expect(ExtStrings.zh.connectModalTitle, isNotEmpty);
    expect(ExtStrings.en.connectModalTitle, 'Connect Devices');
    expect(ExtStrings.zh.connectQrHint, isNotEmpty);
    expect(ExtStrings.en.connectQrHint, isNotEmpty);
  });
}
