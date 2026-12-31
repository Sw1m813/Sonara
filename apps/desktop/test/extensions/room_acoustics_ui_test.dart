// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/room_acoustics_controller.dart';
import 'package:sonara/extensions/room_acoustics_ui.dart';
import 'package:sonara/pages/settings.dart';
import 'package:sonara/state.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../helpers/fakes.dart';
import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);

  testWidgets(
    'Experimental settings tab renders Room Acoustics & obeys Bit-Perfect priority',
    (t) async {
      setTestViewport(t, 1280, 900);
      const capture = MethodChannel('sonara/room_capture');
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(capture, (call) async {
        return switch (call.method) {
          'requestPermission' => true,
          'listInputs' => [],
          'probe' => {'available': true, 'headphones': false},
          'headphones' => false,
          _ => throw MissingPluginException(),
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(capture, null));
      final app = AppState();
      addTearDown(app.dispose);
      await t.runAsync(() => app.roomAcoustics.init());

      // Open Settings directly to the Experimental tab.
      openSettings(app, SettingsTab.experimental);
      await t.pumpWidget(appFor(app, child: const SettingsPage()));
      await t.pumpAndSettle();

      // Experimental tab exists and defaults to disabled without errors.
      expect(find.byType(ExperimentalSettingsSection), findsOneWidget);
      expect(app.roomAcoustics.experimentalEnabled, isFalse);
      expect(app.roomAcoustics.status, RoomAcousticsStatus.disabled);

      // Enable Experimental + Room Acoustics and verify active state + SignalPath.
      await app.roomAcoustics.setExperimentalEnabled(true);
      await app.roomAcoustics.setRoomAcousticsEnabled(true);
      await t.pumpAndSettle();

      expect(app.roomAcoustics.status, RoomAcousticsStatus.active);
      expect(app.audioPro.signalPath.roomCalibrationActive, isTrue);
      expect(app.audioPro.signalPath.adaptiveLoudnessActive, isTrue);

      // A/B bypass toggle works cleanly.
      await app.roomAcoustics.toggleAbBypassPreview();
      await t.pumpAndSettle();
      expect(app.roomAcoustics.status, RoomAcousticsStatus.bypassedAb);

      // Restore calibrated and verify Bit-Perfect takes highest priority.
      await app.roomAcoustics.toggleAbBypassPreview();
      await app.audioPro.setBitPerfect(true);
      await t.pumpAndSettle();
      expect(app.roomAcoustics.status, RoomAcousticsStatus.bypassedBitPerfect);
      expect(app.audioPro.signalPath.roomCalibrationActive, isFalse);

      // Turn Bit-Perfect back off and add/select a custom room + HomePod controls.
      await app.audioPro.setBitPerfect(false);
      await app.roomAcoustics.addRoom('Studio Monitor');
      await app.roomAcoustics.setTonePreference(RoomTonePreference.vocal);
      await app.roomAcoustics.setPlacement(SpeakerPlacement.corner);
      await app.roomAcoustics.setAutoRoomSensing(true);
      expect(app.roomAcoustics.autoSenseEnabled, isTrue);
      await app.roomAcoustics.setReduceBass(true);
      await app.roomAcoustics.setEnhanceDialogue(true);
      await app.roomAcoustics.setSpatialAmbience(0.45);
      await t.pumpAndSettle();
      expect(app.roomAcoustics.activeRoom?.name, 'Studio Monitor');
      expect(app.roomAcoustics.activeRoom?.reduceBass, isTrue);
      expect(app.roomAcoustics.activeRoom?.enhanceDialogue, isTrue);
      expect(
        app.roomAcoustics.activeRoom?.spatialAmbience,
        closeTo(0.45, 0.01),
      );
      expect(app.roomAcoustics.status, RoomAcousticsStatus.active);
      expect(t.takeException(), isNull);
    },
  );
}
