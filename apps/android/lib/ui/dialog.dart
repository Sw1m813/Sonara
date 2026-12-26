// Common widgets: text dialog.

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../l10n/l10n.dart';
import '../theme.dart';
import 'buttons.dart';
import 'liquid_glass.dart';
import 'modal_depth.dart';
import 'scroll_edge_fade.dart';

// ───────────── Text dialog ─────────────

OverlayEntry? _dialogEntry;
AppModalLease? _dialogLease;
VoidCallback? _dialogClose;

/// Closes the currently open dialog card, returning true if one was open.
bool closeDialogCard() {
  final fn = _dialogClose;
  if (_dialogEntry == null || fn == null) return false;
  fn();
  return true;
}

/// A centered dialog card: title + close button + [body]. Dismissed by clicking outside, Esc or the close button.
/// Returns a close function; [onClose] is called on dismissal (however it was dismissed).
VoidCallback showDialogCard(
  BuildContext context, {
  required String title,
  required Widget Function(VoidCallback close) body,
  double width = 480,
  VoidCallback? onClose,
}) {
  _dialogEntry?.remove();
  _dialogLease?.release();
  _dialogClose = null;
  OverlayEntry? self;
  final lease = AppModalLease()..acquire();
  void close() {
    if (self == null || _dialogEntry != self) return;
    _dialogEntry!.remove();
    _dialogEntry = null;
    _dialogLease = null;
    _dialogClose = null;
    lease.release();
    onClose?.call();
  }

  _dialogLease = lease;
  _dialogClose = close;
  self = _dialogEntry = OverlayEntry(
    builder: (ctx) {
      final sz = MediaQuery.sizeOf(ctx);
      final pad = Platform.isAndroid ? 20.0 : 32.0;
      final cardW = math.min(width, math.max(240.0, sz.width - 32));
      final cardMaxH = math.min(560.0, math.max(240.0, sz.height - 48));
      return Shortcuts(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
        },
        child: Actions(
          actions: {
            DismissIntent: CallbackAction<DismissIntent>(
              onInvoke: (_) {
                close();
                return null;
              },
            ),
          },
          child: Focus(
            autofocus: true,
            child: Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: close,
                    child: ColoredBox(color: ba(0.65)),
                  ),
                ),
                Center(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: 1),
                    duration: themeDuration(const Duration(milliseconds: 180)),
                    curve: themeCurve(Curves.easeOutCubic),
                    builder: (_, t, c) => Opacity(
                      opacity: t,
                      child: Transform.scale(scale: 0.96 + 0.04 * t, child: c),
                    ),
                    child: GlassCard(
                      popup: true,
                      width: cardW,
                      constraints: BoxConstraints(maxHeight: cardMaxH),
                      padding: EdgeInsets.fromLTRB(pad, 24, pad, pad),
                      decoration: squircle(
                        24,
                        color: activeTheme.isDefault && P.dark
                            ? const Color(0xFF1C1C1F)
                            : P.floating,
                        side: BorderSide(
                          color: P.border ?? (P.dark ? wa(0.08) : ba(0.08)),
                        ),
                        shadows: [
                          BoxShadow(
                            color: ba(P.dark ? 0.6 : 0.2),
                            blurRadius: 48,
                            offset: const Offset(0, 20),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: tx(title, 20, w: w700, f: F.semi),
                              ),
                              IconBtn(
                                'close',
                                size: BtnSize.s,
                                tip: context.l10n.actionClose,
                                onTap: close,
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Flexible(child: body(close)),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
  Overlay.of(context, rootOverlay: true).insert(self);
  return close;
}

/// A dialog for reading a long text (e.g. a full playlist description).
void showTextDialog(BuildContext context, String title, String text) {
  showDialogCard(
    context,
    title: title,
    body: (_) => ScrollEdgeFade(
      child: SingleChildScrollView(
        child: CjkText(
          text,
          style: ts(14, w: w500, c: P.muted, h: 24 / 14),
        ),
      ),
    ),
  );
}
