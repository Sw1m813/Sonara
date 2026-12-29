import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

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
}

class _NativeGlassFadeState extends State<NativeGlassFade> {
  final _views = <_NativeGlassState>{};
  final _strength = ValueNotifier<double>(0);
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_schedule);
  }

  @override
  void didUpdateWidget(NativeGlassFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_schedule);
      widget.controller.addListener(_schedule);
    }
    _schedule();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_schedule);
    _strength.dispose();
    super.dispose();
  }

  void _schedule() {
    if (_scheduled || (!widget.enabled && _strength.value == 0)) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      final positions = widget.controller.positions;
      final position = positions.length == 1 ? positions.single : null;
      final strength =
          widget.enabled &&
              position != null &&
              position.hasPixels &&
              position.hasContentDimensions
          ? (position.extentBefore / 24).clamp(0.0, 1.0)
          : 0.0;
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
        if (notification.depth == 0) _schedule();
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
                    : SizedBox(height: 40 * strength, child: blur),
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
