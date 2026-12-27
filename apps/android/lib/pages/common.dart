import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../cover_color.dart';
import '../l10n/l10n.dart';
import '../music/source.dart';
import '../state.dart';
import '../theme.dart';
import '../ui.dart';
import '../ui/modal_depth.dart';

/// Shows a menu right below this element (for "More" buttons).
void menuBelow(BuildContext context, MenuSpec spec) {
  final box = context.findRenderObject() as RenderBox;
  showMenu(context, box.localToGlobal(Offset(0, box.size.height + 6)), spec);
}

/// Standard round icon button (secondary style; the icon turns the theme color when on).
class RoundBtn extends StatelessWidget {
  const RoundBtn({
    super.key,
    required this.icon,
    required this.tip,
    this.on = false,
    this.onTap,
    this.onCover = false,
    this.size = 48,
  });
  final String icon, tip;
  final bool on, onCover;
  final double size;
  final void Function(BuildContext context)? onTap;

  @override
  Widget build(BuildContext context) {
    final spec = BtnSize.fromHeight(size);
    final darkSurface = onCover || P.dark;
    final col = on
        ? (icon == 'heart-filled' ? heart : accent)
        : (darkSurface ? const Color(0xFFF7F7F8) : darkInk);
    final bg = darkSurface ? wa(0.08) : ba(0.06);
    final hover = darkSurface ? wa(0.12) : ba(0.10);
    final press = darkSurface ? wa(0.04) : ba(0.04);
    return Builder(
      builder: (ctx) => Tap(
        tip: tip,
        tipOnCover: onCover,
        onTap: () => onTap?.call(ctx),
        builder: (_, h, p) => PressScale(
          pressed: p,
          down: 0.9,
          child: GlassButton(
            dark: darkSurface,
            enabled: onTap != null,
            duration: fast,
            width: spec.height,
            height: spec.height,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: p ? press : (h ? hover : bg),
              shape: BoxShape.circle,
            ),
            child: TweenAnimationBuilder<double>(
              key: ValueKey('$icon$on'),
              tween: Tween(begin: on ? 1.3 : 0.9, end: 1),
              duration: const Duration(milliseconds: 380),
              curve: bouncy,
              builder: (_, s, c) => Transform.scale(scale: s, child: c),
              child: Ico(icon, size: spec.icon, color: col),
            ),
          ),
        ),
      ),
    );
  }
}

/// Cover-color background for the top half of the page: the cover's deep color at the top, fading down to the page background.
/// Replaces the old blurred cover background.
class CoverWash extends StatelessWidget {
  const CoverWash({super.key, required this.coverId, this.height = 640});
  final String coverId;
  final double height;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CoverTone(
        coverId: coverId,
        builder: (_, p) => Align(
          alignment: Alignment.topCenter,
          child: Container(
            height: height,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  p.deep,
                  p.deep.withValues(alpha: 0.55),
                  P.ground.withValues(alpha: 0),
                ],
                stops: const [0, 0.45, 1],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class InputBox extends StatefulWidget {
  const InputBox({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.placeholder,
    this.size = 13,
    this.weight = FontWeight.w500,
    this.onChanged,
    this.onSubmitted,
    this.autofocus = false,
    this.color,
    this.maxLength,
  });

  /// Maximum number of characters (counted as characters, not UTF-16 units).
  final int? maxLength;
  final TextEditingController controller;
  final FocusNode focusNode;
  final String placeholder;
  final double size;
  final FontWeight weight;
  final ValueChanged<String>? onChanged, onSubmitted;
  final bool autofocus;
  final Color? color;

  @override
  State<InputBox> createState() => _InputBoxState();
}

class _InputBoxState extends State<InputBox> {
  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.centerLeft,
      children: [
        ListenableBuilder(
          listenable: widget.controller,
          builder: (_, _) => widget.controller.text.isEmpty
              ? IgnorePointer(
                  child: tx(
                    widget.placeholder,
                    widget.size,
                    w: widget.weight,
                    c: P.faint,
                  ),
                )
              : const SizedBox.shrink(),
        ),
        SelectionGestures(
          builder: (_, key) => EditableText(
            key: key,
            rendererIgnoresPointer: true,
            selectionControls: textHandles,
            contextMenuBuilder: editingToolbar,
            controller: widget.controller,
            focusNode: widget.focusNode,
            autofocus: widget.autofocus,
            style: ts(widget.size, w: widget.weight, c: widget.color ?? P.ink),
            cursorColor: accent,
            inputFormatters: [
              if (widget.maxLength != null)
                LengthLimitingTextInputFormatter(widget.maxLength),
            ],
            backgroundCursorColor: P.muted,
            selectionColor: accent.withValues(alpha: 0.35),
            cursorWidth: 2,
            cursorRadius: const Radius.circular(1),
            onChanged: widget.onChanged,
            onSubmitted: widget.onSubmitted,
            maxLines: 1,
          ),
        ),
      ],
    );
  }
}

/// Leftmost cell of a list row: play/pause on hover, otherwise the index with the current track highlighted.
class RowIndex extends StatelessWidget {
  const RowIndex({
    super.key,
    required this.n,
    required this.hover,
    required this.current,
    required this.playing,
    this.width = 32,
    this.align = Alignment.centerLeft,
    this.onTap,
    this.color,
  });
  final int n;
  final bool hover, current, playing;
  final double width;
  final Alignment align;
  final VoidCallback? onTap;

