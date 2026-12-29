// Sonara, 2026-12-25: standalone colors, edge fades and dense atlas packing.
part of 'liquid_glass.dart';

// A capture shrinks while a sigma of its frost still spans two of its own
// pixels; at one, where g1455 records its regular finish, text under dark glass
// shows blocks. g1455 measured no divisor past _maxDivisor.
const double _captureFrost = 2;
const int _maxDivisor = 8;
const double _maxCaptureSide = 2048;
// The blur of a downscaled capture read linearly, in its own pixels.
const double _captureSoftness = 0.5;
// How far content may paint past the bounds its layer was recorded for.
const double _overflow = 64;
// Impeller keeps the targets of layers and of their blurs by size for a few
// frames: a layer resized as content moves would miss them every frame.
const double _atlasStep = 32;
// Past this many sigmas of its frost a pane takes under 1% of what it reads, so
// one painted there does not raise it a level.
const double _levelReach = 2.5;
const double _heldFrostShare = 0.9;

typedef LiquidGlassCapture = ({
  int snapshots,
  int keptBands,
  List<
    ({
      Rect pane,
      Rect slot,
      Rect place,
      double scale,
      int level,
      ui.Image atlas,
    })
  >
  panes,
});

/// What tests count and switch in the glass.
@visibleForTesting
abstract final class LiquidGlassDebug {
  static LiquidGlassCapture? lastCapture;
  static int captures = 0;

  /// How many panes hold a capture, under a host or not.
  static int heldCaptures = 0;
  static int atlasRecorders = 0;
  static int lookRecomputes = 0;
  static int mappingExpansions = 0;
  static int contrastBakes = 0;
  static bool? carryBandsOverride;
  static bool? skipRimOverride;
}

/// Draws the panes below from one capture of what lies behind them, taken as
/// the frame is composited, in place of each pane reading the backdrop
/// (.agents/architecture.md). Only one may enclose a pane.
class LiquidGlassHost extends StatelessWidget {
  const LiquidGlassHost({
    super.key,
    required this.enabled,
    this.paused = false,
    required this.child,
  });

  final bool enabled;

  /// Release backdrop textures while the window is hidden, keeping the
  /// child tree and the user's selected quality mounted.
  final bool paused;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return _LiquidGlassHostBox(
      enabled: enabled,
      paused: paused,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      quality: LiquidGlassScope.qualityOf(context),
      child: child,
    );
  }
}

/// Isolate sibling pages during a crossfade while sampling the live backdrop.
class LiquidGlassPage extends SingleChildRenderObjectWidget {
  const LiquidGlassPage({
    super.key,
    required this.moving,
    required super.child,
  });
  final bool moving;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderGlassPage(moving);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderGlassPage renderObject,
  ) {
    renderObject.moving = moving;
  }
}

class _GlassPageLayer extends ContainerLayer {}

/// Sibling controls on a transparent row or grid all see the backdrop painted
/// before the row. Do not wrap overlapping panes or a painted panel in this.
class LiquidGlassSiblings extends SingleChildRenderObjectWidget {
  const LiquidGlassSiblings({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSiblings();
}

class _SiblingsLayer extends ContainerLayer {}

class _RenderSiblings extends RenderProxyBox {
  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    context.pushLayer(layer ??= _SiblingsLayer(), super.paint, offset);
  }
}

class _RenderGlassPage extends RenderProxyBox {
  _RenderGlassPage(this._moving);
  bool _moving;
  set moving(bool value) {
    if (_moving == value) return;
    _moving = value;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_moving) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    context.pushLayer(layer ??= _GlassPageLayer(), super.paint, offset);
  }
}

/// Temporarily draw the normal tinted rim fallback without detaching controls.
class LiquidGlassFallback extends SingleChildRenderObjectWidget {
  const LiquidGlassFallback({
    super.key,
    required this.enabled,
    required super.child,
  });
  final bool enabled;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFallback(enabled);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderFallback renderObject,
  ) {
    renderObject.enabled = enabled;
  }
}

class _FallbackLayer extends ContainerLayer {}

class _RenderFallback extends RenderProxyBox {
  _RenderFallback(this._enabled);
  bool _enabled;
  set enabled(bool value) {
    if (value == _enabled) return;
    _enabled = value;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => _enabled;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_enabled) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    final fallback = layer ??= _FallbackLayer();
    context.pushLayer(fallback, super.paint, offset);
  }
}

/// Fades [child] as [FadeTransition] does, but as Core Animation fades a layer:
/// the panes within still bend what lies behind it, and fade with the rest.
class LiquidGlassFade extends SingleChildRenderObjectWidget {
  const LiquidGlassFade({super.key, required this.opacity, super.child});

  final Animation<double> opacity;

  /// [PaintingContext.pushOpacity] for a render object, fading as this does.
  static void push(
    PaintingContext context,
    Offset offset,
    int alpha,
    PaintingContextCallback painter,
  ) {
    context.pushLayer(
      _LiquidGlassFadeLayer()
        ..alpha = alpha
        ..offset = offset,
      painter,
      Offset.zero,
    );
  }

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderLiquidGlassFade(opacity);
  }

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderLiquidGlassFade).opacity = opacity;
  }
}

class _RenderLiquidGlassFade extends RenderProxyBox {
  _RenderLiquidGlassFade(this._opacity);

  final _layer = LayerHandle<_LiquidGlassFadeLayer>();

  Animation<double> _opacity;
  set opacity(Animation<double> value) {
    if (value == _opacity) {
      return;
    }
    if (attached) {
      _opacity.removeListener(_handleOpacity);
      value.addListener(_handleOpacity);
    }
    _opacity = value;
    _handleOpacity();
  }

  int get _alpha =>
      ui.Color.getAlphaFromOpacity(_opacity.value.clamp(0.0, 1.0));

  late bool _visible = _alpha != 0;

  void _handleOpacity() {
    markNeedsPaint();
    final visible = _alpha != 0;
    if (visible != _visible) {
      _visible = visible;
      markNeedsSemanticsUpdate();
    }
  }

