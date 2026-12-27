// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../data.dart';
import '../ios/lyric_cues.dart' show LyricCue, lyricCues;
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

class _KaraokeLyricTextState extends State<KaraokeLyricText> {
  final _clock = FrameClock.instance;
  final _time = ValueNotifier<int>(0);
  AppState? _app;
  int _position = 0;
  double _elapsedMs = 0;
  bool _enabled = false;
  bool _running = false;
  List<LyricCue> _cues = const [];
  ({LyricLine line, String text, bool simulate, bool trans, int end})? _source;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = context.app;
    final enabled = TickerMode.valuesOf(context).enabled && !appRenderPaused;
    if (_enabled != enabled) {
      _enabled = enabled;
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
    final app = _app!;
    final preview = widget.overridePositionMs;
    _position = preview?.call() ?? app.effectiveLyricPositionMs;
    _running = widget.overridePlaying ?? app.lyricClockRunning;
    _time.value = _position;
    _elapsedMs = 0;
    // The shared 60 Hz clock also observes minimization and hidden windows.
    // Avoid requesting frames in rests, between lyrics or after the last word.
    if (_enabled &&
        !appRenderPaused &&
        _running &&
        _cues.isNotEmpty &&
        (preview != null ||
            _cues.any(
              (c) => c.endMs > _position && c.startMs < _position + 250,
            ))) {
      _clock.add(_tick);
    } else {
      _clock.remove(_tick);
    }
  }

  void _tick(Duration _, double dt) {
    if (appRenderPaused) {
      _clock.remove(_tick);
      return;
    }
    // The settings sample loops on its own clock, independent of playback.
    if (widget.overridePositionMs case final preview?) {
      _time.value = preview();
      return;
    }
    _elapsedMs += dt * 1000;
    // A stalled source cannot run away. Pauses, seeks and offset changes
    // snap to the player position through _sync.
    _time.value = _position + math.min(_elapsedMs.round(), 250);
    if (_elapsedMs >= 250 || _time.value >= _cues.last.endMs) {
      _clock.remove(_tick);
    }
  }

