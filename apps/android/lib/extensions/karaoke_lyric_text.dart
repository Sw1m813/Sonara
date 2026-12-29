// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/widgets.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart'
    show computeAppleMusicLift;

import '../data.dart';
import '../ios/lyric_cues.dart' show LyricCue, lyricCues;
import '../music/lyric_clock.dart';
import '../state.dart';
import '../theme.dart';
import '../ui/frame_clock.dart';

/// Keeps the same shaped paragraph, selection geometry and semantics as an
/// inactive row. Only the paint of the currently sung row follows the clock.
class KaraokeLyricText extends StatefulWidget {
  /// Extra paint space for a Gaussian tail, glyph overhang and lifted notes.
  static double glowBleed(double radius) => radius.clamp(4.0, 36.0) * 3.5 + 18;

  const KaraokeLyricText({
    super.key,
    required this.line,
    required this.text,
    required this.style,
    required this.activeColor,
    required this.inactiveColor,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.overrideGlowEnabled,
    this.overrideGlowRadius,
    this.overrideGlowIntensity,
    this.overrideWordFloat,
    this.overridePositionMs,
    this.overridePlaying,
    this.overrideSimulateKaraoke,
  });

  final LyricLine line;
  final String text;
  final TextStyle style;
  final Color activeColor;
  final Color inactiveColor;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  /// Optional overrides used by the live Settings preview card so it shares
  /// the exact same rendering engine as in-app lyrics.
  final bool? overrideGlowEnabled;
  final double? overrideGlowRadius;
  final double? overrideGlowIntensity;
  final bool? overrideWordFloat;
  final int Function()? overridePositionMs;
  final bool? overridePlaying;
  final bool? overrideSimulateKaraoke;

  @override
  State<KaraokeLyricText> createState() => _KaraokeLyricTextState();
}

