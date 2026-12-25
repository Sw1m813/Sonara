// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart' as d;
import 'package:sonara/extensions/explicit_badge.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/plugin/installer.dart';
import 'package:sonara/plugin/manifest.dart';
import 'package:sonara/state.dart';

PluginManifest _manifest({
  List<String> network = const [],
  List<String> process = const [],
  List<String> ipc = const [],
  List<String> player = const [],
  List<String> ui = const [],
  List<String> theme = const [],
}) => PluginManifest.parse(
  jsonEncode({
    'id': 'test-plug',
    'name': 'Test',
    'version': '1.0.0',
    'minAppVersion': '3.2.0',
    'main': 'index.js',
    'permissions': {
      'network': network,
      'process': process,
      'ipc': ipc,
      'player': player,
      'ui': ui,
      'theme': theme,
    },
  }),
);

void main() {
  group('v1.3.0 android features & hardening', () {
    test('permissionsGrow detects ui and theme permission escalation', () {
      final base = _manifest(ui: ['homeWidget'], theme: ['read']);
      expect(
        permissionsGrow(base, _manifest(ui: ['HOMEWIDGET'], theme: [' read '])),
        isFalse,
      );
      expect(
        permissionsGrow(
          base,
          _manifest(ui: ['homeWidget', 'contextMenu'], theme: ['read']),
        ),
        isTrue,
      );
      expect(
        permissionsGrow(
          base,
          _manifest(ui: ['homeWidget'], theme: ['read', 'override']),
        ),
        isTrue,
      );
    });

    test('Track parses contentRating and propagates explicit flag', () {
      final t = m.Track.fromJson({
        'id': '1',
        'name': 'Explicit Song',
        'contentRating': 'explicit',
      });
      expect(t.explicit, isTrue);
      expect(d.Track.of(t).explicit, isTrue);
      expect(d.Track.of(t).copy().explicit, isTrue);
    });

    testWidgets('ExplicitTrackTitle renders E badge cleanly', (tester) async {
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: ExplicitTrackTitle(
            title: 'Explicit',
            explicit: true,
            size: 14,
          ),
        ),
      );
      expect(find.text('E'), findsOneWidget);
    });

    test('setAudioFocusDuck accepts valid and non-finite factors safely', () {
      final app = AppState();
      addTearDown(app.dispose);
      app.setAudioFocusDuck(0.25);
      app.setAudioFocusDuck(double.nan);
      app.setAudioFocusDuck(2.0);
      app.setAudioFocusDuck(-1.0);
      app.setAudioFocusDuck(1.0);
    });

    test(
      'AudioProController handles PEQ, AutoEQ import, and volume ceiling',
      () async {
        final app = AppState();
        addTearDown(app.dispose);
        final res = app.audioPro.importAutoEqText('''
Preamp: -3.0 dB
Filter 1: ON PK Fc 250 Hz Gain 3.0 dB Q 1.0
''', profileName: 'IEM');
        expect(res.ok, isTrue);
        expect(app.audioPro.parametricEq.profileName, 'IEM');
        await app.audioPro.setVolumeCeiling(0.7);
        await app.audioPro.refreshSignalPath();
        expect(app.audioPro.signalPath.volumeCeilingActive, isTrue);
        expect(app.audioPro.signalPath.peqActive, isTrue);
      },
    );
  });
}
