// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart' as d;
import 'package:sonara/extensions/command_palette.dart';
import 'package:sonara/extensions/explicit_badge.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/plugin/installer.dart';
import 'package:sonara/plugin/manifest.dart';
import 'package:sonara/music/eq.dart';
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
  group('v1.3.0 desktop features & hardening', () {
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

    test('Track parses contentRating and legacy explicit boolean', () {
      final t1 = m.Track.fromJson({
        'id': '1',
        'name': 'Explicit Song',
        'contentRating': 'explicit',
      });
      expect(t1.explicit, isTrue);
      expect(t1.toJson()['contentRating'], 'explicit');
      expect(d.Track.of(t1).explicit, isTrue);
      expect(d.Track.of(t1).copy().explicit, isTrue);

      final t2 = m.Track.fromJson({
        'id': '2',
        'name': 'Legacy Explicit',
        'explicit': true,
      });
      expect(t2.explicit, isTrue);

      final t3 = m.Track.fromJson({'id': '3', 'name': 'Clean Song'});
      expect(t3.explicit, isFalse);
      expect(t3.toJson().containsKey('contentRating'), isFalse);
    });

    testWidgets('ExplicitTrackTitle renders E badge only when explicit', (
      tester,
    ) async {
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: ExplicitTrackTitle(title: 'Track A', explicit: true, size: 14),
        ),
      );
      expect(find.text('E'), findsOneWidget);
      expect(find.text('Track A'), findsOneWidget);

      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: ExplicitTrackTitle(
            title: 'Track B',
            explicit: false,
            size: 14,
          ),
        ),
      );
      expect(find.text('E'), findsNothing);
    });

    test(
      'PaletteAction fuzzy matching supports bilingual multi-token search',
      () {
        final a = PaletteAction(
          id: 'eq',
          category: 'Pro Audio',
          title: 'Toggle Equalizer',
          keywords: 'equalizer 均衡器',
          run: () {},
        );
        expect(a.matches(''), isTrue);
        expect(a.matches('eq'), isTrue);
        expect(a.matches('pro 均衡器'), isTrue);
        expect(a.matches('connect'), isFalse);
      },
    );

    test(
      'AudioProController toggles built-in Equalizer and computes Signal Path',
      () async {
        final app = AppState();
        addTearDown(app.dispose);
        app.setEq(
          app.eq.copyWith(
            enabled: false,
            preset: EqPreset.custom,
            custom: const [3, 0, 0, 0, 0, 0, 0, 0, 0, 0],
          ),
        );
        await app.audioPro.toggleActiveEq();
        expect(app.eq.enabled, isTrue);
        await app.audioPro.setVolumeCeiling(0.8);
        await app.audioPro.refreshSignalPath();
        expect(app.audioPro.signalPath.volumeCeilingActive, isTrue);
        expect(app.audioPro.signalPath.eqActive, isTrue);
        expect(app.audioPro.signalPath.peqActive, isFalse);
      },
    );

    test(
      'DesktopLyricsController toggles state gracefully without native host',
      () async {
        final app = AppState();
        addTearDown(app.dispose);
        await app.desktopLyrics.setVisible(true);
        expect(app.desktopLyrics.visible, app.desktopLyrics.supported);
        await app.desktopLyrics.setLocked(true);
        expect(app.desktopLyrics.locked, app.desktopLyrics.supported);
        await app.desktopLyrics.setFontSize(40);
        expect(app.desktopLyrics.fontSize, 40);
      },
    );

    test('ConnectController exposes clockOffsetMs safely', () {
      final app = AppState();
      addTearDown(app.dispose);
      expect(app.connect.clockOffsetMs, 0);
      expect(app.connect.resolveL3StreamType('missing'), 'flac');
    });
  });
}