class _KaraokeLyricTextState extends State<KaraokeLyricText>
    with SingleTickerProviderStateMixin {
  static const _maxLeadMs = 250;
  final _clock = FrameClock.instance;
  final _playhead = LyricClock();
  final _time = ValueNotifier<int>(0);
  Ticker? _vsync;
  Timer? _wake;
  AppState? _app;
  int _position = 0;
  int _activeUntil = 0;
  bool _highRefresh = false;
  bool _enabled = false;
  bool _running = false;
  List<LyricCue> _cues = const [];
  ({LyricLine line, String text, bool simulate, bool trans, int end})? _source;

  @override
  void initState() {
    super.initState();
    appRenderPause.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = context.app;
    final enabled = TickerMode.valuesOf(context).enabled;
    final highRefresh = View.of(context).display.refreshRate > 60;
    if (_enabled != enabled || _highRefresh != highRefresh) {
      _enabled = enabled;
      _highRefresh = highRefresh;
      _source = null;
    }
    if (_app != app) {
      _app?.uiPos.removeListener(_sync);
      _app = app;
      _source = null;
      app.uiPos.addListener(_sync);
    }
    _configure();
  }

  @override
  void didUpdateWidget(KaraokeLyricText oldWidget) {
    super.didUpdateWidget(oldWidget);
    _configure();
  }

  void _configure() {
    final app = _app!;
    final source = (
      line: widget.line,
      text: widget.text,
      simulate: widget.overrideSimulateKaraoke ?? app.simulateKaraokeLrc,
      trans:
          widget.overridePositionMs == null &&
          app.lyricMode == LyricMode.trans &&
          widget.line.trans.trim().isNotEmpty,
      end: (app.playbackDuration * 1000).round(),
    );
    final changed = _source != source;
    if (changed) {
      _source = source;
      _cues = lyricCues(
        source.line,
        text: source.text,
        simulate: source.simulate,
        trackEndMs: source.end,
        translation: source.trans,
      );
    }
    if (changed ||
        widget.overridePositionMs != null ||
        _position != app.effectiveLyricPositionMs ||
        _running != (widget.overridePlaying ?? app.lyricClockRunning)) {
      _sync();
    }
  }

  void _sync() {
    _wake?.cancel();
    _wake = null;
    if (!_enabled || appRenderPaused || _cues.isEmpty) {
      _animate(false);
      return;
    }
    final app = _app!;
    final preview = widget.overridePositionMs;
    _position = preview?.call() ?? app.effectiveLyricPositionMs;
    _running = widget.overridePlaying ?? app.lyricClockRunning;
    if (preview != null) {
      _time.value = _position;
      _animate(_running);
      return;
    }
    _playhead.sync(_position, playing: _running, force: true);
    _updateCue(_position);
  }

  // Keep the settings preview and ordinary displays on the shared clock.
  // Only actual sung words need the extra frames on a high-refresh display.
  void _animate(bool active) {
    if (active && _highRefresh && widget.overridePositionMs == null) {
      _clock.remove(_onClock);
      final ticker = _vsync ??= createTicker((_) => _tick());
      if (!ticker.isActive) ticker.start();
    } else {
      _vsync?.stop();
      if (active) {
        _clock.add(_onClock);
      } else {
        _clock.remove(_onClock);
      }
    }
  }

  void _onClock(Duration _, double _) => _tick();

  void _tick() {
    if (appRenderPaused) {
      _animate(false);
      return;
    }
    if (widget.overridePositionMs case final preview?) {
      _time.value = preview();
      return;
    }
    final now = math.min(_playhead.positionMs, _position + _maxLeadMs);
    if (now < _activeUntil) {
      _time.value = now;
    } else {
      _updateCue(now);
    }
  }

  // Between words the last completed cue represents the same ink for every
  // player sample. Wake once for a nearby onset, never past the stall limit.
  void _updateCue(int now) {
    final limit = _position + _maxLeadMs;
    var next = limit;
    var completed = 0;
    for (final cue in _cues) {
      if (cue.endMs <= now) {
        completed = math.max(completed, cue.endMs);
      } else if (cue.startMs <= now) {
        _activeUntil = math.min(limit, cue.endMs);
        _time.value = now;
        _animate(_running && now < _activeUntil);
        return;
      } else {
        next = math.min(next, cue.startMs);
      }
    }
    _activeUntil = 0;
    _time.value = completed;
    _animate(false);
    if (_running && next < limit) {
      _wake = Timer(Duration(milliseconds: next - now), _tick);
    }
  }

  @override
  void dispose() {
    appRenderPause.removeListener(_sync);
    _app?.uiPos.removeListener(_sync);
    _wake?.cancel();
    _vsync?.dispose();
    _clock.remove(_onClock);
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = CjkText(
      widget.text,
      textAlign: widget.textAlign,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
      style: widget.style.copyWith(
        color: widget.activeColor,
        // A paragraph shadow also paints behind pending words. Mask the
        // sung glyphs before blurring them in the timed renderer instead.
        shadows: _cues.isEmpty ? widget.style.shadows : const [],
      ),
    );
    if (_cues.isEmpty) return text;
    final app = _app!;
    return _Sweep(
      time: _time,
      cues: _cues,
      active: widget.activeColor,
      inactive: widget.inactiveColor,
      shadows: widget.style.shadows ?? const [],
      reduceMotion: MediaQuery.maybeDisableAnimationsOf(context) ?? false,
      glowEnabled: widget.overrideGlowEnabled ?? app.karaokeGlowEnabled,
      glowRadius: (widget.overrideGlowRadius ?? app.karaokeGlowRadius).clamp(
        4.0,
        36.0,
      ),
      glowIntensity: (widget.overrideGlowIntensity ?? app.karaokeGlowIntensity)
          .clamp(0.1, 1.0),
      wordFloat: widget.overrideWordFloat ?? app.karaokeWordFloat,
      child: text,
    );
  }
}

class _Sweep extends SingleChildRenderObjectWidget {
  const _Sweep({
    required this.time,
    required this.cues,
    required this.active,
    required this.inactive,
    required this.shadows,
    required this.reduceMotion,
    required this.glowEnabled,
    required this.glowRadius,
    required this.glowIntensity,
    required this.wordFloat,
    required super.child,
  });

  final ValueListenable<int> time;
  final List<LyricCue> cues;
  final Color active;
  final Color inactive;
  final List<Shadow> shadows;
  final bool reduceMotion;
  final bool glowEnabled;
  final double glowRadius;
  final double glowIntensity;
  final bool wordFloat;

  @override
  _RenderSweep createRenderObject(BuildContext context) => _RenderSweep(this);

  @override
  void updateRenderObject(BuildContext context, _RenderSweep renderObject) {
    renderObject.config = this;
  }
}

typedef _Fragment = ({
  Rect bounds,
  Rect mask,
  bool rtl,
  double start,
  double end,
});

