import 'dart:math' show sqrt;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const _blurHeight = 40.0;

/// Mirrors the viewport's top fade on AppKit layers outside Flutter's shader.
class NativeGlassFade extends StatefulWidget {
  const NativeGlassFade({
    super.key,
    required this.controller,
    required this.enabled,
    required this.child,
  });

  final ScrollController controller;
  final bool enabled;
  final Widget child;

  @override
  State<NativeGlassFade> createState() => _NativeGlassFadeState();

  static Widget maskText(BuildContext context, Widget text) {
    if (!NativeGlass.supported) return text;
    final owner = context
        .dependOnInheritedWidgetOfExactType<_FadeScope>()
        ?.owner;
    return owner == null ? text : _GlassTextMask(owner, text);
  }
}

class _NativeGlassFadeState extends State<NativeGlassFade> {
  final _labels = <_RenderGlassText>{};
  final _views = <_NativeGlassState>{};
  final _strength = ValueNotifier<double>(0);
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_scrollChanged);
  }

  @override
  void didUpdateWidget(NativeGlassFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_scrollChanged);
      widget.controller.addListener(_scrollChanged);
    }
    _schedule();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_scrollChanged);
    _strength.dispose();
    super.dispose();
  }

  double get _scrollStrength {
    final positions = widget.controller.positions;
    if (!widget.enabled || positions.length != 1) return 0;
    final position = positions.single;
    if (!position.hasPixels || !position.hasContentDimensions) return 0;
    return (position.extentBefore / 24).clamp(0.0, 1.0);
  }

  void _scrollChanged() {
    if (_labels.isNotEmpty) {
      final viewport = context.findRenderObject();
      for (final label in _labels) {
        label.onScroll(viewport);
      }
    }
    _schedule();
  }

  void _schedule() {
    if (_scheduled || (!widget.enabled && _strength.value == 0)) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      final strength = _scrollStrength;
      _strength.value = strength;
      final viewport = context.findRenderObject();
      for (final view in _views) {
        view._syncFade(viewport, strength);
      }
    });
  }

  @override
  Widget build(BuildContext context) => _FadeScope(
    owner: widget.enabled ? this : null,
    child: NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) {
        // A resize can correct the offset without notifying the controller.
        if (notification.depth == 0) _scrollChanged();
        return false;
      },
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          widget.child,
          // AppKit composites foreground text in separate Flutter overlays.
          // Only a final native view can blur across all of those surfaces.
          if (widget.enabled)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: ValueListenableBuilder<double>(
                valueListenable: _strength,
                child: const IgnorePointer(
                  child: ExcludeSemantics(
                    child: AppKitView(viewType: 'sonara/scroll-blur'),
                  ),
                ),
                builder: (_, strength, blur) => strength == 0
                    ? const SizedBox.shrink()
                    : SizedBox(height: _blurHeight * strength, child: blur),
              ),
            ),
        ],
      ),
    ),
  );
}

class _FadeScope extends InheritedWidget {
  const _FadeScope({required this.owner, required super.child});

  final _NativeGlassFadeState? owner;

  @override
  bool updateShouldNotify(_FadeScope oldWidget) => owner != oldWidget.owner;
}

/// Keep the entire mask on the text's own Flutter surface. A ShaderMask
/// around a card can end on a different canvas after a nested AppKitView.
class _GlassTextMask extends SingleChildRenderObjectWidget {
  _GlassTextMask(this.owner, Widget text)
    : super(key: ObjectKey(owner), child: text);

  final _NativeGlassFadeState owner;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderGlassText(owner);
}

class _RenderGlassText extends RenderProxyBox {
  _RenderGlassText(this._owner);