  /// Color of the index, [P.faint] by default; pass one in to match the duration color on the same row.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    Widget child;
    if (hover) {
      child = Ico(
        current && playing ? 'pause' : 'play',
        key: const ValueKey('h'),
        size: 16,
        color: P.ink,
      );
    } else {
      child = tx(
        '$n',
        13,
        key: const ValueKey('n'),
        w: w600,
        c: current ? accent : color ?? P.faint,
        tnum: true,
      );
    }
    final box = SizedBox(
      width: width,
      height: double.infinity,
      child: Align(
        alignment: align,
        child: AnimatedSwitcher(
          transitionBuilder: fadeOnly,
          duration: const Duration(milliseconds: 120),
          child: child,
        ),
      ),
    );
    if (hover && onTap != null) {
      return Tap(onTap: onTap, builder: (_, _, _) => box);
    }
    return box;
  }
}

/// Height of [SearchFieldBar], also used to anchor floating search UI below it.
const kSearchFieldBarHeight = 56.0;

/// Sketch component `Search Field/胶囊 56`: 56 high fully rounded capsule, white 8% fill, 22 magnifier, 20 text, clear/status on the right.
class SearchFieldBar extends StatelessWidget {
  const SearchFieldBar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.placeholder,
    this.autofocus = true,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.trailing,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String placeholder;
  final bool autofocus;
  final ValueChanged<String>? onChanged, onSubmitted;
  final VoidCallback? onClear;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final bg = P.dark
        ? (focusNode.hasFocus ? wa(0.11) : wa(0.08))
        : (focusNode.hasFocus ? ba(0.09) : ba(0.06));
    return GestureDetector(
      onTap: focusNode.requestFocus,
      child: GlassCard(
        duration: fast,
        height: kSearchFieldBarHeight,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        decoration: squircle(28, color: bg),
        child: Row(
          children: [
            Ico('search', size: 24, color: P.muted),
            const SizedBox(width: 14),
            Expanded(
              child: InputBox(
                controller: controller,
                focusNode: focusNode,
                autofocus: autofocus,
                placeholder: placeholder,
                size: 20,
                weight: w700,
                color: P.ink,
                onChanged: onChanged,
                onSubmitted: onSubmitted,
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 12),
              trailing!,
            ] else if (onClear != null && controller.text.isNotEmpty) ...[
              const SizedBox(width: 12),
              Tap(
                tip: context.l10n.actionClear,
                onTap: onClear,
                builder: (_, h, _) =>
                    Ico('close', size: 24, color: h ? P.ink : P.muted),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Sketch component `Tab/文字`; with `showLine` true it has a full-width divider and a selected indicator at the bottom (search page, plugin search page);
/// with false it shows only text and count (library top navigation).
class LineTabs extends StatelessWidget {
  const LineTabs({
    super.key,
    required this.items,
    required this.selected,
    required this.onChanged,
    this.gap = 28,
    this.showLine = true,
    this.spread = false,
  });

  final List<(String label, String? count)> items;
  final int selected;
  final ValueChanged<int> onChanged;
  final double gap;
  final bool showLine;

  /// Spread the tabs evenly across the full width (phones), ignoring [gap].
  final bool spread;

  @override
  Widget build(BuildContext context) {
    Widget tabAt(int i, (String, String?) it) => Tap(
      onTap: () => onChanged(i),
      builder: (_, h, _) {
        final active = i == selected;
        final content = SizedBox(
          height: 28,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              AnimatedDefaultTextStyle(
                duration: fast,
                style: ts(
                  20,
                  w: w700,
                  f: F.semi,
                  c: active ? P.ink : (h ? P.muted : P.faint),
                ),
                child: CjkText(it.$1),
              ),
              if (it.$2 != null) ...[
                const SizedBox(width: 6),
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: tx(
                    it.$2!,
                    13,
                    w: w700,
                    c: active ? P.muted : P.faint,
                    tnum: true,
                  ),
                ),
              ],
            ],
          ),
        );
        if (!showLine) return content;
        return IntrinsicWidth(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              content,
              const SizedBox(height: 6),
              AnimatedOpacity(
                duration: const Duration(milliseconds: 150),
                opacity: active ? 1 : 0,
                child: Container(height: 2, color: P.ink),
              ),
            ],
          ),
        );
      },
    );
    final row = Row(
      mainAxisSize: showLine || spread ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: spread
          ? MainAxisAlignment.spaceBetween
          : MainAxisAlignment.start,
      children: [
        for (final (i, it) in items.indexed) ...[
          if (i > 0 && !spread) SizedBox(width: gap),
          // A spread row still has to survive long translations (German, Russian): shrink instead of overflowing
          if (spread)
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: tabAt(i, it),
              ),
            )
          else
            tabAt(i, it),
        ],
      ],
    );
    if (!showLine) return row;
    return Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(height: 1, color: P.dark ? wa(0.08) : P.line),
        ),
        row,
      ],
    );
  }
}