  @override
  bool get alwaysNeedsCompositing => child != null;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _opacity.addListener(_handleOpacity);
    _handleOpacity();
  }

  @override
  void detach() {
    _opacity.removeListener(_handleOpacity);
    super.detach();
  }

  @override
  void dispose() {
    _layer.layer = null;
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final alpha = _alpha;
    if (child == null || alpha == 0) {
      _layer.layer = null;
      return;
    }
    final layer = _layer.layer ??= _LiquidGlassFadeLayer();
    layer
      ..alpha = alpha
      ..offset = offset;
    context.pushLayer(layer, super.paint, Offset.zero);
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (_visible) {
      super.visitChildrenForSemantics(visitor);
    }
  }
}

class _LiquidGlassFadeLayer extends OpacityLayer {}

/// Dims what it covers by [color], under [child], as a modal barrier does. An
/// even scrim blurs to itself, so a pane above takes it from the shader rather
/// than its capture, and a scrim fading renews none.
class LiquidGlassVeil extends SingleChildRenderObjectWidget {
  const LiquidGlassVeil({super.key, required this.color, super.child});

  final Animation<Color?> color;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderLiquidGlassVeil(color);
  }

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderLiquidGlassVeil).color = color;
  }
}

class _RenderLiquidGlassVeil extends RenderProxyBox {
  _RenderLiquidGlassVeil(this._color);

  final _layer = LayerHandle<_LiquidGlassVeilLayer>();

  Animation<Color?> _color;
  set color(Animation<Color?> value) {
    if (value == _color) {
      return;
    }
    if (attached) {
      _color.removeListener(markNeedsPaint);
      value.addListener(markNeedsPaint);
    }
    _color = value;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _color.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _color.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void dispose() {
    _layer.layer = null;
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final color = _color.value;
    if (color == null || color.a == 0) {
      _layer.layer = null;
    } else {
      final layer = _layer.layer ??= _LiquidGlassVeilLayer();
      layer
        ..color = color
        ..rect = offset & size;
      context.pushLayer(
        layer,
        (context, _) =>
            context.canvas.drawRect(layer.rect, Paint()..color = color),
        Offset.zero,
      );
    }
    super.paint(context, offset);
  }
}

class _LiquidGlassVeilLayer extends ContainerLayer {
  Color color = const Color(0x00000000);
  Rect rect = Rect.zero;
}

class _LiquidGlassHostBox extends SingleChildRenderObjectWidget {
  const _LiquidGlassHostBox({
    required this.enabled,
    required this.paused,
    required this.devicePixelRatio,
    required this.quality,
    super.child,
  });

  final bool enabled;
  final bool paused;
  final double devicePixelRatio;
  final LiquidGlassQuality quality;

  @override
  _RenderLiquidGlassHost createRenderObject(BuildContext context) {
    return _RenderLiquidGlassHost(
      enabled: enabled,
      paused: paused,
      devicePixelRatio: devicePixelRatio,
      quality: quality,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderLiquidGlassHost renderObject,
  ) {
    renderObject
      ..enabled = enabled
      ..paused = paused
      ..devicePixelRatio = devicePixelRatio
      ..quality = quality;
  }
}

class _RenderLiquidGlassHost extends RenderProxyBox {
  _RenderLiquidGlassHost({
    required bool enabled,
    required bool paused,
    required double devicePixelRatio,
    required LiquidGlassQuality quality,
  }) : _enabled = enabled,
       _paused = paused,
       _devicePixelRatio = devicePixelRatio,
       _quality = quality;

  final _layer = LayerHandle<_LiquidGlassHostLayer>();

  bool _enabled;
  set enabled(bool value) {
    if (value == _enabled) {
      return;
    }
    _enabled = value;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  bool _paused;
  set paused(bool value) {
    if (value == _paused) return;
    _paused = value;
    // Offstage subtrees may never receive a paint while paused.
    if (value) _layer.layer?._releaseResources();
    markNeedsPaint();
  }

  double _devicePixelRatio;
  set devicePixelRatio(double value) {
    if (value == _devicePixelRatio) {
      return;
    }
    _devicePixelRatio = value;
    markNeedsPaint();
  }

  LiquidGlassQuality _quality;
  set quality(LiquidGlassQuality value) {
    if (value == _quality) {
      return;
    }
    _quality = value;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => _enabled;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_enabled) {
      _release();
      super.paint(context, offset);
      return;
    }
    final layer = _layer.layer ??= _LiquidGlassHostLayer();
    layer
      ..paused = _paused
      ..devicePixelRatio = _devicePixelRatio
      ..quality = _quality
      ..bounds = offset & size;
    context.pushLayer(layer, super.paint, offset);
  }

  // A pane captured on a pass still current would keep drawing from it.
  void _release() {
    if (_layer.layer != null) {
      _layer.layer = null;
      _LiquidGlassHostLayer._pass++;
    }
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }
}

class _LiquidGlassHostLayer extends ContainerLayer {
  static int _pass = 0;

  bool paused = false;
  double devicePixelRatio = 1;
  LiquidGlassQuality quality = LiquidGlassQuality.ultra;
  Rect bounds = Rect.zero;

  final _atlases = <({ui.Image image, List<_Band> bands})>[];
  final _contrasts = <({ui.Image image, List<Object?> key})?>[];
  final _retiringImages = <ui.Image>[];
  bool _retireScheduled = false;

  void _retireImage(ui.Image? image) {
    if (image == null) return;
    _retiringImages.add(image);
    if (_retireScheduled) return;
    _retireScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _retireScheduled = false;
      _flushRetiringImages();
    });
  }

  void _flushRetiringImages() {
    if (_retiringImages.isEmpty) return;
    for (final image in _retiringImages) {
      image.dispose();
    }
    _retiringImages.clear();
  }

  // A pane that leaves the tree but lives on, as under a route that covers it,
  // would hold the atlas it last drew from until it painted again.
  var _panes = <_LiquidGlassLayer>{};

  @override
  void addToScene(ui.SceneBuilder builder) {
    if (!paused && !_hasHostAbove) {
      _capture();
    }
    super.addToScene(builder);
  }

  bool get _hasHostAbove {
    for (Layer? above = parent; above != null; above = above.parent) {
      if (above is _LiquidGlassHostLayer) {
        return true;
      }
    }
    return false;
  }

