import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart';
import 'package:sonara/l10n/l10n.dart';
import 'package:sonara/music/models.dart' as m;
import 'package:sonara/music/source.dart';
import 'package:sonara/pages/comments.dart';
import 'package:sonara/pages/now_playing.dart';
import 'package:sonara/state.dart';
import 'package:sonara/ui.dart' show Btn;

import '../helpers/fakes.dart'
    show FakePlaybackEngine, setTestViewport, useFakeEngine;
import 'pages_smoke_test.dart' show appFor, prepareEnv;

class _PhoneAuditSource extends Source {
  @override
  final info = const m.SourceInfo(id: 'test', name: 'Test');

  @override
  Set<String> get ops => const {
    Op.lyrics,
    Op.comments,
    Op.postComment,
    Op.likeComment,
    Op.stream,
  };

  @override
  Future<m.AudioStream> stream(String id, {String quality = 'high'}) async =>
      const m.AudioStream(url: 'file:///tmp/t1.flac', type: 'flac');

  @override
  Future<m.Lyrics> lyrics(String id) async => const m.Lyrics(
    lrc: '[00:00.00]First lyric line on phone landscape\n[00:10.00]Second lyric line\n[00:20.00]Third lyric line',
    translation: '[00:00.00]第一句双语译文测试\n[00:10.00]第二句双语译文\n[00:20.00]第三句双语译文',
  );

  @override
  Future<m.CommentPage> comments(
    String id, {
    String sort = 'hot',
    int offset = 0,
  }) async {
    if (offset > 0) return const m.CommentPage(more: false);
    return const m.CommentPage(
      comments: [
        m.Comment(
          id: 'c1',
          text: 'Normal comment body',
          userName: 'Alice',
          time: 1700000000000,
          likes: 12,
        ),
      ],
      total: 1234,
      more: false,
    );
  }
}

Track _phoneTrack() => const Track(
  title: 'Long Song Title For Landscape Verification',
  artist: 'Featured Artist Name',
  album: 'Test Album',
  cover: '',
  seconds: 210,
  ref: m.Track(
    id: 't1',
    name: 'Long Song Title For Landscape Verification',
    source: 'test',
    duration: 210000,
  ),
);

void main() {
  setUpAll(prepareEnv);

  testWidgets(
    'P2-05: Now Playing fits landscape and large text and keeps the phone signal path visible',
    (t) async {
      useFakeEngine(FakePlaybackEngine());
      final app = AppState();
      addTearDown(app.dispose);
      app.clearQueue();
      app.sources.add(_PhoneAuditSource());
      app.playList([_phoneTrack()]);
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 450)),
      );

      // The host layout has a desktop control bar. Only the phone layout
      // supports portrait and exposes the signal path chip.
      for (final (w, h, scale) in [
        (844.0, 390.0, 1.0),
        (740.0, 360.0, 1.0),
        (740.0, 360.0, 1.3),
        if (mobileLayout) (390.0, 844.0, 1.0) else (1280.0, 800.0, 1.0),
      ]) {
        setTestViewport(t, w, h);
        await t.pumpWidget(
          MediaQuery(
            data: MediaQueryData(
              size: Size(w, h),
              textScaler: TextScaler.linear(scale),
            ),
            child: appFor(app, child: const NowPlayingPage()),
          ),
        );
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 80));
        }
        expect(
          t.takeException(),
          isNull,
          reason:
              'Unexpected overflow at ${w.toInt()}x${h.toInt()} scale=$scale',
        );
        if (mobileLayout) {
          expect(
            find.byKey(const ValueKey('np-phone-signal-path')),
            findsOneWidget,
            reason:
                'Signal path chip must remain visible at ${w.toInt()}x${h.toInt()}',
          );
        }
      }
    },
  );

  testWidgets(
    'P3-02: phone comments header does not overflow across narrow viewports and locales',
    (t) async {
      useFakeEngine(FakePlaybackEngine());
      final app = AppState();
      addTearDown(app.dispose);
      app.clearQueue();
      app.sources.add(_PhoneAuditSource());
      final track = _phoneTrack();
      app.playList([track]);
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 450)),
      );

      for (final width in const [360.0, 390.0]) {
        for (final code in const ['es', 'fr', 'ru', 'de', 'en', 'zh']) {
          setTestViewport(t, width, 800);
          await t.pumpWidget(
            appFor(
              app,
              locale: Locale(code),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 16,
                ),
                child: CommentsPanel(track: track),
              ),
            ),
          );
          for (var i = 0; i < 6; i++) {
            await t.pump(const Duration(milliseconds: 80));
          }
          expect(
            t.takeException(),
            isNull,
            reason: 'Comments header overflowed for locale=$code width=$width',
          );
          final l = AppLocalizations.of(t.element(find.byType(CommentsPanel)));
          final writeBtn = find.byWidgetPredicate(
            (w) => w is Btn && w.label == l.commentWrite,
          );
          expect(writeBtn, findsOneWidget);
          final rect = t.getRect(writeBtn);
          expect(
            rect.right,
            lessThanOrEqualTo(width),
            reason:
                'Write button clipped right edge for locale=$code width=$width',
          );
        }
      }
    },
  );
}
