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
import '../ui/smooth_scroll.dart' show WheelGlide;
import '../ui/modal_depth.dart' show AppModalLease, BackDismissRegistry;
import '../ui/now_playing_glass.dart';
import 'comments.dart';
import 'common.dart' show askName;
import 'links.dart';
import 'lyrics_geometry.dart';

class NowPlayingPage extends StatelessWidget {
  const NowPlayingPage({super.key, this.phoneController});
  final AnimationController? phoneController;

  @override
  Widget build(BuildContext context) {
    if (mobileLayout) {
      return PhonePlaybackGlassHost(
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(overscroll: false),
          child: _PhoneNowPlaying(controller: phoneController),
        ),
      );
    }
    final app = context.app;
    final t = app.track;
    final mv = t.mv;
    final noLyrics = !app.hasLyrics && !app.lyricsLoading && !mv;

    // When the source can't give similar songs (e.g. local music) this tab doesn't exist; stay on the queue
    var tab = app.npTab;
    if (tab == NpTab.similar && !app.canSimilar) tab = NpTab.queue;
    if (tab == NpTab.comments && !app.canComments) tab = NpTab.queue;
    if (mv && tab == NpTab.lyrics) tab = NpTab.queue;
    final big = tab == NpTab.lyrics && noLyrics;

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
    } else {
      body = Padding(
        key: const ValueKey('queue'),
        padding: const EdgeInsets.only(top: 228),
        child: _NpList(
          label: context.l10n.npUpNext,
          items: app.upNext,
          empty: context.l10n.npQueueEmpty,
          showDur: !mv,
          onTap: (i) => app.playQueueAt(app.index + 1 + i),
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
        return ColoredBox(
          color: pal.deep,
          child: ClipRect(
            child: LayoutBuilder(
              builder: (context, box) => Stack(
                children: [
                  if (t.cover.isNotEmpty && !activeTheme.hasLyricsBackdrop)
                    Positioned.fill(
                      child: _ImmersiveBackdrop(coverId: t.cover),
                    ),
                  if (activeTheme.hasLyricsBackdrop)
                    const Positioned.fill(child: LyricsThemeBackdropLayer()),
                  // Tilted cover / MV on the right (scales with the window, stays out of the lyrics area on the left, vertically centered)
                  _Art(
                    track: t,
                    playing: app.playing,
                    back: app.skippedBack,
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
            builder: (_, _, _) => Container(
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
  const _Lyrics({
    this.big = 40,
    this.subBig = 18,
    this.gap = 34,
    this.anchorRatio = 0.30,
    this.center = false,
  });

  final double big, subBig, gap, anchorRatio;
  final bool center;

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

  // Keep translated rows inside the hit-test bounds between updates of
  // the visible window. This must stay smaller than the overscan.
  static const _travel = 180.0;
  bool _dragging = false;
  final _browseOffset = ValueNotifier<double>(0);
  LyricsGeometry? _geometry;
  double _phoneAnchor = 0, _laidOutOffset = 0;
  int _selected = -1;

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
    // Translate the row layer between window changes. On phones the seek
    // indication additionally needs an update when a new line is selected.
    _browseOffset.value = offset;
    final geometry = mobileLayout ? _geometry : null;
    if (!entering &&
        (offset - _laidOutOffset).abs() < _travel &&
        (geometry == null ||
            _rowAtAnchor(
                  geometry,
                  offset + _phoneAnchor,
                  -1,
                  geometry.spec.small,
                ) ==
                _selected)) {
      return;
    }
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

  int _rowAtAnchor(
    LyricsGeometry geometry,
    double y,
    int activeRow,
    double small,
  ) {
    final start = geometry.rowAt(y, activeRow: activeRow);
    final last = geometry.lineCount - 1;
    var best = start;
    var bestDist = double.infinity;
    for (var i = math.max(0, start - 1); i <= math.min(last, start + 1); i++) {
      final centre =
          geometry.top(i, activeRow: activeRow) +
          geometry.mainHeight(i) * small / 2;
      final d = (centre - y).abs();
      if (d < bestDist) {
        bestDist = d;
        best = i;
      }
    }
    return best;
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
        final fontScale = mobileLayout ? 0.72 : 1.0;
        final useCustomFontSize = activeTheme.hasLyricsFontSizeOverride;
        final useCustomLineHeight = activeTheme.hasLyricsLineHeightOverride;
        final effBig = useCustomFontSize
            ? (activeTheme.lyricsFontSize * fontScale).clamp(18.0, 56.0)
            : widget.big;
        final spec = LyricsGeometrySpec(
          lines: ls,
          mode: mode,
          maxWidth: maxW,
          maxActiveHeight: mobileLayout
              ? double.infinity
              : box.maxHeight * (_LyricMask.fadeEnd - _LyricMask.fadeStart) -
                    _LyricMask.bottomInset,
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
          big: effBig,
          subBig: useCustomFontSize
              ? (effBig * activeTheme.translationScale).clamp(12.0, 32.0)
              : widget.subBig,
          lineHeight: useCustomLineHeight ? activeTheme.lyricsLineHeight : 1.1,
          fontFamily: activeTheme.lyricsFontFamily ?? activeTheme.uiFontFamily,
          fontFamilyFallback: activeTheme.resolvedLyricsFontFallback,
          fontScale: activeTheme.fontScale,
          letterSpacing: activeTheme.letterSpacingOffset,
          weightOffset: activeTheme.weightOffset,
          gap: useCustomLineHeight
              ? (widget.gap * (activeTheme.lyricsLineHeight / 1.28)).clamp(
                  12.0,
                  56.0,
                )
              : widget.gap,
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
        final anchor = box.maxHeight * widget.anchorRatio;
        final followAnchor = mobileLayout || _scrolling || playing < 0
            ? anchor
            : (box.maxHeight * _LyricMask.fadeEnd -
                      geometry.height(anchorRow, activeRow: playing) -
                      _LyricMask.bottomInset)
                  .clamp(box.maxHeight * _LyricMask.fadeStart, anchor);
        final requested = _scrolling
            ? _abs
            : geometry.top(anchorRow, activeRow: playing) +
                  (mobileLayout ? geometry.mainHeight(anchorRow) / 2 : 0) -
                  followAnchor;
        const margin = 280.0;
        geometry.cover(
          requested - margin,
          requested + box.maxHeight + margin,
          activeRow: activeRow,
        );
        final minOff = geometry.atStart
            ? geometry.top(0, activeRow: -1) +
                  (mobileLayout
                      ? geometry.mainHeight(0) * spec.small / 2 - anchor
                      : -(box.maxHeight * _LyricMask.fadeStart + 24))
            : double.negativeInfinity;
        final last = geometry.lineCount - 1;
        var maxOff = double.infinity;
        if (geometry.atEnd) {
          final lastTop = geometry.top(last, activeRow: -1);
          // A long final translation can extend below the fade even in
          // browse mode. Allow scrolling all the way to the last word.
          final end = mobileLayout
              ? lastTop + geometry.mainHeight(last) * spec.small / 2 - anchor
              : math.max(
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
        final hoverRow = mobileLayout && _scrolling
            ? _rowAtAnchor(geometry, offset + anchor, activeRow, spec.small)
            : 0;
        _laidOutOffset = offset;
        if (mobileLayout) {
          _phoneAnchor = anchor;
          _selected = hoverRow;
        }
        void scroll(double dy, {bool wheel = false}) => _scrollBy(
          dy,
          _scrolling
              ? _abs
              : geometry.top(anchorRow, activeRow: -1) +
                    (mobileLayout
                        ? geometry.mainHeight(anchorRow) * spec.small / 2
                        : 0) -
                    followAnchor,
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
        final gutter = mobileLayout
            ? 24.0
            : math.max(40.0, glowBleed - (box.maxWidth - maxW));
        final maskWidth = box.maxWidth + 2 * gutter;
        final browsing = mobileLayout && _scrolling;
        final selectedTop = browsing
            ? _travel + geometry.top(hoverRow, activeRow: -1) - offset
            : 0.0;
        final align = _lyricAlignment;
        final seekWidth = math.min(
          82.0,
          maxW * (align == TextAlign.center ? .22 : .36),
        );
        final cue = browsing ? app.lyricSeekTime(hoverRow) : null;
        final rows = Stack(
          clipBehavior: Clip.none,
          children: [
            const Positioned.fill(child: ColoredBox(color: Color(0x00000000))),
            if (browsing)
              Positioned(
                left: -10,
                right: -10,
                top: selectedTop - 9,
                height: geometry.height(hoverRow, activeRow: -1) + 18,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: TransportBackdrop.foreground(context)
                          .withValues(alpha: .075),
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
              ),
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
                  selected: browsing && i == hoverRow,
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
            if (cue != null)
              Positioned(
                left: align == TextAlign.right ? 0 : null,
                right: align == TextAlign.right ? null : 0,
                width: seekWidth,
                top:
                    selectedTop +
                    geometry.mainHeight(hoverRow) * spec.small / 2 -
                    22,
                height: 44,
                child: _SeekRow(
                  time: fmtTime(cue),
                  onSeek: () {
                    app.seekLyric(hoverRow);
                    _resume();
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
        // Let PageView win horizontal swipes. On desktop, leave the mouse and
        // trackpad to the wheel and pan-zoom handlers below.
        final interactive = GestureDetector(
          key: mobileLayout ? const ValueKey('np-phone-lyrics') : null,
          supportedDevices: mobileLayout
              ? null
              : const {PointerDeviceKind.touch},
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
        if (mobileLayout) return interactive;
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
         duration: Duration(
           milliseconds: browsing ? (mobileLayout ? 0 : 520) : 700,
         ),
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
    required this.selected,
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

  /// [current] grows during playback. [selected] marks the mobile seek target.
  final bool current, browsing, selected;

  /// Font size of the current line; other lines use the same layout, with lyrics scaled to [small] and translations to [subSmall].
  final double size, subSize, small, subSmall, activeScale;

  /// Fixed space between the main text and its translation.
  final double subGap;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final preview = mobileLayout && browsing;
    final base = preview
        ? (selected
              ? 1.0
              : distance == 0
              ? .78
              : .56)
        : browsing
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
    final ink = TransportBackdrop.foreground(context);
    final effLyricsAccent = TransportBackdrop.accentForeground(context);
    final baseLyricText = ink;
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
            style: tsLyrics(
              subSize,
              w: w700,
              c: ink.withValues(alpha: .85),
              h: 1.3,
            ),
          );
    final maxBlur = activeTheme.hasInactiveLyricsBlurOverride
        ? activeTheme.inactiveLyricsBlur
        : (mobileLayout ? 3.5 : 0.0);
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
      duration: preview ? Duration.zero : const Duration(milliseconds: 520),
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
        duration: Duration(milliseconds: preview ? 100 : 260),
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
  bool animating = true,
}) {
  final fullSize = (scale - 1.0).abs() <= 0.001;
  return Transform.scale(
    scale: fullSize ? 1.0 : scale,
    alignment: alignment,
    filterQuality: animating && !fullSize ? FilterQuality.high : null,
    child: child,
  );
}

class _SeekRow extends StatelessWidget {
  const _SeekRow({required this.time, required this.onSeek});

  final String time;
  final VoidCallback onSeek;

  @override
  Widget build(BuildContext context) => Tap(
    key: const ValueKey('lyric-seek-pill'),
    semanticLabel: '${context.l10n.actionPlay} $time',
    onTap: onSeek,
    builder: (_, h, p) => Center(
      child: PressScale(
        pressed: p,
        down: .94,
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            color: ba(.57),
            border: Border.all(color: wa(.25)),
            borderRadius: BorderRadius.circular(15),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                tx(time, 12, w: w700, c: white, tnum: true),
                const SizedBox(width: 6),
                const Ico('play', size: 14, color: white),
              ],
            ),
          ),
        ),
      ),
    ),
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
  });
  final String label, empty;
  final List<Track> items;
  final bool showDur;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        tx(label, 13, w: w700, f: F.semi, c: wa(0.6)),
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
    return connectSelection(
      app.connect,
      select: (c) => (
        c.isControllingRemote,
        c.shouldShowRemotePlayer,
        c.remoteShuffle,
        c.remoteRepeatMode,
      ),
      builder: (_) {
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
              radius: resolveRadius(24, isCard: true).clamp(0.0, 29.0),
              bg: ba(0.22),
              fill: white,
              onCover: true,
            ),
            const SizedBox(width: 8),
            Tap(
              tip: ExtStrings.of(context.l10n.localeName).connectButtonTooltip,
              tipOnCover: true,
              onTap: () => showConnectModal(context, app),
              builder: (_, h, p) => AnimatedContainer(
                duration: fast,
                width: 58,
                height: 72,
                decoration: squircle(24, color: h ? ba(0.42) : ba(0.22)),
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
      },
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
      key: ValueKey('np-seg-$icon'),
      tip: tip,
      tipOnCover: true,
      onTap: onTap,
      builder: (_, h, p) => AnimatedContainer(
        duration: fast,
        width: 58,
        height: 72,
        decoration: squircle(24, color: h ? ba(0.42) : ba(0.22)),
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
    Widget b(
      String icon,
      String tip,
      double size,
      double w,
      VoidCallback onTap,
    ) => Tap(
      key: ValueKey('np-ctl-$icon'),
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
    return Container(
      width: 174,
      height: 72,
      clipBehavior: Clip.antiAlias,
      decoration: squircle(24, color: white),
      child: Row(
        children: [
          b('previous', context.l10n.actionPrev, 28, 58, app.prev),
          b(
            app.playing ? 'pause' : 'play',
            app.playing ? context.l10n.actionPause : context.l10n.actionPlay,
            36,
            58,
            app.togglePlay,
          ),
          b('next', context.l10n.actionNext, 28, 58, app.next),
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
                    child: Container(
                      color: ba(0.22),
                      child: Stack(
                        children: [
                          Positioned(
                            left: 0,
                            top: 0,
                            bottom: 0,
                            width: w * prog,
                            child: Container(color: white),
                          ),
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

// ───────────── Phone layout ─────────────

Track _remoteTrack(dynamic rt) => Track(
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

class _PhoneNowPlaying extends StatelessWidget {
  const _PhoneNowPlaying({this.controller});
  final AnimationController? controller;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final t = app.track;
    // The controls listen separately to volume and position changes.
    return connectSelection(
      app.connect,
      select: (c) {
        final remote = c.shouldShowRemotePlayer ? c.remoteTrack : null;
        if (remote == null) return null;
        return (
          title: remote.title,
          artist: remote.artist,
          coverUrl: remote.coverUrl,
          device: c.remoteDeviceLabel,
          playing: c.remotePlaying,
        );
      },
      builder: (remote) {
        final isRemote = remote != null;
        final coverId = remote?.coverUrl ?? t.cover;
        final lyrics =
            !isRemote && !t.mv && (app.hasLyrics || app.lyricsLoading);
        final comments = !isRemote && app.canComments;
        final similar = !isRemote && app.canSimilar;
        final pages = <PhonePlayerTab, Widget>{
          PhonePlayerTab.cover: _PhoneCoverPage(isRemote: isRemote),
          if (lyrics) PhonePlayerTab.lyrics: const _PhoneLyrics(),
          if (comments)
            PhonePlayerTab.comments: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: CommentsPanel(track: t),
            ),
          if (similar) PhonePlayerTab.similar: const _PhoneSimilar(),
        };
        return _NpBackdrop(
          coverId: coverId,
          child: _PhonePager(
            dismissController: controller,
            pages: pages,
            preferred: app.phonePlayerTab,
            remote: isRemote,
          ),
        );
      },
    );
  }
}

class _PhoneSimilar extends StatelessWidget {
  const _PhoneSimilar();

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final l = context.l10n;
    final t = app.track;
    final recommendations = app.similarTo(t);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: _NpList(
        label: l.npSimilarTo(t.title),
        items: recommendations ?? const [],
        empty: recommendations == null ? l.stateLoading : l.npNoSimilar,
        showDur: true,
        onTap: (i) => app.playTrack(recommendations![i]),
      ),
    );
  }
}

class _PhonePager extends StatefulWidget {
  const _PhonePager({
    required this.pages,
    required this.preferred,
    required this.remote,
    required this.dismissController,
  });

  final Map<PhonePlayerTab, Widget> pages;
  final PhonePlayerTab preferred;
  final bool remote;
  final AnimationController? dismissController;

  @override
  State<_PhonePager> createState() => _PhonePagerState();
}

class _PhonePagerState extends State<_PhonePager> {
  late List<PhonePlayerTab> _tabs;
  late PageController _pages;
  final _indicator = ValueNotifier<int>(0);
  bool _pageChanged = false;
  double? _dragStart;
  double _drag = 0;

  void _resetPages() {
    _tabs = widget.pages.keys.toList(growable: false);
    final initial = math.max(0, _tabs.indexOf(widget.preferred));
    _pageChanged = false;
    _indicator.value = initial;
    _pages = PageController(initialPage: initial, keepPage: false);
  }

  @override
  void initState() {
    super.initState();
    _resetPages();
  }

  @override
  void didUpdateWidget(_PhonePager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pages.length == _tabs.length &&
        _tabs.every(widget.pages.containsKey)) {
      return;
    }
    // Lyrics can finish loading, or a new track can lose a page mid-drag.
    // Keep the dismiss gesture mounted and reset only the horizontal pager.
    _finishDrag();
    _pages.dispose();
    _resetPages();
  }

  @override
  void dispose() {
    _indicator.dispose();
    _pages.dispose();
    super.dispose();
  }

  void _startDrag(DragStartDetails details) {
    final controller = widget.dismissController;
    if (controller != null && !context.appRead.npOpen) return;
    _drag = 0;
    _dragStart = controller?.value ?? 1;
    controller?.stop();
  }

  void _moveDrag(DragUpdateDetails details) {
    final start = _dragStart;
    if (start == null || !context.appRead.npOpen) return;
    final h = MediaQuery.sizeOf(context).height;
    if (h <= 0) return;
    _drag = (_drag + details.delta.dy).clamp(0.0, h);
    widget.dismissController?.value = (start - _drag / h).clamp(.01, 1.0);
  }

  void _finishDrag([DragEndDetails? details]) {
    if (_dragStart == null) return;
    _dragStart = null;
    final app = context.appRead;
    if (!app.npOpen) return;
    final velocity = details?.primaryVelocity ?? 0;
    final threshold = (MediaQuery.sizeOf(context).height * .14).clamp(
      64.0,
      120.0,
    );
    if (details != null &&
        ((_drag >= threshold && velocity > -350) ||
            (velocity > 650 && _drag > 8))) {
      app.closeNowPlaying();
    } else {
      widget.dismissController?.animateTo(
        1,
        duration: const Duration(milliseconds: 190),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Widget _dismissArea(Widget child) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    dragStartBehavior: DragStartBehavior.down,
    onVerticalDragStart: _startDrag,
    onVerticalDragUpdate: _moveDrag,
    onVerticalDragEnd: _finishDrag,
    onVerticalDragCancel: _finishDrag,
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    final app = context.appRead;
    return Column(
      children: [
        _dismissArea(
          ValueListenableBuilder<int>(
            valueListenable: _indicator,
            builder: (_, page, _) =>
                _PhoneHeader(page: page, count: _tabs.length),
          ),
        ),
        Expanded(
          child: NotificationListener<ScrollEndNotification>(
            onNotification: (n) {
              if (_pageChanged &&
                  n.depth == 0 &&
                  n.metrics.axis == Axis.horizontal) {
                _pageChanged = false;
                app.rememberPhonePlayerTab(_tabs[_indicator.value]);
              }
              return false;
            },
            child: PageView(
              key: ObjectKey(_pages),
              controller: _pages,
              onPageChanged: (i) {
                if (_indicator.value == i) return;
                _indicator.value = i;
                _pageChanged = true;
              },
              children: [
                for (final tab in _tabs)
                  if (tab == PhonePlayerTab.cover)
                    _dismissArea(widget.pages[tab]!)
                  else
                    Column(
                      children: [
                        _dismissArea(const _PhoneTrackHeading()),
                        Expanded(child: widget.pages[tab]!),
                      ],
                    ),
              ],
            ),
          ),
        ),
        connectSelection(
          app.connect,
          select: (c) => c.isControllingRemote
              ? (
                  peer: c.connectedPeerId,
                  device: c.remoteDeviceLabel,
                  playing: c.remotePlaying,
                  shuffle: c.remoteShuffle,
                  repeat: c.remoteRepeatMode,
                  volume: c.remoteEffectiveVolume,
                )
              : null,
          builder: (_) => _PhoneControls(isRemote: widget.remote),
        ),
      ],
    );
  }
}

class _PhoneHeader extends StatelessWidget {
  const _PhoneHeader({required this.page, required this.count});
  final int page, count;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final c = app.connect;
    final isRemote = c.shouldShowRemotePlayer;
    final ink = TransportBackdrop.foreground(context);
    final l = context.l10n;
    final headerTitle = isRemote
        ? ExtStrings.of(context.l10n.localeName)
              .connectActiveOn(c.remoteDeviceLabel)
        : (app.queueName.isEmpty ? l.npTitle : app.queueName);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: Column(
        children: [
          SizedBox(
            height: 52,
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    _PhoneIcon(
                      app.isLiked ? 'heart-filled' : 'heart',
                      app.isLiked ? l.actionUnlike : l.actionLike,
                      app.toggleLike,
                      color: app.isLiked ? heart : ink.withValues(alpha: .85),
                    ),
                    Builder(
                      builder: (ctx) => _PhoneIcon('more', l.actionMore, () {
                        final box = ctx.findRenderObject() as RenderBox;
                        showMenu(
                          ctx,
                          box.localToGlobal(Offset(0, box.size.height + 4)),
                          npMoreMenu(ctx),
                        );
                      }, color: ink.withValues(alpha: .85)),
                    ),
                  ],
                ),
                Positioned.fill(
                  left: 92,
                  right: 92,
                  child: Semantics(
                    button: true,
                    label: l.actionCollapse,
                    child: GestureDetector(
                      key: const ValueKey('np-phone-grip'),
                      behavior: HitTestBehavior.opaque,
                      onTap: app.closeNowPlaying,
                      child: Column(
                        children: [
                          Container(
                            width: 38,
                            height: 4,
                            decoration: squircle(
                              2,
                              color: ink.withValues(alpha: .4),
                            ),
                          ),
                          Expanded(
                            child: Center(
                              child: tx(
                                headerTitle,
                                12,
                                w: w600,
                                c: isRemote
                                    ? TransportBackdrop.accentForeground(
                                        context,
                                      )
                                    : ink.withValues(alpha: .65),
                                align: TextAlign.center,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < count; i++)
                AnimatedContainer(
                  duration: fast,
                  width: i == page ? 16 : 6,
                  height: 6,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: squircle(
                    3,
                    color: i == page ? ink : ink.withValues(alpha: .3),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PhoneTrackHeading extends StatelessWidget {
  const _PhoneTrackHeading();

  @override
  Widget build(BuildContext context) {
    final t = context.app.track;
    final ink = TransportBackdrop.foreground(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Cover(t.cover, w: 44, h: 44, r: 10),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: tx(t.title, 16, w: w800, f: F.wide, c: ink),
                    ),
                    if (t.ref?.explicit ?? false) ...[
                      const SizedBox(width: 6),
                      ExplicitBadge(onDark: ink == white),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                tx(t.artist, 12, w: w600, c: ink.withValues(alpha: .7)),
              ],
            ),
          ),
          const SizedBox(width: 12),
        ],
      ),
    );
  }
}

class _PhoneLyrics extends StatelessWidget {
  const _PhoneLyrics();

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    if (app.hasLyrics) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(24, 8, 24, 0),
        child: _Lyrics(
          big: 30,
          subBig: 16,
          gap: 28,
          anchorRatio: 0.36,
          center: false,
        ),
      );
    }
    if (app.lyricsLoading) return const Center(child: Spinner());
    return const _PhoneBigInfo();
  }
}

class _PhoneCoverPage extends StatelessWidget {
  const _PhoneCoverPage({required this.isRemote});
  final bool isRemote;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final textScale = MediaQuery.textScalerOf(context)
            .scale(1.0)
            .clamp(1.0, 2.0);
        // Short landscape phones (e.g. 844x390, 740x360) use a two-column layout
        // so the cover, metadata, signal-path button, and lyric peek fit cleanly.
        if (box.maxWidth >= 520 && box.maxHeight < 340) {
          return _PhoneLandscapeCover(
            isRemote: isRemote,
            maxWidth: box.maxWidth,
            maxHeight: box.maxHeight,
            textScale: textScale,
          );
        }
        final peekRows = isRemote
            ? 0
            : (box.maxHeight >= 360 * math.min(textScale, 1.35)
                  ? 3
                  : (box.maxHeight >= 250 * math.min(textScale, 1.25) ? 1 : 0));
        final topGap = peekRows == 3 ? 30.0 : (peekRows == 1 ? 12.0 : 0.0);
        final bottomGap = box.maxHeight >= 260 ? 12.0 : 4.0;
        final reserved =
            (peekRows == 3 ? 260.0 : (peekRows == 1 ? 190.0 : 140.0)) *
            math.min(textScale, 1.3);
        final art = math
            .min(box.maxWidth - 80, box.maxHeight - reserved)
            .clamp(72.0, 320.0);
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: _PhoneBigInfo(
                size: art,
                compact: box.maxHeight < 280 || textScale > 1.3,
              ),
            ),
            if (peekRows > 0) ...[
              SizedBox(height: topGap),
              _PhoneLyricPeek(visibleRows: peekRows),
            ],
            SizedBox(height: bottomGap),
          ],
        );
      },
    );
  }
}

class _PhoneLandscapeCover extends StatelessWidget {
  const _PhoneLandscapeCover({
    required this.isRemote,
    required this.maxWidth,
    required this.maxHeight,
    required this.textScale,
  });
  final bool isRemote;
  final double maxWidth, maxHeight, textScale;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final c = app.connect;
    final rt = c.remoteTrack;
    final t = app.track;
    final coverId = isRemote && rt != null ? rt.coverUrl : t.cover;
    final title = isRemote && rt != null ? rt.title : t.title;
    final artist = isRemote && rt != null ? rt.artist : t.artist;
    final ink = TransportBackdrop.foreground(context);
    final art = (maxHeight - 12).clamp(64.0, 200.0);
    final radius = activeTheme.hasCoverRadiusOverride
        ? activeTheme.coverRadius.clamp(0.0, 48.0)
        : art * 0.08;
    final isVinyl = activeTheme.nowPlayingLayout == ThemeNowPlayingLayout.vinyl;
    final isPlaying = isRemote ? c.remotePlaying : app.playing;
    final artwork = isVinyl
        ? _VinylDisc(coverId: coverId, size: art, playing: isPlaying)
        : Container(
            decoration: squircle(
              radius,
              shadows: [
                BoxShadow(
                  color: ba(0.45),
                  blurRadius: 28,
                  offset: const Offset(0, 10),
                  spreadRadius: -6,
                ),
              ],
            ),
            child: Cover(coverId, w: art, h: art, r: radius),
          );
    final showPeek = !isRemote && maxHeight >= 112 * math.min(textScale, 1.25);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox.square(
            dimension: art,
            child: FittedBox(fit: BoxFit.scaleDown, child: artwork),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: LayoutBuilder(
              builder: (context, rightBox) {
                final info = Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: tx(
                            title,
                            18,
                            w: w900,
                            f: F.wide,
                            c: ink,
                            lines: 1,
                          ),
                        ),
                        if (!isRemote && (t.ref?.explicit ?? false)) ...[
                          const SizedBox(width: 6),
                          ExplicitBadge(onDark: ink == white),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Expanded(
                          child: tx(
                            artist,
                            13,
                            w: w600,
                            c: ink.withValues(alpha: .72),
                            lines: 1,
                          ),
                        ),
                        if (!isRemote) ...[
                          const SizedBox(width: 8),
                          Tap(
                            key: const ValueKey('np-phone-signal-path'),
                            onTap: () => showSignalPathDialog(context, app),
                            builder: (_, h, _) => Container(
                              constraints: const BoxConstraints(minHeight: 32),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              child: Center(
                                widthFactor: 1,
                                child: Container(
                                  decoration: squircle(
                                    10,
                                    color: ink.withValues(alpha: h ? .22 : .12),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  child: tx(
                                    ExtStrings.of(context.l10n.localeName)
                                        .signalPathLabel,
                                    11,
                                    w: w700,
                                    c: ink.withValues(alpha: .9),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (showPeek) ...[
                      const SizedBox(height: 4),
                      const _PhoneLyricPeek(
                        visibleRows: 1,
                        horizontalPadding: 0,
                      ),
                    ],
                  ],
                );
                return SizedBox(
                  height: rightBox.maxHeight,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: SizedBox(width: rightBox.maxWidth, child: info),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _PhoneBigInfo extends StatelessWidget {
  const _PhoneBigInfo({this.size, this.compact = false});
  final double? size;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final c = app.connect;
    final isRemote = c.shouldShowRemotePlayer;
    final rt = c.remoteTrack;
    final t = app.track;
    final coverId = isRemote && rt != null ? rt.coverUrl : t.cover;
    final title = isRemote && rt != null ? rt.title : t.title;
    final artist = isRemote && rt != null ? rt.artist : t.artist;
    final ink = TransportBackdrop.foreground(context);
    return LayoutBuilder(
      builder: (context, box) {
        final art =
            size ??
            math
                .min(box.maxWidth - 80, math.max(120.0, box.maxHeight - 170))
                .clamp(120.0, 300.0);
        final radius = activeTheme.hasCoverRadiusOverride
            ? activeTheme.coverRadius.clamp(0.0, 48.0)
            : art * 0.055;
        final isVinyl =
            activeTheme.nowPlayingLayout == ThemeNowPlayingLayout.vinyl;
        final isPlaying = isRemote ? c.remotePlaying : app.playing;
        final artwork = isVinyl
            ? _VinylDisc(coverId: coverId, size: art, playing: isPlaying)
            : Container(
                decoration: squircle(
                  radius,
                  shadows: [
                    BoxShadow(
                      color: ba(0.5),
                      blurRadius: 48,
                      offset: const Offset(0, 20),
                      spreadRadius: -8,
                    ),
                  ],
                ),
                child: Cover(coverId, w: art, h: art, r: radius),
              );
        final isCompact = compact || box.maxHeight < 240;
        final titleGap = isCompact ? 10.0 : 26.0;
        final artistGap = isCompact ? 4.0 : 8.0;
        final chipGap = isCompact ? 2.0 : 6.0;
        final chipMinH = isCompact ? 32.0 : 44.0;
        return Column(
          mainAxisSize: size == null ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Translations and wrapped titles need more vertical space.
            Flexible(
              child: FittedBox(fit: BoxFit.scaleDown, child: artwork),
            ),
            SizedBox(height: titleGap),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: tx(
                      title,
                      isCompact ? 18 : 22,
                      w: w900,
                      f: F.wide,
                      c: ink,
                      lines: isCompact ? 1 : 2,
                      align: TextAlign.center,
                    ),
                  ),
                  if (!isRemote && (t.ref?.explicit ?? false)) ...[
                    const SizedBox(width: 8),
                    ExplicitBadge(onDark: ink == white),
                  ],
                ],
              ),
            ),
            SizedBox(height: artistGap),
            tx(artist, 13, w: w600, c: ink.withValues(alpha: .7)),
            if (!isRemote) ...[
              SizedBox(height: chipGap),
              Tap(
                key: const ValueKey('np-phone-signal-path'),
                onTap: () => showSignalPathDialog(context, app),
                builder: (_, h, _) => Container(
                  constraints: BoxConstraints(minHeight: chipMinH),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Center(
                    widthFactor: 1,
                    child: Container(
                      decoration: squircle(
                        12,
                        color: ink.withValues(alpha: h ? .22 : .12),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      child: tx(
                        ExtStrings.of(context.l10n.localeName).signalPathLabel,
                        11,
                        w: w700,
                        c: ink.withValues(alpha: .9),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _PhoneLyricPeek extends StatefulWidget {
  const _PhoneLyricPeek({this.visibleRows = 3, this.horizontalPadding = 28});
  final int visibleRows;
  final double horizontalPadding;

  @override
  State<_PhoneLyricPeek> createState() => _PhoneLyricPeekState();
}

TextAlign _effLyricsAlign() => activeTheme.hasLyricsAlignOverride
    ? activeTheme.lyricsAlign
    : (activeTheme.nowPlayingLayout == ThemeNowPlayingLayout.centered
          ? TextAlign.center
          : TextAlign.left);

class _PhoneLyricPeekState extends State<_PhoneLyricPeek>
    with SingleTickerProviderStateMixin {
  static const _rowHeight = 30.0;
  AppState? _app;
  int? _index;
  List<LyricLine>? _lines;

  late final AnimationController _move = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
    value: 1,
  );
  late final Animation<double> _ease = _move.drive(
    CurveTween(curve: Curves.easeInOutCubic),
  );
  double _from = 0, _to = 0;
  double get _scroll => _from + (_to - _from) * _ease.value;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = context.app;
    if (!identical(app, _app)) {
      _app?.uiPos.removeListener(_onPosition);
      _app = app;
      app.uiPos.addListener(_onPosition);
      _index = app.lyricIndex;
      _lines = app.lyricLines;
      _from = _to = _index!.toDouble();
    } else if (app.lyricIndex != _index || !identical(app.lyricLines, _lines)) {
      _index = app.lyricIndex;
      _lines = app.lyricLines;
      _from = _to = _index!.toDouble();
      _move.value = 1;
    }
  }

  void _onPosition() {
    final app = _app;
    if (app == null || !mounted) return;
    final index = app.lyricIndex;
    final lines = app.lyricLines;
    if (index == _index && identical(lines, _lines)) return;
    final from = _scroll;
    setState(() {
      _index = index;
      _lines = lines;
    });
    _to = index.toDouble();
    if ((_to - from).abs() > 1.5) {
      _from = _to;
      _move.value = 1;
      return;
    }
    _from = from;
    _move.forward(from: 0);
  }

  @override
  void dispose() {
    _app?.uiPos.removeListener(_onPosition);
    _move.dispose();
    super.dispose();
  }

  Widget _row(LyricLine line, LyricMode mode, double scroll, int k, Color ink) {
    final dist = (k - scroll).abs();
    final near = (1 - dist).clamp(0.0, 1.0);
    final e = near * near * (3 - 2 * near);
    final maxBlur = activeTheme.hasInactiveLyricsBlurOverride
        ? activeTheme.inactiveLyricsBlur
        : 2.8;
    final rawBlurSigma =
        !appRenderPaused && !activeTheme.reducedBlurMode && maxBlur > 0.1
        ? maxBlur * (1 - e)
        : 0.0;
    final blurSigma = (rawBlurSigma * 2).round() / 2.0;
    final hasTrans = line.trans.isNotEmpty;
    final primary = mode == LyricMode.trans && hasTrans
        ? line.trans
        : line.text;
    final secondary = mode == LyricMode.both && hasTrans ? line.trans : null;
    final effAlign = _effLyricsAlign();
    final scaleAlign = switch (effAlign) {
      TextAlign.center => Alignment.center,
      TextAlign.right => Alignment.centerRight,
      _ => Alignment.centerLeft,
    };
    final crossAlign = switch (effAlign) {
      TextAlign.center => CrossAxisAlignment.center,
      TextAlign.right => CrossAxisAlignment.end,
      _ => CrossAxisAlignment.start,
    };
    Widget content = Opacity(
      opacity: 0.42 + 0.58 * e,
      child: _crispScale(
        scale: 0.94 + 0.22 * e,
        alignment: scaleAlign,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: crossAlign,
          children: [
            if (dist < 0.35)
              KaraokeLyricText(
                line: line,
                text: primary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: effAlign,
                style: tsLyrics(13.5, w: w700, c: ink, h: 1.15),
                activeColor: ink,
                inactiveColor: ink.withValues(alpha: .45),
              )
            else
              Text(
                primary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: effAlign,
                style: tsLyrics(13.5, w: w700, c: ink, h: 1.15),
              ),
            if (secondary != null)
              Text(
                secondary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: effAlign,
                style: ts(11, w: w600, c: ink.withValues(alpha: .75), h: 1.15),
              ),
          ],
        ),
      ),
    );
    if (blurSigma > 0.1) {
      content = ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: content,
      );
    }
    return content;
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final lines = app.lyricLines;
    if (lines.isEmpty) return const SizedBox.shrink();
    final mode = app.lyricMode;
    final showSub =
        mode == LyricMode.both && lines.any((l) => l.trans.isNotEmpty);
    final textScale = MediaQuery.textScalerOf(context)
        .scale(1.0)
        .clamp(1.0, 2.0);
    final rowH = (showSub ? 42.0 : _rowHeight) * textScale;
    final rows = widget.visibleRows.clamp(1, 3);
    final centerOffset = (rows - 1) / 2.0;
    final ink = TransportBackdrop.foreground(context);
    final slotAlign = switch (_effLyricsAlign()) {
      TextAlign.center => Alignment.center,
      TextAlign.right => Alignment.centerRight,
      _ => Alignment.centerLeft,
    };
    return RepaintBoundary(
      child: SizedBox(
        height: rowH * rows,
        child: ClipRect(
          child: AnimatedBuilder(
            animation: _ease,
            builder: (context, _) {
              final scroll = _scroll;
              final first = scroll.floor() - (rows == 1 ? 0 : 1);
              final last = first + rows + 1;
              return Stack(
                children: [
                  for (var k = first; k <= last; k++)
                    if (k >= 0 && k < lines.length)
                      Positioned(
                        left: widget.horizontalPadding,
                        right: widget.horizontalPadding,
                        top: (k - scroll + centerOffset) * rowH,
                        height: rowH,
                        child: Align(
                          alignment: slotAlign,
                          child: _row(lines[k], mode, scroll, k, ink),
                        ),
                      ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _PhoneControls extends StatelessWidget {
  const _PhoneControls({required this.isRemote});
  final bool isRemote;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final c = app.connect;
    final l = context.l10n;
    final effShuffle = isRemote ? c.remoteShuffle : app.shuffle;
    final effRepeat = isRemote ? c.remoteRepeatMode : app.repeatMode;
    final effPlaying = isRemote ? c.remotePlaying : app.playing;
    final ink = TransportBackdrop.foreground(context);
    final activeInk = TransportBackdrop.accentForeground(context);
    final mode = effShuffle
        ? (icon: 'shuffle', tip: l.miniShuffleOn)
        : switch (effRepeat) {
            LoopMode.off => (icon: 'repeat', tip: l.miniRepeatOff),
            LoopMode.all => (icon: 'repeat', tip: l.miniRepeatOn),
            LoopMode.one => (icon: 'repeat-one', tip: l.miniRepeatOne),
          };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        children: [
          if (isRemote)
            connectSelection(
              c,
              select: (c) => (c.remotePositionSec, c.remoteDurationSec),
              builder: (_) => _PhoneProgress(remote: isRemote),
            )
          else
            const _PhoneProgress(remote: false),
          const SizedBox(height: 2),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _PhoneIcon(
                mode.icon,
                mode.tip,
                isRemote ? c.remoteCyclePlayMode : () => _cycleMode(app),
                size: 20,
                color: effShuffle || effRepeat != LoopMode.off
                    ? activeInk
                    : ink,
              ),
              _PhoneIcon(
                'previous',
                l.actionPrev,
                isRemote ? c.remotePrev : app.prev,
                size: 30,
                color: ink,
              ),
              Tap(
                key: const ValueKey('np-phone-play'),
                tip: effPlaying ? l.actionPause : l.actionPlay,
                tipOnCover: true,
                onTap: isRemote ? c.remoteTogglePlay : app.togglePlay,
                builder: (_, _, pressed) => SizedBox.square(
                  dimension: 60,
                  child: Center(
                    child: PressScale(
                      pressed: pressed,
                      down: .9,
                      child: Ico(
                        effPlaying ? 'pause' : 'play',
                        size: 30,
                        color: ink,
                      ),
                    ),
                  ),
                ),
              ),
              _PhoneIcon(
                'next',
                l.actionNext,
                isRemote ? c.remoteNext : app.next,
                size: 30,
                color: ink,
              ),
              _PhoneIcon(
                'queue',
                l.miniQueue,
                () => showQueueSheet(context),
                size: 20,
                color: ink.withValues(alpha: .85),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Tap(
                tip: ExtStrings.of(context.l10n.localeName)
                    .connectSwitchOutputTooltip,
                tipOnCover: true,
                onTap: () => showConnectModal(context, app),
                builder: (_, h, p) => Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: squircle(
                    14,
                    color: c.isControllingRemote
                        ? activeInk.withValues(alpha: 0.24)
                        : ink.withValues(alpha: .12),
                    side: BorderSide(
                      color: c.isControllingRemote
                          ? activeInk.withValues(alpha: 0.65)
                          : ink.withValues(alpha: .18),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ConnectGlyph(
                        size: 14,
                        color: c.isControllingRemote ? activeInk : ink,
                      ),
                      const SizedBox(width: 6),
                      if (c.isControllingRemote)
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth:
                                MediaQuery.sizeOf(context).width * .4 - 40,
                          ),
                          child: tx(
                            c.remoteDeviceLabel,
                            12,
                            w: w700,
                            c: activeInk,
                            lines: 1,
                          ),
                        )
                      else
                        tx(
                          ExtStrings.of(context.l10n.localeName)
                              .connectThisDeviceShort,
                          12,
                          w: w700,
                          c: ink,
                        ),
                    ],
                  ),
                ),
              ),
              if (c.isControllingRemote) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: MobileConnectVolume(
                    key: ValueKey(c.connectedPeerId),
                    connect: c,
                    coverReadout: (text) =>
                        _phoneReadout(context, text, align: TextAlign.right),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  void _cycleMode(AppState app) {
    if (app.shuffle) {
      app
        ..toggleShuffle()
        ..setLoopMode(LoopMode.off);
      return;
    }
    switch (app.repeatMode) {
      case LoopMode.off:
        app.setLoopMode(LoopMode.all);
      case LoopMode.all:
        app.setLoopMode(LoopMode.one);
      case LoopMode.one:
        app
          ..setLoopMode(LoopMode.off)
          ..toggleShuffle();
    }
  }
}

OverlayEntry? _queueEntry;
AppModalLease? _queueLease;
VoidCallback? _queueBackUnreg;

/// Closes the phone queue sheet; false when it isn't open.
bool closeQueueSheet() {
  final entry = _queueEntry;
  if (entry == null) return false;
  _queueEntry = null;
  _queueBackUnreg?.call();
  _queueBackUnreg = null;
  _queueLease?.release();
  _queueLease = null;
  entry.remove();
  return true;
}

/// Phone: the queue as a sheet over the player; tapping a song plays it and closes the sheet.
void showQueueSheet(BuildContext context) {
  final c = context.appRead.connect;
  if (c.isControllingRemote && c.remoteQueue.isEmpty) {
    c.ensureRemoteQueueRequested();
  }
  closeQueueSheet();
  _queueLease = AppModalLease()..acquire();
  _queueBackUnreg = BackDismissRegistry.register(closeQueueSheet);
  _queueEntry = OverlayEntry(
    builder: (_) => _QueueSheet(onClose: closeQueueSheet),
  );
  Overlay.of(context, rootOverlay: true).insert(_queueEntry!);
}

class _QueueSheet extends StatefulWidget {
  const _QueueSheet({required this.onClose});
  final VoidCallback onClose;

  @override
  State<_QueueSheet> createState() => _QueueSheetState();
}

class _QueueSheetState extends State<_QueueSheet> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _locateCurrent(int activeIdx, int count) {
    if (!_scroll.hasClients || count == 0) return;
    final rowH = activeTheme.compactTrackList ? 48.0 : 56.0;
    final target = (activeIdx * rowH - rowH * 1.5).clamp(
      0.0,
      _scroll.position.maxScrollExtent,
    );
    _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final l = context.l10n;
    final es = ExtStrings.of(context.l10n.localeName);
    final bottom = MediaQuery.paddingOf(context).bottom;
    final onClose = widget.onClose;
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onClose,
            child: ColoredBox(color: ba(0.5)),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            builder: (_, t, child) => Transform.translate(
              offset: Offset(0, (1 - t) * 40),
              child: Opacity(opacity: t, child: child),
            ),
            child: GlassCard(
              popup: true,
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.68,
              ),
              decoration: BoxDecoration(
                color: P.floating,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(24),
                ),
              ),
              child: connectSelection(
                app.connect,
                select: (c) => c.isControllingRemote
                    ? (
                        peer: c.connectedPeerId,
                        device: c.remoteDeviceLabel,
                        queue: c.remoteQueue,
                        index: c.remoteQueueIndex,
                        hasTrack: c.remoteTrack != null,
                      )
                    : null,
                builder: (_) {
                  final c = app.connect;
                  final isRemote = c.isControllingRemote;
                  final items = isRemote
                      ? c.remoteQueue.map(_remoteTrack).toList(growable: false)
                      : app.queue;
                  final activeIdx = isRemote ? c.remoteQueueIndex : app.index;
                  final title = isRemote
                      ? '${l.miniQueue} · ${c.remoteDeviceLabel}'
                      : l.miniQueue;
                  final emptyMsg = isRemote
                      ? (c.remoteTrack != null
                            ? es.connectSyncingQueue
                            : l.npQueueEmpty)
                      : l.npQueueEmpty;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(height: 10),
                      Container(
                        width: 36,
                        height: 4,
                        decoration: squircle(2, color: P.line),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 8, 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: tx(title, 16, w: w800, c: P.ink, lines: 1),
                            ),
                            if (!isRemote && items.isNotEmpty) ...[
                              _PhoneIcon(
                                'play',
                                es.queueLocateCurrent,
                                () => _locateCurrent(activeIdx, items.length),
                                size: 18,
                                color: P.muted,
                              ),
                              _PhoneIcon(
                                'plus',
                                es.saveQueueAsPlaylist,
                                () => _saveQueueFlow(context, app, es),
                                size: 19,
                                color: P.muted,
                              ),
                              _PhoneIcon(
                                'trash',
                                es.queueClear,
                                () {
                                  app.clearQueue();
                                  showToast(es.queueCleared);
                                  onClose();
                                },
                                size: 18,
                                color: P.muted,
                              ),
                            ],
                            _PhoneIcon(
                              'close',
                              l.actionClose,
                              onClose,
                              size: 20,
                              color: P.muted,
                            ),
                          ],
                        ),
                      ),
                      if (items.isEmpty)
                        Padding(
                          padding: EdgeInsets.fromLTRB(20, 12, 20, 24 + bottom),
                          child: tx(emptyMsg, 14, w: w600, c: P.faint),
                        )
                      else if (isRemote)
                        Flexible(
                          child: ListView.builder(
                            controller: _scroll,
                            shrinkWrap: true,
                            padding: EdgeInsets.only(
                              top: 4,
                              bottom: 8 + bottom,
                            ),
                            itemCount: items.length,
                            itemBuilder: (context, i) => _QueueRow(
                              track: items[i],
                              current: i == activeIdx,
                              onTap: () {
                                onClose();
                                c.remotePlayQueueAt(i);
                              },
                            ),
                          ),
                        )
                      else
                        Flexible(
                          child: CustomScrollView(
                            controller: _scroll,
                            shrinkWrap: true,
                            slivers: [
                              SliverPadding(
                                padding: EdgeInsets.only(
                                  top: 4,
                                  bottom: 8 + bottom,
                                ),
                                sliver: SliverReorderableList(
                                  itemCount: items.length,
                                  itemBuilder: (context, i) => _QueueRow(
                                    key: ValueKey(
                                      'q-${identityHashCode(items[i])}',
                                    ),
                                    index: i,
                                    track: items[i],
                                    current: i == activeIdx,
                                    reorderable: true,
                                    onRemove: () => app.removeQueueAt(i),
                                    onTap: () {
                                      onClose();
                                      app.playQueueAt(i);
                                    },
                                  ),
                                  onReorderItem: (oldIdx, newIdx) {
                                    app.moveQueueItem(oldIdx, newIdx);
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _QueueRow extends StatelessWidget {
  const _QueueRow({
    super.key,
    required this.track,
    required this.current,
    required this.onTap,
    this.index = 0,
    this.reorderable = false,
    this.onRemove,
  });
  final Track track;
  final bool current;
  final VoidCallback onTap;
  final int index;
  final bool reorderable;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final es = ExtStrings.of(context.l10n.localeName);
    return Tap(
      onTap: onTap,
      builder: (_, hover, _) => Container(
        height: activeTheme.compactTrackList ? 48 : 56,
        margin: const EdgeInsets.symmetric(horizontal: 8),
        padding: const EdgeInsets.only(left: 10, right: 2),
        decoration: squircle(
          activeTheme.isDefault ? 12 : activeTheme.radiusMd.clamp(6.0, 18.0),
          color: hover ? P.raised : null,
        ),
        child: Row(
          children: [
            if (reorderable)
              ReorderableDragStartListener(
                index: index,
                child: SizedBox(
                  width: 32,
                  height: 44,
                  child: Center(
                    child: tx('≡', 16, w: w700, c: P.faint),
                  ),
                ),
              ),
            Cover(track.cover, w: 40, h: 40, r: 8),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  tx(
                    track.title,
                    14,
                    w: current ? w700 : w600,
                    c: current ? accent : P.ink,
                    lines: 1,
                  ),
                  const SizedBox(height: 2),
                  tx(track.artist, 12, w: w500, c: P.muted, lines: 1),
                ],
              ),
            ),
            if (onRemove != null)
              Tap(
                key: ValueKey('q-remove-$index'),
                tip: es.removeFromQueue,
                onTap: onRemove,
                builder: (_, h, p) => SizedBox(
                  width: 44,
                  height: 44,
                  child: Center(
                    child: PressScale(
                      pressed: p,
                      down: 0.86,
                      child: Ico('close', size: 16, color: h ? P.ink : P.faint),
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

Widget _phoneReadout(BuildContext context, String text, {TextAlign? align}) {
  final ink = TransportBackdrop.foreground(context);
  final textured =
      activeTheme.hasLyricsBackdrop ||
      activeTheme.nowPlayingLayout == ThemeNowPlayingLayout.immersive;
  return CjkText(
    text,
    textAlign: align,
    maxLines: 1,
    softWrap: false,
    overflow: TextOverflow.ellipsis,
    style: ts(11, w: w600, c: ink.withValues(alpha: .72), tnum: true).copyWith(
      shadows: textured
          ? [Shadow(color: ink == white ? darkInk : white, blurRadius: 3)]
          : null,
    ),
  );
}

class _PhoneProgress extends StatelessWidget {
  const _PhoneProgress({required this.remote});
  final bool remote;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final c = app.connect;
    final duration = remote ? c.remoteDurationSec : app.playbackDuration;
    final style = remote ? ThemeScrubberStyle.bar : activeTheme.scrubberStyle;
    final height = switch (style) {
      ThemeScrubberStyle.thin => 2.0,
      ThemeScrubberStyle.pill => 6.0,
      ThemeScrubberStyle.bar => 4.0,
    };

    Widget times(double position) {
      // Both labels use the same rounded second, including during a drag.
      final remaining = math.max(0, duration.round() - position.round());
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _phoneReadout(context, fmtTime(position)),
          _phoneReadout(context, '-${fmtTime(remaining.toDouble())}'),
        ],
      );
    }

    // Local clocks update once a second, independently of the track's pixels.
    final localTimes = remote
        ? null
        : RepaintBoundary(
            child: PlaybackProgressBuilder(
              width: 0,
              builder: (_) => times(app.position),
            ),
          );

    Widget control() => Scrubber(
      retainHoverOnRelease: false,
      onChanged: remote ? (_) {} : app.scrub,
      onCancel: remote ? null : app.cancelScrub,
      onCommit: remote
          ? (at) {
              if (duration > 0) c.remoteSeek(at * duration);
            }
          : app.seek,
      builder: (_, at, dragging) {
        final preview = dragging && at != null;
        return Column(
          children: [
            SizedBox(
              height: 24,
              child: PhoneSliderTrack(
                fraction: preview
                    ? at
                    : (remote ? c.remoteProgress : app.progress),
                height: height,
                tint: style == ThemeScrubberStyle.pill ? accent : null,
                dragging: dragging,
              ),
            ),
            localTimes ?? times(preview ? at * duration : c.remotePositionSec),
          ],
        );
      },
    );

    return RepaintBoundary(
      child: remote
          ? control()
          : LayoutBuilder(
              builder: (_, box) => PlaybackProgressBuilder(
                width: box.maxWidth,
                showTime: false,
                builder: (_) => control(),
              ),
            ),
    );
  }
}

class _PhoneIcon extends StatelessWidget {
  const _PhoneIcon(
    this.icon,
    this.tip,
    this.onTap, {
    this.size = 22,
    this.color,
  });

  final String icon, tip;
  final VoidCallback onTap;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Tap(
      key: ValueKey('np-phone-$icon'),
      tip: tip,
      tipOnCover: true,
      onTap: onTap,
      builder: (_, h, p) => SizedBox(
        width: 44,
        height: 44,
        child: Center(
          child: PressScale(
            pressed: p,
            down: 0.86,
            child: Ico(icon, size: size, color: color ?? white),
          ),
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
      final light =
          (coverId.isEmpty ||
              activeTheme.hasLyricsBackdrop ||
              activeTheme.reducedBlurMode ||
              appRenderPaused) &&
          bg.computeLuminance() > .18;
      final layers = <Widget>[
        if (activeTheme.hasLyricsBackdrop)
          const Positioned.fill(child: LyricsThemeBackdropLayer()),
        if (coverId.isNotEmpty && !activeTheme.hasLyricsBackdrop)
          Positioned.fill(child: _ImmersiveBackdrop(coverId: coverId)),
        SafeArea(child: child),
      ];
      return TransportBackdrop(
        // Phone controls sit directly on the artwork and follow its contrast.
        light: light,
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
    if (activeTheme.reducedBlurMode || appRenderPaused) {
      return const SizedBox.shrink();
    }
    // Match tvOS at 1080p and scale down the blur on phones.
    final shade = (0.59 - activeTheme.paletteMixStrength * 0.2).clamp(
      0.39,
      0.59,
    );
    return IgnorePointer(
      child: RepaintBoundary(
        child: ClipRect(
          child: LayoutBuilder(
            builder: (context, box) {
              final sigma = (box.biggest.shortestSide * 115 / 1080).clamp(
                24.0,
                115.0,
              );
              return Stack(
                fit: StackFit.expand,
                children: [
                  ImageFiltered(
                    imageFilter: ImageFilter.blur(
                      sigmaX: sigma,
                      sigmaY: sigma,
                      tileMode: TileMode.clamp,
                    ),
                    child: Transform.scale(
                      scale: 1.2,
                      child: Image(
                        image: ResizeImage.resizeIfNeeded(
                          160,
                          null,
                          coverImage(coverId, px: 160),
                        ),
                        fit: BoxFit.cover,
                        excludeFromSemantics: true,
                        filterQuality: FilterQuality.low,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
                  ColoredBox(color: Color(0xFF000000).withValues(alpha: shade)),
                ],
              );
            },
          ),
        ),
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