  void _releaseResources() {
    for (final pane in _panes) {
      pane._dropCaptured();
    }
    _panes = {};
    for (final atlas in _atlases) {
      atlas.image.dispose();
    }
    _atlases.clear();
    for (final contrast in _contrasts) {
      contrast?.image.dispose();
    }
    _contrasts.clear();
    _flushRetiringImages();
  }

  @override
  void dispose() {
    _releaseResources();
    super.dispose();
  }

  /// A pane over one painted before it in the same root, but for one of its
  /// own group, sits a level above it, and reads a capture with that one drawn
  /// as glass.
  void _capture() {
    _pass++;
    final found = <_Behind>[];
    _gather(this, Matrix4.identity(), this, Matrix4.identity(), [], found);
    final panes = {for (final entry in found) entry.pane};
    for (final pane in _panes.difference(panes)) {
      pane._dropCaptured();
    }
    _panes = panes;
    final placed = <_Behind>[];
    for (final entry in found) {
      if (_place(entry)) {
        placed.add(entry);
        if (entry.style.haze > 0) {
          final haze = _Behind.hazeOf(entry);
          if (_place(haze)) {
            entry.haze = haze;
          }
        }
      } else {
        entry.pane._captureNothing(_pass);
      }
    }
    final commonGroup = placed.firstOrNull?.pane.group;
    final singleGroup =
        commonGroup != null &&
        placed.every((e) => identical(e.pane.group, commonGroup));
    var levels = singleGroup ? 1 : 0;
    if (!singleGroup) {
      for (final (index, entry) in placed.indexed) {
        final group = entry.pane.group;
        for (final before in placed.take(index)) {
          if (entry.page != null &&
              before.page != null &&
              entry.page != before.page)
            continue;
          if ((identical(entry.root, this) ||
                  before.ancestors.contains(entry.root)) &&
              (group == null || !identical(before.pane.group, group)) &&
              before.device.overlaps(entry.reach)) {
            entry.level = math.max(entry.level, before.level + 1);
          }
        }
        levels = math.max(levels, entry.level + 1);
      }
    }
    var snapshots = 0;
    var keptBands = 0;
    var cacheIndex = 0;
    for (var level = 0; level < levels; level++) {
      final members = [
        for (final entry in placed)
          if (entry.level == level) entry,
      ];
      // Finish sampling the entire level before publishing any of its panes.
      // A later atlas on the same level must not see its siblings as glass.
      final batches = _snapshots(level, cacheIndex, members);
      for (final (:atlas, :taken, :kept, :panes) in batches) {
        if (taken) {
          snapshots++;
          keptBands += kept;
        }
        final contrastImage = _bakeContrast(cacheIndex++, atlas, panes);
        var contrastIndex = 0;
        for (final entry in panes) {
          entry.atlas = atlas;
          Offset? contrastUv;
          if (contrastImage != null &&
              !entry.pane.preblurred &&
              entry.pane.program != null &&
              entry.style.contrast != 0) {
            contrastUv = Offset(
              (contrastIndex + 0.5) / contrastImage.width,
              0.5,
            );
            contrastIndex++;
          }
          _publish(
            entry,
            atlas,
            contrastImage: contrastUv != null ? contrastImage : null,
            contrastUv: contrastUv,
          );
        }
      }
    }
    while (_atlases.length > cacheIndex) {
      _retireImage(_atlases.removeLast().image);
    }
    while (_contrasts.length > cacheIndex) {
      _retireImage(_contrasts.removeLast()?.image);
    }
    assert(() {
      LiquidGlassDebug.captures++;
      LiquidGlassDebug.lastCapture = (
        snapshots: snapshots,
        keptBands: keptBands,
        panes: [
          for (final entry in placed)
            (
              pane: entry.device,
              slot: entry.slot,
              place: entry.place,
              scale: entry.texelsPerDp,
              level: entry.level,
              atlas: entry.atlas!,
            ),
        ],
      );
      return true;
    }());
  }

  void _gather(
    ContainerLayer layer,
    Matrix4 toHost,
    ContainerLayer root,
    Matrix4 rootToHost,
    List<ContainerLayer> chain,
    List<_Behind> found, {
    Rect? visible,
  }) {
    chain.add(layer);
    for (Layer? child = layer.firstChild; child != null;) {
      switch (child) {
        case _FallbackLayer():
        case _LiquidGlassHostLayer(paused: true):
          break;
        case final _LiquidGlassLayer pane:
          final style = switch (quality) {
            LiquidGlassQuality.standard => pane.style._standard,
            LiquidGlassQuality.ultra => pane.style,
          };
          final storage = toHost.storage;
          final stretch = math.max(storage[0].abs(), storage[5].abs());
          final entry = _Behind(
            pane,
            pane.steadyFrost && stretch > 0
                ? style.copyWith(
                    blur: style.blur / stretch,
                    hazeBlur: style.hazeBlur / stretch,
                  )
                : style,
            toHost,
            root,
            rootToHost,
            chain.toSet(),
          );
          if (visible != null &&
              (visible.isEmpty || !entry.device.overlaps(visible))) {
            pane._captureNothing(_pass);
          } else {
            found.add(entry);
          }
        case final ContainerLayer container:
          final offscreen = _drawsOffscreen(container);
          // Compare panes and hard clips in host coordinates. A partly
          // visible rail needs its full slot, including the filter margin.
          // Offscreen filters can spread pixels back across an outer clip.
          var clip = offscreen ? null : visible;
          if (container case ClipRectLayer(
            :final clipRect?,
            clipBehavior: Clip.hardEdge,
          )) {
            final rect = MatrixUtils.transformRect(toHost, clipRect);
            clip = clip?.intersect(rect) ?? rect;
          }
          _gather(
            container,
            _within(container, toHost),
            offscreen ? container : root,
            offscreen ? toHost : rootToHost,
            chain,
            found,
            visible: clip,
          );
      }
      child = child.nextSibling;
    }
    chain.removeLast();
  }

