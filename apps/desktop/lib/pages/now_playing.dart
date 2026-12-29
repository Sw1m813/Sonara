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
import '../ui/native_glass.dart';
import '../ui/now_playing_glass.dart';
import 'comments.dart';
import 'common.dart' show askName;
import 'links.dart';
import 'lyrics_geometry.dart';

// Give the list its own space for the hover background and hit testing.
// Text, lyrics and cover art still start at x = 40 on desktop.
const _npListInset = 10.0;

class NowPlayingPage extends StatelessWidget {
  const NowPlayingPage({super.key, this.transition});

  /// Shell overlay open/close animation driving the bottom bar pop-up transition.
  final Animation<double>? transition;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    return connectSelection(
      app.connect,
      select: (c) {
        if (!c.isControllingRemote) return null;
        final track = c.remoteTrack;
        final showQueue = track != null && app.npTab == NpTab.queue;
        // Keep the controller's throttled retry on every notification while
        // waiting for a queue, even if the visible selection stays the same.
        if (showQueue && c.remoteQueue.isEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            c.ensureRemoteQueueRequested();
          });
        }
        // Each incoming snapshot decodes a new track object. Compare the
        // values used by the artwork, metadata and seek preview instead.
        return (
          peer: c.connectedPeerId,
          track: track == null
              ? null
              : (
                  track.trackId,
                  track.title,
                  track.artist,
                  track.album,
                  track.coverUrl,
                  track.durationMs,
                ),
          playing: c.remotePlaying,
          shuffle: c.remoteShuffle,
          repeat: c.remoteRepeatMode,
          volume: c.remoteVolume,
          muted: c.remoteMuted,
          queue: showQueue ? c.remoteQueue : null,
          queueIndex: showQueue ? c.remoteQueueIndex : null,
          device: showQueue ? c.remoteDeviceLabel : null,
        );
      },
      builder: (_) {
        final c = app.connect;
        final isRemote = c.shouldShowRemotePlayer;
        final rt = c.remoteTrack;
        final t = isRemote && rt != null ? _remoteTrack(rt) : app.track;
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
          body = Padding(
            key: ValueKey('big-${t.key}'),
            padding: const EdgeInsets.only(left: _npListInset),
            child: _BigInfo(track: t),
          );
        } else if (tab == NpTab.lyrics) {
          body = const Padding(
            key: ValueKey('lyrics'),
            padding: EdgeInsets.only(left: _npListInset, top: 232),
            child: _Lyrics(),
          );
        } else if (tab == NpTab.comments) {
          body = Padding(
            key: ValueKey('comments-${t.key}'),
            padding: const EdgeInsets.only(left: _npListInset, top: 228),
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
          final rq = c.remoteQueue.map(_remoteTrack).toList(growable: false);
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
                      onTap: () => _saveQueueFlow(context, app, es),
                      builder: (_, h, _) => CoverGlass(
                        capsule: capsuleControlsOf(context),
                        radius: 8,
                        hover: h,
                        height: 26,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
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
                left: _npListInset,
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

        return _NpBackdrop(
          coverId: t.cover,
          child: ClipRect(
            child: LayoutBuilder(
              builder: (context, box) => Stack(
                children: [
                  _Art(
                    track: t,
                    playing: isRemote ? c.remotePlaying : app.playing,
                    back: isRemote ? false : app.skippedBack,
                    stageSize: box.biggest,
                  ),
                  const Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: 80,
                    child: DragWindow(),
                  ),
                  Positioned(
                    left: 40 - _npListInset,
                    top: 0,
                    bottom: 110,
                    width: 780 + _npListInset,
                    child: left,
                  ),
                  const _TopBar(),
                  Positioned(
                    left: _BottomBar.inset(box.maxWidth),
                    right: _BottomBar.inset(box.maxWidth),
                    bottom: NativeGlass.supported ? 32 : 28,
                    height: 240,
                    child: _TransportPopTransition(
                      animation: transition,
                      child: TipScope(
                        child: LiquidGlassSiblings(
                          child: _BottomBar(remoteTrack: isRemote ? rt : null),
                        ),
                      ),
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
    final radius = activeTheme.hasCoverRadiusOverride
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
                              width: PlayerBarMetrics.height,
                              height: PlayerBarMetrics.height,
                              decoration: buttonDecoration(
                                context,
                                PlayerBarMetrics.radius,
                                color: ba(0.35),
                              ),
                              alignment: Alignment.center,
                              child: Ico(
                                playing ? 'pause' : 'play',
                                size: 28,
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

Track _remoteTrack(ConnectTrackRef rt) => Track(
  title: rt.title,
  artist: rt.artist,
  album: rt.album,
  cover: rt.coverUrl,
  seconds: (rt.durationMs / 1000).round(),
);

Future<void> _saveQueueFlow(
  BuildContext context,
  AppState app,
  ExtStrings es,
) async {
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
}

class _TopBar extends StatelessWidget {
  const _TopBar();

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final l = context.l10n;
    final t = app.track;
    final sp = app.audioPro.signalPath;
    final compact = NativeGlass.supported;
    final pills = <Widget>[
      CoverPill(
        compact: compact,
        label: l.npTitle,
        active: app.npTab == NpTab.lyrics && !t.mv,
        enabled: !t.mv,
        onTap: () => app.setNpTab(NpTab.lyrics),
      ),
      if (app.canComments)
        CoverPill(
          compact: compact,
          label: l.npComments,
          active: app.npTab == NpTab.comments,
          onTap: () => app.setNpTab(NpTab.comments),
        ),
      CoverPill(
        compact: compact,
        label: l.miniQueue,
        active:
            t.mv ||
            app.npTab == NpTab.queue ||
            (app.npTab == NpTab.similar && !app.canSimilar) ||
            (app.npTab == NpTab.comments && !app.canComments),
        onTap: () => app.setNpTab(NpTab.queue),
      ),
      if (app.canSimilar)
        CoverPill(
          compact: compact,
          label: l.npSimilar,
          active: app.npTab == NpTab.similar && !t.mv,
          onTap: () => app.setNpTab(NpTab.similar),
        ),
      CoverPill(
        compact: compact,
        label: sp.isBitPerfect
            ? 'Bit-Perfect'
            : (sp.isLosslessCodec ? 'Lossless' : 'Signal'),
        active: sp.isBitPerfect,
        onTap: () => showSignalPathDialog(context, app),
      ),
    ];
    return Positioned(
      left: 0,
      right: 0,
      top: 32,
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, p) in pills.indexed) ...[
              if (i > 0) SizedBox(width: compact ? PlayerBarMetrics.gap : 8),
              p,
            ],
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
      left: _npListInset,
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
  const _BigInfo({required this.track});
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
  static const _big = 40.0;
  static const _subBig = 18.0;
  static const _gap = 36.0;
  static const _anchorRatio = .30;

  /// Scrolling with the wheel / trackpad enters "browsing": every line is small, the layout doesn't depend on the current line,
  /// and the position [_abs] follows only gestures; the line being sung keeps advancing, distinguished only by highlight.
  /// After 3 seconds without input it returns to following, and the current line grows again.
  bool _scrolling = false;
  double _abs = 0;
  Timer? _back;

  // Keep translated rows inside the hit-test bounds between updates of
  // the visible window. This must stay smaller than the overscan.
  static const _travel = 180.0;
  bool _dragging = false;
  final _browseOffset = ValueNotifier<double>(0);
  LyricsGeometry? _geometry;
  double _laidOutOffset = 0;

  // Trackpad momentum after release: decelerate with friction from the velocity before release.
  late final Ticker _fling = createTicker(_onFling);
  Simulation? _sim;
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
    if (_scrolling && !identical(app.lyricLines, _posLines)) {
      _back?.cancel();
      _stopFling();
      _scrolling = _dragging = false;
    }
    if (identical(app, _posApp)) return;
    _posApp?.uiPos.removeListener(_onPosition);
    _posApp = app;
    app.uiPos.addListener(_onPosition);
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
    _posApp?.uiPos.removeListener(_onPosition);
    _back?.cancel();
    _fling.dispose();
    _browseOffset.dispose();
    super.dispose();
  }

  void _moveTo(double offset, {bool entering = false}) {
    _abs = offset;
    // Translate the row layer between changes to the visible window.
    _browseOffset.value = offset;
    if (!entering && (offset - _laidOutOffset).abs() < _travel) return;
    setState(() {});
  }

  void _scheduleResume() {
    _back?.cancel();
    if (_scrolling && !_dragging && _sim == null) {
      _back = Timer(const Duration(seconds: 3), _resume);
    }
  }

  void _onFling(Duration t) {
    final sim = _sim;
    if (sim == null || !mounted) return;
    final s = t.inMicroseconds / 1e6;
    final x = sim.x(s).clamp(_min, _max).toDouble();
    final done =
        sim.isDone(s) || (sim is! WheelGlide && (x == _min || x == _max));
    _moveTo(x);
    if (done) {
      _stopFling();
      _scheduleResume();
    }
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
    scroll(dy);
  }

  void _panEnd([double? velocity]) {
    _dragging = false;
    // Pausing for a moment before releasing doesn't count as a fling
    final idle = DateTime.now().difference(_lastMove).inMilliseconds > 80;
    _vel = velocity ?? (idle ? 0 : _vel);
    if (!_scrolling ||
        _vel.abs() < 80 ||
        MediaQuery.disableAnimationsOf(context)) {
      _scheduleResume();
      return;
    }
    // Decelerate a bit faster; stop below 20px/s so the tail doesn't drag on
    _sim = FrictionSimulation(
      0.03,
      _abs,
      _vel.clamp(-4800.0, 4800.0),
      tolerance: const Tolerance(velocity: 20, distance: 0.5),
    );
    _vel = 0;
    _fling.start();
  }

  void _scrollBy(
    double dy,
    double from,
    double min,
    double max, {
    bool wheel = false,
  }) {
    _back?.cancel();
    _min = min;
    _max = max;
    final entering = !_scrolling;
    if (entering) _abs = from.clamp(min, max);
    _scrolling = true;
    if (wheel && !MediaQuery.disableAnimationsOf(context)) {
      final sim = _sim;
      final base = sim is WheelGlide && (sim.target - _abs) * dy > 0
          ? sim.target
          : _abs;
      final target = (base + dy).clamp(min, max);
      if (sim is WheelGlide && target == sim.target) return;
      if (target != _abs) {
        if (entering) _moveTo(_abs, entering: true);
        if (sim is WheelGlide && sim.canContinue) {
          sim.retarget(_abs, target);
        } else {
          _stopFling();
          _sim = WheelGlide(_abs, target);
          _fling.start();
        }
        return;
      }
    }
    _stopFling();
    _moveTo((_abs + dy).clamp(min, max), entering: entering);
    if (!_dragging) _scheduleResume();
  }

  void _resume() {
    _back?.cancel();
    _stopFling();
    _dragging = false;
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
        final maxW = math.min(760.0, box.maxWidth);
        final useCustomFontSize = activeTheme.hasLyricsFontSizeOverride;
        final useCustomLineHeight = activeTheme.hasLyricsLineHeightOverride;
        final effBig = useCustomFontSize
            ? activeTheme.lyricsFontSize.clamp(18.0, 56.0)
            : _big;
        final spec = LyricsGeometrySpec(
          lines: ls,
          mode: mode,
          maxWidth: maxW,
          maxActiveHeight:
              box.maxHeight * (_LyricMask.fadeEnd - _LyricMask.fadeStart) -
              _LyricMask.bottomInset,
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
          big: effBig,
          subBig: useCustomFontSize
              ? (effBig * activeTheme.translationScale).clamp(12.0, 32.0)
              : _subBig,
          lineHeight: useCustomLineHeight ? activeTheme.lyricsLineHeight : 1.1,
          fontFamily: activeTheme.lyricsFontFamily ?? activeTheme.uiFontFamily,
          fontFamilyFallback: activeTheme.resolvedLyricsFontFallback,
          fontScale: activeTheme.fontScale,
          letterSpacing: activeTheme.letterSpacingOffset,
          weightOffset: activeTheme.weightOffset,
          gap: useCustomLineHeight
              ? (_gap * (activeTheme.lyricsLineHeight / 1.28)).clamp(12.0, 56.0)
              : _gap,
        );
        final lastLine = playing >= 0 ? playing : app.lyricAnchorIndex;
        final anchorRow = math.max(0, lastLine);
        // Keep the gesture's coordinate system even if playback seeks to
        // another verse. On release follow the new active line directly.
        final previous = _geometry;
        final geometry = _geometry = _scrolling && previous?.spec == spec
            ? previous!
            : lyricsGeometryFor(spec, anchor: anchorRow);
        final activeRow = _scrolling ? -1 : playing;
        // A wrapped translation can be taller than the space below the
        // usual anchor. Keep the active block out of both edge fades.
        final anchor = box.maxHeight * _anchorRatio;
        final followAnchor = _scrolling || playing < 0
            ? anchor
            : (box.maxHeight * _LyricMask.fadeEnd -
                      geometry.height(anchorRow, activeRow: playing) -
                      _LyricMask.bottomInset)
                  .clamp(box.maxHeight * _LyricMask.fadeStart, anchor);
        final requested = _scrolling
            ? _abs
            : geometry.top(anchorRow, activeRow: playing) - followAnchor;
        const margin = 280.0;
        geometry.cover(
          requested - margin,
          requested + box.maxHeight + margin,
          activeRow: activeRow,
        );
        final minOff = geometry.atStart
            ? geometry.top(0, activeRow: -1) -
                  (box.maxHeight * _LyricMask.fadeStart + 24)
            : double.negativeInfinity;
        final last = geometry.lineCount - 1;
        var maxOff = double.infinity;
        if (geometry.atEnd) {
          final lastTop = geometry.top(last, activeRow: -1);
          // A long final translation can extend below the fade even in
          // browse mode. Allow scrolling all the way to the last word.
          final end = math.max(
            lastTop - anchor,
            lastTop +
                geometry.height(last, activeRow: -1) -
                box.maxHeight * _LyricMask.fadeEnd +
                _LyricMask.bottomInset,
          );
          maxOff = math.max(minOff, end);
        }
        final offset = _scrolling ? requested.clamp(minOff, maxOff) : requested;
        if (_scrolling) {
          _abs = offset;
          _min = minOff;
          _max = maxOff;
        }
        _laidOutOffset = offset;
        void scroll(double dy, {bool wheel = false}) => _scrollBy(
          dy,
          _scrolling
              ? _abs
              : geometry.top(anchorRow, activeRow: -1) - followAnchor,
          minOff,
          maxOff,
          wheel: wheel,
        );

        final overscan = math.max(
          margin,
          geometry.maxActiveDelta + geometry.maxBrowseHeight + spec.gap + 80,
        );
        final window = geometry.visibleWindow(
          activeRow: activeRow,
          offset: offset,
          viewportHeight: box.maxHeight,
          overscan: overscan,
        );

        // Let the glow and lifted glyphs paint into the page margins without
        // changing line breaks, alignment, or the scroll gesture area.
        final glowBleed = app.karaokeGlowEnabled
            ? KaraokeLyricText.glowBleed(app.karaokeGlowRadius)
            : 0.0;
        final gutter = math.max(40.0, glowBleed - (box.maxWidth - maxW));
        final maskWidth = box.maxWidth + 2 * gutter;
        final rows = Stack(
          clipBehavior: Clip.none,
          children: [
            const Positioned.fill(child: ColoredBox(color: Color(0x00000000))),
            for (var i = window.start; i < window.end; i++)
              _LyricPosition(
                key: ValueKey(i),
                browsing: _scrolling,
                width: maxW,
                top: _travel + geometry.top(i, activeRow: activeRow) - offset,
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
                  activeScale: geometry.activeScale(i),
                  subGap: spec.subGap,
                  onTap: () {
                    _resume();
                    app.seekLyric(i);
                  },
                ),
              ),
          ],
        );
        final list = OverflowBox(
          minWidth: maskWidth,
          maxWidth: maskWidth,
          // Include the glow in both cached layers, even during a scroll.
          child: RepaintBoundary(
            child: _LyricMask(
              child: OverflowBox(
                minHeight: box.maxHeight + 2 * _travel,
                maxHeight: box.maxHeight + 2 * _travel,
                child: ValueListenableBuilder<double>(
                  valueListenable: _browseOffset,
                  builder: (_, current, child) => Transform.translate(
                    offset: Offset(
                      0,
                      _scrolling ? offset - current.clamp(minOff, maxOff) : 0,
                    ),
                    child: child,
                  ),
                  child: RepaintBoundary(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: gutter),
                      child: rows,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        // Mouse and trackpad input use the wheel and pan-zoom handlers below.
        final interactive = GestureDetector(
          supportedDevices: const {PointerDeviceKind.touch},
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onVerticalDragDown: (_) {
            _stopFling();
            _back?.cancel();
          },
          onVerticalDragStart: (_) {
            _dragging = true;
          },
          onVerticalDragUpdate: (d) {
            if (d.delta.dy != 0) scroll(-d.delta.dy);
          },
          onVerticalDragEnd: (d) => _panEnd(-(d.primaryVelocity ?? 0)),
          onVerticalDragCancel: () => _panEnd(0),
          child: list,
        );
        return Listener(
          onPointerSignal: (e) {
            if (e is PointerScrollEvent && e.scrollDelta.dy != 0) {
              final dy = e.scrollDelta.dy;
              scroll(dy * 2.5, wheel: dy.abs() >= 24);
            }
          },
          onPointerPanZoomUpdate: (e) => _pan(-e.panDelta.dy * 2, scroll),
          onPointerPanZoomEnd: (_) => _panEnd(),
          child: interactive,
        );
      },
    );
  }
}

/// Move a line during follow/seek transitions without laying out the entire
/// stack on every frame. During a drag, moving the window's origin is just
/// a coordinate change; carry over the current animation without a jump.
class _LyricPosition extends ImplicitlyAnimatedWidget {
  _LyricPosition({
    required super.key,
    required this.top,
    required this.width,
    required this.browsing,
    required this.child,
  }) : super(
         duration: Duration(milliseconds: browsing ? 520 : 700),
         curve: browsing ? Curves.easeOutCubic : const SpringCurve(bounce: .08),
       );

  final double top, width;
  final bool browsing;
  final Widget child;

  @override
  AnimatedWidgetBaseState<_LyricPosition> createState() =>
      _LyricPositionState();
}

class _LyricPositionState extends AnimatedWidgetBaseState<_LyricPosition> {
  Tween<double>? _y;

  @override
  void didUpdateWidget(_LyricPosition oldWidget) {
    if (oldWidget.browsing && widget.browsing && _y != null) {
      _y!.begin = _y!.begin! + widget.top - oldWidget.top;
      _y!.end = widget.top;
    }
    super.didUpdateWidget(oldWidget);
  }

  @override
  void forEachTween(TweenVisitor<dynamic> visitor) {
    _y = visitor(
      _y,
      widget.top,
      (v) => Tween<double>(begin: v as double),
    ) as Tween<double>?;
  }

  @override
  Widget build(BuildContext context) => Positioned(
    top: 0,
    left: 0,
    width: widget.width,
    child: Transform.translate(
      offset: Offset(0, _y!.evaluate(animation)),
      child: widget.child,
    ),
  );
}

class _LyricMask extends StatelessWidget {
  const _LyricMask({required this.child});

  static const fadeStart = .08;
  static const fadeEnd = .86;
  static const bottomInset = 4.0;
  final Widget child;

  @override
  Widget build(BuildContext context) => ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (r) => LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [ba(0), black, black, ba(0)],
      stops: const [0, fadeStart, fadeEnd, 1],
    ).createShader(r),
    child: ClipRect(child: child),
  );
}

TextAlign? get _lyricAlignment =>
    activeTheme.hasLyricsAlignOverride ? activeTheme.lyricsAlign : null;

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
    required this.activeScale,
    required this.subGap,
    required this.onTap,
  });

  final LyricLine? line;
  final String main;
  final String? sub;
  final int distance;

  final bool current, browsing;

  /// Font size of the current line; other lines use the same layout, with lyrics scaled to [small] and translations to [subSmall].
  final double size, subSize, small, subSmall, activeScale;

  /// Fixed space between the main text and its translation.
  final double subGap;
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
    final align = _lyricAlignment;
    final lineHeight = activeTheme.hasLyricsLineHeightOverride
        ? activeTheme.lyricsLineHeight
        : 1.1;
    final scaleOrigin = switch (align) {
      TextAlign.center => Alignment.topCenter,
      TextAlign.right => Alignment.topRight,
      _ => Alignment.topLeft,
    };
    final effLyricsAccent = accent;
    const baseLyricText = white;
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
    final text = current && lyricLine != null
        ? KaraokeLyricText(
            line: lyricLine,
            text: main,
            textAlign: align,
            style: lyricStyle,
            activeColor: lyricColor,
            inactiveColor: baseLyricText.withValues(alpha: 0.42),
          )
        : CjkText(main, textAlign: align, style: lyricStyle);
    final s = sub;
    final translation = s == null
        ? null
        : CjkText(
            s,
            textAlign: align,
            style: tsLyrics(subSize, w: w700, c: wa(0.85), h: 1.3),
          );
    final maxBlur = activeTheme.hasInactiveLyricsBlurOverride
        ? activeTheme.inactiveLyricsBlur
        : 0.0;
    final rawBlurSigma =
        !current &&
            !browsing &&
            !appRenderPaused &&
            !activeTheme.reducedBlurMode &&
            maxBlur > 0.1
        ? maxBlur * (distance.clamp(0, 3) / 3.0)
        : 0.0;
    final blurSigma = (rawBlurSigma * 2).round() / 2.0;
    final blur = blurSigma > 0.1
        ? ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma)
        : null;

    // Reuse both text widgets and their layout while the scale changes.
    final row = TweenAnimationBuilder<double>(
      tween: Tween(end: current ? 1 : 0),
      duration: const Duration(milliseconds: 520),
      curve: Curves.easeOutCubic,
      builder: (_, k, _) {
        final km = small + (activeScale - small) * k;
        final animating = k > 0 && k < 1;
        // Transform changes the ink size only. Account for that scale in
        // layout too, so the translation stays inside the hit and blur bounds.
        Widget scaled(Widget child, double scale) => Align(
          alignment: scaleOrigin,
          heightFactor: scale,
          child: _crispScale(
            scale: scale,
            animating: animating,
            alignment: scaleOrigin,
            child: child,
          ),
        );
        final lyric = scaled(text, km);
        final content = translation == null
            ? lyric
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  lyric,
                  SizedBox(height: subGap),
                  scaled(translation, subSmall + (activeScale - subSmall) * k),
                ],
              );
        if (blur == null) return content;
        return RepaintBoundary(
          child: ImageFiltered(imageFilter: blur, child: content),
        );
      },
    );
    return Tap(
      onTap: onTap,
      builder: (_, h, _) => AnimatedOpacity(
        duration: const Duration(milliseconds: 260),
        opacity: h && distance != 0 ? math.max(base, 0.75) : base,
        child: row,
      ),
    );
  }
}

/// Keep the karaoke state mounted at full size. Resting text can be drawn
/// directly without the intermediate image used to filter a moving line.
Widget _crispScale({
  required double scale,
  required Alignment alignment,
  required Widget child,
  required bool animating,
}) {
  final fullSize = (scale - 1.0).abs() <= 0.001;
  return Transform.scale(
    scale: fullSize ? 1.0 : scale,
    alignment: alignment,
    filterQuality: animating && !fullSize ? FilterQuality.high : null,
    child: child,
  );
}

// ───────────── Queue / Similar songs ─────────────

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
    final wide = items.any((t) => t.mv);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: _npListInset),
          child: Row(
            children: [
              Expanded(
                child: tx(label, 13, w: w700, f: F.semi, c: wa(0.6)),
              ),
              ?trailing,
            ],
          ),
        ),
        const SizedBox(height: 14),
        Expanded(
          child: items.isEmpty
              ? Padding(
                  padding: const EdgeInsets.only(left: _npListInset, top: 12),
                  child: tx(empty, 15, w: w600, c: wa(0.5)),
                )
              : Padding(
                  padding: const EdgeInsets.only(right: _npListInset),
                  child: ScrollEdgeFade(
                    child: ScrollConfiguration(
                      behavior: const NoBars(),
                      child: ListView.builder(
                        padding: const EdgeInsets.only(bottom: 40),
                        itemCount: items.length,
                        itemBuilder: (context, i) => FadeIn(
                          delay: math.min(i, 8) * 30,
                          child: _NpRow(
                            track: items[i],
                            wide: wide,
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
        padding: const EdgeInsets.symmetric(horizontal: _npListInset),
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
                            decoration: buttonDecoration(
                              context,
                              8,
                              color: ba(0.4),
                            ),
                            alignment: Alignment.center,
                            child: const Ico('play', size: 18, color: white),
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
  const _BottomBar({required this.remoteTrack});
  final ConnectTrackRef? remoteTrack;

  static double get height =>
      NativeGlass.supported ? PlayerBarMetrics.height : 50.0;
  static double buttonWidth(BuildContext context) =>
      NativeGlass.supported ? PlayerBarMetrics.buttonWidth(context) : height;
  static double radius(BuildContext context) => NativeGlass.supported
      ? PlayerBarMetrics.radius
      : resolveRadius(
          capsuleControlsOf(context) ? height / 2 : 16,
          isCard: true,
        ).clamp(0.0, height / 2);

  // Match the player stage, including when the desktop window is resized.
  // Preserve room for the time labels at narrow widths and cap the reach
  // between the outermost controls on wide monitors.
  static double inset(double width) {
    if (NativeGlass.supported) return 40;
    final span = (width * .78).clamp(760.0, 1360.0);
    return math.max(40, (width - span) / 2);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final ink = TransportBackdrop.iconColor(context);
    final l = context.l10n;
    // Only the seek bar and clocks follow the remote position. Keep the
    // preview alive across snapshots of the same track.
    final remote = remoteTrack;
    final progress = remote == null
        ? const _Progress()
        : connectSelection(
            app.connect,
            select: (c) => (c.remotePositionSec, c.remoteDurationSec),
            builder: (_) => _Progress(
              key: ValueKey((
                app.connect.connectedPeerId,
                remote.trackId,
                remote.title,
              )),
            ),
          );
    return LayoutBuilder(
      builder: (context, box) {
        final native = NativeGlass.supported;
        final width = buttonWidth(context);
        final spacing = native
            ? PlayerBarMetrics.gap
            : box.maxWidth < 940
            ? 6.0
            : 8.0;
        final slot = (box.maxWidth / 23).clamp(36.0, 46.0);
        final gap = SizedBox(width: spacing);
        Widget panel(String name, Widget child) => SizedBox(
          width: width,
          height: height,
          child: _BarPanel(key: ValueKey('np-$name-panel'), child: child),
        );
        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            panel(
              'collapse',
              _BarButton(
                icon: 'chevron-down',
                width: width,
                tip: context.l10n.actionCollapse,
                color: ink,
                onTap: app.closeNowPlaying,
              ),
            ),
            gap,
            Expanded(
              // Paint the fill after its neighbors so the glass buttons never
              // sample the moving edge, even in the last pixels of a track.
              child: Row(
                textDirection: Directionality.of(context) == TextDirection.ltr
                    ? TextDirection.rtl
                    : TextDirection.ltr,
                children: [
                  _TransportControls(slot: slot, spacing: spacing),
                  gap,
                  Expanded(child: RepaintBoundary(child: progress)),
                ],
              ),
            ),
            gap,
            panel(
              'heart',
              _BarButton(
                icon: app.isLiked ? 'heart-filled' : 'heart',
                width: width,
                tip: app.isLiked ? l.actionUnlike : l.actionLike,
                color: app.isLiked ? heart : ink,
                onTap: app.toggleLike,
                pop: app.isLiked,
              ),
            ),
            gap,
            VolumeSeg(
              width: width,
              base: height,
              radius: radius(context),
              bg: native ? ba(.22) : ba(.64),
              fill: native ? white : wa(.16),
              onCover: true,
            ),
            gap,
            ConnectPanelAnchor(
              connect: app.connect,
              builder: (open) => panel(
                'connect',
                _BarButton(
                  icon: 'connect',
                  width: width,
                  tip: ExtStrings.of(l.localeName).connectButtonTooltip,
                  color: app.connect.isControllingRemote ? accent : ink,
                  onTap: open,
                ),
              ),
            ),
            gap,
            panel(
              'more',
              Builder(
                builder: (ctx) => _BarButton(
                  icon: 'more',
                  width: width,
                  tip: l.actionMore,
                  color: ink,
                  onTap: () {
                    final box = ctx.findRenderObject() as RenderBox;
                    showMenu(
                      ctx,
                      box.localToGlobal(Offset(box.size.width + 2, -6)),
                      npMoreMenu(ctx),
                      above: true,
                    );
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _BarPanel extends StatelessWidget {
  const _BarPanel({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final radius = _BottomBar.radius(context);
    if (NativeGlass.supported) {
      return CoverGlass(
        capsule: capsuleControlsOf(context),
        height: _BottomBar.height,
        width: _BottomBar.buttonWidth(context),
        radius: radius,
        color: ba(.22),
        child: child,
      );
    }
    if (NowPlayingGlass.enabled(context)) {
      return NowPlayingGlass(radius: radius, isPanel: true, child: child);
    }
    if (GlassSurface.enabled(context)) {
      return GlassSurface(
        tint: const Color(0xff000000),
        dark: true,
        cornerRadius: radius,
        interactive: false,
        child: child,
      );
    }
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: ba(.64),
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: wa(.12)),
        ),
      ),
      child: child,
    );
  }
}

class _BarButton extends StatelessWidget {
  const _BarButton({
    required this.icon,
    required this.width,
    required this.tip,
    required this.color,
    required this.onTap,
    this.size = 20,
    this.dot = false,
    this.pop,
    this.primary = false,
  });
  final String icon, tip;
  final double width, size;
  final Color color;
  final bool dot, primary;
  final bool? pop;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = TransportBackdrop.iconColor(context);
    Widget glyph = icon == 'connect'
        ? ConnectGlyph(size: size, color: color)
        : Ico(
            icon,
            key: ValueKey(icon),
            size: NativeGlass.supported ? 24 : size,
            color: color,
          );
    if (pop != null) {
      glyph = TweenAnimationBuilder<double>(
        key: ValueKey(pop),
        tween: Tween(begin: pop! ? 1.4 : .8, end: 1),
        duration: const Duration(milliseconds: 420),
        curve: bouncy,
        builder: (_, s, child) => Transform.scale(scale: s, child: child),
        child: glyph,
      );
    } else if (primary) {
      glyph = AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        transitionBuilder: (child, animation) => ScaleTransition(
          scale: animation,
          child: FadeTransition(opacity: animation, child: child),
        ),
        child: glyph,
      );
    }
    final diameter = math.min(width - 4, NativeGlass.supported ? 48.0 : 40.0);
    final name = switch (icon) {
      'pause' => 'play',
      'heart-filled' => 'heart',
      'repeat-one' => 'repeat',
      _ => icon,
    };
    return Tap(
      key: ValueKey('np-desktop-$name'),
      tip: tip,
      tipOnCover: true,
      onTap: onTap,
      builder: (_, hover, pressed) {
        final fillColor = ink.withValues(
          alpha: pressed
              ? .18
              : hover
              ? .105
              : 0,
        );
        final btnR =
            (_BottomBar.radius(context) - (_BottomBar.height - diameter) / 2)
                .clamp(0.0, diameter / 2);
        final button = AnimatedContainer(
          duration: fast,
          width: diameter,
          height: diameter,
          alignment: Alignment.center,
          decoration: NativeGlass.supported
              ? buttonDecoration(context, diameter * .32, color: fillColor)
              : ShapeDecoration(
                  color: fillColor,
                  shape: RoundedSuperellipseBorder(
                    borderRadius: BorderRadius.circular(btnR),
                  ),
                ),
          child: PressScale(pressed: pressed, down: .86, child: glyph),
        );
        return SizedBox(
          width: width,
          height: _BottomBar.height,
          child: Stack(
            alignment: Alignment.center,
            children: [
              button,
              Positioned(
                bottom: NativeGlass.supported ? 14 : 6,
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
        );
      },
    );
  }
}

class _TransportPopTransition extends StatelessWidget {
  const _TransportPopTransition({required this.animation, required this.child});

  final Animation<double>? animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final anim = animation;
    if (anim == null) return child;
    return AnimatedBuilder(
      animation: anim,
      child: RepaintBoundary(child: child),
      builder: (context, inner) {
        final t = anim.value;
        final disabled = MediaQuery.disableAnimationsOf(context);
        final settled = disabled || t >= 0.999;
        // Emerge cleanly from center-bottom with a brisk spring pop-up after
        // the mini player has converged inward and sunk away.
        final q = settled ? 1.0 : ((t - 0.36) / 0.64).clamp(0.0, 1.0);
        final rise = settled ? 1.0 : Curves.easeOutBack.transform(q);
        final expand = settled ? 1.0 : Curves.easeOutCubic.transform(q);
        final opacity = settled
            ? 1.0
            : Curves.easeOut.transform((q * 1.75).clamp(0.0, 1.0));
        // Keep the wrapper tree shape constant so bar state never remounts.
        return IgnorePointer(
          ignoring: !settled && q <= 0.05,
          child: Transform.translate(
            offset: Offset(0, (1.0 - rise) * 44.0),
            child: Transform.scale(
              scaleX: 0.86 + 0.14 * expand,
              scaleY: 0.92 + 0.08 * expand,
              alignment: Alignment.bottomCenter,
              child: Opacity(opacity: opacity, child: inner),
            ),
          ),
        );
      },
    );
  }
}

class _TransportControls extends StatelessWidget {
  const _TransportControls({required this.slot, required this.spacing});
  final double slot;
  final double spacing;
  static const _playWidth = 50.0;
  static const _padding = 6.0;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final c = app.connect;
    final remote = c.shouldShowRemotePlayer;
    final shuffle = remote ? c.remoteShuffle : app.shuffle;
    final repeat = remote ? c.remoteRepeatMode : app.repeatMode;
    final playing = remote ? c.remotePlaying : app.playing;
    final ink = TransportBackdrop.iconColor(context);
    final muted = ink.withValues(alpha: .65);
    final l = context.l10n;
    final h = _BottomBar.height;
    final w = _BottomBar.buttonWidth(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: w,
          height: h,
          child: _BarPanel(
            key: const ValueKey('np-shuffle-panel'),
            child: _BarButton(
              icon: 'shuffle',
              width: w,
              tip: shuffle ? l.miniShuffleOn : l.actionShuffle,
              color: shuffle ? accent : muted,
              dot: shuffle,
              onTap: remote ? c.remoteToggleShuffle : app.toggleShuffle,
            ),
          ),
        ),
        SizedBox(width: spacing),
        if (NativeGlass.supported)
          const PlayerTransport(onCover: true)
        else
          SizedBox(
            height: h,
            width: slot * 2 + _playWidth + _padding * 2,
            child: _BarPanel(
              key: const ValueKey('np-control-panel'),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: _padding),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _BarButton(
                      icon: 'previous',
                      width: slot,
                      tip: l.actionPrev,
                      color: ink,
                      size: 24,
                      onTap: remote ? c.remotePrev : app.prev,
                    ),
                    _BarButton(
                      icon: playing ? 'pause' : 'play',
                      width: _playWidth,
                      tip: playing ? l.actionPause : l.actionPlay,
                      size: 28,
                      primary: true,
                      color: ink,
                      onTap: remote ? c.remoteTogglePlay : app.togglePlay,
                    ),
                    _BarButton(
                      icon: 'next',
                      width: slot,
                      tip: l.actionNext,
                      color: ink,
                      size: 24,
                      onTap: remote ? c.remoteNext : app.next,
                    ),
                  ],
                ),
              ),
            ),
          ),
        SizedBox(width: spacing),
        SizedBox(
          width: w,
          height: h,
          child: _BarPanel(
            key: const ValueKey('np-repeat-panel'),
            child: _BarButton(
              icon: repeat == LoopMode.one ? 'repeat-one' : 'repeat',
              width: w,
              tip: switch (repeat) {
                LoopMode.all => l.miniRepeatOn,
                LoopMode.one => l.miniRepeatOne,
                LoopMode.off => l.miniRepeatOff,
              },
              color: repeat != LoopMode.off ? accent : muted,
              dot: repeat != LoopMode.off,
              onTap: remote ? c.remoteToggleRepeat : app.toggleRepeat,
            ),
          ),
        ),
      ],
    );
  }
}

/// Keep layout invalidations from a playback tick inside the seek target.
class _GlassSeekTarget extends StatelessWidget {
  const _GlassSeekTarget({required this.remotePreview});
  final ValueNotifier<int?> remotePreview;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final c = app.connect;
    final remote = c.shouldShowRemotePlayer;
    final duration = remote ? c.remoteDurationSec : app.playbackDuration;

    Widget control(double width) => Scrubber(
      retainHoverOnRelease: false,
      onChanged: remote
          ? (at) => remotePreview.value = (at * duration).round()
          : app.scrub,
      onCancel: remote ? () => remotePreview.value = null : app.cancelScrub,
      onCommit: remote
          ? (at) {
              if (duration > 0) c.remoteSeek(at * duration);
              remotePreview.value = null;
            }
          : app.seek,
      builder: (_, at, dragging) {
        final progress = remote ? c.remoteProgress : app.progress;
        final fraction = dragging && at != null ? at : progress;
        final style = remote
            ? ThemeScrubberStyle.bar
            : activeTheme.scrubberStyle;
        return TipAnchor(
          text: fmtTime((at ?? 0) * duration),
          show: at != null && (!dragging || remote),
          onCover: true,
          dx: (at ?? 0) * width,
          child: NativeGlass.supported
              ? _FullWidthRail(
                  fraction: fraction,
                  hover: at,
                  dragging: dragging,
                  elapsed: remote
                      ? remotePreview.value?.toDouble() ?? c.remotePositionSec
                      : app.position,
                  duration: duration,
                  style: style,
                )
              : GlassSeekFill(
                  fraction: fraction,
                  style: style,
                  hover: dragging ? null : at,
                  dragging: dragging,
                  radius: _BottomBar.radius(context),
                ),
        );
      },
    );
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (_, box) => remote
            ? control(box.maxWidth)
            : PlaybackProgressBuilder(
                width: box.maxWidth,
                showTime: NativeGlass.supported,
                builder: (_) => control(box.maxWidth),
              ),
      ),
    );
  }
}

/// On macOS, the entire glass pane is the seek target. Both clocks are
/// painted twice so the moving edge can cut through a digit without losing
/// contrast against the filled portion of the track.
class _FullWidthRail extends StatelessWidget {
  const _FullWidthRail({
    required this.fraction,
    required this.hover,
    required this.dragging,
    required this.elapsed,
    required this.duration,
    required this.style,
  });
  final double fraction, elapsed, duration;
  final double? hover;
  final bool dragging;
  final ThemeScrubberStyle style;

  @override
  Widget build(BuildContext context) {
    final at = hover;
    final fill = GlassSurface.enabled(context) ? wa(.7) : white;
    Widget clocks(Color color) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (final time in [elapsed, duration])
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: tx(fmtTime(time), 12, w: w600, c: color, tnum: true),
              ),
            ),
        ],
      ),
    );
    return CoverGlass(
      radius: PlayerBarMetrics.radius,
      capsule: capsuleControlsOf(context),
      height: PlayerBarMetrics.height,
      track: true,
      color: ba(.22),
      child: LayoutBuilder(
        builder: (_, box) {
          final width = box.maxWidth;
          final edge = width * fraction;
          return Stack(
            children: [
              if (style == ThemeScrubberStyle.thin)
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 10,
                  height: 2,
                  child: ColoredBox(
                    color: wa(.22),
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: fraction,
                      child: ColoredBox(color: accent),
                    ),
                  ),
                )
              else
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: edge,
                  child: style == ThemeScrubberStyle.pill
                      ? DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [accent.withValues(alpha: .78), accent],
                            ),
                          ),
                        )
                      : ColoredBox(color: fill),
                ),
              if (at != null && !dragging && at > fraction)
                Positioned(
                  left: edge,
                  top: 0,
                  bottom: 0,
                  width: width * (at - fraction),
                  child: ColoredBox(color: wa(.25)),
                ),
              if (at != null)
                Positioned(
                  left: width * at - 1,
                  top: dragging ? 14 : 0,
                  bottom: dragging ? 14 : 0,
                  width: 2,
                  child: ColoredBox(color: dragging ? accent : white),
                ),
              Positioned.fill(child: clocks(white)),
              if (style == ThemeScrubberStyle.bar)
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: edge,
                  child: ClipRect(
                    child: OverflowBox(
                      alignment: Alignment.centerLeft,
                      minWidth: width,
                      maxWidth: width,
                      child: clocks(darkInk),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Overlay the clocks without taking any width away from the seek target.
class _Progress extends StatefulWidget {
  const _Progress({super.key});

  @override
  State<_Progress> createState() => _ProgressState();
}

class _ProgressState extends State<_Progress> {
  final _remotePreview = ValueNotifier<int?>(null);

  @override
  void dispose() {
    _remotePreview.dispose();
    super.dispose();
  }

  BoxDecoration get _clockShade => BoxDecoration(
    borderRadius: BorderRadius.all(Radius.circular(_BottomBar.radius(context))),
    gradient: const LinearGradient(
      colors: [
        Color(0x1e060811),
        Color(0x00060811),
        Color(0x00060811),
        Color(0x1e060811),
      ],
      stops: [0, .15, .85, 1],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final c = app.connect;
    final remote = c.shouldShowRemotePlayer;
    if (NativeGlass.supported) {
      return SizedBox(
        key: const ValueKey('np-seek-panel'),
        height: _BottomBar.height,
        child: _GlassSeekTarget(remotePreview: _remotePreview),
      );
    }
    final total = fmtTime(remote ? c.remoteDurationSec : app.playbackDuration);
    final ink = TransportBackdrop.iconColor(context);
    final style = ts(14, w: w600, c: ink, tnum: true).copyWith(
      shadows: [Shadow(color: ink == white ? darkInk : white, blurRadius: 3)],
    );

    Widget clock(String text, {bool secondary = false}) => Align(
      alignment: secondary ? Alignment.centerRight : Alignment.centerLeft,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: CjkText(
          text,
          style: secondary
              ? style.copyWith(color: ink.withValues(alpha: .8))
              : style,
          maxLines: 1,
          softWrap: false,
        ),
      ),
    );

    final clocks = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Row(
        textDirection: TextDirection.ltr,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: RepaintBoundary(
              key: const ValueKey('np-elapsed-clock'),
              child: remote
                  ? ValueListenableBuilder<int?>(
                      valueListenable: _remotePreview,
                      builder: (_, seconds, _) => clock(
                        fmtTime(seconds?.toDouble() ?? c.remotePositionSec),
                      ),
                    )
                  : LayoutBuilder(
                      // Isolate second ticks from the static glass backdrop.
                      builder: (_, _) => PlaybackProgressBuilder(
                        width: 0,
                        builder: (_) => clock(fmtTime(app.position)),
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: clock(total, secondary: true)),
        ],
      ),
    );

    return SizedBox(
      height: _BottomBar.height,
      child: _BarPanel(
        key: const ValueKey('np-seek-panel'),
        child: Stack(
          fit: StackFit.expand,
          children: [
            _GlassSeekTarget(remotePreview: _remotePreview),
            IgnorePointer(
              child: ink == white
                  ? DecoratedBox(decoration: _clockShade, child: clocks)
                  : clocks,
            ),
          ],
        ),
      ),
    );
  }
}

class _NpBackdrop extends StatelessWidget {
  const _NpBackdrop({required this.coverId, required this.child});
  final String coverId;
  final Widget child;

  @override
  Widget build(BuildContext context) => CoverTone(
    coverId: coverId,
    duration: const Duration(milliseconds: 1200),
    curve: Curves.easeInOut,
    builder: (context, pal) {
      final bg = pal.deep;
      final layers = <Widget>[
        if (activeTheme.hasLyricsBackdrop)
          const Positioned.fill(child: LyricsThemeBackdropLayer()),
        if (activeTheme.nowPlayingLayout == ThemeNowPlayingLayout.immersive &&
            coverId.isNotEmpty)
          Positioned.fill(
            child: IgnorePointer(child: _ImmersiveBackdrop(coverId: coverId)),
          ),
        Positioned.fill(child: child),
      ];
      return TransportBackdrop(
        light: false,
        child: ColoredBox(
          color: bg,
          child: Stack(fit: StackFit.expand, children: layers),
        ),
      );
    },
  );
}

class _ImmersiveBackdrop extends StatelessWidget {
  const _ImmersiveBackdrop({required this.coverId});
  final String coverId;

  @override
  Widget build(BuildContext context) {
    final blur = !activeTheme.reducedBlurMode && !appRenderPaused;
    // Downsample before sigma=44 blur: visually identical, ~40-100x less GPU bandwidth.
    Widget img = Image(
      image: ResizeImage.resizeIfNeeded(
        160,
        null,
        coverImage(coverId, px: 160),
      ),
      fit: BoxFit.cover,
      color: const Color(0x6BFFFFFF),
      colorBlendMode: BlendMode.modulate,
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
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          img,
          ColoredBox(
            color: P.ground.withValues(
              alpha: (1.0 - activeTheme.paletteMixStrength * 0.4).clamp(
                0.3,
                0.72,
              ),
            ),
          ),
        ],
      ),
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
    final disc = Container(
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
    );
    // Only the transform changes. Keep the cover, grooves and shadow in
    // their own retained layer and isolate the rotation from the page.
    return RepaintBoundary(
      child: RotationTransition(
        turns: _spin,
        child: RepaintBoundary(child: disc),
      ),
    );
  }
}