// ───────────── Common dialog (Sketch component comparison "通用弹窗 · 定稿") ─────────────
// Width 400, padding 32, radius 28. A 64 icon circle on top, then the centered title (20),
// description (14, line height 22), optional content (input field), and finally two equal-width L buttons:
// cancel on the left, confirm on the right. For dangerous actions the icon circle and button are red. Esc cancels, Enter confirms.

OverlayEntry? _actionEntry;
AppModalLease? _actionLease;

/// Opens the common dialog (see the spec above) and returns nothing; closing is handled by [bindClose].
/// [content] goes between the message and the buttons (an input box), and [canSubmit] disables the action.
void openActionDialog(
  BuildContext context, {
  required String icon,
  required String title,
  String? message,
  Widget? content,
  required String action,
  String? cancel,
  bool danger = false,
  ValueListenable<bool>? canSubmit,
  required VoidCallback onSubmit,
  required VoidCallback onCancel,
  required void Function(VoidCallback close) bindClose,
}) {
  final cancelLabel = cancel ?? context.l10n.actionCancel;
  _actionEntry?.remove();
  _actionLease?.release();
  _actionEntry = null;
  _actionLease = null;
  final lease = AppModalLease()..acquire();
  late final OverlayEntry self;
  VoidCallback? unregisterBack;
  var closed = false;
  void close() {
    if (closed) return;
    closed = true;
    unregisterBack?.call();
    unregisterBack = null;
    if (identical(_actionEntry, self)) {
      _actionEntry = null;
      _actionLease = null;
    }
    lease.release();
    self.remove();
  }

  bindClose(close);
  void cancelNow() {
    onCancel();
    close();
  }

  unregisterBack = BackDismissRegistry.register(() {
    if (closed) return false;
    cancelNow();
    return true;
  });

  void submitNow() {
    if (canSubmit != null && !canSubmit.value) return;
    onSubmit();
  }

  Widget buttons() {
    Widget ok(bool enabled) => Btn(
      label: action,
      size: BtnSize.l,
      // The confirm action carries the theme color, even for destructive ones:
      // the red icon above already marks them
      kind: BtnKind.accent,
      expand: true,
      enabled: enabled,
      onTap: submitNow,
    );
    return Row(
      children: [
        Expanded(
          child: Btn(
            label: cancelLabel,
            size: BtnSize.l,
            expand: true,
            onTap: cancelNow,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: canSubmit == null
              ? ok(true)
              : ValueListenableBuilder<bool>(
                  valueListenable: canSubmit,
                  builder: (_, v, _) => ok(v),
                ),
        ),
      ],
    );
  }

  self = _actionEntry = OverlayEntry(
    builder: (ctx) => Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
      },
      child: Actions(
        actions: {
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (_) {
              cancelNow();
              return null;
            },
          ),
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              submitNow();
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
                  onTap: cancelNow,
                  child: ColoredBox(color: ba(0.6)),
                ),
              ),
              Center(
                // Sit above the keyboard, and scroll instead of overflowing when space runs out
                child: Padding(
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.viewInsetsOf(ctx).bottom,
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 24,
                    ),
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: 1),
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      builder: (_, t, c) => Opacity(
                        opacity: t,
                        child: Transform.scale(
                          scale: 0.96 + 0.04 * t,
                          child: c,
                        ),
                      ),
                      child: GlassCard(
                        popup: true,
                        width: math.min(400, MediaQuery.sizeOf(ctx).width - 32),
                        padding: const EdgeInsets.all(32),
                        decoration: squircle(
                          28,
                          // Follows the theme: the dark card is only for the dark theme
                          color: P.dark ? const Color(0xFF1C1C1F) : P.floating,
                          side: BorderSide(color: P.dark ? wa(0.08) : ba(0.08)),
                          shadows: [
                            BoxShadow(
                              color: ba(P.dark ? 0.6 : 0.2),
                              blurRadius: 64,
                              spreadRadius: -8,
                              offset: const Offset(0, 24),
                            ),
                            BoxShadow(
                              color: ba(P.dark ? 0.4 : 0.12),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Center(
                              child: Container(
                                width: 64,
                                height: 64,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: danger
                                      ? const Color(0x29E5484D)
                                      : (P.dark ? wa(0.08) : ba(0.06)),
                                ),
                                child: Ico(icon, size: 24),
                              ),
                            ),
                            const SizedBox(height: 20),
                            CjkText(
                              title,
                              textAlign: TextAlign.center,
                              style: ts(20, w: w700),
                            ),
                            if (message != null) ...[
                              const SizedBox(height: 10),
                              CjkText(
                                message,
                                textAlign: TextAlign.center,
                                style: ts(
                                  14,
                                  w: w500,
                                  c: P.dark ? wa(0.6) : P.muted,
                                  h: 22 / 14,
                                ),
                              ),
                            ],
                            if (content != null) ...[
                              const SizedBox(height: 24),
                              content,
                            ],
                            const SizedBox(height: 32),
                            buttons(),
                          ],
                        ),
                      ),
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
  _actionLease = lease;
  final overlay = context is StatefulElement && context.state is OverlayState
      ? context.state as OverlayState
      : Overlay.of(context, rootOverlay: true);
  overlay.insert(self);
}

