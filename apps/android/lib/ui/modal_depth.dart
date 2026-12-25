// Coarse modal coordination for keyboard focus.
//
// The app uses raw OverlayEntry dialogs rather than ModalRoutes. Plugin dialogs
// live underneath those entries in the Shell, so they must not keep keyboard
// focus while one of them is open. Overlay implementations acquire a lease for
// as long as they are visible; PluginDialogLayer listens to this count.

import 'package:flutter/foundation.dart';

final appModalDepth = ValueNotifier(0);

class AppModalLease {
  var _held = false;

  void acquire() {
    if (_held) return;
    _held = true;
    appModalDepth.value++;
  }

  void release() {
    if (!_held) return;
    _held = false;
    appModalDepth.value--;
  }
}

/// LIFO registry for page-local overlays and modes (e.g. QR scanner, playlist
/// batch multi-select) that should dismiss on Android Back before closing the
/// queue sheet, Now Playing, or popping a page route.
abstract final class BackDismissRegistry {
  static final List<bool Function()> _handlers = [];

  static VoidCallback register(bool Function() handler) {
    _handlers.add(handler);
    return () => _handlers.remove(handler);
  }

  static bool dismissTop() {
    for (var i = _handlers.length - 1; i >= 0; i--) {
      if (_handlers[i]()) return true;
    }
    return false;
  }
}
