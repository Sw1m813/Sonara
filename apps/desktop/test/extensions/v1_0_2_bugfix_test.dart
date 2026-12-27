import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../helpers/theme_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ConnectController config is safe to read before init()', () {
    final app = AppState();
    try {
      expect(app.connect.config.port, greaterThan(0));
      expect(app.connect.pairedDevices, isA<List<PairedDeviceRecord>>());
      app.connect.ensureRemoteQueueRequested();
    } finally {
      app.dispose();
    }
  });

  test('Theme export/import round-trip works while Minimal Glass & Warm Paper are active', () async {
    final app = AppState();
    try {
      for (final id in [
        BuiltinThemes.minimalGlassId,
        BuiltinThemes.warmPaperId,
      ]) {
        final applied = await app.themeEngine.applyPackageBytes(
          themeFixture(id, fonts: true),
          saveToLibrary: false,
          persist: false,
        );
        expect(applied, isTrue, reason: 'Failed to apply $id');
        final bytes = await app.themeEngine.buildCurrentThemeBytes(
          name: 'Roundtrip $id',
        );
        final decoded = YpmThemePackageLoader.loadFromBytes(bytes);
        expect(decoded.manifest.name, 'Roundtrip $id');
      }
    } finally {
      app.dispose();
    }
  });

  test('Quick override without package keeps hasPackage=false and preserves default theme semantics', () async {
    final app = AppState();
    try {
      await app.themeEngine.resetToDefault();
      await app.themeEngine.updatePrefs(
        app.themeEngine.prefs.copyWith(
          lyricsAlignOverride: ThemeLyricsAlign.center,
          reducedBlurMode: true,
        ),
      );
      expect(activeTheme.hasPackage, isFalse);
      expect(activeTheme.hasLyricsAlignOverride, isTrue);
      expect(activeTheme.isDefault, isFalse);
      expect(activeTheme.lyricsAlign, TextAlign.center);
      // Clean up global activeTheme (resetToDefault intentionally preserves reducedBlurMode)
      await app.themeEngine.updatePrefs(
        app.themeEngine.prefs.copyWith(reducedBlurMode: false),
      );
      await app.themeEngine.resetToDefault();
      expect(activeTheme.hasPackage, isFalse);
      expect(activeTheme.isDefault, isTrue);
    } finally {
      app.dispose();
    }
  });

  test(
    'Clock-skewed stateUpdate does not pause already-playing local playback',
    () async {
      final app = AppState();
      try {
        final peer = const PairedDeviceRecord(
          deviceId: 'peer-future',
          deviceName: 'Future PC',
          hosts: ['127.0.0.1'],
          port: 37421,
          fingerprintSha256: '0000',
          token: 'tok',
          pairedAtMs: 0,
        );
        app.connect.debugSetClientConnection(true, peer);
        app.queue = const [
          Track(
            title: 'Local',
            artist: 'A',
            album: 'Al',
            cover: '',
            seconds: 120,
          ),
        ];
        app.index = 0;
        app.playing = true;

        final farFuture = DateTime.now().millisecondsSinceEpoch + 3600000;
        final snap1 = PlaybackSnapshot(
          originDeviceId: peer.deviceId,
          revision: 1,
          timestampMs: farFuture,
          playing: true,
          positionMs: 1000,
          positionCapturedAtMs: farFuture,
          durationMs: 180000,
          volume: 0.7,
          muted: false,
          shuffle: false,
          repeatMode: ConnectRepeatMode.off,
          currentTrack: const ConnectTrackRef(
            sourceId: 's',
            trackId: 't1',
            title: 'Remote Song',
            artist: 'R',
            album: 'RAl',
            durationMs: 180000,
          ),
          queueIndex: 0,
          queueVersion: 1,
          queueTotal: 1,
        );
        await app.connect.debugReceiveMessage(
          ConnectMessage(
            type: ConnectMessageType.stateUpdate,
            id: 's1',
            payload: {'snapshot': snap1.toJson()},
          ),
          fromPeer: peer,
        );
        // After initial remote start pauses local, simulate user pressing play locally.
        app.playing = true;
        // Second drift tick for the SAME already-playing remote track with future timestamp.
        final snap2 = snap1.copyWith(
          revision: 2,
          timestampMs: farFuture + 6000,
          positionMs: 7000,
          positionCapturedAtMs: farFuture + 6000,
        );
        await app.connect.debugReceiveMessage(
          ConnectMessage(
            type: ConnectMessageType.stateUpdate,
            id: 's2',
            payload: {'snapshot': snap2.toJson()},
          ),
          fromPeer: peer,
        );
        expect(app.playing, isTrue);
      } finally {
        app.dispose();
      }
    },
  );
}
