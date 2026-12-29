import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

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

  Map<String, Object> get _configuration => {
    'tint': widget.tint.toARGB32(),
    'dark': widget.dark,
    'cornerRadius': widget.cornerRadius,
  };

  @override
  void didUpdateWidget(NativeGlass oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tint.toARGB32() != widget.tint.toARGB32() ||
        oldWidget.dark != widget.dark ||
        oldWidget.cornerRadius != widget.cornerRadius) {
      _configure();
    }
  }

  Future<void> _configure() async {
    try {
      await _channel?.invokeMethod<void>('configure', _configuration);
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
                // Appearance may have changed while AppKit created the view.
                _configure();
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