  @override
  void dispose() {
    _app?.uiPos.removeListener(_sync);
    _clock.remove(_tick);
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

typedef _InkLayer = ({TextPainter? painter, List<_Fragment> fragments});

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
    if (_config.cues != value.cues || _config.active != value.active) {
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
    final result = <_Fragment>[];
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
      final msPerPixel = (cue.endMs - cue.startMs) / width;
      var start = cue.startMs.toDouble();
      for (final box in boxes) {
        final bounds = box.toRect();
        if (bounds.isEmpty) continue;
        final end = start + bounds.width * msPerPixel;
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
    if (result.isEmpty || result.first.bounds.top == result.last.bounds.top) {
      return [(painter: null, fragments: result)];
    }
    return _wrappedLayers(paragraph, result);
  }

  // Selection boxes measure line advances. CJK ascenders can extend into the
  // row above, while a Latin descender can cross into the row below. Isolate
  // alternating rows so even overlapping ink never shares a sweep mask.
  // Keep the entire styled string in both layouts for shaping and bidi.
  List<_InkLayer> _wrappedLayers(
    RenderParagraph paragraph,
    List<_Fragment> fragments,
  ) {
    TextPainter layout(InlineSpan span) =>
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
    final text = paragraph.text.toPlainText();
    final rows = <String>[];
    final parity = <double, int>{};
    final measured = layout(paragraph.text);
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
    if (rows.isEmpty) return [(painter: null, fragments: fragments)];
    rows[rows.length - 1] += text.substring(last);
    final style = paragraph.text.style ?? const TextStyle();
    final hidden = style.copyWith(color: const Color(0x00000000));
    return [
      for (var pass = 0; pass < 2; pass++)
        (
          painter: layout(
            TextSpan(
              style: style,
              children: [
                for (var i = 0; i < rows.length; i++)
                  cjkSpan(rows[i], i % 2 == pass ? style : hidden),
              ],
            ),
          ),
          fragments: [
            for (final f in fragments)
              if ((parity[f.bounds.top] ?? 0) == pass) f,
          ],
        ),
    ];
  }

  void _paintShadows(
    Canvas canvas,
    VoidCallback draw,
    List<_Fragment> fragments,
    int now,
  ) {
    final lit = Path();
    for (final f in fragments) {
      if (now <= f.start) continue;
      lit.addRect(
        now >= f.end
            ? f.mask
            : _litRect(f, _edge(f, (now - f.start) / (f.end - f.start))),
      );
    }
    final bounds = lit.getBounds();
    if (bounds.isEmpty) return;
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
      canvas.clipPath(lit, doAntiAlias: false);
      draw();
      canvas.restore();
      canvas.restore();
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final paragraph = child;
    if (paragraph is! RenderParagraph || paragraph.needsCompositing) {
      super.paint(context, offset);
      return;
    }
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

    if (_config.shadows.isNotEmpty) {
      for (final layer in layers) {
        _paintShadows(canvas, () => draw(layer.painter), layer.fragments, now);
      }
    }
    if (layers.every((layer) => layer.fragments.every((f) => now >= f.end))) {
      draw(null);
      canvas.restore();
      return;
    }
    // Merge the pending ink before applying opacity. Two unsung glyphs may
    // touch on tightly spaced rows, and neither should brighten that seam.
    final bounds = (Offset.zero & size).inflate(24);
    canvas.saveLayer(
      bounds,
      Paint()
        ..colorFilter = ColorFilter.mode(_config.inactive, BlendMode.srcIn),
    );
    for (final layer in layers) {
      final pending = Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(bounds);
      for (final f in layer.fragments) {
        if (now > f.start) pending.addRect(f.mask);
      }
      canvas.save();
      canvas.clipPath(pending, doAntiAlias: false);
      draw(layer.painter);
      canvas.restore();
    }
    canvas.restore();
    for (final layer in layers) {
      final complete = Path();
      for (final f in layer.fragments) {
        if (now >= f.end) complete.addRect(f.mask);
      }
      if (!complete.getBounds().isEmpty) {
        canvas.save();
        canvas.clipPath(complete, doAntiAlias: false);
        draw(layer.painter);
        canvas.restore();
      }
      for (final f in layer.fragments) {
        if (now > f.start && now < f.end) {
          _paintWord(canvas, () => draw(layer.painter), f, now);
        }
      }
    }
    canvas.restore();
  }

  void _paintWord(Canvas canvas, VoidCallback draw, _Fragment f, int now) {
    final rect = f.bounds;
    final duration = f.end - f.start;
    final fraction = (now - f.start) / duration;
    final pulse = _config.reduceMotion
        ? 0.0
        : math.sin(math.pi * fraction) * (duration / 650).clamp(0.25, 1.0);
    final feather = math.min(rect.width * .42, rect.height * .32);
    final x = _edge(f, fraction);
    final dx = f.rtl ? -feather : feather;
    final bright = Color.lerp(
      _config.active,
      const Color(0xffffffff),
      .16 * pulse,
    )!;
    final gradient = ui.Gradient.linear(Offset(x - dx, 0), Offset(x + dx, 0), [
      bright,
      _config.inactive,
    ]);
    canvas.save();
    if (_config.wordFloat && pulse > 0) {
      canvas.translate(0, -rect.height * .065 * pulse);
      if (duration >= 750) {
        final scale = 1 + .036 * pulse;
        canvas.translate(rect.center.dx, rect.center.dy);
        canvas.scale(scale, scale);
        canvas.translate(-rect.center.dx, -rect.center.dy);
      }
    }
    if (_config.glowEnabled && pulse > .015) {
      final lit = _litRect(f, x);
      if (!lit.isEmpty) {
        // Clip the source ink before blurring it. Clipping the result would
        // leave a hard rectangle at the edge of the word or the sweep.
        void bloom(double sigma, double strength) {
          canvas.saveLayer(
            lit.inflate(sigma * 3.5 + 6),
            Paint()
              ..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma)
              ..color = Color.fromRGBO(
                255,
                255,
                255,
                strength * _config.glowIntensity * pulse,
              ),
          );
          canvas.clipRect(lit, doAntiAlias: false);
          draw();
          canvas.restore();
        }

        bloom(_config.glowRadius, .52);
        bloom((_config.glowRadius * .36).clamp(2.2, 14.0), .42);
      }
    }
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
