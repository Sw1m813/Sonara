// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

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
    'Android Experimental tab renders Room Acoustics without conflicts',
    (t) async {
      setTestViewport(t, 412, 915);
      final app = AppState();
      addTearDown(app.dispose);
      await t.runAsync(() => app.roomAcoustics.init());

      openSettings(app, SettingsTab.experimental);
      await t.pumpWidget(appFor(app, child: const SettingsPage()));
      await t.pumpAndSettle();

      expect(find.byType(ExperimentalSettingsSection), findsOneWidget);
      expect(
        t.getSize(find.byType(ExperimentalSettingsSection)).width,
        greaterThanOrEqualTo(320),
      );
      expect(app.roomAcoustics.experimentalEnabled, isFalse);

      await app.roomAcoustics.setExperimentalEnabled(true);
      await app.roomAcoustics.setRoomAcousticsEnabled(true);
      await app.roomAcoustics.setPlacement(SpeakerPlacement.nearWall);
      await app.roomAcoustics.setTonePreference(RoomTonePreference.night);
      await t.pumpAndSettle();

      expect(app.roomAcoustics.status, RoomAcousticsStatus.active);
      expect(app.audioPro.signalPath.roomCalibrationActive, isTrue);

      await app.audioPro.setBitPerfect(true);
      await t.pumpAndSettle();
      expect(app.roomAcoustics.status, RoomAcousticsStatus.bypassedBitPerfect);
      expect(t.takeException(), isNull);
    },
  );
}