  /// Snaps the slot to the capture's pixels, so that content holding still
  /// lands on the same ones while the pane moves. A pane with a hold keeps
  /// its slot while it fits inside at no more frost, nor much less, as a
  /// spring settling past its card would need, rather than glass fading.
  bool _place(_Behind entry) {
    final pane = entry.pane;
    final style = entry.style;
    final hazed = entry.hazed;
    final blur = hazed ? style.hazeBlur : style.blur;
    final storage = entry.toHost.storage;
    final stretch = math.max(storage[0].abs(), storage[5].abs());
    final device = entry.device;
    if (stretch == 0 || device.isEmpty || !device.overlaps(bounds)) {
      pane
        .._held = null
        .._heldHaze = null;
      return false;
    }
    final hold = pane.hold;
    final sweep = hold == null
        ? device
        : device.expandToInclude(MatrixUtils.transformRect(entry.toHost, hold));
    final bend = math.max(0.0, -style.refraction) + style.dispersion;
    final reach = (3 * (blur + style.rimBlur) + bend + 2) * stretch;
    entry.reach = sweep.inflate(
      (_levelReach * (blur + style.rimBlur) + bend) * stretch,
    );
    final needed = device.inflate(reach).intersect(bounds);
    final covered = sweep.inflate(reach).intersect(bounds);
    final longest = math.max(covered.width, covered.height) * devicePixelRatio;
    final captured = !hazed && hold != null && pane.program != null
        ? math.min(blur, pane.holdFrost ?? blur)
        : blur;
    // Large frosted panes need fewer backdrop texels than the sharp rim,
    // which the fragment shader still evaluates at full display resolution.
    final dense =
        !hazed && captured >= 1.5 && device.width * device.height >= 24000;
    // Standard controls already have a broad frost. Keep their small slots
    // in the same blur band as larger panes with the same style.
    final standard =
        quality == LiquidGlassQuality.standard &&
        !hazed &&
        captured >= 3 &&
        pane.preblurred;
    final frostTarget = dense || standard ? 1.0 : _captureFrost;
    final physicalBlur = captured * stretch * devicePixelRatio;
    final divisor = math.max(
      math.min(_maxDivisor, math.max(1, (physicalBlur / frostTarget).floor())),
      (longest / _maxCaptureSide).ceil(),
    );
    final scale = devicePixelRatio / divisor;
    final frost = captured * stretch * scale;
    final softness = divisor > 1 ? _captureSoftness : 0.0;
    final blurSigma = frost > softness
        ? math.sqrt(frost * frost - softness * softness)
        : 0.0;
    final held = hazed ? pane._heldHaze : pane._held;
    final _Placement placement;
    if (hold != null &&
        held != null &&
        held.texelsPerDp == scale &&
        held.blurSigma >= blurSigma &&
        blurSigma >= held.blurSigma * _heldFrostShare &&
        _encloses(held.slot, needed)) {
      placement = held;
    } else {
      final left = (covered.left * scale).floorToDouble();
      final top = (covered.top * scale).floorToDouble();
      final right = (covered.right * scale).ceilToDouble();
      final bottom = (covered.bottom * scale).ceilToDouble();
      placement = (
        slot: Rect.fromLTRB(
          left / scale,
          top / scale,
          right / scale,
          bottom / scale,
        ),
        texels: Size(right - left, bottom - top),
        texelsPerDp: scale,
        heldFrost: math.max(frost, softness),
        blurSigma: blurSigma,
      );
    }
    if (hazed) {
      pane._heldHaze = hold == null ? null : placement;
    } else {
      pane._held = hold == null ? null : placement;
    }
    entry
      ..texelsPerDp = placement.texelsPerDp
      ..heldFrost = placement.heldFrost
      ..blurSigma = placement.blurSigma
      ..slot = placement.slot
      ..texels = placement.texels;
    return true;
  }

  // An explicit sibling group samples the same backdrop at rest and in
  // motion. Changing its packing when a slide ends makes the edges flash.
  List<_Snapshot> _snapshots(int level, int cacheIndex, List<_Behind> panes) {
    final members = [
      for (final e in panes) ...[e, ?e.haze],
    ];
    if (level != 0 || !panes.any((e) => e.siblings != null)) {
      return [_pack(cacheIndex, members, panes)];
    }
    final groups = <(_SiblingsLayer, Object, double, double), List<_Behind>>{};
    for (final e in members) {
      final row = e.siblings;
      final group = e.pane.group;
      if (row == null || e.root != this || group == null) continue;
      // Stop before the row even when clipping or a press leaves only one
      // compatible pane. The sample must never include a sibling's artwork.
      e.sharedTheme = true;
      if (e.blurSigma == 0) continue;
      (groups[(row, group, e.texelsPerDp, e.blurSigma)] ??= []).add(e);
    }
    final aliases = <_Behind, _Behind>{};
    final grids = <_SiblingsLayer>{};
    for (final group in groups.values) {
      if (group.length < 2) continue;
      final first = group.first;
      final scale = first.texelsPerDp;
      var area = 0.0;
      var region = first.slot;
      for (final e in group) {
        area += e.slot.width * e.slot.height;
        region = region.expandToInclude(e.slot);
      }
      if (region.width * region.height > area * 1.6 ||
          region.longestSide * scale > _maxCaptureSide) {
        continue;
      }
      // For grids covering most of the view, keep the sample coordinates
      // fixed as rows enter/leave. The existing picture key still invalidates
      // the capture on a backdrop change. Never do this for a small strip.
      if (region.width >= bounds.width * .8 &&
          region.height >= bounds.height * .8 &&
          bounds.longestSide * scale <= _maxCaptureSide) {
        if (!first.hazed) grids.add(first.siblings!);
        region = Rect.fromLTRB(
          (bounds.left * scale).floor() / scale,
          (bounds.top * scale).floor() / scale,
          (bounds.right * scale).ceil() / scale,
          (bounds.bottom * scale).ceil() / scale,
        );
      }
      first.slot = region;
      first.texels = Size(
        (region.width * scale).roundToDouble(),
        (region.height * scale).roundToDouble(),
      );
      for (final e in group.skip(1)) {
        aliases[e] = first;
      }
    }
    if (aliases.isEmpty) return [_pack(cacheIndex, members, panes)];
    // A foreground bar reads the scrolling content while the grid behind
    // it often samples a static background. Give them independent lifetimes
    // without carrying a chain of previous images on Skia. Haze and its
    // owner must stay together, including when haze slots are shared.
    bool inGrid(_Behind e) => grids.contains(e.siblings);
    _Snapshot pack(List<_Behind> batch) => _pack(cacheIndex++, [
      for (final e in batch) ...[
        if (!aliases.containsKey(e)) e,
        if (e.haze case final haze? when !aliases.containsKey(haze)) haze,
      ],
    ], batch);
    final result = grids.isNotEmpty && !panes.every(inGrid)
        ? [
            pack(panes.where(inGrid).toList()),
            pack(panes.where((e) => !inGrid(e)).toList()),
          ]
        : [pack(panes)];
    aliases.forEach((e, first) {
      e.slot = first.slot;
      e.place = first.place;
      e.veil = first.veil;
    });
    return result;
  }

