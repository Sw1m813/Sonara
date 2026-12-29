// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/audio_pro_ui.dart';
import 'package:sonara/extensions/ext_settings_widgets.dart';
import 'package:sonara/music/player.dart';
import 'package:sonara/state.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../helpers/fakes.dart';
import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

class _AndroidApp extends AppState {
  @override
  bool get usesSystemVolume => true;
}

class _Engine extends FakePlaybackEngine implements ProAudioEngine {
  final writes = <(String, double)>[];

  @override
  Future<void> setVolumeCeiling(double ceiling) async {
    writes.add(('limit', ceiling));
  }

  @override
  Future<void> setVolume(double v) async {
    writes.add(('volume', v));
    await super.setVolume(v);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(prepareEnv);

  test('mpv software gain is independent of the device stream and fade', () {
    double amplitude(double slider, {double fade = 1}) =>
        math.pow(AudioEngine.mpvVolume(slider, fade: fade) / 100, 3).toDouble();
    expect(amplitude(0), 0);
    expect(amplitude(1), 1);
    expect(amplitude(.72), closeTo(math.pow(10, -11.2 / 20), 1e-6));
    expect(amplitude(.70), closeTo(math.pow(10, -12 / 20), 1e-6));
    expect(amplitude(.72, fade: .25), closeTo(amplitude(.72) / 4, 1e-6));
  });

  test(
    'Android ignores saved gain, mute and ceiling from the first play',
    () async {
      final previous = AppState();
      previous.setVolume(.34);
      previous.toggleMute();
      previous.dispose();
      final factory = AppState.engineFactory;
      addTearDown(() => AppState.engineFactory = factory);
      final engine = _Engine();
      AppState.engineFactory = () => engine;
      final app = _AndroidApp()..sources.add(StubSource());
      addTearDown(app.dispose);
      app.audioPro.profiles.put(
        app.audioPro.activeProfile.copyWith(maxVolume: .65),
      );
      await app.audioPro.setVolumeCeiling(.3);
      await app.audioPro.refreshSignalPath();
      expect(app.audioPro.volumeCeiling, 1);
      expect(app.audioPro.signalPath.volumeCeilingActive, isFalse);
      expect(app.audioPro.signalPath.volumePercent, 100);
      expect(app.effectiveVolume, 1);
      app.setAudioFocusDuck(.25);
      app.playList([fakeTrack('local-volume')]);
      await pumpEventQueue();
      expect(engine.writes, [('volume', 1.0)]);
      expect(engine.fade, .25);
      app.setAudioFocusDuck(1);
      expect(engine.fade, 1);
      app.setVolume(.25);
      app.volumeBy(-.1);
      app.toggleMute();
      expect(engine.volume, 1);
      expect(app.muted, isFalse);
      expect(app.audioPro.localOutputVolume, 1);
      expect(engine.writes, [('volume', 1.0)]);
    },
  );

  test('Connect gain and mute are limited to the receiver session', () {
    final app = _AndroidApp();
    app.connect.applyLocalCommand(ConnectCommandAction.setVolume, {
      'value': .63,
    });
    expect(app.effectiveVolume, .63);
    app.connect.applyLocalCommand(ConnectCommandAction.setMute, {
      'value': true,
    });
    expect(app.effectiveVolume, 0);
    app.dispose();
    final restored = _AndroidApp();
    addTearDown(restored.dispose);
    expect(restored.volume, 1);
    expect(restored.muted, isFalse);
    expect(restored.audioPro.localOutputVolume, 1);
  });

  testWidgets('phone settings have no local volume or ceiling control', (
    t,
  ) async {
    setTestViewport(t, 390, 844);
    final app = _AndroidApp();
    addTearDown(app.dispose);
    await t.pumpWidget(
      appFor(
        app,
        child: SingleChildScrollView(child: ProAudioSettingsSection(app: app)),
      ),
    );
    expect(find.byType(ExtRangeStepper), findsNothing);
    expect(find.textContaining('100%'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