/// Confirmation dialog: confirm returns true, cancel (button, Esc, clicking outside) returns false.
/// Use [danger] for actions like delete or sign out. [message] can use \n for manual line breaks.
Future<bool> confirmAction(
  BuildContext context, {
  required String icon,
  required String title,
  String? message,
  required String action,
  bool danger = false,
}) {
  final done = Completer<bool>();
  late VoidCallback close;
  openActionDialog(
    context,
    icon: icon,
    title: title,
    message: message,
    action: action,
    danger: danger,
    onSubmit: () {
      if (!done.isCompleted) done.complete(true);
      close();
    },
    onCancel: () {
      if (!done.isCompleted) done.complete(false);
    },
    bindClose: (c) => close = c,
  );
  return done.future;
}

/// Dialog asking the user for a name (e.g. new playlist). Cancel returns null; the name is trimmed,
/// and empty names can't be submitted. Below the input is a left-aligned [hint], with the character count on the right.
Future<String?> askName(
  BuildContext context, {
  required String title,
  required String placeholder,
  String? action,
  String initial = '',
  String icon = 'music',
  String? hint,
  int maxLength = 40,
}) {
  final actionLabel = action ?? context.l10n.actionConfirm;
  final done = Completer<String?>();
  final ctrl = TextEditingController(text: initial);
  final focus = FocusNode();
  final valid = ValueNotifier(initial.trim().isNotEmpty);
  ctrl.addListener(() => valid.value = ctrl.text.trim().isNotEmpty);
  late VoidCallback close;
  void finish(String? v) {
    if (!done.isCompleted) done.complete(v);
    close();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ctrl.dispose();
      focus.dispose();
      valid.dispose();
    });
  }

  openActionDialog(
    context,
    icon: icon,
    title: title,
    action: actionLabel,
    canSubmit: valid,
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: squircle(24, color: P.dark ? wa(0.08) : ba(0.06)),
          child: Row(
            children: [
              Expanded(
                child: InputBox(
                  controller: ctrl,
                  focusNode: focus,
                  placeholder: placeholder,
                  size: 15,
                  autofocus: true,
                  maxLength: maxLength,
                  onSubmitted: (_) {
                    if (valid.value) finish(ctrl.text.trim());
                  },
                ),
              ),
              const SizedBox(width: 12),
              ListenableBuilder(
                listenable: ctrl,
                builder: (_, _) => tx(
                  '${ctrl.text.characters.length} / $maxLength',
                  12,
                  w: w600,
                  c: P.dark ? wa(0.35) : P.faint,
                  tnum: true,
                ),
              ),
            ],
          ),
        ),
        if (hint != null) ...[
          const SizedBox(height: 10),
          tx(hint, 12, w: w500, c: P.dark ? wa(0.4) : P.faint),
        ],
      ],
    ),
    onSubmit: () => finish(ctrl.text.trim()),
    onCancel: () => finish(null),
    bindClose: (c) => close = c,
  );
  // The dialog's outer layer needs focus too (for Esc); the input field must request it after that
  WidgetsBinding.instance.addPostFrameCallback((_) => focus.requestFocus());
  return done.future;
}

/// Asks before signing out of a source's account. Returns true if signed out.
Future<bool> confirmSignOut(BuildContext context, Source s) async {
  final l = context.l10n;
  final ok = await confirmAction(
    context,
    icon: 'user',
    title: l.signOutConfirmTitle(s.info.name),
    message: l.signOutConfirmMessage,
    action: l.actionSignOut,
    danger: true,
  );
  if (ok && context.mounted) await context.appRead.signOut(s);
  return ok;
}