  _Snapshot _pack(int level, List<_Behind> members, List<_Behind> panes) {
    // Slots that blur alike lie together, under one layer that blurs them;
    // one that does not blur lies alone, so it is kept or drawn on its own.
    final classes = <Object, List<_Behind>>{};
    for (final entry in members) {
      (classes[entry.blurSigma == 0 ? entry : entry.blurSigma] ??= []).add(
        entry,
      );
    }
    double step(double extent) => (extent / _atlasStep).ceil() * _atlasStep;
    final bands = <_Band>[];
    final bandEntries = <List<_Behind>>[];
    // All bands use one texture. Pack slots in rows so the width required by
    // a seek bar can also accommodate many buttons or cards side by side.
    double widest = 0, area = 0;
    for (final entry in members) {
      widest = math.max(widest, entry.texels.width);
      area += entry.texels.width * entry.texels.height;
    }
    final rowLimit = step(
      math.max(widest, math.min(_maxCaptureSide, math.sqrt(area))),
    );
    var top = 0.0;
    for (final entries in classes.values) {
      if (entries.length > 1) {
        entries.sort((a, b) => b.texels.height.compareTo(a.texels.height));
      }
      // Reserve a narrow column for the rail instead of forcing an entire
      // row of short controls to consume the height of the window.
      final first = entries.first.texels;
      final rail =
          entries.length > 1 &&
          first.height > 3 * first.width &&
          first.height > 2 * entries[1].texels.height &&
          first.width + widest <= _maxCaptureSide;
      final left = rail ? first.width : 0.0;
      final limit = math.max(rowLimit, left + widest);
      double x = left, y = 0, rowHeight = 0, width = 0;
      for (final entry in entries) {
        if (rail && identical(entry, entries.first)) {
          entry.place = Offset(0, top) & entry.texels;
          continue;
        }
        if (x + entry.texels.width > limit) {
          y += rowHeight;
          rowHeight = 0;
          x = left;
        }
        entry.place = Offset(x, top + y) & entry.texels;
        x += entry.texels.width;
        rowHeight = math.max(rowHeight, entry.texels.height);
        width = math.max(width, x);
      }
      final rect = Rect.fromLTWH(
        0,
        top,
        step(width),
        step(math.max(first.height, y + rowHeight)),
      );
      final sigma = entries.first.blurSigma;
      final drawn = <Object?>[sigma, rect.size];
      for (final entry in entries) {
        final place = entry.place.shift(-rect.topLeft);
        drawn
          ..add(place)
          ..add(entry.slot)
          ..addAll(entry.rootToHost.storage);
        entry.veil = _Replay(null, drawn, entry).run();
      }
      bands.add((rect: rect, sigma: sigma, drawn: drawn));
      bandEntries.add(entries);
      top = rect.bottom;
    }
    final size = Size(
      bands.fold(0.0, (width, band) => math.max(width, band.rect.width)),
      top,
    );
    final previous = level < _atlases.length ? _atlases[level] : null;
    final last = previous?.bands ?? const <_Band>[];
    if (previous != null &&
        previous.image.width == size.width &&
        previous.image.height == size.height &&
        last.length == bands.length &&
        bands.indexed.every(
          (band) =>
              band.$2.rect == last[band.$1].rect &&
              listEquals(band.$2.drawn, last[band.$1].drawn),
        )) {
      return (atlas: previous.image, taken: false, kept: 0, panes: panes);
    }
    // Skia keeps what an image was drawn from for as long as the image lives,
    // so a capture copied from the last would hold every one before it.
    final carry =
        (kDebugMode ? LiquidGlassDebug.carryBandsOverride : null) ??
        ui.ImageFilter.isShaderFilterSupported;
    final recorder = ui.PictureRecorder();
    assert(() {
      LiquidGlassDebug.atlasRecorders++;
      return true;
    }());
    final canvas = Canvas(recorder);
    var kept = 0;
    for (final (index, band) in bands.indexed) {
      final old = carry
          ? last.where((old) => listEquals(old.drawn, band.drawn)).firstOrNull
          : null;
      if (old != null) {
        canvas.drawImageRect(
          previous!.image,
          old.rect,
          band.rect,
          Paint()
            ..filterQuality = FilterQuality.none
            ..blendMode = BlendMode.src,
        );
        kept++;
      } else {
        final bandRecorder = ui.PictureRecorder();
        assert(() {
          LiquidGlassDebug.atlasRecorders++;
          return true;
        }());
        final bandCanvas = Canvas(bandRecorder)
          ..drawRect(
            Offset.zero & band.rect.size,
            Paint()
              ..color = _transparent
              ..blendMode = BlendMode.src,
          );
        for (final entry in bandEntries[index]) {
          final place = entry.place.shift(-band.rect.topLeft);
          bandCanvas
            ..save()
            ..clipRect(place)
            ..translate(place.left, place.top)
            ..scale(entry.texelsPerDp)
            ..translate(-entry.slot.left, -entry.slot.top)
            ..transform(entry.rootToHost.storage);
          _Replay(bandCanvas, null, entry).run();
          bandCanvas.restore();
        }
        final picture = bandRecorder.endRecording();
        final sigma = band.sigma;
        canvas
          ..save()
          ..clipRect(band.rect);
        if (sigma > 0) {
          canvas.saveLayer(
            band.rect,
            Paint()
              ..imageFilter = ui.ImageFilter.blur(
                sigmaX: sigma,
                sigmaY: sigma,
                tileMode: TileMode.clamp,
              ),
          );
        }
        // Impeller filters a layer under the transform current at its
        // restore (flutter-upgrade.md).
        canvas
          ..save()
          ..translate(band.rect.left, band.rect.top)
          ..drawPicture(picture)
          ..restore();
        if (sigma > 0) {
          canvas.restore();
        }
        canvas.restore();
        picture.dispose();
      }
    }
    final picture = recorder.endRecording();
    final w = math.max(1, size.width.toInt());
    final h = math.max(1, size.height.toInt());
    final image = picture.toImageSync(w, h);
    picture.dispose();
    if (previous == null) {
      _atlases.add((image: image, bands: bands));
    } else {
      _retireImage(previous.image);
      _atlases[level] = (image: image, bands: bands);
    }
    return (atlas: image, taken: true, kept: kept, panes: panes);
  }