/// The masks stay identical between cue boundaries, including during a pause.
/// Rebuild them on a boundary crossing in either direction, not on every tick.
class _InkLayer {
  _InkLayer(this.painter, this.fragments);
  final TextPainter? painter;
  final List<_Fragment> fragments;
  final pending = Path();
  final active = <_Fragment>[];
  Path? complete;
  Rect? sungBounds;
  double _from = 0, _until = 0;

  void prepare(int now, Rect bounds) {
    if (now >= _from && now < _until) return;
    _from = double.negativeInfinity;
    _until = double.infinity;
    pending
      ..reset()
      ..fillType = PathFillType.evenOdd
      ..addRect(bounds);
    active.clear();
    complete = null;
    sungBounds = null;
    for (final f in fragments) {
      // The first lit sample is strictly after the fragment's onset.
      final onset = f.start.floorToDouble() + 1;
      if (now < onset) {
        _until = math.min(_until, onset);
        continue;
      }
      pending.addRect(f.mask);
      sungBounds = sungBounds?.expandToInclude(f.mask) ?? f.mask;
      if (now >= f.end) {
        _from = math.max(_from, f.end);
        (complete ??= Path()).addRect(f.mask);
      } else {
        _from = math.max(_from, onset);
        _until = math.min(_until, f.end);
        active.add(f);
      }
    }
  }
}

double _edge(_Fragment f, double fraction) {
  final feather = math.min(f.bounds.width * .42, f.bounds.height * .32);
  final delta = (f.bounds.width + 2 * feather) * fraction - feather;
  return f.rtl ? f.bounds.right - delta : f.bounds.left + delta;
}

Rect _litRect(_Fragment f, double x) {
  final r = f.mask;
  final cut = x.clamp(r.left, r.right);
  return f.rtl
      ? Rect.fromLTRB(cut, r.top, r.right, r.bottom)
      : Rect.fromLTRB(r.left, r.top, cut, r.bottom);
}

/// Clip the already shaped text, so a word spanning a line break lights up
/// in reading order and an "i" does not consume as much space as a "W".
class _RenderSweep extends RenderProxyBox {
  _RenderSweep(this._config);
  _Sweep _config;
  List<_InkLayer>? _layers;
  InlineSpan? _measuredText;
  TextPainter? _pendingPainter;
  double _lift = 0;
  int _lastEnd = 0;

  // Keep layout, hit testing and accessibility tied to the shaped paragraph.
  // Its repaint texture also needs space for the halo outside both line ends.
  @override
  bool get isRepaintBoundary => true;

  @override
  Rect get paintBounds {
    var bleed = _config.glowEnabled
        ? KaraokeLyricText.glowBleed(_config.glowRadius)
        : 16.0;
    for (final shadow in _config.shadows) {
      bleed = math.max(
        bleed,
        shadow.blurSigma * 3.5 + shadow.offset.distance + 18,
      );
    }
    return super.paintBounds.inflate(bleed);
  }

  void _invalidateLayout() {
    _pendingPainter?.dispose();
    _pendingPainter = null;
    _measuredText = null;
    for (final layer in _layers ?? const <_InkLayer>[]) {
      layer.painter?.dispose();
    }
    _layers = null;
  }

  @override
  void dispose() {
    _invalidateLayout();
    super.dispose();
  }

