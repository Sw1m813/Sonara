// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:ypm_extensions_core/connect/tv_invite.dart';

import 'package:file_selector/file_selector.dart' as picker;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/liquid_glass.dart' show LiquidGlassSiblings;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../l10n/l10n.dart';
import '../state.dart';
import '../theme.dart';
import '../ui/buttons.dart';
import '../ui/liquid_glass.dart';
import '../ui/modal_depth.dart';
import '../ui/tap.dart';
import '../ui/toggle.dart';
import 'connect_controller.dart';
import 'ext_settings_widgets.dart';

/// Crisp vector Connect icon drawn without external PNG asset dependencies.
/// Filter Connect ticks for views that only depend on a few fields. An
/// enclosing app, locale or layout rebuild always creates a fresh selection.
Widget connectSelection<T>(
  ConnectController connect, {
  required T Function(ConnectController) select,
  required Widget Function(T) builder,
}) {
  T? previous;
  Widget? content;
  return ListenableBuilder(
    listenable: connect,
    builder: (_, _) {
      final value = select(connect);
      if (content == null || value != previous) {
        previous = value;
        content = builder(value);
      }
      return content!;
    },
  );
}

/// Crisp vector Connect icon drawn without external PNG asset dependencies.
class ConnectGlyph extends StatelessWidget {
  const ConnectGlyph({super.key, this.size = 18, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _ConnectGlyphPainter(color ?? P.ink),
    );
  }
}

class _ConnectGlyphPainter extends CustomPainter {
  const _ConnectGlyphPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0 * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final monitor = RRect.fromRectAndRadius(
      Rect.fromLTWH(2.5 * s, 4 * s, 14 * s, 10.5 * s),
      Radius.circular(2.2 * s),
    );
    canvas.drawRRect(monitor, stroke);
    canvas.drawLine(
      Offset(6.5 * s, 18.5 * s),
      Offset(12.5 * s, 18.5 * s),
      stroke,
    );

    final phone = RRect.fromRectAndRadius(
      Rect.fromLTWH(14.5 * s, 9.5 * s, 7 * s, 11 * s),
      Radius.circular(1.8 * s),
    );
    canvas.drawRRect(phone, stroke..color = color);
    canvas.drawCircle(
      Offset(18 * s, 17.8 * s),
      0.85 * s,
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_ConnectGlyphPainter old) => old.color != color;
}

/// Spotify Connect-style active remote output strip shown while controlling another device.
class ConnectActiveBanner extends StatelessWidget {
  const ConnectActiveBanner({
    super.key,
    required this.app,
    required this.onSelectOutput,
    this.floating = false,
  });

  final AppState app;
  final VoidCallback onSelectOutput;
  final bool floating;

  @override
  Widget build(BuildContext context) {
    final c = app.connect;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        if (!c.isControllingRemote) return const SizedBox.shrink();
        final s = ExtStrings.of(context.l10n.localeName);
        final label = c.remotePlaying
            ? s.connectActiveOn(c.remoteDeviceLabel)
            : s.connectConnectedTo(c.remoteDeviceLabel);
        final onAccent = accent.computeLuminance() > 0.45
            ? const Color(0xFF0B0B0D)
            : const Color(0xFFFFFFFF);
        final bar = Container(
          height: floating ? 30 : 32,
          padding: EdgeInsets.symmetric(horizontal: floating ? 12 : 14),
          decoration: floating
              ? buttonDecoration(
                  context,
                  10,
                  color: accent,
                  shadows: [
                    BoxShadow(
                      color: const Color(0x40000000),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                )
              : BoxDecoration(color: accent),
          child: Row(
            mainAxisSize: floating ? MainAxisSize.min : MainAxisSize.max,
            children: [
              ConnectGlyph(size: 14, color: onAccent),
              const SizedBox(width: 8),
              if (floating)
                Flexible(
                  child: tx(label, 12, w: w700, c: onAccent, lines: 1),
                )
              else
                Expanded(
                  child: tx(label, 12, w: w700, c: onAccent, lines: 1),
                ),
              const SizedBox(width: 10),
              Tap(
                tip: s.connectStopRemote,
                onTap: () => c.switchOutputToThisDevice(),
                builder: (_, h, p) => Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: buttonDecoration(
                    context,
                    7,
                    color: onAccent.withValues(alpha: h || p ? 0.24 : 0.14),
                  ),
                  child: tx(s.connectSwitchBackShort, 11, w: w700, c: onAccent),
                ),
              ),
            ],
          ),
        );
        return Tap(
          tip: s.connectSwitchOutputTooltip,
          onTap: onSelectOutput,
          builder: (_, _, _) => bar,
        );
      },
    );
  }
}