  ui.Image? _bakeContrast(int level, ui.Image atlas, List<_Behind> members) {
    while (_contrasts.length <= level) {
      _contrasts.add(null);
    }
    final targets = <_Behind>[
      for (final entry in members)
        if (!entry.pane.preblurred &&
            entry.pane.program != null &&
            entry.style.contrast != 0)
          entry,
    ];
    final existing = _contrasts[level];
    if (targets.isEmpty) {
      _retireImage(existing?.image);
      _contrasts[level] = null;
      return null;
    }
    final key = <Object?>[atlas];
    for (final entry in targets) {
      final haze = entry.haze;
      key
        ..add(entry.pane.rect.size)
        ..add(entry.style.blur)
        ..add(haze == null ? null : (_sampling(haze), entry.style.haze))
        ..add(_sampling(entry));
    }
    if (existing != null && listEquals(existing.key, key)) {
      return existing.image;
    }
    assert(() {
      LiquidGlassDebug.contrastBakes++;
      return true;
    }());
    final shader = targets.first.pane.program!.fragmentShader();
    shader
      ..setImageSampler(0, atlas, filterQuality: FilterQuality.low)
      ..setImageSampler(1, atlas, filterQuality: FilterQuality.none);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    for (final (index, entry) in targets.indexed) {
      // A negative width has the shader average what lies behind the pane.
      final uniforms = _uniformsToShape(
        atlas,
        Offset.zero,
        _mappingOf(entry, dpPerPixel: 1),
        Size(-entry.pane.rect.width, entry.pane.rect.height),
        entry.style,
      );
      for (final (slot, value) in uniforms.indexed) {
        shader.setFloat(slot, value);
      }
      canvas.drawRect(
        Rect.fromLTWH(index.toDouble(), 0, 1, 1),
        Paint()
          ..shader = shader
          ..blendMode = BlendMode.src,
      );
    }
    final picture = recorder.endRecording();
    final image = picture.toImageSync(targets.length, 1);
    picture.dispose();
    shader.dispose();
    _retireImage(existing?.image);
    _contrasts[level] = (image: image, key: key);
    return image;
  }

  void _publish(
    _Behind entry,
    ui.Image atlas, {
    ui.Image? contrastImage,
    Offset? contrastUv,
  }) {
    final storage = entry.toHost.storage;
    entry.pane._captureFrom(
      _pass,
      atlas,
      _mappingOf(
        entry,
        dpPerPixel:
            1 /
            (devicePixelRatio * math.max(storage[0].abs(), storage[5].abs())),
        veil: entry.veil,
      ),
      identical(entry.root, this) ? BlendMode.srcOver : BlendMode.src,
      entry.style,
      contrastImage: contrastImage,
      contrastUv: contrastUv,
    );
  }

  _Mapping _mappingOf(
    _Behind entry, {
    required double dpPerPixel,
    Color veil = _transparent,
  }) {
    final haze = entry.haze;
    return (
      sample: _sampling(entry),
      dpPerPixel: dpPerPixel,
      heldFrost: entry.heldFrost,
      haze: haze == null
          ? null
          : (sample: _sampling(haze), share: entry.style.haze),
      veil: veil,
    );
  }

  _Sample _sampling(_Behind slot) {
    final pane = slot.pane;
    final storage = slot.toHost.storage;
    final place = slot.place;
    final scale = slot.texelsPerDp;
    final texelsPerPaneX = storage[0] * scale;
    final texelsPerPaneY = storage[5] * scale;
    final originX =
        place.left +
        (storage[0] * pane.rect.left + storage[12] - slot.slot.left) * scale;
    final originY =
        place.top +
        (storage[5] * pane.rect.top + storage[13] - slot.slot.top) * scale;
    return (
      origin: Offset(-originX / texelsPerPaneX, -originY / texelsPerPaneY),
      step: Offset(1 / texelsPerPaneX, 1 / texelsPerPaneY),
      centers: place.deflate(0.5),
    );
  }
}

/// An atlas slot as its pane reads it, uSample and uClamp in the shader.
typedef _Sample = ({Offset origin, Offset step, Rect centers});

const _Sample _noSample = (
  origin: Offset.zero,
  step: Offset(1, 1),
  centers: Rect.zero,
);

/// Where a pane lies in a capture: uSample to uVeil in liquid_glass.frag.
typedef _Mapping = ({
  _Sample sample,
  double dpPerPixel,
  double heldFrost,
  ({_Sample sample, double share})? haze,
  Color veil,
});

List<double> _mappingUniforms(_Mapping mapping) {
  assert(() {
    LiquidGlassDebug.mappingExpansions++;
    return true;
  }());
  List<double> slot(_Sample sample) => [
    sample.origin.dx,
    sample.origin.dy,
    sample.step.dx,
    sample.step.dy,
    sample.centers.left,
    sample.centers.top,
    sample.centers.right,
    sample.centers.bottom,
  ];
  final (:sample, :dpPerPixel, :heldFrost, :haze, :veil) = mapping;
  return [
    ...slot(sample),
    dpPerPixel,
    heldFrost,
    ...slot(haze?.sample ?? _noSample),
    haze?.share ?? 0,
    veil.r,
    veil.g,
    veil.b,
    veil.a,
  ];
}

