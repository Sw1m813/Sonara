import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/widgets.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../cover_color.dart';
import '../data.dart';
import '../extensions/audio_pro_ui.dart';
import '../extensions/connect_ui.dart';
import '../extensions/explicit_badge.dart';
import '../extensions/ext_settings_widgets.dart';
import '../extensions/karaoke_lyric_text.dart';
import '../l10n/l10n.dart';
import '../menus.dart';
import '../shell.dart';
import '../state.dart';
import '../theme.dart';
import '../ui.dart';
import '../ui/liquid_glass.dart' show CoverGlass, GlassSurface;
import 'comments.dart';
import 'common.dart' show askName;
import 'links.dart';
import 'lyrics_geometry.dart';

class NowPlayingPage extends StatelessWidget {
  const NowPlayingPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    return ListenableBuilder(
      listenable: app.connect,
      builder: (context, _) {
        final c = app.connect;
        final isRemote = c.shouldShowRemotePlayer;
        final rt = c.remoteTrack;
        final t = isRemote && rt != null
            ? Track(
                title: rt.title,
                artist: rt.artist,
                album: rt.album,
                cover: rt.coverUrl,
                seconds: (rt.durationMs / 1000).round(),
              )
            : app.track;
        final mv = !isRemote && t.mv;
        final noLyrics =
            !isRemote && !app.hasLyrics && !app.lyricsLoading && !mv;

        // When the source can't give similar songs (e.g. local music) this tab doesn't exist; stay on the queue
        var tab = isRemote
            ? (app.npTab == NpTab.queue ? NpTab.queue : NpTab.lyrics)
            : app.npTab;
        if (tab == NpTab.similar && !app.canSimilar) tab = NpTab.queue;
        if (tab == NpTab.comments && !app.canComments) tab = NpTab.queue;
        if (mv && tab == NpTab.lyrics) tab = NpTab.queue;
        final big =
            (isRemote && tab != NpTab.queue) ||
            (tab == NpTab.lyrics && noLyrics);

        // Only switch the content below; the song info above isn't part of the switch, so two copies don't overlap and flicker
        final Widget body;
        if (big) {
          body = _BigInfo(key: ValueKey('big-${t.key}'), track: t);
        } else if (tab == NpTab.lyrics) {
          body = const Padding(
            key: ValueKey('lyrics'),
            padding: EdgeInsets.only(top: 232),
            // Keep lyric line motion repaint inside the lyrics viewport.
            child: RepaintBoundary(child: _Lyrics()),
          );
        } else if (tab == NpTab.comments) {
          body = Padding(
            key: ValueKey('comments-${t.key}'),
            padding: const EdgeInsets.only(top: 228),
            child: CommentsPanel(track: t),
          );
        } else if (tab == NpTab.similar) {
          final list = app.similarTo(t);
          body = Padding(
            key: const ValueKey('similar'),
            padding: const EdgeInsets.only(top: 228),
            child: _NpList(
              label: context.l10n.npSimilarTo(t.title),
              items: list ?? const [],
              empty: list == null
                  ? context.l10n.stateLoading
                  : context.l10n.npNoSimilar,
              showDur: true,
              onTap: (i) => app.playTrack(list![i]),
            ),
          );
        } else if (isRemote) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            c.ensureRemoteQueueRequested();
          });
          final rq = c.remoteQueue
              .map(
                (r) => Track(
                  title: r.title,
                  artist: r.artist,
                  album: r.album,
                  cover: r.coverUrl,
                  seconds: (r.durationMs / 1000).round(),
                ),
              )
              .toList(growable: false);
          body = Padding(
            key: ValueKey('remote-queue-${c.remoteQueue.length}'),
            padding: const EdgeInsets.only(top: 228),
            child: _NpList(
              label: '${context.l10n.miniQueue} · ${c.remoteDeviceLabel}',
              items: rq,
              empty: ExtStrings.of(context.l10n.localeName).connectSyncingQueue,
              showDur: true,
              onTap: (i) => c.remotePlayQueueAt(i),
            ),
          );
        } else {
          final es = ExtStrings.of(context.l10n.localeName);
          body = Padding(
            key: const ValueKey('queue'),
            padding: const EdgeInsets.only(top: 228),
            child: _NpList(
              label: context.l10n.npUpNext,
              items: app.upNext,
              empty: context.l10n.npQueueEmpty,
              showDur: !mv,
              onTap: (i) => app.playQueueAt(app.index + 1 + i),
              trailing: app.queue.isEmpty
                  ? null
                  : Tap(
                      onTap: () async {
                        final name = await askName(
                          context,
                          title: es.saveQueueAsPlaylistTitle,
                          placeholder: es.newPlaylistPlaceholder,
                          action: es.saveQueueAsPlaylist,
                          icon: 'plus',
                        );
                        if (name != null && name.trim().isNotEmpty) {
                          await app.saveQueueAsPlaylist(name);
                        }
                      },
                      builder: (_, h, _) => CoverGlass(
                        radius: 14,
                        hover: h,
                        height: 28,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        color: h ? wa(0.2) : wa(0.1),
                        child: Center(
                          widthFactor: 1,
                          child: tx(
                            es.saveQueueAsPlaylist,
                            12,
                            w: w600,
                            c: wa(0.9),
                          ),
                        ),
                      ),
                    ),
            ),
          );
        }
        final left = Stack(
          fit: StackFit.expand,
          children: [
            AnimatedOpacity(
              opacity: big ? 0 : 1,
              duration: const Duration(milliseconds: 200),
              child: IgnorePointer(
                ignoring: big,
                child: Stack(children: [_TrackInfo(track: t)]),
              ),
            ),
            if (app.pluginNowPlayingBanner != null)
              Positioned(
                left: 0,
                right: 0,
                top: 184,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: PluginNowPlayingBannerStrip(app: app),
                ),
              ),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              // Fade the old out before fading the new in, so the two never overlap semi-transparently
              switchInCurve: const Interval(0.4, 1, curve: Curves.easeOutCubic),
              switchOutCurve: const Interval(0.4, 1, curve: Curves.easeInCubic),
              transitionBuilder: (c, a) => FadeTransition(opacity: a, child: c),
              layoutBuilder: (cur, prev) =>
                  Stack(fit: StackFit.expand, children: [...prev, ?cur]),
              child: body,
            ),
          ],
        );

        // The background always uses the current song cover's dominant color (CoverTone transitions smoothly on song change)
        return CoverTone(
          coverId: t.cover,
          // Same as Rewind's Library Stack background: straight RGB from the
          // color on screen, 1.2s, ease-in-ease-out (Curves.easeInOut is the
          // same cubic as CAMediaTimingFunction.easeInEaseOut)
          duration: const Duration(milliseconds: 1200),
          curve: Curves.easeInOut,
          builder: (context, pal) {
            final baseBg =
                activeTheme.lyricsBackgroundColor ??
                (activeTheme.hasUiPackage ? P.ground : null);
            return ColoredBox(
              color: baseBg == null
                  ? pal.deep
                  : (Color.lerp(
                          baseBg,
                          pal.deep,
                          activeTheme.paletteMixStrength,
                        ) ??
                        pal.deep),
              child: ClipRect(
                child: LayoutBuilder(
                  builder: (context, box) => Stack(
                    children: [
                      if (activeTheme.hasLyricsBackdrop)
                        const Positioned.fill(
                          child: LyricsThemeBackdropLayer(),
                        ),
                      if (activeTheme.nowPlayingLayout ==
                              ThemeNowPlayingLayout.immersive &&
                          t.cover.isNotEmpty)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: _ImmersiveBackdrop(coverId: t.cover),
                          ),
                        ),
                      // Tilted cover / MV / Vinyl disc on the right
                      _Art(
                        track: t,
                        playing: isRemote ? c.remotePlaying : app.playing,
                        back: isRemote ? false : app.skippedBack,
                        stageSize: box.biggest,
                      ),
                      // The title bar area at the top can drag the window (beneath _TopBar so buttons stay clickable)
                      const Positioned(
                        left: 0,
                        right: 0,
                        top: 0,
                        height: 80,
                        child: DragWindow(),
                      ),
                      Positioned(
                        left: 40,
                        top: 0,
                        bottom: 110,
                        width: 780,
                        child: left,
                      ),
                      const _TopBar(),
                      const Positioned(
                        left: 40,
                        right: 40,
                        bottom: 32,
                        height: 240,
                        child: TipScope(child: _BottomBar()),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _Art extends StatelessWidget {
  const _Art({
    required this.track,
    required this.playing,
    required this.back,
    required this.stageSize,
  });
  final Track track;
  final bool playing;

  /// The song was reached with "previous", so the cover change runs reversed.
  final bool back;
  final Size stageSize;

  // Right edge of the left content area (left: 40, width: 780) + safety margin, so the 6° rotation doesn't cover the lyrics.
  static const _leftLimit = 856.0;
  static const _topSafe = 80.0;
  static const _bottomSafe = 110.0;
  static const _tiltRad = 6 * math.pi / 180;

  @override
  Widget build(BuildContext context) {
    final mv = track.mv;
    final cos6 = math.cos(_tiltRad);
    final sin6 = math.sin(_tiltRad);
    final availW = math.max(160.0, stageSize.width - _leftLimit);
    final availH = math.max(200.0, stageSize.height - _topSafe - _bottomSafe);
    final centerY = _topSafe + availH / 2;

    final double artW, artH, right;
    if (mv) {
      const bleedRatio = 60.0 / 720.0;
      const ratio = 16.0 / 9.0;
      final maxByW = availW / (0.5 - bleedRatio + 0.5 * (cos6 + sin6 / ratio));
      final maxByH = availH * 0.83 * ratio;
      artW = math.min(maxByW, maxByH).clamp(240.0, 1400.0);
      artH = artW / ratio;
      right = -(artW * bleedRatio);
    } else {
      const bleedRatio = 40.0 / 580.0;
      final maxByW = availW / (0.5 - bleedRatio + 0.5 * (cos6 + sin6));
      final maxByH = availH * 0.83;
      artW = math.min(maxByW, maxByH).clamp(200.0, 1200.0);
      artH = artW;
      right = -(artW * bleedRatio);
    }
    final top = centerY - artH / 2;
    final radius =
        activeTheme.hasLyricsPackage || activeTheme.hasCoverRadiusOverride
        ? activeTheme.coverRadius.clamp(0.0, 48.0)
        : (artH * (28.0 / 580.0)).clamp(20.0, 44.0);

    final isVinyl =
        !mv && activeTheme.nowPlayingLayout == ThemeNowPlayingLayout.vinyl;
    final Widget art = mv
        ? Tap(
            key: ValueKey('mv-${track.key}'),
            onDoubleTap: context.appRead.togglePlay,
            onMenu: (p) => showMenu(context, p, trackMenu(context, track)),
            builder: (_, h, _) => Container(
              width: artW,
              height: artH,
              decoration: ShapeDecoration(
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(radius),
                ),
                shadows: [
                  BoxShadow(
                    color: ba(0.5),
                    blurRadius: 60,
                    offset: const Offset(0, 30),
                    spreadRadius: -10,
                  ),
                ],
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Cover(track.cover, w: artW, h: artH, r: radius),
                  IgnorePointer(
                    ignoring: !(h || !playing),
                    child: AnimatedOpacity(
                      duration: medium,
                      opacity: h || !playing ? 1 : 0,
                      child: Center(
                        child: Tap(
                          tip: playing
                              ? context.l10n.actionPause
                              : context.l10n.actionPlay,
                          tipOnCover: true,
                          onTap: context.appRead.togglePlay,
                          builder: (_, hh, p) => PressScale(
                            pressed: p,
                            hover: hh,
                            up: 1.06,
                            child: Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                color: ba(0.35),
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: Ico(
                                playing ? 'pause' : 'play',
                                size: 30,
                                color: white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          )
        : Tap(
            key: ValueKey('cover-${track.cover}'),
            cursor: MouseCursor.defer,
            onMenu: (p) => showMenu(context, p, trackMenu(context, track)),
            builder: (_, _, _) => isVinyl
                ? _VinylDisc(coverId: track.cover, size: artW, playing: playing)
                : Container(
                    width: artW,
                    height: artH,
                    decoration: ShapeDecoration(
                      shape: RoundedSuperellipseBorder(
                        borderRadius: BorderRadius.circular(radius),
                      ),
                      shadows: [
                        BoxShadow(
                          color: ba(0.5),
                          blurRadius: 60,
                          offset: const Offset(0, 30),
                          spreadRadius: -10,
                        ),
                      ],
                    ),
                    child: Cover(track.cover, w: artW, h: artH, r: radius),
                  ),
          );

    return Positioned(
      top: top,
      right: right,
      child: AnimatedScale(
        // The cover recedes slightly when paused
        scale: playing ? 1 : 0.94,
        duration: const Duration(milliseconds: 700),
        curve: const SpringCurve(bounce: 0.15),
        child: _deckSwitcher(art, artW, back),
      ),
    );
  }

  /// Card deck. "Next" pulls the old cover off the top of the pile towards
  /// the bottom right, revealing the new one, which springs up from
  /// underneath. "Previous" is the reverse: the earlier cover flies back from
  /// the bottom right onto the pile, and the current one sinks away beneath
  /// it. Either way the two only overlap briefly, never side by side.
  static Widget _deckSwitcher(Widget art, double artW, bool back) {
    // Where a pulled-off cover rests: down and to the right, tilted further.
    final away = Offset(artW * 0.35, artW * 0.7);
    const awayTurn = 14 * math.pi / 180;

    Widget pulled(Widget? c, double p) => Opacity(
      opacity: 1 - ((p - 0.3) / 0.6).clamp(0.0, 1.0),
      child: Transform.translate(
        offset: away * p,
        child: Transform.rotate(angle: _tiltRad + awayTurn * p, child: c),
      ),
    );

    Widget underneath(Widget? c, double t, double opacity) => Opacity(
      opacity: opacity,
      child: Transform.rotate(
        angle: _tiltRad,
        child: Transform.scale(scale: 0.88 + 0.12 * t, child: c),
      ),
    );

    return AnimatedSwitcher(
      duration: Duration(milliseconds: back ? 600 : 760),
      reverseDuration: Duration(milliseconds: back ? 600 : 400),
      // Curves are applied in the builder so each direction gets its own timing.
      transitionBuilder: (c, a) => AnimatedBuilder(
        animation: a,
        child: c,
        builder: (_, cc) {
          // Outgoing children run their controller in reverse (1 → 0).
          final out = a.status == AnimationStatus.reverse;
          final v = out ? 1 - a.value : a.value;
          if (!back) {
            if (out) return pulled(cc, Curves.easeInOutCubic.transform(v));
            // Waits ~300ms until the outgoing cover is nearly gone, so the
            // two never visibly stack, then springs up from 0.88.
            final w = ((v - 0.4) / 0.6).clamp(0.0, 1.0);
            return underneath(
              cc,
              const SpringCurve(bounce: 0.12).transform(w),
              Curves.easeOut.transform((w / 0.35).clamp(0.0, 1.0)),
            );
          }
          if (out) {
            // Starts sinking to 0.88 and fading soon after the returning
            // cover sets off (~60ms) and is gone by ~360ms.
            final w = Curves.easeIn.transform(
              ((v - 0.1) / 0.5).clamp(0.0, 1.0),
            );
            return underneath(cc, 1 - w, 1 - w);
          }
          // Lands on the pile: fast, then easing to a stop. Given 520ms
          // (vs. 400ms for "next") because an ease-out covers most of its
          // distance early and would otherwise feel much quicker.
          final f = (v / (520 / 600)).clamp(0.0, 1.0);
          final t = Curves.easeOutCubic.transform(f);
          return Opacity(
            opacity: Curves.easeOut.transform((f / 0.25).clamp(0.0, 1.0)),
            child: Transform.translate(
              offset: away * (1 - t),
              child: Transform.rotate(
                angle: _tiltRad + awayTurn * (1 - t),
                child: cc,
              ),
            ),
          );
        },
      ),
      // The cover being pulled off, or the one flying back, is on top.
      layoutBuilder: (cur, prev) => Stack(
        alignment: Alignment.centerRight,
        children: back ? [...prev, ?cur] : [?cur, ...prev],
      ),
      child: art,
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar();

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final t = app.track;
    // The tab group is centered; collapse sits at the end of the bottom player bar (final v32), no buttons top left or top right
    return Positioned(
      left: 0,
      right: 0,
      top: 32,
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CoverPill(
              label: context.l10n.npTitle,
              active: app.npTab == NpTab.lyrics && !t.mv,
              enabled: !t.mv,
              onTap: () => app.setNpTab(NpTab.lyrics),
            ),
            if (app.canComments) ...[
              const SizedBox(width: 8),
              CoverPill(
                label: context.l10n.npComments,
                active: app.npTab == NpTab.comments,
                onTap: () => app.setNpTab(NpTab.comments),
              ),
            ],
            const SizedBox(width: 8),
            CoverPill(
              label: context.l10n.miniQueue,
              active:
                  t.mv ||
                  app.npTab == NpTab.queue ||
                  (app.npTab == NpTab.similar && !app.canSimilar) ||
                  (app.npTab == NpTab.comments && !app.canComments),
              onTap: () => app.setNpTab(NpTab.queue),
            ),
            if (app.canSimilar) ...[
              const SizedBox(width: 8),
              CoverPill(
                label: context.l10n.npSimilar,
                active: app.npTab == NpTab.similar && !t.mv,
                onTap: () => app.setNpTab(NpTab.similar),
              ),
            ],
            const SizedBox(width: 8),
            CoverPill(
              label: app.audioPro.signalPath.isBitPerfect
                  ? 'Bit-Perfect'
                  : (app.audioPro.signalPath.isLosslessCodec
                        ? 'Lossless'
                        : 'Signal'),
              active: app.audioPro.signalPath.isBitPerfect,
              onTap: () => showSignalPathDialog(context, app),
            ),
          ],
        ),
      ),
    );
  }
}

/// "From …": where the queue came from. When unknown the caller omits this line (the top tab already says "Now Playing").
/// When it came from an album or playlist, the name can be tapped.
class _FromLink extends StatelessWidget {
  const _FromLink({required this.size});
  final double size;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final name = app.queueName;
    final style = ts(size, w: w700, f: F.semi, c: wa(0.6));
    if (name.isEmpty) return const SizedBox.shrink();
    return _Link(
      name,
      prefix: context.l10n.npFromPrefix,
      route: app.queueFromRoute,
      style: style,
    );
  }
}

/// Tappable text on the Now Playing page: white 100% + underline on hover; tapping collapses Now Playing and opens [route].
/// Plain text when [route] is empty. [prefix] isn't tappable.
class _Link extends StatelessWidget {
  const _Link(
    this.text, {
    required this.route,
    required this.style,
    this.prefix = '',
    this.lines = 1,
  });
  final String text, prefix;
  final String? route;
  final TextStyle style;
  final int lines;

  @override
  Widget build(BuildContext context) {
    final r = route;
    Widget line(bool h) => CjkText.rich(
      TextSpan(
        children: [
          if (prefix.isNotEmpty) TextSpan(text: prefix),
          TextSpan(
            text: text,
            style: h
                ? const TextStyle(
                    color: white,
                    decoration: TextDecoration.underline,
                    decorationColor: white,
                  )
                : null,
          ),
        ],
      ),
      style: style,
      maxLines: lines,
      overflow: TextOverflow.ellipsis,
    );
    if (r == null) return line(false);
    return Tap(
      onTap: () => context.appRead.open(r),
      builder: (_, h, _) => line(h),
    );
  }
}

class _TrackInfo extends StatelessWidget {
  const _TrackInfo({required this.track});
  final Track track;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    return Positioned(
      left: 0,
      right: 0,
      top: 108,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (app.queueName.isNotEmpty) ...[
            _FromLink(size: 13),
            const SizedBox(height: 4),
          ],
          _Link(
            track.title,
            route: app.albumRouteOf(track),
            style: ts(22, w: w900, f: F.wide, c: white),
          ),
          const SizedBox(height: 6),
          LinkText(
            [
              ...joinLinks([artistLinks(app, track)]),
            ],
            hover: white,
            style: ts(13, w: w600, c: wa(0.65)),
          ),
          const SizedBox(height: 22),
          Container(
            width: 48,
            height: 3,
            decoration: squircle(2, color: wa(0.35)),
          ),
        ],
      ),
    );
  }
}

/// Large song info shown when there are no lyrics.
class _BigInfo extends StatelessWidget {
  const _BigInfo({super.key, required this.track});
  final Track track;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: const Alignment(-1, -0.02),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (context.app.queueName.isNotEmpty) ...[
            const FadeIn(child: _FromLink(size: 18)),
            const SizedBox(height: 6),
          ],
          FadeIn(
            delay: 60,
            child: _Link(
              track.title,
              route: context.app.albumRouteOf(track),
              style: ts(64, w: w900, f: F.wide, c: white, h: 1.05),
              lines: 2,
            ),
          ),
          const SizedBox(height: 14),
          FadeIn(
            delay: 120,
            child: LinkText(
              joinLinks([artistLinks(context.app, track)]),
              hover: white,
              style: ts(24, w: w700, f: F.semi, c: wa(0.75)),
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────── Lyrics ─────────────

/// The current line is largest, fading above and below; on line change the column slides up smoothly and the font size follows.
class _Lyrics extends StatefulWidget {
  const _Lyrics();

  @override
  State<_Lyrics> createState() => _LyricsState();
}

class _LyricsState extends State<_Lyrics> with SingleTickerProviderStateMixin {
  /// Scrolling with the wheel / trackpad enters "browsing": every line is small, the layout doesn't depend on the current line,
  /// and the position [_abs] follows only gestures; the line being sung keeps advancing, distinguished only by highlight.
  /// After 3 seconds without input it returns to following, and the current line grows again.
  bool _scrolling = false;
  double _abs = 0;
  Timer? _back;

  /// When browsing started: for the first 520ms the current line is shrinking, and line positions follow with the same duration so they don't overlap.
  DateTime _since = DateTime(0);
  bool get _settling =>
      DateTime.now().difference(_since) < const Duration(milliseconds: 520);

  /// The last input was a mouse wheel: one notch jumps far, so the position tweens over 90ms; trackpad and momentum follow directly.
  bool _wheel = false;

  // Trackpad momentum after release: decelerate with friction from the velocity before release.
  late final Ticker _fling = createTicker(_onFling);
  FrictionSimulation? _sim;
  double _vel = 0; // px/s, smoothed from the last few moves
  DateTime _lastMove = DateTime(0);
  double _min = 0, _max = 0;

  // mpv updates position about 10 times per second, but the lyrics tree only depends on
  // the active line. Listen directly and rebuild only when that line (or the lyrics) changes.
  AppState? _posApp;
  int? _posPlaying;
  List<LyricLine>? _posLines;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = context.app;
    if (identical(app, _posApp)) return;
    _posApp?.pos.removeListener(_onPosition);
    _posApp = app;
    app.pos.addListener(_onPosition);
  }

  void _onPosition() {
    final app = _posApp;
    if (app == null || !mounted) return;
    final playing = app.lyricIndex;
    final lines = app.lyricLines;
    if (playing == _posPlaying && identical(lines, _posLines)) return;
    _posPlaying = playing;
    _posLines = lines;
    setState(() {});
  }

  @override
  void dispose() {
    _posApp?.pos.removeListener(_onPosition);
    _back?.cancel();
    _fling.dispose();
    super.dispose();
  }

  void _onFling(Duration t) {
    final sim = _sim;
    if (sim == null || !mounted) return;
    final s = t.inMicroseconds / 1e6;
    final x = sim.x(s).clamp(_min, _max).toDouble();
    final done = sim.isDone(s) || x == _min || x == _max;
    setState(() => _abs = x);
    _back?.cancel();
    _back = Timer(const Duration(seconds: 3), _resume);
    if (done) _stopFling();
  }

  void _stopFling() {
    _sim = null;
    if (_fling.isActive) _fling.stop();
  }

  /// One trackpad move: record the velocity for use on release.
  void _pan(double dy, void Function(double) scroll) {
    _stopFling();
    final now = DateTime.now();
    final dt = now.difference(_lastMove).inMicroseconds / 1e6;
    _lastMove = now;
    final v = dt > 0 && dt < 0.1 ? dy / dt : 0.0;
    _vel = _vel * 0.4 + v * 0.6;
    _wheel = false;
    scroll(dy);
  }

  void _panEnd() {
    // Pausing for a moment before releasing doesn't count as a fling
    final idle = DateTime.now().difference(_lastMove).inMilliseconds > 80;
    if (!_scrolling || idle || _vel.abs() < 80) return;
    // Decelerate a bit faster; stop below 20px/s so the tail doesn't drag on
    _sim = FrictionSimulation(
      0.03,
      _abs,
      _vel,
      tolerance: const Tolerance(velocity: 20, distance: 0.5),
    );
    _vel = 0;
    _fling.start();
  }

  void _scrollBy(double dy, double from, double min, double max) {
    _back?.cancel();
    _min = min;
    _max = max;
    setState(() {
      if (!_scrolling) {
        _abs = from;
        _since = DateTime.now();
      }
      _scrolling = true;
      _abs = (_abs + dy).clamp(min, max).toDouble();
    });
    _back = Timer(const Duration(seconds: 3), _resume);
  }

  void _resume() {
    _back?.cancel();
    _stopFling();
    if (mounted) setState(() => _scrolling = false);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final mode = app.lyricMode;
    final ls = app.lyricLines;
    if (ls.isEmpty) return const SizedBox.shrink();
    final playing = app.lyricIndex;
    _posPlaying = playing;
    _posLines = ls;
    return LayoutBuilder(
      builder: (context, box) {
        const maxW = 760.0;
        final spec = LyricsGeometrySpec(
          lines: ls,
          mode: mode,
          maxWidth: maxW,
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
          big:
              activeTheme.hasLyricsPackage ||
                  activeTheme.hasLyricsFontSizeOverride
              ? activeTheme.lyricsFontSize
              : 40,
          subBig:
              activeTheme.hasLyricsPackage ||
                  activeTheme.hasLyricsFontSizeOverride
              ? (activeTheme.lyricsFontSize * activeTheme.translationScale)
                    .clamp(12.0, 32.0)
              : 18,
          lineHeight:
              activeTheme.hasLyricsPackage ||
                  activeTheme.hasLyricsLineHeightOverride
              ? activeTheme.lyricsLineHeight
              : 1.1,
          fontFamily: activeTheme.lyricsFontFamily ?? activeTheme.uiFontFamily,
          fontFamilyFallback: activeTheme.resolvedLyricsFontFallback,
        );
        final geometry = lyricsGeometryFor(spec);
        final activeRow = _scrolling ? -1 : playing;
        final lastLine = playing >= 0 ? playing : app.lyricAnchorIndex;
        final anchorRow = math.max(0, lastLine);
        // The current line sits at about 30% of the area's height
        final anchor = box.maxHeight * 0.30;
        final follow = geometry.top(anchorRow, activeRow: playing) - anchor;
        // Scroll up at most until the first line shows below the top gradient, down at most until the last line rests at the anchor
        final minOff = -(box.maxHeight * 0.08 + 24);
        final maxOff = math.max(
          minOff,
          geometry.top(geometry.lineCount - 1, activeRow: -1) - anchor,
        );
        final offset = _scrolling ? _abs : follow;
        // When scrolling starts the current line shrinks but stays in place, and the lines below move up
        void scroll(double dy) => _scrollBy(
          dy,
          geometry.top(anchorRow, activeRow: -1) - anchor,
          minOff,
          maxOff,
        );

        // Build only the rows that can be painted. The extra margin keeps springing rows alive
        // until active-line size changes can no longer carry them into the visible viewport.
        final overscan = math.max(
          280.0,
          geometry.maxActiveDelta + geometry.maxBrowseHeight + spec.gap + 80,
        );
        final window = geometry.visibleWindow(
          activeRow: activeRow,
          offset: offset,
          viewportHeight: box.maxHeight,
          overscan: overscan,
        );

        return Listener(
          onPointerSignal: (e) {
            // One mouse wheel notch is too small, so scale it up; the trackpad goes through panZoom below and follows the finger unscaled
            if (e is PointerScrollEvent) {
              _stopFling();
              _wheel = true;
              scroll(e.scrollDelta.dy * 2.5);
            }
          },
          // Trackpad: finger movement doubled, with momentum after release
          onPointerPanZoomUpdate: (e) => _pan(-e.panDelta.dy * 2, scroll),
          onPointerPanZoomEnd: (_) => _panEnd(),
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (r) => LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [ba(0), black, black, ba(0)],
              stops: const [0, 0.08, 0.86, 1],
            ).createShader(r),
            child: ClipRect(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // The whole block catches scrolling, so the gaps between lines scroll too
                  const Positioned.fill(
                    child: ColoredBox(color: Color(0x00000000)),
                  ),
                  for (var i = window.start; i < window.end; i++)
                    AnimatedPositioned(
                      key: ValueKey(i),
                      // Follow the finger when scrolling manually, use a spring when following automatically
                      duration: Duration(
                        milliseconds: !_scrolling
                            ? 700
                            : (_settling ? 520 : (_wheel ? 90 : 0)),
                      ),
                      curve: !_scrolling
                          ? const SpringCurve(bounce: 0.08)
                          : (_settling ? Curves.easeOutCubic : Curves.linear),
                      left: 0,
                      width: maxW,
                      top: geometry.top(i, activeRow: activeRow) - offset,
                      child: _LyricRow(
                        line: ls[i],
                        main: geometry.mainText(i),
                        sub: geometry.subText(i),
                        distance: playing >= 0
                            ? (i - playing).abs()
                            : (i - anchorRow).abs() + 1,
                        current: i == playing && !_scrolling,
                        browsing: _scrolling,
                        size: spec.big,
                        subSize: spec.subBig,
                        small: spec.small,
                        subSmall: spec.subSmall,
                        mainHeight: geometry.mainHeight(i),
                        onTap: () {
                          _resume();
                          app.seekLyric(i);
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _LyricRow extends StatelessWidget {
  const _LyricRow({
    this.line,
    required this.main,
    required this.sub,
    required this.distance,
    required this.current,
    required this.browsing,
    required this.size,
    required this.subSize,
    required this.small,
    required this.subSmall,
    required this.mainHeight,
    required this.onTap,
  });

  final LyricLine? line;
  final String main;
  final String? sub;
  final int distance;

  /// [current]: the enlarged current line. [browsing]: the user is scrolling; the line being sung (distance 0)
  /// is fully bright and other lines uniformly semi-transparent, so they stay readable when scrolled far.
  final bool current, browsing;

  /// Font size of the current line; other lines use the same layout, with lyrics scaled to [small] and translations to [subSmall].
  final double size, subSize, small, subSmall;

  /// Height of the lyrics laid out at [size], used to put the translation right below the scaled-down lyrics.
  final double mainHeight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final base = browsing
        ? (distance == 0 ? 1.0 : 0.45)
        : switch (distance) {
            0 => 1.0,
            1 => 0.5,
            2 => 0.3,
            _ => 0.18,
          };
    return Tap(
      onTap: onTap,
      builder: (_, h, _) => AnimatedOpacity(
        duration: const Duration(milliseconds: 260),
        opacity: h && distance != 0 ? math.max(base, 0.75) : base,
        child: TweenAnimationBuilder<double>(
          // 0 = other lines, 1 = current line
          tween: Tween(end: current ? 1 : 0),
          duration: const Duration(milliseconds: 520),
          curve: Curves.easeOutCubic,
          builder: (_, k, _) {
            // Scale only the painting, not the layout: line breaks always match the current line
            final km = small + (1 - small) * k;
            final ks = subSmall + (1 - subSmall) * k;
            final align =
                activeTheme.hasLyricsPackage ||
                    activeTheme.hasLyricsAlignOverride
                ? (activeTheme.hasLyricsAlignOverride
                      ? activeTheme.lyricsAlign
                      : (activeTheme.nowPlayingLayout ==
                                ThemeNowPlayingLayout.centered
                            ? TextAlign.center
                            : activeTheme.lyricsAlign))
                : null;
            final lineHeight =
                activeTheme.hasLyricsPackage ||
                    activeTheme.hasLyricsLineHeightOverride
                ? activeTheme.lyricsLineHeight
                : 1.1;
            final scaleOrigin = switch (align) {
              TextAlign.center => Alignment.topCenter,
              TextAlign.right => Alignment.topRight,
              _ => Alignment.topLeft,
            };
            final effLyricsAccent = activeTheme.lyricsAccentColor ?? accent;
            final baseLyricText = activeTheme.lyricsTextColor ?? white;
            final hl = activeTheme.lyricHighlightStyle;
            final lyricColor = (current && hl == ThemeLyricHighlight.accent)
                ? effLyricsAccent
                : baseLyricText;
            final lyricShadows = (current && hl == ThemeLyricHighlight.glow)
                ? [
                    Shadow(
                      color: effLyricsAccent.withValues(alpha: 0.72),
                      blurRadius: 18,
                    ),
                  ]
                : null;
            final lyricStyle = tsLyrics(
              size,
              w: w900,
              f: F.wide,
              c: lyricColor,
              h: lineHeight,
            ).copyWith(shadows: lyricShadows);
            final lyricLine = line;
            final lyric = SizedBox(
              width: double.infinity,
              child: _crispScale(
                scale: km,
                alignment: scaleOrigin,
                child: current && lyricLine != null
                    ? KaraokeLyricText(
                        line: lyricLine,
                        text: main,
                        textAlign: align,
                        style: lyricStyle,
                        activeColor: lyricColor,
                        inactiveColor: baseLyricText.withValues(alpha: 0.42),
                      )
                    : CjkText(main, textAlign: align, style: lyricStyle),
              ),
            );
            final blurSigma =
                !current &&
                    !browsing &&
                    !appRenderPaused &&
                    !activeTheme.reducedBlurMode &&
                    activeTheme.inactiveLyricsBlur > 0.1
                ? activeTheme.inactiveLyricsBlur * (distance.clamp(0, 3) / 3.0)
                : 0.0;
            final s = sub;
            Widget content = s == null
                ? lyric
                : Stack(
                    clipBehavior: Clip.none,
                    children: [
                      lyric,
                      Positioned(
                        left: 0,
                        right: 0,
                        top: mainHeight * km + 8,
                        child: _crispScale(
                          scale: ks,
                          alignment: scaleOrigin,
                          child: CjkText(
                            s,
                            textAlign: align,
                            style: tsLyrics(
                              subSize,
                              w: w700,
                              c:
                                  activeTheme.lyricsSecondaryTextColor ??
                                  wa(0.85),
                              h: 1.3,
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
            if (blurSigma > 0.1) {
              content = ImageFiltered(
                imageFilter: ImageFilter.blur(
                  sigmaX: blurSigma,
                  sigmaY: blurSigma,
                ),
                child: content,
              );
            }
            return content;
          },
        ),
      ),
    );
  }
}

// ───────────── Queue / Similar songs ─────────────

/// Avoids offscreen scaling artifacts on resting lyric lines (`scale ≈ 1.0`) and
/// applies high-quality filtering while animating between sizes.
Widget _crispScale({
  required double scale,
  required Alignment alignment,
  required Widget child,
}) {
  if ((scale - 1.0).abs() <= 0.001) return child;
  return Transform.scale(
    scale: scale,
    alignment: alignment,
    filterQuality: FilterQuality.high,
    child: child,
  );
}

class _NpList extends StatelessWidget {
  const _NpList({
    required this.label,
    required this.items,
    required this.empty,
    required this.showDur,
    required this.onTap,
    this.trailing,
  });
  final String label, empty;
  final List<Track> items;
  final bool showDur;
  final ValueChanged<int> onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: tx(label, 13, w: w700, f: F.semi, c: wa(0.6)),
            ),
            ?trailing,
          ],
        ),
        const SizedBox(height: 14),
        Expanded(
          child: items.isEmpty
              ? Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: tx(empty, 15, w: w600, c: wa(0.5)),
                )
              // Shift the whole list left by 10 so the left edge of the hover background aligns with the title;
              // the list itself moves, so the clip boundary moves with it and the background isn't cut off
              : Transform.translate(
                  offset: const Offset(-10, 0),
                  child: ScrollEdgeFade(
                    // No scrollbar on the Now Playing page
                    child: ScrollConfiguration(
                      behavior: const NoBars(),
                      child: ListView.builder(
                        padding: const EdgeInsets.only(bottom: 40),
                        itemCount: items.length,
                        itemBuilder: (context, i) => FadeIn(
                          delay: math.min(i, 8) * 30,
                          child: _NpRow(
                            track: items[i],
                            wide: items.any((t) => t.mv),
                            showDur: showDur,
                            onTap: () => onTap(i),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

class _NpRow extends StatelessWidget {
  const _NpRow({
    required this.track,
    required this.wide,
    required this.showDur,
    required this.onTap,
  });
  final Track track;

  /// With MVs in the list the cover slot is 80 wide at 16:9, otherwise a 45 square cover, left-aligned with the title.
  final bool wide;
  final bool showDur;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = track;
    return Tap(
      onDoubleTap: onTap,
      onMenu: (p) => showMenu(context, p, trackMenu(context, t)),
      builder: (_, h, _) => AnimatedContainer(
        duration: fast,
        // 10 on every side of the cover: 45 + 10 × 2
        height: 65,
        width: 792,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: squircle(14, color: h ? ba(0.16) : ba(0)),
        child: Row(
          children: [
            // The play button sits on the cover: at the start of the row like other lists, with the duration shown as usual
            Stack(
              alignment: Alignment.centerLeft,
              children: [
                SizedBox(
                  width: wide ? 80 : 45,
                  height: 45,
                  child: t.mv
                      ? Stack(
                          children: [
                            Cover(t.cover, w: 80, h: 45, r: 8),
                            Positioned(
                              left: 4,
                              top: 4,
                              child: Container(
                                width: 22,
                                height: 12,
                                alignment: Alignment.center,
                                decoration: squircle(3, color: ba(0.7)),
                                child: tx('MV', 8, w: w800, c: white),
                              ),
                            ),
                          ],
                        )
                      : Align(
                          alignment: Alignment.centerLeft,
                          child: Cover(t.cover, w: 45, h: 45, r: 8),
                        ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    ignoring: !h,
                    child: AnimatedOpacity(
                      duration: fast,
                      opacity: h ? 1 : 0,
                      child: Tap(
                        tip: context.l10n.actionPlay,
                        tipOnCover: true,
                        onTap: onTap,
                        builder: (_, _, _) => Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            width: t.mv ? 80 : 45,
                            height: 45,
                            decoration: squircle(8, color: ba(0.4)),
                            alignment: Alignment.center,
                            child: const Ico('play', size: 20, color: white),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExplicitTrackTitle(
                    title: t.title,
                    explicit: t.explicit,
                    size: 15,
                    w: w700,
                    c: white,
                    onDark: true,
                  ),
                  const SizedBox(height: 5),
                  LinkText(
                    [
                      ...joinLinks([artistLinks(context.app, t)]),
                    ],
                    hover: white,
                    style: ts(12, w: w600, c: wa(0.6)),
                  ),
                ],
              ),
            ),
            if (showDur) tx(t.dur, 13, w: w600, c: wa(0.55), tnum: true),
          ],
        ),
      ),
    );
  }
}

// ───────────── Bottom player bar (on cover color) ─────────────

class _BottomBar extends StatelessWidget {
  const _BottomBar();

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final c = app.connect;
    final isRemote = c.shouldShowRemotePlayer;
    final effShuffle = isRemote ? c.remoteShuffle : app.shuffle;
    final effRepeat = isRemote ? c.remoteRepeatMode : app.repeatMode;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        // Collapse at the far left (final v33)
        _CoverSeg(
          icon: 'chevron-down',
          tip: context.l10n.actionCollapse,
          color: white,
          onTap: app.closeNowPlaying,
        ),
        const SizedBox(width: 8),
        // Keep 10 Hz progress repaints inside the small control.
        const Expanded(child: RepaintBoundary(child: _Progress())),
        const SizedBox(width: 8),
        _CoverSeg(
          icon: 'shuffle',
          tip: context.l10n.actionShuffle,
          color: effShuffle ? accent : white,
          dot: effShuffle,
          onTap: isRemote ? c.remoteToggleShuffle : app.toggleShuffle,
        ),
        const SizedBox(width: 8),
        const _WhiteControls(),
        const SizedBox(width: 8),
        _CoverSeg(
          icon: effRepeat == LoopMode.one ? 'repeat-one' : 'repeat',
          tip: switch (effRepeat) {
            LoopMode.all => context.l10n.miniRepeatOn,
            LoopMode.one => context.l10n.miniRepeatOne,
            LoopMode.off => context.l10n.miniRepeatOff,
          },
          color: effRepeat != LoopMode.off ? white : wa(0.5),
          dot: effRepeat != LoopMode.off,
          onTap: isRemote ? c.remoteToggleRepeat : app.toggleRepeat,
        ),
        const SizedBox(width: 8),
        _CoverSeg(
          icon: app.isLiked ? 'heart-filled' : 'heart',
          tip: app.isLiked
              ? context.l10n.actionUnlike
              : context.l10n.actionLike,
          color: app.isLiked ? heart : white,
          onTap: app.toggleLike,
          pop: app.isLiked,
        ),
        const SizedBox(width: 8),
        VolumeSeg(
          width: 58,
          base: 72,
          radius: 24,
          bg: ba(0.22),
          fill: white,
          onCover: true,
        ),
        const SizedBox(width: 8),
        Tap(
          tip: ExtStrings.of(context.l10n.localeName).connectButtonTooltip,
          tipOnCover: true,
          onTap: () => showConnectModal(context, app),
          builder: (_, h, p) => CoverGlass(
            hover: h,
            duration: fast,
            width: 58,
            height: 72,
            color: h ? ba(0.42) : ba(0.22),
            child: Center(
              child: PressScale(
                pressed: p,
                down: 0.86,
                child: ConnectGlyph(
                  size: 22,
                  color: c.isControllingRemote ? accent : white,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        // More: sleep timer and so on; the menu opens upwards
        Builder(
          builder: (ctx) => _CoverSeg(
            icon: 'more',
            tip: context.l10n.actionMore,
            color: white,
            onTap: () {
              final box = ctx.findRenderObject() as RenderBox;
              showMenu(
                ctx,
                // No room on the right: align the menu's right edge with the button's
                box.localToGlobal(Offset(box.size.width + 2, -6)),
                npMoreMenu(ctx),
                above: true,
              );
            },
          ),
        ),
      ],
    );
  }
}

class _CoverSeg extends StatelessWidget {
  const _CoverSeg({
    required this.icon,
    required this.tip,
    required this.color,
    required this.onTap,
    this.dot = false,
    this.pop,
  });
  final String icon, tip;
  final Color color;
  final bool dot;
  final bool? pop;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Widget ico = Ico(icon, size: 24, color: color);
    if (pop != null) {
      ico = TweenAnimationBuilder<double>(
        key: ValueKey(pop),
        tween: Tween(begin: pop! ? 1.4 : 0.8, end: 1),
        duration: const Duration(milliseconds: 420),
        curve: bouncy,
        builder: (_, s, c) => Transform.scale(scale: s, child: c),
        child: ico,
      );
    }
    return Tap(
      tip: tip,
      tipOnCover: true,
      onTap: onTap,
      builder: (_, h, p) => CoverGlass(
        hover: h,
        duration: fast,
        width: 58,
        height: 72,
        color: h ? ba(0.42) : ba(0.22),
        child: Stack(
          alignment: Alignment.center,
          children: [
            PressScale(pressed: p, down: 0.86, child: ico),
            Positioned(
              top: 54,
              child: AnimatedScale(
                scale: dot ? 1 : 0,
                duration: const Duration(milliseconds: 260),
                curve: bouncy,
                child: Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WhiteControls extends StatelessWidget {
  const _WhiteControls();

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final c = app.connect;
    final isRemote = c.shouldShowRemotePlayer;
    final isPlaying = isRemote ? c.remotePlaying : app.playing;
    Widget b(
      String icon,
      String tip,
      double size,
      double w,
      VoidCallback onTap,
    ) => Tap(
      tip: tip,
      tipOnCover: true,
      onTap: onTap,
      // Sketch component NP Bar "Button Hover": 58×72, radius 24, #000 12%
      builder: (_, h, p) => AnimatedContainer(
        duration: fast,
        width: w,
        height: 72,
        alignment: Alignment.center,
        decoration: squircle(24, color: h ? ba(0.12) : ba(0)),
        child: PressScale(
          pressed: p,
          down: 0.86,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            transitionBuilder: (c, a) => ScaleTransition(
              scale: a,
              child: FadeTransition(opacity: a, child: c),
            ),
            child: Ico(icon, key: ValueKey(icon), size: size, color: darkInk),
          ),
        ),
      ),
    );
    return CoverGlass(
      width: 174,
      height: 72,
      clip: true,
      light: true,
      color: white,
      child: Row(
        children: [
          b(
            'previous',
            context.l10n.actionPrev,
            28,
            58,
            isRemote ? c.remotePrev : app.prev,
          ),
          b(
            isPlaying ? 'pause' : 'play',
            isPlaying ? context.l10n.actionPause : context.l10n.actionPlay,
            36,
            58,
            isRemote ? c.remoteTogglePlay : app.togglePlay,
          ),
          b(
            'next',
            context.l10n.actionNext,
            28,
            58,
            isRemote ? c.remoteNext : app.next,
          ),
        ],
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress();

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final c = app.connect;
    final fill = GlassSurface.enabled(context) ? wa(.7) : white;
    if (c.shouldShowRemotePlayer) {
      return SizedBox(
        height: 72,
        child: LayoutBuilder(
          builder: (context, box) {
            final w = box.maxWidth;
            final prog = c.remoteProgress;
            final duration = c.remoteDurationSec;
            Widget labels(Color col) => Stack(
              children: [
                Positioned(
                  left: 25,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: tx(
                      fmtTime(c.remotePositionSec),
                      14,
                      w: w700,
                      c: col,
                      tnum: true,
                    ),
                  ),
                ),
                Positioned(
                  right: 24,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: tx(
                      fmtTime(duration),
                      14,
                      w: w700,
                      c: col,
                      tnum: true,
                    ),
                  ),
                ),
              ],
            );
            return Scrubber(
              onChanged: (_) {},
              onCommit: (at) {
                if (duration > 0) c.remoteSeek(at * duration);
              },
              builder: (_, at, dragging) {
                final shownProg = dragging && at != null ? at : prog;
                return ClipRSuperellipse(
                  borderRadius: BorderRadius.circular(24),
                  child: CoverGlass(
                    track: true,
                    color: ba(0.22),
                    child: Stack(
                      children: [
                        Positioned(
                          left: 0,
                          top: 0,
                          bottom: 0,
                          width: w * shownProg,
                          child: Container(color: fill),
                        ),
                        Positioned.fill(child: labels(white)),
                        Positioned(
                          left: 0,
                          top: 0,
                          bottom: 0,
                          width: w * shownProg,
                          child: ClipRect(
                            child: OverflowBox(
                              alignment: Alignment.centerLeft,
                              minWidth: w,
                              maxWidth: w,
                              child: labels(darkInk),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      );
    }
    return SizedBox(
      height: 72,
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          return ValueListenableBuilder<double>(
            valueListenable: app.pos,
            builder: (context, _, _) {
              final prog = app.progress;
              final duration = app.playbackDuration;
              Widget labels(Color c) => Stack(
                children: [
                  Positioned(
                    left: 25,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: tx(
                        fmtTime(app.position),
                        14,
                        w: w700,
                        c: c,
                        tnum: true,
                      ),
                    ),
                  ),
                  Positioned(
                    right: 24,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: tx(
                        fmtTime(duration),
                        14,
                        w: w700,
                        c: c,
                        tnum: true,
                      ),
                    ),
                  ),
                ],
              );
              return Scrubber(
                onChanged: app.scrub,
                onCancel: app.cancelScrub,
                onCommit: app.seek,
                builder: (_, at, dragging) => TipAnchor(
                  text: fmtTime((at ?? 0) * duration),
                  show: at != null && !dragging,
                  onCover: true,
                  dx: (at ?? 0) * w,
                  child: ClipRSuperellipse(
                    borderRadius: BorderRadius.circular(24),
                    child: CoverGlass(
                      track: true,
                      color: ba(0.22),
                      child: Stack(
                        children: [
                          if (activeTheme.scrubberStyle ==
                              ThemeScrubberStyle.thin) ...[
                            Positioned(
                              left: 16,
                              right: 16,
                              bottom: 10,
                              height: 2,
                              child: Container(color: wa(0.22)),
                            ),
                            Positioned(
                              left: 16,
                              bottom: 10,
                              height: 2,
                              width: math.max(0.0, (w - 32) * prog),
                              child: Container(color: accent),
                            ),
                          ] else if (activeTheme.scrubberStyle ==
                              ThemeScrubberStyle.pill) ...[
                            Positioned(
                              left: 0,
                              top: 0,
                              bottom: 0,
                              width: w * prog,
                              child: Container(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      accent.withValues(alpha: 0.78),
                                      accent,
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ] else ...[
                            Positioned(
                              left: 0,
                              top: 0,
                              bottom: 0,
                              width: w * prog,
                              child: Container(color: fill),
                            ),
                          ],
                          if (at != null && !dragging && at > prog)
                            Positioned(
                              left: w * prog,
                              top: 0,
                              bottom: 0,
                              width: w * (at - prog),
                              child: Container(color: wa(0.25)),
                            ),
                          if (dragging)
                            Positioned(
                              left: w * prog - 1,
                              top: 14,
                              bottom: 14,
                              width: 2,
                              child: Container(
                                decoration: squircle(1, color: accent),
                              ),
                            )
                          else if (at != null)
                            Positioned(
                              left: w * at - 1,
                              top: 0,
                              bottom: 0,
                              width: 2,
                              child: Container(color: white),
                            ),
                          // Time is drawn in two layers: white text underneath; black text is shown only where the white progress bar
                          // covers it. When the progress edge falls in the middle of a digit, the digit is half black, half white.
                          Positioned.fill(child: labels(white)),
                          if (activeTheme.scrubberStyle ==
                              ThemeScrubberStyle.bar)
                            Positioned(
                              left: 0,
                              top: 0,
                              bottom: 0,
                              width: w * prog,
                              child: ClipRect(
                                child: OverflowBox(
                                  alignment: Alignment.centerLeft,
                                  minWidth: w,
                                  maxWidth: w,
                                  child: labels(darkInk),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _ImmersiveBackdrop extends StatelessWidget {
  const _ImmersiveBackdrop({required this.coverId});
  final String coverId;

  @override
  Widget build(BuildContext context) {
    final blur = !activeTheme.reducedBlurMode && !appRenderPaused;
    Widget img = Image(
      image: coverImage(coverId),
      fit: BoxFit.cover,
      filterQuality: FilterQuality.low,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
    if (blur) {
      img = ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 44, sigmaY: 44),
        child: img,
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        Opacity(opacity: 0.42, child: img),
        ColoredBox(
          color: P.ground.withValues(
            alpha: (1.0 - activeTheme.paletteMixStrength * 0.4).clamp(
              0.3,
              0.72,
            ),
          ),
        ),
      ],
    );
  }
}

class _VinylDisc extends StatefulWidget {
  const _VinylDisc({
    required this.coverId,
    required this.size,
    required this.playing,
  });
  final String coverId;
  final double size;
  final bool playing;

  @override
  State<_VinylDisc> createState() => _VinylDiscState();
}

class _VinylDiscState extends State<_VinylDisc>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 22),
  );

  @override
  void initState() {
    super.initState();
    _syncSpin();
  }

  @override
  void didUpdateWidget(covariant _VinylDisc old) {
    super.didUpdateWidget(old);
    _syncSpin();
  }

  void _syncSpin() {
    if (widget.playing && !appRenderPaused) {
      if (!_spin.isAnimating) _spin.repeat();
    } else {
      if (_spin.isAnimating) _spin.stop();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final label = s * 0.44;
    return RotationTransition(
      turns: _spin,
      child: Container(
        width: s,
        height: s,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: const RadialGradient(
            colors: [
              Color(0xFF22201E),
              Color(0xFF100F0E),
              Color(0xFF1F1C19),
              Color(0xFF0A0908),
            ],
            stops: [0.0, 0.45, 0.72, 1.0],
          ),
          border: Border.all(color: wa(0.12), width: 2),
          boxShadow: [
            BoxShadow(
              color: ba(0.55),
              blurRadius: 56,
              offset: const Offset(0, 24),
              spreadRadius: -8,
            ),
          ],
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            for (final frac in const [0.88, 0.76, 0.64, 0.54])
              Container(
                width: s * frac,
                height: s * frac,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: wa(0.055), width: 1),
                ),
              ),
            ClipOval(
              child: Cover(widget.coverId, w: label, h: label, r: label / 2),
            ),
            Container(
              width: s * 0.055,
              height: s * 0.055,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF0D0C0B),
                border: Border.all(color: wa(0.28), width: 1.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
