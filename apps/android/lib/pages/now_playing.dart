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
import '../music/phone_spectrum.dart';
import '../l10n/l10n.dart';
import '../menus.dart';
import '../shell.dart';
import '../state.dart';
import '../theme.dart';
import '../ui.dart';
import '../ui/modal_depth.dart';
import 'comments.dart';
import 'common.dart' show askName;
import 'links.dart';
import 'lyrics_geometry.dart';

class NowPlayingPage extends StatelessWidget {
  const NowPlayingPage({super.key});

  @override
  Widget build(BuildContext context) {
    if (mobileLayout) return const _PhoneNowPlaying();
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
        final baseBg =
            activeTheme.lyricsBackgroundColor ??
            (activeTheme.hasUiPackage ? P.ground : null);
        return ColoredBox(
          color: baseBg == null
              ? pal.deep
              : (Color.lerp(baseBg, pal.deep, activeTheme.paletteMixStrength) ??
                    pal.deep),
          child: ClipRect(
            child: LayoutBuilder(
              builder: (context, box) => Stack(
                children: [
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
    final radius =
        activeTheme.hasLyricsPackage || activeTheme.hasCoverRadiusOverride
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

  /// Current-line font size, translation size and spacing between rows (smaller on phones).
  final double big, subBig, gap;

  /// Where the sung line sits vertically: 0.30 leaves the desktop's track info
  /// above it, 0.5 centres it on the phone.
  final double anchorRatio;

  /// Centre the lines horizontally (the phone page); desktop lyrics are left-aligned.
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

  /// Whether the lines are still moving (finger, wheel or momentum). Then the
  /// anchor shows a hairline over the target row; once the input stops the row
  /// keeps a band until the view returns to the sung line.
  bool _dragging = false;
  Timer? _settle;

  /// When browsing started: for the first 520ms the current line is shrinking, and line positions follow with the same duration so they don't overlap.
  DateTime _since = DateTime(0);
  bool get _settling =>
      DateTime.now().difference(_since) < const Duration(milliseconds: 520);

  /// The last input was a mouse wheel: one notch jumps far, so the position tweens over 90ms; trackpad and momentum follow directly.
  bool _wheel = false;

  /// The touch pointer currently dragging the lines (touch screens).
  int? _touch;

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
    _settle?.cancel();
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
    _keepDragging();
    if (done) _stopFling();
  }

  /// Marks the lines as moving; called on every scroll input (including
  /// momentum). A short pause in the input switches the row to its band.
  void _keepDragging() {
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 160), () {
      if (mounted && _dragging) setState(() => _dragging = false);
    });
    if (!_dragging) setState(() => _dragging = true);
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
    _keepDragging();
  }

  void _resume() {
    _back?.cancel();
    _stopFling();
    _settle?.cancel();
    if (mounted) {
      setState(() {
        _scrolling = false;
        _dragging = false;
      });
    }
  }

  /// Row whose text centre is nearest [y]. [LyricsGeometry.rowAt] picks the
  /// row above whenever the anchor falls in the gap under it, which made the
  /// arrow seek to the line above the one the user was pointing at.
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
        final useCustomFontSize =
            activeTheme.hasLyricsPackage ||
            activeTheme.hasLyricsFontSizeOverride;
        final useCustomLineHeight =
            activeTheme.hasLyricsPackage ||
            activeTheme.hasLyricsLineHeightOverride;
        final effBig = useCustomFontSize
            ? (activeTheme.lyricsFontSize * fontScale).clamp(18.0, 56.0)
            : widget.big;
        final spec = LyricsGeometrySpec(
          lines: ls,
          mode: mode,
          maxWidth: maxW,
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
          big: effBig,
          subBig: useCustomFontSize
              ? (effBig * activeTheme.translationScale).clamp(12.0, 32.0)
              : widget.subBig,
          lineHeight: useCustomLineHeight ? activeTheme.lyricsLineHeight : 1.1,
          fontFamily: activeTheme.lyricsFontFamily ?? activeTheme.uiFontFamily,
          fontFamilyFallback: activeTheme.resolvedLyricsFontFallback,
          gap: useCustomLineHeight
              ? (widget.gap * (activeTheme.lyricsLineHeight / 1.28)).clamp(
                  12.0,
                  56.0,
                )
              : widget.gap,
        );
        final geometry = lyricsGeometryFor(spec);
        final activeRow = _scrolling ? -1 : playing;
        final lastLine = playing >= 0 ? playing : app.lyricAnchorIndex;
        final anchorRow = math.max(0, lastLine);
        // The current line sits at the anchor: 30% on desktop, centred on the phone
        final anchor = box.maxHeight * widget.anchorRatio;
        // Rows are laid out by their top, so half the line's height goes above
        // the anchor to centre the text on it — the same spot the seek row
        // holds while browsing, which keeps a seek from shifting the lyrics
        final follow =
            geometry.top(anchorRow, activeRow: playing) +
            geometry.mainHeight(anchorRow) / 2 -
            anchor;
        // Scroll up at most until the first line rests at the anchor (so the
        // start of a song stays reachable with a centred anchor), down at most
        // until the last line does
        final minOff = math.min(
          geometry.top(0, activeRow: -1) - anchor,
          -(box.maxHeight * 0.08 + 24),
        );
        final maxOff = math.max(
          minOff,
          geometry.top(geometry.lineCount - 1, activeRow: -1) +
              geometry.mainHeight(geometry.lineCount - 1) * spec.small / 2 -
              anchor,
        );
        final offset = _scrolling ? _abs : follow;
        // While browsing, the row nearest the anchor is the one the arrow
        // seeks to; it is also the row shown with a hairline / band, so it
        // always matches what the arrow would jump to.
        final hoverRow = _rowAtAnchor(
          geometry,
          offset + anchor,
          activeRow,
          spec.small,
        );
        // When scrolling starts the current line shrinks but stays in place, and
        // the lines below move up; [follow] is the offset on screen right now,
        // so starting from it doesn't jerk the lyrics
        void scroll(double dy) => _scrollBy(dy, follow, minOff, maxOff);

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

        return GestureDetector(
          // Claim vertical drags: the phone page sits in a PageView, whose
          // horizontal recognizer otherwise won diagonal swipes and flipped the
          // page while the lyrics were being scrolled. The lines themselves are
          // still moved by the raw pointer handlers below.
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: (_) {},
          onVerticalDragUpdate: (_) {},
          onVerticalDragEnd: (_) {},
          child: Listener(
            // Touch screens: drag the lines with a finger (wheel and trackpad are handled below)
            onPointerDown: (e) {
              if (e.kind == PointerDeviceKind.touch) _touch = e.pointer;
            },
            onPointerMove: (e) {
              if (e.pointer != _touch) return;
              _pan(-e.delta.dy, scroll);
            },
            onPointerUp: (e) {
              if (e.pointer != _touch) return;
              _touch = null;
              _panEnd();
            },
            onPointerCancel: (e) {
              if (e.pointer != _touch) return;
              _touch = null;
              _panEnd();
            },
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
                          hover: _scrolling && i == hoverRow,
                          center: widget.center,
                          size: spec.big,
                          subSize: spec.subBig,
                          small: spec.small,
                          subSmall: spec.subSmall,
                          mainHeight: geometry.mainHeight(i),
                        ),
                      ),
                    // Seek row: the line under the anchor, with its time on the
                    // left and the arrow that jumps there on the right. A hairline
                    // while the lines move, a band once they settle; both go away
                    // when the view returns to the sung line (or the arrow is used).
                    Positioned(
                      left: 0,
                      width: maxW,
                      top:
                          geometry.top(hoverRow, activeRow: activeRow) -
                          offset +
                          geometry.mainHeight(hoverRow) * spec.small / 2 -
                          20,
                      height: 40,
                      child: IgnorePointer(
                        ignoring: !_scrolling,
                        child: AnimatedOpacity(
                          duration: fast,
                          opacity: _scrolling ? 1 : 0,
                          child: _SeekRow(
                            time: formatSleepLeft(
                              Duration(milliseconds: ls[hoverRow].start),
                            ),
                            dragging: _dragging,
                            onSeek: () {
                              // Seek first: resuming computes the follow
                              // position from the line being sung, so doing it
                              // the other way round aimed the view at the old
                              // line for a frame and it visibly swung back.
                              app.seekLyric(hoverRow);
                              _resume();
                            },
                          ),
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
    required this.hover,
    required this.center,
    required this.size,
    required this.subSize,
    required this.small,
    required this.subSmall,
    required this.mainHeight,
  });

  final LyricLine? line;
  final String main;
  final String? sub;
  final int distance;

  /// [current]: the enlarged current line. [browsing]: the user is scrolling;
  /// the row under the anchor ([hover]) is fully bright, the others uniformly
  /// semi-transparent, so they stay readable when scrolled far.
  final bool current, browsing, hover;

  /// Centre the text instead of aligning it to the left (the phone page).
  final bool center;

  /// Font size of the current line; other lines use the same layout, with lyrics scaled to [small] and translations to [subSmall].
  final double size, subSize, small, subSmall;

  /// Height of the lyrics laid out at [size], used to put the translation right below the scaled-down lyrics.
  final double mainHeight;

  @override
  Widget build(BuildContext context) {
    final base = browsing
        ? (hover ? 1.0 : 0.35)
        : switch (distance) {
            0 => 1.0,
            1 => 0.5,
            2 => 0.3,
            _ => 0.18,
          };
    // Centre-aligned text has to scale around its middle, or the line drifts
    // sideways while it grows
    final origin = center ? Alignment.topCenter : Alignment.topLeft;
    final align = center ? TextAlign.center : null;
    // Lines aren't tappable: seeking happens through the arrow shown while scrolling.
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 260),
      opacity: base,
      child: TweenAnimationBuilder<double>(
        // 0 = other lines, 1 = current line
        tween: Tween(end: current ? 1 : 0),
        duration: const Duration(milliseconds: 520),
        curve: Curves.easeOutCubic,
        builder: (_, k, _) {
          // Scale only the painting, not the layout: line breaks always match the current line
          final km = small + (1 - small) * k;
          final ks = subSmall + (1 - subSmall) * k;
          final effAlign = activeTheme.hasLyricsAlignOverride
              ? activeTheme.lyricsAlign
              : (activeTheme.nowPlayingLayout == ThemeNowPlayingLayout.centered
                    ? TextAlign.center
                    : (activeTheme.hasLyricsPackage
                          ? activeTheme.lyricsAlign
                          : align));
          final effOrigin = switch (effAlign) {
            TextAlign.center => Alignment.topCenter,
            TextAlign.right => Alignment.topRight,
            _ => origin,
          };
          final lineHeight =
              activeTheme.hasLyricsPackage ||
                  activeTheme.hasLyricsLineHeightOverride
              ? activeTheme.lyricsLineHeight
              : 1.15;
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
              alignment: effOrigin,
              child: current && lyricLine != null
                  ? KaraokeLyricText(
                      line: lyricLine,
                      text: main,
                      textAlign: effAlign,
                      style: lyricStyle,
                      activeColor: lyricColor,
                      inactiveColor: baseLyricText.withValues(alpha: 0.42),
                    )
                  : CjkText(main, textAlign: effAlign, style: lyricStyle),
            ),
          );
          final maxBlur =
              activeTheme.hasLyricsPackage ||
                  activeTheme.hasInactiveLyricsBlurOverride
              ? activeTheme.inactiveLyricsBlur
              : (mobileLayout ? 3.5 : 0.0);
          final blurSigma =
              !current &&
                  !browsing &&
                  !appRenderPaused &&
                  !activeTheme.reducedBlurMode &&
                  maxBlur > 0.1
              ? maxBlur * (distance.clamp(0, 3) / 3.0)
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
                        alignment: effOrigin,
                        child: CjkText(
                          s,
                          textAlign: effAlign,
                          style: tsLyrics(
                            subSize,
                            w: w700,
                            c: activeTheme.lyricsSecondaryTextColor ?? wa(0.85),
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
    );
  }
}

/// The line under the anchor while the lyrics are browsed: its time on the
/// left, the arrow that jumps there on the right. While the lines move it is
/// a hairline crossing the row; once the scroll settles the row keeps a band.
class _SeekRow extends StatelessWidget {
  const _SeekRow({
    required this.time,
    required this.dragging,
    required this.onSeek,
  });

  final String time;
  final bool dragging;
  final VoidCallback onSeek;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        if (dragging)
          Align(
            child: Padding(
              // Stop short of the time on the left and the arrow on the right
              padding: const EdgeInsets.only(left: 56, right: 48),
              child: SizedBox(
                height: 1,
                width: double.infinity,
                child: ColoredBox(color: wa(0.3)),
              ),
            ),
          )
        else
          DecoratedBox(decoration: squircle(10, color: wa(0.1))),
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 12),
            child: tx(time, 12, w: w700, c: wa(0.85), tnum: true),
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: Tap(
            key: const ValueKey('lyric-seek-pill'),
            onTap: onSeek,
            builder: (_, h, p) => SizedBox(
              width: 40,
              height: 40,
              child: Center(
                child: PressScale(
                  pressed: p,
                  down: 0.86,
                  child: const Ico('play', size: 16, color: white),
                ),
              ),
            ),
          ),
        ),
      ],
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
    return ListenableBuilder(
      listenable: app.connect,
      builder: (context, _) {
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

/// Phone Now Playing: a compact track header, the cover / lyrics / comments /
/// similar pages that swipe left and right, and the transport controls.
class _PhoneNowPlaying extends StatefulWidget {
  const _PhoneNowPlaying();

  @override
  State<_PhoneNowPlaying> createState() => _PhoneNowPlayingState();
}

class _PhoneNowPlayingState extends State<_PhoneNowPlaying> {
  /// Page on screen; 0 is the cover, the others follow the list in [build].
  int _page = 0;

  /// Vertical offset while pulling down on the top drag handle / header.
  double _dragOffset = 0;

  void _onHeaderDragUpdate(DragUpdateDetails d) {
    final next = (_dragOffset + d.delta.dy).clamp(0.0, 260.0);
    if (next != _dragOffset) setState(() => _dragOffset = next);
  }

  void _onHeaderDragEnd(DragEndDetails d, AppState app) {
    final vy = d.primaryVelocity ?? 0;
    if (_dragOffset > 72 || vy > 350) {
      setState(() => _dragOffset = 0);
      app.closeNowPlaying();
    } else if (_dragOffset != 0) {
      setState(() => _dragOffset = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final l = context.l10n;
    final t = app.track;
    return ListenableBuilder(
      listenable: app.connect,
      builder: (context, _) {
        final c = app.connect;
        final isRemote = c.shouldShowRemotePlayer;
        final rt = c.remoteTrack;
        final coverId = isRemote && rt != null ? rt.coverUrl : t.cover;
        final mv = !isRemote && t.mv;
        final similar = isRemote ? null : app.similarTo(t);
        final pages = <Widget>[
          const _PhoneCoverPage(),
          // Songs without lyrics (and MVs) keep the single cover page
          if (!isRemote && !mv && (app.hasLyrics || app.lyricsLoading))
            const _PhoneLyrics(),
          if (!isRemote && app.canComments)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: CommentsPanel(track: t),
            ),
          if (!isRemote && app.canSimilar)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: _NpList(
                label: l.npSimilarTo(t.title),
                items: similar ?? const [],
                empty: similar == null ? l.stateLoading : l.npNoSimilar,
                showDur: true,
                onTap: (i) => app.playTrack(similar![i]),
              ),
            ),
        ];
        final page = _page.clamp(0, pages.length - 1);

        // The background uses the current song cover's dominant color, like desktop
        return CoverTone(
          coverId: coverId,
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
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (activeTheme.hasLyricsBackdrop)
                    const Positioned.fill(child: LyricsThemeBackdropLayer()),
                  if (activeTheme.nowPlayingLayout ==
                          ThemeNowPlayingLayout.immersive &&
                      coverId.isNotEmpty)
                    IgnorePointer(
                      child: _PhoneImmersiveBackdrop(coverId: coverId),
                    ),
                  SafeArea(
                    child: AnimatedContainer(
                      duration: _dragOffset > 0
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      transform: Matrix4.translationValues(0, _dragOffset, 0),
                      child: Column(
                        children: [
                          GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onVerticalDragUpdate: _onHeaderDragUpdate,
                            onVerticalDragEnd: (d) => _onHeaderDragEnd(d, app),
                            onVerticalDragCancel: () {
                              if (_dragOffset != 0) {
                                setState(() => _dragOffset = 0);
                              }
                            },
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Container(
                                    width: 38,
                                    height: 4,
                                    decoration: squircle(2, color: wa(0.35)),
                                  ),
                                ),
                                _PhoneHeader(page: page, count: pages.length),
                              ],
                            ),
                          ),
                          Expanded(
                            child: PageView(
                              // The page count changes when lyrics arrive (or the next song
                              // has none), so rebuild the view instead of keeping a
                              // controller that may point past the end.
                              key: ValueKey('np-pages-${pages.length}'),
                              onPageChanged: (i) => setState(() => _page = i),
                              children: pages,
                            ),
                          ),
                          const _PhoneControls(),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _PhoneHeader extends StatelessWidget {
  const _PhoneHeader({required this.page, required this.count});

  /// Page on screen and the number of pages, shown as dots under the title.
  final int page, count;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final c = app.connect;
    final isRemote = c.shouldShowRemotePlayer;
    final rt = c.remoteTrack;
    final l = context.l10n;
    final t = app.track;
    final headerTitle = isRemote
        ? ExtStrings.of(context.l10n.localeName)
              .connectActiveOn(c.remoteDeviceLabel)
        : (app.queueName.isEmpty ? l.npTitle : app.queueName);
    final coverId = isRemote && rt != null ? rt.coverUrl : t.cover;
    final dispTitle = isRemote && rt != null ? rt.title : t.title;
    final dispArtist = isRemote && rt != null ? rt.artist : t.artist;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: Column(
        children: [
          // The queue name is centered on screen, not in the space left between
          // the buttons: the two sides don't have the same number of them.
          SizedBox(
            height: 44,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 96),
                  child: tx(
                    headerTitle,
                    12,
                    w: w600,
                    c: isRemote ? accent : wa(0.6),
                    lines: 1,
                    align: TextAlign.center,
                  ),
                ),
                Row(
                  children: [
                    _PhoneIcon(
                      'chevron-down',
                      l.actionCollapse,
                      app.closeNowPlaying,
                    ),
                    const Spacer(),
                    _PhoneIcon(
                      app.isLiked ? 'heart-filled' : 'heart',
                      app.isLiked ? l.actionUnlike : l.actionLike,
                      app.toggleLike,
                      color: app.isLiked ? heart : wa(0.85),
                    ),
                    Builder(
                      builder: (ctx) => _PhoneIcon('more', l.actionMore, () {
                        final box = ctx.findRenderObject() as RenderBox;
                        showMenu(
                          ctx,
                          box.localToGlobal(Offset(0, box.size.height + 4)),
                          npMoreMenu(ctx),
                        );
                      }, color: wa(0.85)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          // Swipe pages: a dot per page, the current one widened
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < count; i++)
                AnimatedContainer(
                  duration: fast,
                  width: i == page ? 16 : 6,
                  height: 6,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: squircle(3, color: i == page ? white : wa(0.3)),
                ),
            ],
          ),
          // The cover page shows the title under the artwork already
          if (page != 0) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Cover(coverId, w: 44, h: 44, r: 12),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: tx(
                              dispTitle,
                              16,
                              w: w800,
                              f: F.wide,
                              c: white,
                            ),
                          ),
                          if (!isRemote && (t.ref?.explicit ?? false)) ...[
                            const SizedBox(width: 6),
                            const ExplicitBadge(onDark: true),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      tx(dispArtist, 12, w: w600, c: wa(0.7)),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
              ],
            ),
          ],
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
      // Phone: immersive left-aligned lyrics by default, with current line
      // slightly above centre (0.36) and progressive blur on inactive lines.
      // Alignment, size, line height and blur can all be tuned in settings.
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

/// Cover page: artwork and title pulled up under the header, the sung line
/// under them, then the beat bars.
class _PhoneCoverPage extends StatelessWidget {
  const _PhoneCoverPage();

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final c = app.connect;
    final isRemote = c.shouldShowRemotePlayer;
    final playing = isRemote ? c.remotePlaying : app.playing;
    return LayoutBuilder(
      builder: (context, box) {
        // Width sets the artwork, and the height left over after the lyrics
        // and the bars caps it, so short screens still fit everything.
        final art = math
            .min(box.maxWidth - 80, box.maxHeight - 350)
            .clamp(120.0, 300.0);
        return Column(
          children: [
            const SizedBox(height: 28),
            _PhoneBigInfo(size: art),
            const SizedBox(height: 26),
            if (!isRemote) const _PhoneLyricPeek(),
            const SizedBox(height: 40),
            _PhoneBeatBars(playing: playing),
          ],
        );
      },
    );
  }
}

/// Cover and track info shown in place of lyrics when the song has none.
class _PhoneBigInfo extends StatelessWidget {
  const _PhoneBigInfo({this.size});

  /// Fixed artwork size; null fills the space and centres the block.
  final double? size;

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
    return LayoutBuilder(
      builder: (context, box) {
        final art =
            size ??
            math
                .min(box.maxWidth - 80, math.max(120.0, box.maxHeight - 170))
                .clamp(120.0, 300.0);
        final radius =
            activeTheme.hasLyricsPackage || activeTheme.hasCoverRadiusOverride
            ? activeTheme.coverRadius.clamp(0.0, 48.0)
            : art * 0.055;
        final isVinyl =
            activeTheme.nowPlayingLayout == ThemeNowPlayingLayout.vinyl;
        final isPlaying = isRemote ? c.remotePlaying : app.playing;
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            isVinyl
                ? _PhoneVinylDisc(
                    coverId: coverId,
                    size: art,
                    playing: isPlaying,
                  )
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
                  ),
            const SizedBox(height: 26),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: tx(
                      title,
                      22,
                      w: w900,
                      f: F.wide,
                      c: white,
                      lines: 2,
                      align: TextAlign.center,
                    ),
                  ),
                  if (!isRemote && (t.ref?.explicit ?? false)) ...[
                    const SizedBox(width: 8),
                    const ExplicitBadge(onDark: true),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 8),
            tx(artist, 13, w: w600, c: wa(0.7)),
            if (!isRemote) ...[
              const SizedBox(height: 6),
              Tap(
                key: const ValueKey('np-phone-signal-path'),
                onTap: () => showSignalPathDialog(context, app),
                builder: (_, h, _) => Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Center(
                    widthFactor: 1,
                    child: CoverGlass(
                      radius: 12,
                      color: h ? wa(0.22) : wa(0.12),
                      hover: h,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      child: tx(
                        ExtStrings.of(context.l10n.localeName).signalPathLabel,
                        11,
                        w: w700,
                        c: wa(0.9),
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

/// The line being sung, with the one before and the one after it, under the cover.
class _PhoneLyricPeek extends StatefulWidget {
  const _PhoneLyricPeek();

  @override
  State<_PhoneLyricPeek> createState() => _PhoneLyricPeekState();
}

class _PhoneLyricPeekState extends State<_PhoneLyricPeek>
    with SingleTickerProviderStateMixin {
  /// Height of one preview row; three of them are visible.
  static const _rowHeight = 30.0;

  // The position updates about 10 times per second; rebuild only when the
  // sung line changes (same trick as _Lyrics).
  AppState? _app;
  int? _index;
  List<LyricLine>? _lines;

  /// Scrolls from one line to the next like the lyrics page, instead of
  /// swapping the three rows instantly.
  late final AnimationController _move = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
    value: 1,
  );
  late final Animation<double> _ease = _move.drive(
    CurveTween(curve: Curves.easeInOutCubic),
  );
  double _from = 0, _to = 0;

  /// Line at the top edge of the three-row window, fractional while moving.
  double get _scroll => _from + (_to - _from) * _ease.value;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = context.app;
    if (!identical(app, _app)) {
      _app?.pos.removeListener(_onPosition);
      _app = app;
      app.pos.addListener(_onPosition);
      _index = app.lyricIndex;
      _lines = app.lyricLines;
      _from = _to = _index!.toDouble();
    } else if (app.lyricIndex != _index || !identical(app.lyricLines, _lines)) {
      // Sync immediately when offset or lyrics change while playback is paused.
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
    // A seek or a new song jumps instead of scrolling through every line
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
    _app?.pos.removeListener(_onPosition);
    _move.dispose();
    super.dispose();
  }

  /// One preview row; follows the active lyrics alignment and translation mode.
  Widget _row(LyricLine line, LyricMode mode, double scroll, int k) {
    final near = (1 - (k - scroll).abs()).clamp(0.0, 1.0);
    final e = near * near * (3 - 2 * near);
    final hasTrans = line.trans.isNotEmpty;
    final primary = mode == LyricMode.trans && hasTrans
        ? line.trans
        : line.text;
    final secondary = mode == LyricMode.both && hasTrans ? line.trans : null;
    final effAlign = activeTheme.hasLyricsAlignOverride
        ? activeTheme.lyricsAlign
        : (activeTheme.nowPlayingLayout == ThemeNowPlayingLayout.centered
              ? TextAlign.center
              : (activeTheme.hasLyricsPackage
                    ? activeTheme.lyricsAlign
                    : TextAlign.left));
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
    return Opacity(
      opacity: 0.45 + 0.55 * e,
      child: _crispScale(
        scale: 0.94 + 0.22 * e,
        alignment: scaleAlign,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: crossAlign,
          children: [
            if ((k - scroll).abs() < 0.35)
              KaraokeLyricText(
                line: line,
                text: primary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: effAlign,
                style: tsLyrics(13.5, w: w700, c: white, h: 1.15),
                activeColor: activeTheme.lyricsAccentColor ?? white,
                inactiveColor: wa(0.45),
              )
            else
              Text(
                primary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: effAlign,
                style: tsLyrics(13.5, w: w700, c: white, h: 1.15),
              ),
            if (secondary != null)
              Text(
                secondary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: effAlign,
                style: ts(11, w: w600, c: wa(0.75), h: 1.15),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final lines = app.lyricLines;
    if (lines.isEmpty) return const SizedBox.shrink();
    final mode = app.lyricMode;
    final showSub =
        mode == LyricMode.both && lines.any((l) => l.trans.isNotEmpty);
    final rowH = showSub ? 40.0 : _rowHeight;
    final effAlign = activeTheme.hasLyricsAlignOverride
        ? activeTheme.lyricsAlign
        : (activeTheme.nowPlayingLayout == ThemeNowPlayingLayout.centered
              ? TextAlign.center
              : (activeTheme.hasLyricsPackage
                    ? activeTheme.lyricsAlign
                    : TextAlign.left));
    final slotAlign = switch (effAlign) {
      TextAlign.center => Alignment.center,
      TextAlign.right => Alignment.centerRight,
      _ => Alignment.centerLeft,
    };
    return RepaintBoundary(
      child: SizedBox(
        height: rowH * 3,
        child: ClipRect(
          child: AnimatedBuilder(
            animation: _ease,
            builder: (context, _) {
              final scroll = _scroll;
              // One row above the window so it slides in from the top edge
              final first = scroll.floor() - 1;
              return Stack(
                children: [
                  for (var k = first; k <= first + 4; k++)
                    if (k >= 0 && k < lines.length)
                      Positioned(
                        left: 28,
                        right: 28,
                        top: (k - scroll + 1) * rowH,
                        height: rowH,
                        child: Align(
                          alignment: slotAlign,
                          // The emphasis follows the distance from the middle
                          // row continuously, so the line grows and lights up
                          // as it slides in instead of snapping when it arrives
                          child: _row(lines[k], mode, scroll, k),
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

/// Beat bars under the lyrics: a row of capsules, tallest in the middle.
/// There is no tap on the audio Android is playing, so the motion is a
/// simulated groove — a pulse at [_bpm] running out from the centre, with a
/// little flutter per bar — while the song plays, and a flat row on pause.
class _PhoneBeatBars extends StatefulWidget {
  const _PhoneBeatBars({required this.playing});

  final bool playing;

  @override
  State<_PhoneBeatBars> createState() => _PhoneBeatBarsState();
}

class _PhoneBeatBarsState extends State<_PhoneBeatBars> {
  /// Bars in the row; odd, so one sits on the centre line.
  static const _count = 33;

  /// Simulated tempo of the pulse.
  static const _bpm = 112.0;

  static const _height = 46.0;

  final _levels = List<double>.filled(_count, 0.06);
  final _paint = _BeatPaint();
  double _time = 0;
  bool _running = false;
  bool _enabled = true;

  @override
  void initState() {
    super.initState();
    if (widget.playing) _run();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Offstage / muted subtrees (TickerMode off) don't animate
    _enabled = TickerMode.valuesOf(context).enabled;
    if (!_enabled) {
      _stop();
    } else if (widget.playing) {
      _run();
    }
  }

  @override
  void didUpdateWidget(_PhoneBeatBars old) {
    super.didUpdateWidget(old);
    // Pausing still animates: the bars fall back to the flat row, then stop
    if (widget.playing) _run();
  }

  void _run() {
    if (_running || !_enabled) return;
    _running = true;
    // Real spectrum when Android allows reading the sound, simulation otherwise
    unawaited(PhoneSpectrum.instance.attach());
    FrameClock.instance.add(_tick);
  }

  void _stop() {
    if (!_running) return;
    _running = false;
    PhoneSpectrum.instance.detach();
    FrameClock.instance.remove(_tick);
  }

  /// Height (0–1) bar [i] heads for: a flat row when paused, the measured band
  /// when the real spectrum is available, otherwise a cosine envelope from the
  /// centre with a beat pulse travelling outward.
  double _target(int i) {
    final mid = (_count - 1) / 2;
    final d = (i - mid).abs() / mid;
    final env = math.pow(math.cos(d * math.pi / 2), 1.4).toDouble();
    if (!widget.playing) return 0.05 + 0.07 * env;
    final live = PhoneSpectrum.instance.levels;
    if (live != null) {
      // Low frequencies sit in the middle, the row mirrors them outwards
      final band = (d * (live.length - 1)).round();
      return (0.12 + 0.88 * live[band]).clamp(0.0, 1.0);
    }
    final pulse =
        0.5 + 0.5 * math.sin((_time * _bpm / 60 - d * 0.22) * 2 * math.pi);
    final flutter = 0.72 + 0.28 * math.sin(_time * 6.1 + i * 1.9);
    final level = math.pow(pulse, 4) * flutter;
    return (0.12 + 0.88 * env * level).clamp(0.0, 1.0);
  }

  void _tick(Duration now, double dt) {
    _time += dt;
    _watchLive(dt);
    var moved = false;
    var settled = true;
    for (var i = 0; i < _count; i++) {
      final target = _target(i);
      final cur = _levels[i];
      // Fast on the way up, slower on the way down, like a level meter
      final next = cur + (target - cur) * (target > cur ? 0.5 : 0.14);
      _levels[i] = next;
      if ((next - target).abs() > 0.01) settled = false;
      if ((next - cur).abs() > 0.002) moved = true;
    }
    if (moved) _paint.notify();
    if (!widget.playing && settled) _stop();
  }

  /// How long the measured bands have been silent. Some ROMs hand out an empty
  /// spectrum for the global session; after a couple of seconds of that the
  /// bars go back to their simulated groove instead of sitting flat.
  double _silent = 0;

  void _watchLive(double dt) {
    final live = PhoneSpectrum.instance.levels;
    if (live == null) return;
    var peak = 0.0;
    for (final v in live) {
      if (v > peak) peak = v;
    }
    _silent = peak < 0.02 ? _silent + dt : 0;
    if (_silent > 2) {
      _silent = 0;
      PhoneSpectrum.instance.giveUp();
    }
  }

  @override
  void dispose() {
    _stop();
    _paint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 64),
        child: SizedBox(
          height: _height,
          width: double.infinity,
          child: CustomPaint(
            painter: _BeatBarsPainter(
              _levels,
              activeTheme.spectrumColor ??
                  activeTheme.lyricsAccentColor ??
                  wa(0.85),
              _paint,
            ),
          ),
        ),
      ),
    );
  }
}

class _BeatPaint extends ChangeNotifier {
  void notify() => notifyListeners();
}

class _BeatBarsPainter extends CustomPainter {
  _BeatBarsPainter(this.levels, this.color, Listenable repaint)
    : super(repaint: repaint);

  /// Levels as last painted; [repaint] fires when they move.
  final List<double> levels;
  final Color color;

  static const _barW = 3.0;
  static const _minH = 4.0;

  @override
  void paint(Canvas canvas, Size size) {
    final n = levels.length;
    final gap = (size.width - _barW * n) / (n - 1);
    if (gap <= 0) return;
    final paint = Paint()..color = color;
    const r = Radius.circular(_barW / 2);
    for (var i = 0; i < n; i++) {
      // Bars stand on the baseline and grow upward
      final h = math.max(_minH, size.height * levels[i]);
      final x = i * (_barW + gap);
      canvas.drawRRect(
        RRect.fromLTRBR(x, size.height - h, x + _barW, size.height, r),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BeatBarsPainter old) => false;
}

class _PhoneControls extends StatelessWidget {
  const _PhoneControls();

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final c = app.connect;
    final isRemote = c.shouldShowRemotePlayer;
    final l = context.l10n;
    final effShuffle = isRemote ? c.remoteShuffle : app.shuffle;
    final effRepeat = isRemote ? c.remoteRepeatMode : app.repeatMode;
    final effPlaying = isRemote ? c.remotePlaying : app.playing;
    // One button for the play mode: it cycles through the modes on tap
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
          const _PhoneProgress(),
          const SizedBox(height: 2),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _PhoneIcon(
                mode.icon,
                mode.tip,
                isRemote ? c.remoteCyclePlayMode : () => _cycleMode(app),
                size: 20,
                color: effShuffle || effRepeat != LoopMode.off ? accent : white,
              ),
              _PhoneIcon(
                'previous',
                l.actionPrev,
                isRemote ? c.remotePrev : app.prev,
                size: 30,
              ),
              Tap(
                key: const ValueKey('np-phone-play'),
                tip: effPlaying ? l.actionPause : l.actionPlay,
                tipOnCover: true,
                onTap: isRemote ? c.remoteTogglePlay : app.togglePlay,
                builder: (_, h, p) => PressScale(
                  pressed: p,
                  down: 0.9,
                  child: GlassButton(
                    dark: false,
                    duration: Duration.zero,
                    width: 60,
                    height: 60,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: white,
                      shape: BoxShape.circle,
                    ),
                    child: Ico(
                      effPlaying ? 'pause' : 'play',
                      size: 30,
                      color: darkInk,
                    ),
                  ),
                ),
              ),
              _PhoneIcon(
                'next',
                l.actionNext,
                isRemote ? c.remoteNext : app.next,
                size: 30,
              ),
              _PhoneIcon(
                'queue',
                l.miniQueue,
                () => showQueueSheet(context),
                size: 20,
                color: wa(0.85),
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
                builder: (_, h, p) => GlassCard(
                  dark: true,
                  enabled: !c.isControllingRemote,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: squircle(
                    14,
                    color: c.isControllingRemote
                        ? accent.withValues(alpha: 0.24)
                        : wa(0.12),
                    side: BorderSide(
                      color: c.isControllingRemote
                          ? accent.withValues(alpha: 0.65)
                          : wa(0.18),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ConnectGlyph(
                        size: 14,
                        color: c.isControllingRemote ? accent : white,
                      ),
                      const SizedBox(width: 6),
                      tx(
                        c.isControllingRemote
                            ? c.remoteDeviceLabel
                            : ExtStrings.of(context.l10n.localeName)
                                  .connectThisDeviceShort,
                        12,
                        w: w700,
                        c: c.isControllingRemote ? accent : white,
                      ),
                    ],
                  ),
                ),
              ),
              if (c.isControllingRemote) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: ConnectVolumeSlider(
                    value: c.remoteVolume,
                    onChanged: c.remoteSetVolume,
                    activeColor: white,
                    trackColor: wa(0.25),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 34,
                  child: tx(
                    '${(c.remoteVolume * 100).round()}%',
                    11,
                    w: w600,
                    c: wa(0.78),
                    tnum: true,
                    align: TextAlign.right,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// 不循环 → 列表循环 → 单曲循环 → 随机播放, then back to 不循环.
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

/// Closes the phone queue sheet; false when it isn't open.
bool closeQueueSheet() {
  final entry = _queueEntry;
  if (entry == null) return false;
  _queueEntry = null;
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
              child: ListenableBuilder(
                listenable: app.connect,
                builder: (context, _) {
                  final c = app.connect;
                  final isRemote = c.isControllingRemote;
                  final remoteItems = c.remoteQueue;
                  final items = isRemote
                      ? remoteItems
                            .map(
                              (r) => Track(
                                title: r.title,
                                artist: r.artist,
                                album: r.album,
                                cover: r.coverUrl,
                                seconds: (r.durationMs / 1000).round(),
                              ),
                            )
                            .toList(growable: false)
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
                                () async {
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

class _PhoneProgress extends StatelessWidget {
  const _PhoneProgress();

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final c = app.connect;
    if (c.shouldShowRemotePlayer) {
      final duration = c.remoteDurationSec;
      return Scrubber(
        onChanged: (_) {},
        onCommit: (at) {
          if (duration > 0) c.remoteSeek(at * duration);
        },
        builder: (_, at, dragging) {
          final prog = (dragging && at != null ? at : c.remoteProgress).clamp(
            0.0,
            1.0,
          );
          final elapsed = dragging && at != null
              ? at * duration
              : c.remotePositionSec;
          return Column(
            children: [
              SizedBox(
                height: 24,
                child: LayoutBuilder(
                  builder: (context, box) {
                    final w = box.maxWidth;
                    return Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        CoverGlass(
                          track: true,
                          height: 4,
                          radius: 2,
                          color: wa(.25),
                          child: const SizedBox.expand(),
                        ),
                        Container(
                          height: 4,
                          width: w * prog,
                          decoration: squircle(2, color: white),
                        ),
                        Positioned(
                          left: (w * prog - 6).clamp(
                            0.0,
                            math.max(0.0, w - 12),
                          ),
                          child: Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: white,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: ba(0.3),
                                  blurRadius: 6,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              Row(
                children: [
                  tx(fmtTime(elapsed), 11, w: w600, c: wa(0.7), tnum: true),
                  const Spacer(),
                  tx(fmtTime(duration), 11, w: w600, c: wa(0.5), tnum: true),
                ],
              ),
            ],
          );
        },
      );
    }
    return ValueListenableBuilder<double>(
      valueListenable: app.pos,
      builder: (context, _, _) {
        final duration = app.playbackDuration;
        return Scrubber(
          onChanged: app.scrub,
          onCancel: app.cancelScrub,
          onCommit: app.seek,
          builder: (_, at, dragging) {
            final prog = (dragging && at != null ? at : app.progress).clamp(
              0.0,
              1.0,
            );
            return Column(
              children: [
                SizedBox(
                  height: 24,
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final w = box.maxWidth;
                      return Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          CoverGlass(
                            track: true,
                            radius: 3,
                            color: wa(.25),
                            height:
                                activeTheme.scrubberStyle ==
                                    ThemeScrubberStyle.thin
                                ? 2
                                : (activeTheme.scrubberStyle ==
                                          ThemeScrubberStyle.pill
                                      ? 6
                                      : 4),
                            child: const SizedBox.expand(),
                          ),
                          Container(
                            height:
                                activeTheme.scrubberStyle ==
                                    ThemeScrubberStyle.thin
                                ? 2
                                : (activeTheme.scrubberStyle ==
                                          ThemeScrubberStyle.pill
                                      ? 6
                                      : 4),
                            width: w * prog,
                            decoration: squircle(
                              3,
                              color:
                                  activeTheme.scrubberStyle ==
                                      ThemeScrubberStyle.pill
                                  ? accent
                                  : white,
                            ),
                          ),
                          Positioned(
                            left: (w * prog - 6).clamp(
                              0.0,
                              math.max(0.0, w - 12),
                            ),
                            child: Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                color: white,
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: ba(0.3),
                                    blurRadius: 6,
                                    offset: const Offset(0, 2),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                Row(
                  children: [
                    tx(
                      fmtTime(
                        dragging && at != null ? at * duration : app.position,
                      ),
                      11,
                      w: w600,
                      c: wa(0.7),
                      tnum: true,
                    ),
                    const Spacer(),
                    tx(fmtTime(duration), 11, w: w600, c: wa(0.5), tnum: true),
                  ],
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// Round 44×44 icon button for the cover-color surfaces of the phone layout.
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
      builder: (_, h, p) => GlassButton(
        dark: true,
        duration: Duration.zero,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          color: Color(0x00131420),
        ),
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

class _PhoneImmersiveBackdrop extends StatelessWidget {
  const _PhoneImmersiveBackdrop({required this.coverId});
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
        imageFilter: ImageFilter.blur(sigmaX: 40, sigmaY: 40),
        child: img,
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        Opacity(opacity: 0.45, child: img),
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

class _PhoneVinylDisc extends StatefulWidget {
  const _PhoneVinylDisc({
    required this.coverId,
    required this.size,
    required this.playing,
  });
  final String coverId;
  final double size;
  final bool playing;

  @override
  State<_PhoneVinylDisc> createState() => _PhoneVinylDiscState();
}

class _PhoneVinylDiscState extends State<_PhoneVinylDisc>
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
  void didUpdateWidget(covariant _PhoneVinylDisc old) {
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
              blurRadius: 48,
              offset: const Offset(0, 20),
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