/// The shader's uniforms through uShape.
List<double> _uniformsToShape(
  ui.Image atlas,
  Offset frame,
  _Mapping mapping,
  Size pane,
  LiquidGlassStyle style,
) => [
  atlas.width.toDouble(),
  atlas.height.toDouble(),
  frame.dx,
  frame.dy,
  1,
  1,
  ..._mappingUniforms(mapping),
  pane.width,
  pane.height,
  style.bevel,
  style.blur,
];

typedef _Placement = ({
  Rect slot,
  Size texels,
  double texelsPerDp,
  double heldFrost,
  double blurSigma,
});

typedef _Band = ({Rect rect, double sigma, List<Object?> drawn});
typedef _Snapshot = ({
  ui.Image atlas,
  bool taken,
  int kept,
  List<_Behind> panes,
});

bool _encloses(Rect outer, Rect inner) =>
    outer.left <= inner.left &&
    outer.top <= inner.top &&
    outer.right >= inner.right &&
    outer.bottom >= inner.bottom;

class _Behind {
  _Behind(
    this.pane,
    this.style,
    this.toHost,
    this.root,
    this.rootToHost,
    this.ancestors,
  ) : hazed = false;

  _Behind.hazeOf(_Behind owner)
    : pane = owner.pane,
      style = owner.style,
      toHost = owner.toHost,
      root = owner.root,
      rootToHost = owner.rootToHost,
      ancestors = owner.ancestors,
      hazed = true;

  final _LiquidGlassLayer pane;
  final LiquidGlassStyle style;
  final Matrix4 toHost;

  /// The host, or below it the nearest layer that draws offscreen: a backdrop
  /// filter there would read only that layer's texture.
  final ContainerLayer root;
  final Matrix4 rootToHost;
  final Set<ContainerLayer> ancestors;
  late final _SiblingsLayer? siblings = ancestors
      .whereType<_SiblingsLayer>()
      .lastOrNull;
  late final _GlassPageLayer? page = ancestors
      .whereType<_GlassPageLayer>()
      .firstOrNull;

  /// Captures the backdrop again for the pane's [LiquidGlassStyle.haze].
  final bool hazed;
  bool sharedTheme = false;

  late final Rect device = MatrixUtils.transformRect(toHost, pane.rect);

  /// Where a pane painted before this one would show in what it reads.
  Rect reach = Rect.zero;
  Rect slot = Rect.zero;
  double texelsPerDp = 1;
  double heldFrost = 0;
  double blurSigma = 0;
  Size texels = Size.zero;
  Rect place = Rect.zero;
  int level = 0;
  ui.Image? atlas;
  _Behind? haze;
  Color veil = const Color(0x00000000);
}

/// The transform a layer gives its children, from what it holds now:
/// [Layer.applyTransform] may answer from the frame before.
Matrix4? _geometry(ContainerLayer layer) {
  Matrix4 applied(Layer child) {
    final matrix = Matrix4.identity();
    layer.applyTransform(child, matrix);
    return matrix;
  }

  return switch (layer) {
    TransformLayer(:final transform?, :final offset) =>
      offset == Offset.zero
          ? transform
          : (Matrix4.translationValues(offset.dx, offset.dy, 0)
              ..multiply(transform)),
    OffsetLayer(:final offset) || LeaderLayer(:final offset) =>
      offset == Offset.zero
          ? null
          : Matrix4.translationValues(offset.dx, offset.dy, 0),
    FollowerLayer(:final firstChild?) => applied(firstChild),
    _ => null,
  };
}

Matrix4 _within(ContainerLayer layer, Matrix4 toHost) {
  final geometry = _geometry(layer);
  return geometry == null ? toHost : (toHost.clone()..multiply(geometry));
}

bool _drawsOffscreen(Layer layer) {
  return switch (layer) {
    _LiquidGlassFadeLayer() => false,
    // Sonara's scroll and album masks attenuate the composited cards. A
    // capture rooted inside that mask would miss the page's background.
    ShaderMaskLayer(blendMode: BlendMode.dstIn) => false,
    ClipRectLayer(:final clipBehavior) ||
    ClipRRectLayer(:final clipBehavior) ||
    ClipRSuperellipseLayer(:final clipBehavior) ||
    ClipPathLayer(
      :final clipBehavior,
    ) => clipBehavior == Clip.antiAliasWithSaveLayer,
    // Page, card and menu transitions fade the *composited* surface. Keep
    // sampling the backdrop throughout the fade, including nested switches.
    OpacityLayer() => false,
    ColorFilterLayer() ||
    ImageFilterLayer() ||
    ShaderMaskLayer() ||
    BackdropFilterLayer() => true,
    _ => false,
  };
}

/// Redraws onto a capture what a pane's root holds below the pane, as the
/// engine composites it, but for the root's own effect, which the engine
/// applies to the glass as well.
class _Replay {
  _Replay(this.canvas, this.drawn, this.entry) : _toHost = [entry.rootToHost];

  final Canvas? canvas;
  final List<Object?>? drawn;
  final _Behind entry;
  final List<Matrix4> _toHost;

  // A layer's effects are applied only once something under it draws.
  final _entered = <(ContainerLayer, Matrix4?, bool)>[];
  final _saves = <int>[];

  Color? _veil;

  /// Replays the slot, answering the veil left for the shader to lay over it.
  Color run() {
    _walk(entry.root, root: true);
    return _veil ?? const Color(0x00000000);
  }

  bool _walk(ContainerLayer layer, {required bool root}) {
    if (!root && !entry.ancestors.contains(layer) && !_mayShow(layer)) {
      return false;
    }
    final geometry = _geometry(layer);
    final outer = _toHost.last;
    _toHost.add(geometry == null ? outer : (outer.clone()..multiply(geometry)));
    _entered.add((layer, geometry, root));
    var reached = false;
    for (Layer? child = layer.firstChild; child != null && !reached;) {
      switch (child) {
        case _ when identical(child, entry.pane):
          reached = true;
        case _SiblingsLayer() when entry.sharedTheme && child == entry.siblings:
          reached = true;
        // Each page refracts the theme independently of its fading sibling.
        case _GlassPageLayer() when entry.page != null && child != entry.page:
          break;
        case final _LiquidGlassLayer pane
            when pane._capturedPass == _LiquidGlassHostLayer._pass:
          if (pane._captured case final picture? when _shows(pane.rect)) {
            _draw(picture);
          }
        case final PictureLayer recorded:
          if (recorded.picture case final picture?
              when _shows(recorded.canvasBounds.inflate(_overflow))) {
            _draw(picture);
          }
        case final _LiquidGlassVeilLayer veil when _liesEvenly(veil):
          final under = _veil;
          _veil = under == null
              ? veil.color
              : Color.alphaBlend(veil.color, under);
        case final ContainerLayer container:
          reached = _walk(container, root: false);
      }
      child = child.nextSibling;
    }
    _leave();
    _toHost.removeLast();
    return reached;
  }

