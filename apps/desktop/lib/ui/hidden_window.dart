import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Submit an empty frame only for a persistently hidden macOS window.
/// The compositor can then retire the full-size Metal surfaces, while the
/// widget tree, playback, keyboard focus and navigation state stay mounted.
class HiddenWindow extends StatefulWidget {
  const HiddenWindow({super.key, required this.hidden, required this.child});

  final ValueListenable<bool> hidden;
  final Widget child;

  @override
  State<HiddenWindow> createState() => _HiddenWindowState();
}

class _HiddenWindowState extends State<HiddenWindow>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _offstage = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.hidden.addListener(_sync);
    _sync();
  }

  @override
  void didUpdateWidget(HiddenWindow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hidden != widget.hidden) {
      oldWidget.hidden.removeListener(_sync);
      widget.hidden.addListener(_sync);
      _sync();
    }
  }

  void _sync() {
    _timer?.cancel();
    if (!widget.hidden.value) {
      _showFrame(false);
    } else if (!_offstage) {
      _timer = Timer(const Duration(milliseconds: 500), () => _showFrame(true));
    }
  }

  @override
  void didChangeMetrics() {
    if (!widget.hidden.value) return;
    // The macOS resize synchronizer waits for a surface at the new size.
    // Let it see one before retiring surfaces again on a display change.
    _showFrame(false);
    _sync();
  }

  void _showFrame(bool offstage) {
    if (_offstage == offstage) return;
    setState(() => _offstage = offstage);
    // Lifecycle.hidden disables normal vsync requests. Force just the
    // transition frame, including on willUnhide, before focus is restored.
    WidgetsBinding.instance.scheduleForcedFrame();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.hidden.removeListener(_sync);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Offstage(
    offstage: _offstage,
    child: TickerMode(enabled: !_offstage, child: widget.child),
  );
}