  final _NativeGlassFadeState _owner;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _owner._labels.add(this);
  }

  @override
  void detach() {
    _owner._labels.remove(this);
    super.detach();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  double? _edgeTop(RenderObject? viewport) {
    if (!hasSize || viewport == null || !viewport.attached) return null;
    final y = localToGlobal(Offset.zero, ancestor: viewport).dy;
    return y < _blurHeight && y + size.height > 0 ? y : null;
  }

  // Glass cards cache their foreground in a RepaintBoundary. Only invalidate
  // a card when a label enters, traverses or leaves the header.
  void onScroll(RenderObject? viewport) {
    if (layer != null || _edgeTop(viewport) != null) markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final strength = _owner._scrollStrength;
    final top = strength > 0
        ? _edgeTop(_owner.context.findRenderObject())
        : null;
    if (top == null) {
      layer = null;
      super.paint(context, offset);
      return;
    }

    // Wait until the whole label is inside the strip before blurring.
    // Include the Gaussian fringe in the mask so it cannot leave a halo.
    final depth = 1 - (top + size.height) / _blurHeight;
    final sigma = depth > 0 ? 3.2 * strength * sqrt(depth) : 0.0;
    final pad = (sigma * 3).ceilToDouble();
    final mask = (layer ??= ShaderMaskLayer()) as ShaderMaskLayer;
    mask
      ..blendMode = BlendMode.dstIn
      ..maskRect = (offset & size).inflate(pad)
      ..shader = ui.Gradient.linear(
        Offset(0, pad - top),
        Offset(0, pad - top + _blurHeight),
        [
          const Color(0xffffffff).withValues(alpha: 1 - strength),
          const Color(0xffffffff).withValues(alpha: 1 - .9 * strength),
          const Color(0xffffffff).withValues(alpha: 1 - .5 * strength),
          const Color(0xffffffff),
        ],
        const [0, .35, .72, 1],
      );
    if (sigma <= 0) {
      context.pushLayer(mask, super.paint, offset);
    } else {
      context.pushLayer(mask, (context, offset) {
        context.pushLayer(
          ImageFilterLayer(
            imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
          ),
          super.paint,
          offset,
        );
      }, offset);
    }
  }
}

/// Uses the system material, including its accessibility and appearance rules.
/// Flutter's platform-view compositor owns clipping, transforms and lifetime.
class NativeGlass extends StatefulWidget {
  const NativeGlass({
    super.key,
    required this.tint,
    required this.dark,
    required this.cornerRadius,
    required this.child,
  });

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

  final Color tint;
  final bool dark;
  final double cornerRadius;
  final Widget child;

  @override
  State<NativeGlass> createState() => _NativeGlassState();
}

class _NativeGlassState extends State<NativeGlass> {
  MethodChannel? _channel;
  _NativeGlassFadeState? _fade;
  (double, double)? _lastFade;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final owner = context
        .dependOnInheritedWidgetOfExactType<_FadeScope>()
        ?.owner;
    if (owner == _fade) return;
    _fade?._views.remove(this);
    _fade = owner;
    if (owner == null) {
      _setFade(null);
    } else {
      owner._views.add(this);
      owner._schedule();
    }
  }

  @override
  void dispose() {
    _fade?._views.remove(this);
    _channel = null;
    super.dispose();
  }

  void _syncFade(RenderObject? viewport, double strength) {
    if (_channel == null) return;
    if (strength > 0 && viewport != null && viewport.attached) {
      final box = context.findRenderObject();
      if (box is RenderBox && box.attached && box.hasSize) {
        final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
        if (top < 24 && top + box.size.height > 0) {
          _setFade((top, strength));
          return;
        }
      }
    }
    _setFade(null);
  }

  void _setFade((double, double)? value) {
    if (value == _lastFade) return;
    _lastFade = value;
    _send('fade', value == null ? null : [value.$1, value.$2]);
  }

  Map<String, Object> get _configuration => {
    'tint': widget.tint.toARGB32(),
    'dark': widget.dark,
    'cornerRadius': widget.cornerRadius,
  };

  @override
  void didUpdateWidget(NativeGlass oldWidget) {
    super.didUpdateWidget(oldWidget);
    _fade?._schedule();
    if (oldWidget.tint.toARGB32() != widget.tint.toARGB32() ||
        oldWidget.dark != widget.dark ||
        oldWidget.cornerRadius != widget.cornerRadius) {
      _send('configure', _configuration);
    }
  }

  Future<void> _send(String method, Object? arguments) async {
    try {
      await _channel?.invokeMethod<void>(method, arguments);
    } on MissingPluginException catch (error, stack) {
      // An in-flight update may finish after Flutter has disposed the view.
      if (mounted) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'Sonara native glass',
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Stack(
    // The foreground determines the size, so native views also work in
    // intrinsically sized menus, pills, switches and unconstrained rows.
    fit: StackFit.passthrough,
    children: [
      Positioned.fill(
        child: IgnorePointer(
          child: ExcludeSemantics(
            child: AppKitView(
              viewType: 'sonara/native-glass',
              creationParams: _configuration,
              creationParamsCodec: const StandardMessageCodec(),
              onPlatformViewCreated: (id) {
                if (!mounted) return;
                _channel = MethodChannel('sonara/native-glass/$id');
                _lastFade = null;
                _fade?._schedule();
                // Appearance may have changed while AppKit created the view.
                _send('configure', _configuration);
              },
            ),
          ),
        ),
      ),
      // Keep foreground display lists in an overlay above the AppKit surface,
      // including cached icon images and animated transport controls.
      RepaintBoundary(child: widget.child),
    ],
  );
}