  bool _mayShow(ContainerLayer layer) {
    if (layer is OpacityLayer && layer.alpha == 0) {
      return false;
    }
    final clip = layer.describeClipBounds();
    return clip == null || _shows(clip);
  }

  bool _shows(Rect bounds) =>
      MatrixUtils.transformRect(_toHost.last, bounds).overlaps(entry.slot);

  bool _liesEvenly(_LiquidGlassVeilLayer veil) {
    final toHost = _toHost.last;
    final m = toHost.storage;
    if (m[1] != 0 ||
        m[4] != 0 ||
        m[3] != 0 ||
        m[7] != 0 ||
        !_encloses(MatrixUtils.transformRect(toHost, veil.rect), entry.slot)) {
      return false;
    }
    for (final (index, (layer, _, root)) in _entered.indexed) {
      final clip = layer.describeClipBounds();
      if (!root && _effectOf(layer) != null ||
          clip != null &&
              !_encloses(
                MatrixUtils.transformRect(_toHost[index + 1], clip),
                entry.slot,
              )) {
        return false;
      }
    }
    return true;
  }

  void _draw(ui.Picture picture) {
    // What the canvas has applied so far lay over the veil too, and neither
    // tints nor cuts it.
    if (_veil case final veil?) {
      canvas?.drawPaint(Paint()..color = veil);
      drawn?.add(veil);
      _veil = null;
    }
    while (_saves.length < _entered.length) {
      _saves.add(_apply(_entered[_saves.length]));
    }
    if (canvas case final c?) {
      final shift = _wholeTexelShift();
      if (shift == Offset.zero) {
        c.drawPicture(picture);
      } else {
        c
          ..save()
          ..translate(shift.dx, shift.dy)
          ..drawPicture(picture)
          ..restore();
      }
    }
    drawn?.add(picture);
  }

  Offset _wholeTexelShift() {
    final m = _toHost.last.storage;
    if (m[1] != 0 || m[4] != 0 || m[3] != 0 || m[7] != 0) {
      return Offset.zero;
    }
    final scale = entry.texelsPerDp;
    double by(double translation, double stretch) {
      final texels = translation * scale;
      return stretch == 0
          ? 0
          : (texels.roundToDouble() - texels) / (scale * stretch);
    }

    return Offset(by(m[12], m[0]), by(m[13], m[5]));
  }

  int _apply((ContainerLayer, Matrix4?, bool) entered) {
    final (layer, geometry, root) = entered;
    final c = canvas;
    var saves = 0;
    if (geometry != null) {
      c
        ?..save()
        ..transform(geometry.storage);
      drawn?.addAll(geometry.storage);
      saves++;
    }
    final effect = root ? null : _effectOf(layer);
    if (effect case (final paint, final key)?) {
      c?.saveLayer(null, paint);
      drawn
        ?..add(layer.runtimeType)
        ..add(key);
      saves++;
    }
    if (_clip(layer)) {
      saves++;
    }
    return saves;
  }

  static (Paint, Object?)? _effectOf(ContainerLayer layer) => switch (layer) {
    OpacityLayer(:final alpha?) when alpha < 255 => (
      Paint()..color = Color.fromARGB(alpha, 0, 0, 0),
      alpha,
    ),
    ColorFilterLayer(:final colorFilter?) => (
      Paint()..colorFilter = colorFilter,
      colorFilter,
    ),
    ImageFilterLayer(:final imageFilter?) => (
      Paint()..imageFilter = imageFilter,
      imageFilter,
    ),
    ShaderMaskLayer(:final shader) => (Paint(), shader),
    _ => null,
  };

  bool _clip(ContainerLayer layer) {
    final c = canvas;
    final Object clip;
    switch (layer) {
      case ClipRectLayer(:final clipRect?, :final clipBehavior)
          when clipBehavior != Clip.none:
        c
          ?..save()
          ..clipRect(clipRect, doAntiAlias: clipBehavior != Clip.hardEdge);
        clip = clipRect;
      case ClipRSuperellipseLayer(
            :final clipRSuperellipse?,
            :final clipBehavior,
          )
          when clipBehavior != Clip.none:
        c
          ?..save()
          ..clipRSuperellipse(
            clipRSuperellipse,
            doAntiAlias: clipBehavior != Clip.hardEdge,
          );
        clip = clipRSuperellipse;
      case ClipPathLayer(:final clipPath?, :final clipBehavior)
          when clipBehavior != Clip.none:
        c
          ?..save()
          ..clipPath(clipPath, doAntiAlias: clipBehavior != Clip.hardEdge);
        clip = clipPath;
      default:
        // Lib clips to no rounded rect, so one a package draws clips by its
        // bounds here.
        final bounds = layer.describeClipBounds();
        if (bounds == null) {
          return false;
        }
        c
          ?..save()
          ..clipRect(bounds);
        clip = bounds;
    }
    drawn?.add(clip);
    return true;
  }

  void _leave() {
    final (layer, _, root) = _entered.removeLast();
    if (_saves.length <= _entered.length) {
      return;
    }
    final c = canvas;
    final saves = _saves.removeLast();
    if (layer
        case ShaderMaskLayer(
          :final shader?,
          :final maskRect?,
          :final blendMode?,
        )
        when !root) {
      c
        ?..translate(maskRect.left, maskRect.top)
        ..drawRect(
          Offset.zero & maskRect.size,
          Paint()
            ..shader = shader
            ..blendMode = blendMode,
        );
      drawn
        ?..add(maskRect)
        ..add(blendMode);
    }
    if (c != null) {
      for (var index = 0; index < saves; index++) {
        c.restore();
      }
    }
    drawn?.add(saves);
  }
}
