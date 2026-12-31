import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/audio_pro_ui.dart';
import 'package:sonara/extensions/desktop_lyrics_controller.dart';
import 'package:sonara/extensions/ext_settings_widgets.dart';
import 'package:sonara/state.dart';
import 'package:sonara/ui/scrubber.dart';
import 'package:sonara/ui/tap.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../helpers/fakes.dart';
import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);

  for (final locale in ['zh', 'en']) {
    testWidgets('banner placement and motion at 340px ($locale)', (t) async {
      setTestViewport(t, 340, 800);
      final saved = AppState.readExtPref('desktopLyrics');
      AppState.saveExtPref('desktopLyrics', null);
      addTearDown(() => AppState.saveExtPref('desktopLyrics', saved));
      final app = createTestApp();
      final lyrics = app.desktopLyrics;
      final s = ExtStrings.of(locale);
      await t.pumpWidget(
        appFor(
          app,
          locale: Locale(locale),
          child: SingleChildScrollView(
            child: TrackBannerSettingsCard(app: app),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      final row = find.byWidgetPredicate(
        (w) => w is ExtSettingRow && w.label == s.trackBannerLockPosition,
      );
      await t.tap(find.descendant(of: row, matching: find.byType(Tap)).last);
      await t.pumpAndSettle();
      expect(lyrics.trackBannerPositionLocked, isFalse);
      await t.tap(find.text(s.trackBannerFromBottom));
      await t.pumpAndSettle();
      expect(lyrics.trackBannerDirection, TrackBannerDirection.bottom);
      await t.tap(find.text(s.trackBannerFade));
      await t.pumpAndSettle();
      expect(find.text(s.trackBannerDirection), findsNothing);
      await t.tap(find.text(s.trackBannerPop));
      await t.pumpAndSettle();
      expect(find.text(s.trackBannerDirection), findsOneWidget);
      expect(lyrics.trackBannerDirection, TrackBannerDirection.bottom);
      await t.tap(find.text(s.trackBannerResetPosition));
      await t.pumpAndSettle();
      expect(lyrics.trackBannerPositionLocked, isFalse);
      expect(t.takeException(), isNull);
    }, skip: !Platform.isWindows);
  }

  testWidgets(
    'narrow banner card adjusts artwork and text independently and resets only appearance',
    (t) async {
      setTestViewport(t, 340, 1300);
      final saved = AppState.readExtPref('desktopLyrics');
      AppState.saveExtPref('desktopLyrics', null);
      addTearDown(() => AppState.saveExtPref('desktopLyrics', saved));
      final app = createTestApp();
      final lyrics = app.desktopLyrics;
      const s = ExtStrings.zh;
      await t.pumpWidget(appFor(app, child: TrackBannerSettingsCard(app: app)));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byType(ExtSliderRow), findsNWidgets(4));

      Rect track(String label) => t.getRect(
        find.descendant(
          of: find.ancestor(
            of: find.text(label),
            matching: find.byType(ExtSliderRow),
          ),
          matching: find.byType(Scrubber),
        ),
      );
      Future<void> toggle(String label) async {
        await t.tap(
          find.descendant(
            of: find.ancestor(
              of: find.text(label),
              matching: find.byType(ExtSettingRow),
            ),
            matching: find.byType(Tap),
          ),
        );
        await t.pumpAndSettle();
      }

      final cover = track(s.coverRadiusLabel);
      final gesture = await t.startGesture(cover.center);
      await gesture.moveTo(cover.centerRight);
      await gesture.up();
      await t.tapAt(track(s.trackBannerPanelRadius).center);
      final panel = track(s.trackBannerPanelOpacity);
      await t.tapAt(panel.center + Offset(panel.width / 4, 0));
      await t.tapAt(track(s.trackBannerShadowOpacity).centerLeft);
      await t.pump(const Duration(milliseconds: 200));
      expect(lyrics.trackBannerCoverRadius, 47);
      expect(lyrics.trackBannerPanelRadius, 21);
      expect(lyrics.trackBannerPanelOpacity, 0.75);
      expect(lyrics.trackBannerShadowOpacity, 0);
      for (final value in ['47px', '21px', '75%', '0%']) {
        expect(find.text(value), findsOneWidget);
      }

      await toggle(s.trackBannerShowTitle);
      expect(find.byType(ExtSliderRow), findsNWidgets(4));
      await toggle(s.trackBannerShowArtist);
      expect(find.byType(ExtSliderRow), findsOneWidget);
      expect(find.text(s.coverRadiusLabel), findsOneWidget);
      await toggle(s.trackBannerShowTitle);
      expect(find.text('75%'), findsOneWidget);

      await t.tap(find.text(s.actionReset));
      await t.pumpAndSettle();
      expect(lyrics.trackBannerShowArtist, isFalse);
      expect(lyrics.trackBannerCoverRadius, 0);
      expect(lyrics.trackBannerPanelRadius, 7);
      expect(lyrics.trackBannerPanelOpacity, 0.2);
      expect(lyrics.trackBannerShadowOpacity, 1);
      expect(t.takeException(), isNull);
    },
    skip: !Platform.isWindows,
  );
}