  set config(_Sweep value) {
    if (_config.cues != value.cues ||
        _config.active != value.active ||
        _config.inactive != value.inactive) {
      _invalidateLayout();
    }
    if (attached && _config.time != value.time) {
      _config.time.removeListener(markNeedsPaint);
      value.time.addListener(markNeedsPaint);
    }
    _config = value;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _config.time.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _config.time.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void performLayout() {
    super.performLayout();
    _invalidateLayout();
  }

  List<_InkLayer> _measure(RenderParagraph paragraph) {
    _measuredText = paragraph.text;
    final result = <_Fragment>[];
    _lastEnd = 0;
    for (final cue in _config.cues) {
      final runs = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: cue.from, extentOffset: cue.to),
        boxHeightStyle: ui.BoxHeightStyle.max,
      );
      // Font fallback can split a single word into multiple boxes. Only
      // wrap and bidi boundaries should restart the sweep.
      final boxes = <ui.TextBox>[];
      for (final run in runs) {
        final last = boxes.lastOrNull;
        if (last != null &&
            last.direction == run.direction &&
            last.top == run.top &&
            last.bottom == run.bottom &&
            (last.end - run.start).abs() < 0.1) {
          boxes[boxes.length - 1] = ui.TextBox.fromLTRBD(
            math.min(last.left, run.left),
            run.top,
            math.max(last.right, run.right),
            run.bottom,
            run.direction,
          );
        } else {
          boxes.add(run);
        }
      }
      final width = boxes.fold(0.0, (v, b) => v + b.right - b.left);
      if (width <= 0) continue;
      _lastEnd = math.max(_lastEnd, cue.endMs);
      final msPerPixel = (cue.endMs - cue.startMs) / width;
      var start = cue.startMs.toDouble();
      for (final (index, box) in boxes.indexed) {
        final bounds = box.toRect();
        if (bounds.isEmpty) continue;
        final end = index == boxes.length - 1
            ? cue.endMs.toDouble()
            : start + bounds.width * msPerPixel;
        result.add((
          bounds: bounds,
          mask: bounds,
          rtl: box.direction == TextDirection.rtl,
          start: start,
          end: end,
        ));
        start = end;
      }
    }
    // Selection boxes measure advance, not ink. Let descenders and side
    // bearings reach into empty space, stopping halfway to adjacent words.
    // Keep the original bounds for timing and gradient geometry.
    result.sort((a, b) {
      final row = a.bounds.top.compareTo(b.bounds.top);
      return row == 0 ? a.bounds.left.compareTo(b.bounds.left) : row;
    });
    for (var i = 0; i < result.length; i++) {
      final f = result[i];
      final b = f.bounds;
      final before = i == 0 ? null : result[i - 1].bounds;
      final after = i + 1 == result.length ? null : result[i + 1].bounds;
      final bleed = b.height * .18;
      final left = before?.top == b.top
          ? ((b.left - before!.right) / 2).clamp(0.0, bleed)
          : bleed;
      final right = after?.top == b.top
          ? ((after!.left - b.right) / 2).clamp(0.0, bleed)
          : bleed;
      final mask = Rect.fromLTRB(
        b.left - left,
        b.top - bleed,
        b.right + right,
        b.bottom + bleed,
      );
      result[i] = (
        bounds: b,
        mask: mask,
        rtl: f.rtl,
        start: f.start,
        end: f.end,
      );
    }
    // Use the same displacement for every word, even across font changes.
    _lift = result.isEmpty ? 0 : result.first.bounds.height * .065;
    if (result.isEmpty || result.first.bounds.top == result.last.bounds.top) {
      if (result.isNotEmpty) _pendingPainter = _pendingInk(paragraph);
      return [_InkLayer(null, result)];
    }
    return _wrappedLayers(paragraph, result);
  }

  // Reuse the shaped CJK runs. A single uniform foreground can be tinted
  // once instead of filtering an offscreen paragraph on every sweep frame.
  TextPainter? _pendingInk(RenderParagraph paragraph) {
    final span = paragraph.text;
    final style = span.style;
    if (span is! TextSpan ||
        style == null ||
        style.color != _config.active ||
        !paragraph.softWrap ||
        paragraph.didExceedMaxLines ||
        !_plainInk(span)) {
      return null;
    }
    // srcIn multiplies both alphas, including a translucent active color.
    final color = _config.inactive.withValues(
      alpha: _config.inactive.a * _config.active.a,
    );
    final painter = _layout(
      paragraph,
      TextSpan(
        text: span.text,
        style: style.copyWith(color: color),
        children: span.children,
      ),
    );
    if (painter.didExceedMaxLines ||
        painter.width > paragraph.size.width ||
        painter.height > paragraph.size.height ||
        painter.computeLineMetrics().length != 1) {
      painter.dispose();
      return null;
    }
    return painter;
  }

  static bool _plainInk(TextSpan span) {
    final style = span.style;
    if (style != null &&
        (style.foreground != null ||
            style.background != null ||
            style.backgroundColor != null ||
            (style.decoration != null &&
                style.decoration != TextDecoration.none) ||
            (style.shadows?.isNotEmpty ?? false))) {
      return false;
    }
    for (final child in span.children ?? const <InlineSpan>[]) {
      if (child is! TextSpan ||
          child.style?.color != null ||
          !_plainInk(child)) {
        return false;
      }
    }
    return true;
  }

  TextPainter _layout(RenderParagraph paragraph, InlineSpan span) =>
      TextPainter(
        text: span,
        textAlign: paragraph.textAlign,
        textDirection: paragraph.textDirection,
        textScaler: paragraph.textScaler,
        maxLines: paragraph.maxLines,
        ellipsis: paragraph.overflow == TextOverflow.ellipsis ? '…' : null,
        locale: paragraph.locale,
        strutStyle: paragraph.strutStyle,
        textWidthBasis: paragraph.textWidthBasis,
        textHeightBehavior: paragraph.textHeightBehavior,
      )..layout(
        minWidth: paragraph.constraints.minWidth,
        maxWidth: paragraph.constraints.maxWidth,
      );

  // Selection boxes measure line advances. CJK ascenders can extend into the
  // row above, while a Latin descender can cross into the row below. Isolate
  // alternating rows so even overlapping ink never shares a sweep mask.
  // Keep the entire styled string in both layouts for shaping and bidi.
  List<_InkLayer> _wrappedLayers(
    RenderParagraph paragraph,
    List<_Fragment> fragments,
  ) {
    final text = paragraph.text.toPlainText();
    final rows = <String>[];
    final parity = <double, int>{};
    final measured = _layout(paragraph, paragraph.text);
    var last = 0;
    for (var i = 0; i < text.length;) {
      final range = measured.getLineBoundary(TextPosition(offset: i));
      if (!range.isValid) break;
      // A hard line break is not part of either line's text range.
      if (range.end <= i) {
        i++;
        continue;
      }
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: range.start, extentOffset: range.end),
        boxHeightStyle: ui.BoxHeightStyle.max,
      );
      for (final box in boxes) {
        parity[box.top] = rows.length % 2;
      }
      rows.add(text.substring(last, range.end));
      last = range.end;
      i = range.end;
    }
    measured.dispose();
    if (rows.isEmpty) return [_InkLayer(null, fragments)];
    rows[rows.length - 1] += text.substring(last);
    final style = paragraph.text.style ?? const TextStyle();
    final hidden = style.copyWith(color: const Color(0x00000000));
    return [
      for (var pass = 0; pass < 2; pass++)
        _InkLayer(
          _layout(
            paragraph,
            TextSpan(
              style: style,
              children: [
                for (var i = 0; i < rows.length; i++)
                  cjkSpan(rows[i], i % 2 == pass ? style : hidden),
              ],
            ),
          ),
          [
            for (final f in fragments)
              if ((parity[f.bounds.top] ?? 0) == pass) f,
          ],
        ),
    ];
  }

  void _paintShadows(Canvas canvas, Rect bounds, VoidCallback draw) {
    for (final shadow in _config.shadows) {
      final sigma = shadow.blurSigma;
      canvas.save();
      canvas.translate(shadow.offset.dx, shadow.offset.dy);
      canvas.saveLayer(
        bounds.inflate(3.5 * sigma + 6),
        Paint()
          ..colorFilter = ColorFilter.mode(shadow.color, BlendMode.srcIn)
          ..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
      );
      draw();
      canvas.restore();
      canvas.restore();
    }
  }

  void _paintGlow(
    Canvas canvas,
    Rect bounds,
    VoidCallback draw,
    double factor,
  ) {
    if (!_config.glowEnabled || factor <= 0.01) return;
    final outerSigma = (_config.glowRadius * 0.45).clamp(2.0, 16.0);
    final innerSigma = (_config.glowRadius * 0.18).clamp(1.2, 6.5);
    void bloom(double sigma, double strength) {
      final alpha = (strength * _config.glowIntensity * factor).clamp(0.0, 1.0);
      if (alpha <= 0.005) return;
      canvas.saveLayer(
        bounds.inflate(sigma * 3.5 + 6),
        Paint()
          ..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma)
          ..color = Color.fromRGBO(255, 255, 255, alpha),
      );
      draw();
      canvas.restore();
    }

    bloom(outerSigma, 0.78);
    bloom(innerSigma, 0.68);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final paragraph = child;
    if (paragraph is! RenderParagraph || paragraph.needsCompositing) {
      super.paint(context, offset);
      return;
    }
    // A paint-only span change need not trigger performLayout.
    if (!identical(_measuredText, paragraph.text)) _invalidateLayout();
    final layers = _layers ??= _measure(paragraph);
    final now = _config.time.value;
    final canvas = context.canvas;
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    void draw(TextPainter? painter) {
      if (painter == null) {
        super.paint(context, Offset.zero);
      } else {
        painter.paint(canvas, Offset.zero);
      }
    }

    final lift = _config.wordFloat && !_config.reduceMotion ? _lift : 0.0;
    final bounds = (Offset.zero & size).inflate(24);
    if (now >= _lastEnd) {
      // Keep the last frame raised until the page switches the active row.
      canvas.translate(0, -lift);
      if (_config.shadows.isNotEmpty) {
        _paintShadows(canvas, bounds, () => draw(null));
      }
      _paintGlow(canvas, bounds, () => draw(null), 0.45);
      draw(null);
      canvas.restore();
      return;
    }
    for (final layer in layers) {
      layer.prepare(now, bounds);
    }

    void sung(_InkLayer layer, {bool shadow = false}) {
      if (layer.complete case final mask?) {
        // All finished words can share a single clip and paragraph draw.
        canvas.save();
        canvas.translate(0, -lift);
        if (!shadow) {
          _paintGlow(
            canvas,
            layer.sungBounds ?? bounds,
            () {
              canvas.save();
              canvas.clipPath(mask, doAntiAlias: false);
              draw(layer.painter);
              canvas.restore();
            },
            0.45,
          );
        }
        canvas.clipPath(mask, doAntiAlias: false);
        draw(layer.painter);
        canvas.restore();
      }
      for (final f in layer.active) {
        _paintWord(canvas, () => draw(layer.painter), f, now, lift, shadow);
      }
    }

    if (_config.shadows.isNotEmpty) {
      for (final layer in layers) {
        if (layer.sungBounds case final rect?) {
          _paintShadows(
            canvas,
            rect.inflate(lift),
            () => sung(layer, shadow: true),
          );
        }
      }
    }
    if (_pendingPainter case final pending?) {
      canvas.save();
      canvas.clipPath(layers.single.pending, doAntiAlias: false);
      pending.paint(canvas, Offset.zero);
      canvas.restore();
    } else {
      // Merge overlapping rows before tinting so seams cannot brighten.
      canvas.saveLayer(
        bounds,
        Paint()
          ..colorFilter = ColorFilter.mode(_config.inactive, BlendMode.srcIn),
      );
      for (final layer in layers) {
        canvas.save();
        canvas.clipPath(layer.pending, doAntiAlias: false);
        draw(layer.painter);
        canvas.restore();
      }
      canvas.restore();
    }
    for (final layer in layers) {
      sung(layer);
    }
    canvas.restore();
  }

  void _paintWord(
    Canvas canvas,
    VoidCallback draw,
    _Fragment f,
    int now,
    double lift,
    bool shadow,
  ) {
    final rect = f.bounds;
    final duration = f.end - f.start;
    final fraction = (now - f.start) / duration;
    final pulse = _config.reduceMotion
        ? 0.0
        : math.sin(math.pi * fraction) * (duration / 650).clamp(0.25, 1.0);
    final feather = math.min(rect.width * .42, rect.height * .32);
    final x = _edge(f, fraction);
    final dx = f.rtl ? -feather : feather;
    canvas.save();
    if (lift > 0) {
      // Rise with the sweep. Only the glow and held-note scale pulse back.
      final dy = computeAppleMusicLift(
        frac: fraction,
        nowMs: now,
        endMs: f.end.ceil(),
        maxLiftPx: lift,
      );
      canvas.translate(0, dy);
      if (duration >= 750) {
        final scale = 1 + .036 * pulse;
        canvas.translate(rect.center.dx, rect.center.dy);
        canvas.scale(scale, scale);
        canvas.translate(-rect.center.dx, -rect.center.dy);
      }
    }
    if (shadow) {
      canvas.clipRect(_litRect(f, x), doAntiAlias: false);
      draw();
      canvas.restore();
      return;
    }
    if (_config.glowEnabled) {
      final lit = _litRect(f, x);
      if (!lit.isEmpty) {
        final factor = _config.reduceMotion ? 0.75 : (0.55 + 0.45 * pulse);
        _paintGlow(canvas, lit, () {
          canvas.save();
          canvas.clipRect(lit, doAntiAlias: false);
          draw();
          canvas.restore();
        }, factor);
      }
    }
    final bright = Color.lerp(
      _config.active,
      const Color(0xffffffff),
      .16 * pulse,
    )!;
    final gradient = ui.Gradient.linear(Offset(x - dx, 0), Offset(x + dx, 0), [
      bright,
      _config.inactive,
    ]);
    canvas.clipRect(f.mask, doAntiAlias: false);
    canvas.saveLayer(f.mask, Paint());
    draw();
    canvas.drawPaint(
      Paint()
        ..shader = gradient
        ..blendMode = BlendMode.srcIn,
    );
    canvas.restore();
    canvas.restore();
  }
}