/// Pure-widgets draggable horizontal volume slider for remote Connect volume control.
class ConnectVolumeSlider extends StatelessWidget {
  const ConnectVolumeSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeColor,
    this.trackColor,
    this.height = 24,
  });

  final double value;
  final ValueChanged<double> onChanged;
  final Color? activeColor;
  final Color? trackColor;
  final double height;

  @override
  Widget build(BuildContext context) {
    final v = value.clamp(0.0, 1.0);
    final fill = activeColor ?? accent;
    final track = trackColor ?? P.raised;
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        void update(Offset local) {
          if (w <= 0) return;
          onChanged((local.dx / w).clamp(0.0, 1.0));
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => update(d.localPosition),
          onHorizontalDragStart: (d) => update(d.localPosition),
          onHorizontalDragUpdate: (d) => update(d.localPosition),
          child: SizedBox(
            height: height,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(height: 4, decoration: squircle(2, color: track)),
                Container(
                  height: 4,
                  width: w * v,
                  decoration: squircle(2, color: fill),
                ),
                Positioned(
                  left: (w * v - 6).clamp(
                    0.0,
                    (w - 12).clamp(0.0, double.infinity),
                  ),
                  child: Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: fill,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Global AirPlay-style overlay displaying a large 6-digit PIN when a peer requests pairing.
class ConnectPinPromptOverlay extends StatelessWidget {
  const ConnectPinPromptOverlay({super.key, required this.connect});
  final ConnectController connect;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: connect,
      builder: (context, _) {
        final prompt = connect.activePairPrompt;
        if (prompt == null) return const SizedBox.shrink();
        final code = prompt.code;
        final formatted = code.length == 6
            ? '${code.substring(0, 3)} ${code.substring(3)}'
            : code;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          child: ColoredBox(
            color: const Color(0x99000000),
            child: Center(
              child: GlassCard(
                popup: true,
                width: 340,
                padding: const EdgeInsets.all(24),
                decoration: squircle(
                  20,
                  color: P.surface,
                  side: BorderSide(color: P.line),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ConnectGlyph(size: 28, color: accent),
                    const SizedBox(height: 12),
                    tx(
                      ExtStrings.of(context.l10n.localeName).connectPinTitle,
                      17,
                      w: w700,
                      c: P.ink,
                    ),
                    const SizedBox(height: 6),
                    tx(
                      ExtStrings.of(context.l10n.localeName)
                          .connectPinBody(prompt.deviceName),
                      13,
                      w: w500,
                      c: P.muted,
                      lines: 3,
                      align: TextAlign.center,
                    ),
                    const SizedBox(height: 18),
                    ExtGlassPanel(
                      radius: 14,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 22,
                        vertical: 12,
                      ),
                      fallbackColor: P.ground,
                      fallbackSide: BorderSide(
                        color: accent.withValues(alpha: 0.45),
                      ),
                      glassBorderColor: accent.withValues(alpha: 0.45),
                      child: tx(formatted, 34, w: w700, c: accent, tnum: true),
                    ),
                    const SizedBox(height: 18),
                    LiquidGlassSiblings(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _SmallBtn(
                            label: ExtStrings.of(context.l10n.localeName)
                                .connectPinRefresh,
                            onTap: connect.rotatePairingCode,
                          ),
                          const SizedBox(width: 10),
                          _SmallBtn(
                            label: ExtStrings.of(context.l10n.localeName)
                                .connectPinReject,
                            onTap: () =>
                                connect.dismissPairPrompt(reject: true),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Keeps the device picker attached to the player button as the window resizes.
class ConnectPanelAnchor extends StatefulWidget {
  const ConnectPanelAnchor({
    super.key,
    required this.connect,
    required this.builder,
  });

  final ConnectController connect;
  final Widget Function(VoidCallback open) builder;

  static bool get hasPanelFocus =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<ConnectPanelAnchor>() !=
      null;

  @override
  ConnectPanelAnchorState createState() => ConnectPanelAnchorState();
}

class ConnectPanelAnchorState extends State<ConnectPanelAnchor> {
  final _portal = OverlayPortalController();
  final _lease = AppModalLease();
  final _focus = FocusScopeNode();

  void open() {
    _lease.acquire();
    _portal.show();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _portal.isShowing) _focus.requestFocus();
    });
  }

  void _close() {
    _portal.hide();
    _lease.release();
  }

  @override
  void dispose() {
    _focus.dispose();
    // The player can disappear with the picker open. Notify other layers
    // after the tree has finished unmounting.
    WidgetsBinding.instance.addPostFrameCallback((_) => _lease.release());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _portal,
      overlayLocation: OverlayChildLocation.rootOverlay,
      overlayChildBuilder: _buildOverlay,
      child: widget.builder(open),
    );
  }

  Widget _buildOverlay(BuildContext context, OverlayChildLayoutInfo info) {
    final button = MatrixUtils.transformRect(
      info.childPaintTransform,
      Offset.zero & info.childSize,
    );
    final size = info.overlaySize;
    const margin = 12.0;
    final width = (size.width - margin * 2).clamp(0.0, 408.0);
    final left = (button.center.dx - width / 2)
        .clamp(margin, math.max(margin, size.width - width - margin))
        .toDouble();
    final bottom = math.max(margin, size.height - button.top + 10.0);
    final maxHeight = (size.height - bottom - margin).clamp(0.0, 560.0);
    return FocusScope(
      node: _focus,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          _close();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          ModalBarrier(
            semanticsLabel: context.l10n.actionClose,
            onDismiss: _close,
          ),
          Positioned(
            left: left,
            bottom: bottom,
            width: width,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: themeDuration(const Duration(milliseconds: 160)),
              curve: themeCurve(Curves.easeOutCubic),
              builder: (_, t, child) => Opacity(
                opacity: t,
                child: Transform.translate(
                  offset: Offset(0, 6 * (1 - t)),
                  child: child,
                ),
              ),
              child: MouseRegion(child: _buildPanel(context, maxHeight)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPanel(BuildContext context, double maxHeight) {
    final title = ExtStrings.of(context.l10n.localeName).connectModalTitle;
    return GlassCard(
      key: const ValueKey('connect-device-panel'),
      popup: true,
      constraints: BoxConstraints(maxHeight: maxHeight),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      decoration: squircle(
        22,
        color: activeTheme.isDefault && P.dark
            ? const Color(0xFF1C1C1F)
            : P.floating,
        side: BorderSide(color: P.border ?? P.line),
        shadows: [
          BoxShadow(
            color: ba(P.dark ? .36 : .16),
            blurRadius: 28,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: tx(title, 18, w: w700, f: F.semi),
              ),
              IconBtn(
                'close',
                size: BtnSize.s,
                tip: context.l10n.actionClose,
                onTap: _close,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Flexible(child: _ConnectModalBody(connect: widget.connect)),
        ],
      ),
    );
  }
}

class _ConnectModalBody extends StatefulWidget {
  const _ConnectModalBody({required this.connect});
  final ConnectController connect;

  @override
  State<_ConnectModalBody> createState() => _ConnectModalBodyState();
}

class _ConnectModalBodyState extends State<_ConnectModalBody> {
  final _pinCtrl = TextEditingController();
  DiscoveredPeer? _pinTarget;
  bool _pinBusy = false;
  String _pinError = '';
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    widget.connect.triggerDiscoveryScan();
    _pinCtrl.addListener(_onPinChanged);
  }

  void _onPinChanged() {
    final digits = _pinCtrl.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 6 && _pinTarget != null && !_submitting) {
      _submitPin(digits);
    }
  }

  Future<void> _startPinFlow(DiscoveredPeer peer) async {
    setState(() {
      _pinTarget = peer;
      _pinCtrl.clear();
      _pinBusy = true;
      _pinError = '';
    });
    final err = await widget.connect.requestPairWithDiscovered(peer);
    if (!mounted) return;
    setState(() {
      _pinBusy = false;
      if (err != null) {
        _pinError = ExtStrings.of(context.l10n.localeName)
            .connectPinTriggerFailed(err);
      }
    });
  }

  Future<void> _submitPin(String rawPin) async {
    final peer = _pinTarget;
    final pin = rawPin.replaceAll(RegExp(r'\D'), '');
    if (peer == null || pin.length != 6) return;
    setState(() {
      _submitting = true;
      _pinError = '';
    });
    final record = await widget.connect.pairWithDiscoveredPin(peer, pin);
    if (!mounted) return;
    setState(() {
      _submitting = false;
      if (record != null) {
        _pinTarget = null;
        _pinCtrl.clear();
      } else {
        _pinError = ExtStrings.of(context.l10n.localeName).connectPinInvalid;
        _pinCtrl.clear();
      }
    });
  }

  @override
  void dispose() {
    _pinCtrl.removeListener(_onPinChanged);
    _pinCtrl.dispose();
    super.dispose();
  }

  Widget _buildPinView(ConnectController c, DiscoveredPeer target) {
    final s = ExtStrings.of(context.l10n.localeName);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        tx(s.connectConnectingTo(target.deviceName), 15, w: w700, c: P.ink),
        const SizedBox(height: 6),
        tx(
          _pinBusy ? s.connectPinSending : s.connectPinGuide,
          12,
          w: w500,
          c: P.muted,
          lines: 3,
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: _TextInputField(
                controller: _pinCtrl,
                hint: s.connectInputPinPlaceholder,
                autofocus: true,
              ),
            ),
            const SizedBox(width: 8),
            _SmallBtn(
              label: _submitting ? s.connectPairingProgress : s.actionPair,
              accented: true,
              onTap: () => _submitPin(_pinCtrl.text),
            ),
          ],
        ),
        if (_pinError.isNotEmpty) ...[
          const SizedBox(height: 10),
          tx(_pinError, 12, w: w500, c: const Color(0xFFFF6B6B), lines: 3),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            _SmallBtn(
              label: s.connectResendPrompt,
              onTap: () => _startPinFlow(target),
            ),
            const Spacer(),
            _SmallBtn(
              label: s.connectBackToList,
              onTap: () => setState(() {
                _pinTarget = null;
                _pinError = '';
                _pinCtrl.clear();
              }),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.connect;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        if (_pinTarget != null) {
          return SingleChildScrollView(child: _buildPinView(c, _pinTarget!));
        }
        final remote = c.remoteSnapshot;
        final controllingRemote = c.isControllingRemote;
        final remotePlaying =
            c.isAnyPeerConnected && remote?.currentTrack != null;
        final onlineIds = c.onlineDeviceIds;
        final paired = c.sortedPairedDevices;
        final nearby = c.unpairedDiscoveredPeers;
        final s = ExtStrings.of(context.l10n.localeName);

        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. This device row (tap to pull playback back here when remote is playing).
              _DeviceRowCard(
                name: s.connectThisDeviceRow(c.config.deviceName),
                subtitle: controllingRemote
                    ? s.connectTapToSwitchBack
                    : (c.app.playing
                          ? s.connectCurrentPlayingHere
                          : s.connectCurrentReady),
                active: !controllingRemote,
                online: true,
                onTap: (controllingRemote || remotePlaying)
                    ? () => c.switchOutputToThisDevice()
                    : null,
                trailing: !c.config.enabled
                    ? _SmallBtn(
                        label: s.connectEnableBtn,
                        accented: true,
                        onTap: () => c.setEnabled(true),
                      )
                    : null,
              ),
              if (c.isRemoteL3Playback) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: squircle(
                    10,
                    color: const Color(0x28F6C453),
                    side: const BorderSide(color: Color(0x66F6C453)),
                  ),
                  child: tx(s.connectL3Notice, 12, w: w500, c: P.ink, lines: 2),
                ),
              ],
              // 2. Remembered paired devices.
              if (paired.isNotEmpty) ...[
                const SizedBox(height: 16),
                tx(s.connectPairedCardTitle, 12, w: w600, c: P.muted),
                const SizedBox(height: 6),
                for (final d in paired)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: _DeviceRowCard(
                      name: d.deviceName,
                      subtitle:
                          (controllingRemote && c.connectedPeerId == d.deviceId)
                          ? s.connectCurrentOutputDevice
                          : (c.connectedPeerId == d.deviceId
                                ? s.connectConnectedTapSwitch
                                : (onlineIds.contains(d.deviceId)
                                      ? s.connectOnlineTapSwitch
                                      : s.connectOffline)),
                      active:
                          controllingRemote && c.connectedPeerId == d.deviceId,
                      online: onlineIds.contains(d.deviceId),
                      onTap: () => c.switchOutputToPeer(d),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (d.isAppleTVReceiver &&
                              !c.serverPeers.any(
                                (p) => p.record.deviceId == d.deviceId,
                              )) ...[
                            _SmallBtn(
                              label: s.connectManualConnectBtn,
                              onTap: () => c.connectToPeer(d),
                            ),
                            const SizedBox(width: 6),
                          ],
                          if (c.connectedPeerId == d.deviceId) ...[
                            _SmallBtn(
                              label: s.connectDisconnect,
                              onTap: () => c.disconnectClient(),
                            ),
                            const SizedBox(width: 6),
                          ],
                          _SmallBtn(
                            label: s.connectForgetShort,
                            onTap: () => c.revokeDevice(d.deviceId),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
              // 4. Nearby auto-discovered unpaired devices.
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: tx(
                      s.connectNearbyCardTitle,
                      12,
                      w: w600,
                      c: P.muted,
                    ),
                  ),
                  if (c.isServerRunning)
                    _SmallBtn(
                      label: s.actionRefresh,
                      onTap: () => c.triggerDiscoveryScan(),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              if (!c.isServerRunning)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: squircle(10, color: P.surface),
                  child: tx(
                    s.connectDiscoveryOffHint,
                    12,
                    w: w500,
                    c: P.muted,
                    lines: 2,
                  ),
                )
              else if (nearby.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: squircle(10, color: P.surface),
                  child: tx(
                    s.connectSearchingLan,
                    12,
                    w: w500,
                    c: P.faint,
                    lines: 2,
                  ),
                )
              else
                for (final p in nearby)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: _DeviceRowCard(
                      name: p.deviceName,
                      subtitle: s.connectFirstPairPinHint,
                      active: false,
                      online: true,
                      onTap: () => _startPinFlow(p),
                      trailing: _SmallBtn(
                        label: s.actionPair,
                        accented: true,
                        onTap: () => _startPinFlow(p),
                      ),
                    ),
                  ),
              const SizedBox(height: 14),
              tx(s.connectMoreSettingsHint, 11, w: w500, c: P.faint),
            ],
          ),
        );
      },
    );
  }
}

class _DeviceRowCard extends StatelessWidget {
  const _DeviceRowCard({
    required this.name,
    required this.subtitle,
    required this.active,
    required this.online,
    this.onTap,
    this.trailing,
  });

  final String name;
  final String subtitle;
  final bool active;
  final bool online;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: squircle(
        12,
        color: active ? accent.withValues(alpha: 0.12) : P.surface,
        side: BorderSide(
          color: active ? accent.withValues(alpha: 0.5) : P.line,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: active
                  ? accent
                  : (online ? const Color(0xFF4CD964) : P.faint),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                tx(name, 13, w: w700, c: active ? accent : P.ink),
                const SizedBox(height: 2),
                tx(subtitle, 11, w: w500, c: P.muted, lines: 1),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
    if (onTap == null) return content;
    return Tap(
      onTap: onTap!,
      builder: (_, h, p) => Opacity(opacity: p ? 0.8 : 1.0, child: content),
    );
  }
}

/// Full Connect Settings & Network Diagnostics section rendered inside Settings.
class ConnectSettingsSection extends StatefulWidget {
  const ConnectSettingsSection({super.key, required this.connect});
  final ConnectController connect;

  @override
  State<ConnectSettingsSection> createState() => _ConnectSettingsSectionState();
}

class _ConnectSettingsSectionState extends State<ConnectSettingsSection> {
  final _hostCtrl = TextEditingController();
  final _portCtrl = TextEditingController();
  final _fpCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _uriCtrl = TextEditingController();
  final _listenPortCtrl = TextEditingController();
  bool _addressesReady = false;
  String _feedback = '';
  final _tvFeedback = <String, String>{};
  Future<void> _sendPlugin(
    ConnectedPeerSession peer,
    ExtStrings strings,
  ) async {
    final id = peer.record.deviceId;
    try {
      final file = await picker.openFile(
        acceptedTypeGroups: const [
          picker.XTypeGroup(
            label: 'ZIP',
            extensions: ['zip'],
            uniformTypeIdentifiers: ['public.zip-archive'],
            mimeTypes: ['application/zip'],
          ),
        ],
      );
      if (file == null || !mounted) return;
      final sent = await widget.connect.sendTVPlugin(peer, file.path);
      if (mounted) {
        setState(
          () => _tvFeedback[id] = sent ? strings.tvSent : strings.tvFailed,
        );
      }
    } catch (_) {
      if (mounted) setState(() => _tvFeedback[id] = strings.tvFailed);
    }
  }

  @override
  void initState() {
    super.initState();
    _portCtrl.text = '$ypmConnectDefaultPort';
    _listenPortCtrl.text = '${widget.connect.config.port}';
    unawaited(
      widget.connect.refreshAddresses().then((_) {
        if (mounted) setState(() => _addressesReady = true);
      }),
    );
  }

  @override
  void dispose() {
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _fpCtrl.dispose();
    _codeCtrl.dispose();
    _uriCtrl.dispose();
    _listenPortCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.connect;
    final s = ExtStrings.of(context.l10n.localeName);
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final pairUri = _addressesReady ? c.buildPairingUri() : null;
        final statusCard = ExtSectionCard(
          title: s.connectStatusCardTitle,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExtSettingRow(
                label: s.connectEnableLabel,
                hint: c.isServerRunning
                    ? '${s.connectStatusRunning} · ${c.listeningPort} · ${c.fingerprintShort}'
                    : s.connectEnableHint,
                trailing: Toggle(
                  value: c.config.enabled,
                  onChanged: (v) => c.setEnabled(v),
                ),
              ),
              const ExtDivider(),
              ExtSettingRow(
                label: s.connectPortLabel,
                hint: c.candidateHosts.isEmpty
                    ? ''
                    : '${s.connectThisAddress}: ${c.candidateHosts.join(", ")}',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 84,
                      child: _TextInputField(
                        controller: _listenPortCtrl,
                        hint: '${ExtConfig.connectDefaultPort}',
                      ),
                    ),
                    const SizedBox(width: 8),
                    LiquidGlassSiblings(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _SmallBtn(
                            label: s.actionSave,
                            onTap: () {
                              final p = int.tryParse(
                                _listenPortCtrl.text.trim(),
                              );
                              if (p != null) c.setPort(p);
                            },
                          ),
                          const SizedBox(width: 6),
                          _SmallBtn(
                            label: s.actionRefresh,
                            onTap: () => c.refreshAddresses(),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              for (final peer in c.serverPeers)
                if (peer.negotiated.supports(ConnectCapability.tvPlugin)) ...[
                  const ExtDivider(),
                  ExtSettingRow(
                    label: peer.record.deviceName,
                    hint: switch (c.tvInstallResult(peer.record.deviceId)) {
                      true => s.tvInstalled,
                      false => s.tvRejected,
                      null =>
                        _tvFeedback[peer.record.deviceId] ?? s.tvSessionHint,
                    },
                    trailing: _SmallBtn(
                      label: s.tvSend,
                      onTap: () => _sendPlugin(peer, s),
                    ),
                  ),
                  for (final item in c.tvPlugins)
                    ExtSettingRow(
                      label: item.name,
                      hint: item.relay ? s.tvRelayHint : s.tvSessionHint,
                      trailing: _SmallBtn(
                        label: item.relay ? s.tvShortcut : s.tvDirect,
                        onTap: () async {
                          var sent = false;
                          try {
                            sent = await c.sendInstalledTVPlugin(peer, item.id);
                          } catch (_) {}
                          if (mounted) {
                            setState(
                              () => _tvFeedback[peer.record.deviceId] = sent
                                  ? s.tvSent
                                  : s.tvFailed,
                            );
                          }
                        },
                      ),
                    ),
                ],
              if (pairUri != null) ...[
                const ExtDivider(),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: squircle(12, color: white),
                        child: QrImageView(
                          data: pairUri,
                          size: 112,
                          backgroundColor: white,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            tx(
                              c.pairingCode.isEmpty ? '------' : c.pairingCode,
                              26,
                              w: w800,
                              c: accent,
                              tnum: true,
                            ),
                            const SizedBox(height: 8),
                            LiquidGlassSiblings(
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  _SmallBtn(
                                    label: s.actionCopy,
                                    accented: true,
                                    onTap: () async {
                                      await c.refreshAddresses();
                                      if (!mounted) return;
                                      final current = c.buildPairingUri();
                                      if (current == null) return;
                                      await Clipboard.setData(
                                        ClipboardData(text: current),
                                      );
                                      if (!mounted) return;
                                      setState(
                                        () => _feedback = s.connectCopiedToast,
                                      );
                                    },
                                  ),
                                  _SmallBtn(
                                    label: s.actionRefresh,
                                    onTap: () async {
                                      await c.refreshAddresses();
                                      if (mounted) c.rotatePairingCode();
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );

        final manualCard = ExtSectionCard(
          title: s.connectManualCardTitle,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 8),
              tx(s.connectManualHint, 12, w: w500, c: P.muted, lines: 2),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _TextInputField(
                      controller: _uriCtrl,
                      hint: 'ypmconnect://v1?...',
                    ),
                  ),
                  const SizedBox(width: 8),
                  _SmallBtn(
                    label: s.actionPair,
                    accented: true,
                    onTap: () => c.pairWithUri(_uriCtrl.text),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: _TextInputField(
                      controller: _hostCtrl,
                      hint: s.connectManualHostPlaceholder,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _TextInputField(
                      controller: _portCtrl,
                      hint: s.connectManualPortPlaceholder,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _TextInputField(controller: _codeCtrl, hint: 'PIN'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _TextInputField(
                      controller: _fpCtrl,
                      hint: s.connectFingerprint,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _SmallBtn(
                    label: s.connectManualConnectBtn,
                    onTap: () {
                      final port =
                          int.tryParse(_portCtrl.text.trim()) ??
                          ExtConfig.connectDefaultPort;
                      c.pairManual(
                        hosts: [_hostCtrl.text.trim()],
                        port: port,
                        fingerprintSha256: _fpCtrl.text.trim(),
                        code: _codeCtrl.text.trim(),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
          ),
        );

        final logsCard = ExtSectionCard(
          title: s.connectLogsCardTitle,
          trailing: LiquidGlassSiblings(
            child: Wrap(
              spacing: 8,
              children: [
                _SmallBtn(
                  label: s.connectSelfLoopbackBtn,
                  onTap: () async {
                    final ok = await c.runLoopbackHealthCheck();
                    if (!mounted) return;
                    setState(() => _feedback = ok ? 'OK' : 'FAILED');
                  },
                ),
                _SmallBtn(
                  label: s.connectCopyLogs,
                  onTap: () {
                    Clipboard.setData(
                      ClipboardData(text: c.diagnostics.asText()),
                    );
                    setState(() => _feedback = s.connectCopiedToast);
                  },
                ),
              ],
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 8),
              tx(
                'mDNS: ${c.mdnsStatus}  ·  Peers: ${c.serverPeers.length}  ·  RTT: ${c.lastRttMs}ms',
                12,
                w: w500,
                c: P.muted,
              ),
              if (!c.firewallAllowed && c.firewallHint.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: squircle(10, color: const Color(0x28F6C453)),
                  child: tx(c.firewallHint, 11, w: w500, c: P.ink, lines: 3),
                ),
              ],
              if (_feedback.isNotEmpty) ...[
                const SizedBox(height: 6),
                tx(_feedback, 12, w: w600, c: accent),
              ],
              const SizedBox(height: 10),
              ExtGlassPanel(
                width: double.infinity,
                radius: 10,
                constraints: const BoxConstraints(
                  minHeight: 80,
                  maxHeight: 160,
                ),
                padding: const EdgeInsets.all(10),
                fallbackColor: P.ground,
                fallbackSide: BorderSide(color: P.line),
                child: SingleChildScrollView(
                  child: tx(
                    c.diagnostics.entries.isEmpty
                        ? '-'
                        : c.diagnostics.asText(),
                    11,
                    w: w500,
                    c: P.faint,
                    lines: null,
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
          ),
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            tx(s.connectTitle, 22, w: w700, c: P.ink),
            const SizedBox(height: 6),
            tx(s.connectSubtitle, 13, w: w500, c: P.muted, lines: 3),
            const SizedBox(height: 22),
            ExtTwoColumnLayout(
              left: [statusCard],
              right: [manualCard, logsCard],
            ),
          ],
        );
      },
    );
  }
}

class _SmallBtn extends StatelessWidget {
  const _SmallBtn({
    required this.label,
    required this.onTap,
    this.accented = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool accented;

  @override
  Widget build(BuildContext context) {
    return ExtActionChip(label: label, active: accented, onTap: onTap);
  }
}

class _TextInputField extends StatefulWidget {
  const _TextInputField({
    required this.controller,
    required this.hint,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final String hint;
  final bool autofocus;

  @override
  State<_TextInputField> createState() => _TextInputFieldState();
}

class _TextInputFieldState extends State<_TextInputField> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  void _onChanged() => setState(() {});

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ExtGlassPanel(
      height: 36,
      radius: 10,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      fallbackColor: P.ground,
      fallbackSide: BorderSide(color: P.dark ? wa(0.14) : ba(0.14)),
      alignment: Alignment.centerLeft,
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          if (widget.controller.text.isEmpty)
            IgnorePointer(
              child: tx(widget.hint, 12, w: w500, c: P.faint),
            ),
          EditableText(
            controller: widget.controller,
            focusNode: _focus,
            autofocus: widget.autofocus,
            style: ts(12, w: w500, c: P.ink),
            cursorColor: accent,
            backgroundCursorColor: P.raised,
          ),
        ],
      ),
    );
  }
}
