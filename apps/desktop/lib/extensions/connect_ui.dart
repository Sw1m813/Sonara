// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../data.dart';
import '../state.dart';
import '../theme.dart';
import '../ui/dialog.dart';
import '../ui/tap.dart';
import '../ui/toggle.dart';
import 'connect_controller.dart';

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
    canvas.drawLine(Offset(6.5 * s, 18.5 * s), Offset(12.5 * s, 18.5 * s), stroke);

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

/// Opens the desktop Device Handoff & Remote Control modal dialog.
void showConnectModal(BuildContext context, AppState app) {
  final connect = app.connect;
  showDialogCard(
    context,
    title: 'Connect 设备接力与遥控',
    width: 520,
    body: (close) => _ConnectModalBody(connect: connect),
  );
}

class _ConnectModalBody extends StatefulWidget {
  const _ConnectModalBody({required this.connect});
  final ConnectController connect;

  @override
  State<_ConnectModalBody> createState() => _ConnectModalBodyState();
}

class _ConnectModalBodyState extends State<_ConnectModalBody> {
  final _uriCtrl = TextEditingController();

  @override
  void dispose() {
    _uriCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.connect;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final remote = c.remoteSnapshot;
        final posSec = c.interpolatedRemotePositionMs / 1000.0;
        final durSec = (remote?.durationMs ?? 0) / 1000.0;
        final frac = durSec > 0 ? (posSec / durSec).clamp(0.0, 1.0) : 0.0;
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        tx(
                          c.isServerRunning
                              ? '服务运行中 · 端口 ${c.listeningPort}'
                              : 'Connect 服务未开启',
                          14,
                          w: w700,
                          c: c.isServerRunning ? accent : P.muted,
                        ),
                        if (c.statusMessage.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          tx(c.statusMessage, 12, w: w500, c: P.muted, lines: 2),
                        ],
                      ],
                    ),
                  ),
                  Toggle(
                    value: c.config.enabled,
                    onChanged: (v) => c.setEnabled(v),
                  ),
                ],
              ),
              if (c.isRemoteL3Playback) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: squircle(
                    10,
                    color: const Color(0x28F6C453),
                    side: const BorderSide(color: Color(0x66F6C453)),
                  ),
                  child: tx(
                    '正在播放 L3 远端本地无损串流：源电脑休眠、合盖或退出将中断音频流。',
                    12,
                    w: w500,
                    c: P.ink,
                    lines: 2,
                  ),
                ),
              ],
              if (remote != null && remote.currentTrack != null) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: squircle(
                    14,
                    color: P.surface,
                    side: BorderSide(color: P.line),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      tx(
                        '远端正在播放 (${c.activeRemotePeer?.deviceName ?? '对端'})',
                        11,
                        w: w600,
                        c: accent,
                      ),
                      const SizedBox(height: 6),
                      tx(remote.currentTrack!.title, 15, w: w700, c: P.ink),
                      const SizedBox(height: 2),
                      tx(remote.currentTrack!.artist, 12, w: w500, c: P.muted),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: Container(
                          height: 4,
                          color: P.raised,
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: frac,
                            child: ColoredBox(color: accent, child: const SizedBox.expand()),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          tx(fmtTime(posSec), 11, w: w500, c: P.faint, tnum: true),
                          tx(fmtTime(durSec), 11, w: w500, c: P.faint, tnum: true),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          _SmallBtn(
                            label: '上一首',
                            onTap: () => c.sendRemoteCommand(ConnectCommandAction.prev),
                          ),
                          const SizedBox(width: 8),
                          _SmallBtn(
                            label: remote.playing ? '暂停' : '播放',
                            accented: true,
                            onTap: () => c.sendRemoteCommand(ConnectCommandAction.toggle),
                          ),
                          const SizedBox(width: 8),
                          _SmallBtn(
                            label: '下一首',
                            onTap: () => c.sendRemoteCommand(ConnectCommandAction.next),
                          ),
                          const Spacer(),
                          _SmallBtn(
                            label: '切到本机',
                            onTap: () => c.requestRemotePullHandoff(),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: _SmallBtn(
                      label: '将本机播放接力到已连接设备',
                      accented: true,
                      onTap: () => c.handoffToActivePeer(),
                    ),
                  ),
                  if (c.clientConnected) ...[
                    const SizedBox(width: 8),
                    _SmallBtn(
                      label: '断开',
                      onTap: () => c.disconnectClient(),
                    ),
                  ],
                ],
              ),
              if (c.discoveredPeers.isNotEmpty) ...[
                const SizedBox(height: 16),
                tx('局域网自动发现（mDNS）', 12, w: w600, c: P.muted),
                const SizedBox(height: 6),
                for (final p in c.discoveredPeers)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: squircle(10, color: P.surface),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                tx(p.deviceName, 13, w: w600, c: P.ink),
                                tx('${p.host}:${p.port}', 11, w: w500, c: P.faint),
                              ],
                            ),
                          ),
                          _SmallBtn(
                            label: '填入配对',
                            onTap: () {
                              _uriCtrl.text = PairingPayload(
                                hosts: [p.host],
                                port: p.port,
                                fingerprintSha256: p.fingerprintSha256,
                                code: '',
                                deviceId: p.deviceId,
                                deviceName: p.deviceName,
                              ).toUriString();
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
              if (c.pairedDevices.isNotEmpty) ...[
                const SizedBox(height: 16),
                tx('已配对设备', 12, w: w600, c: P.muted),
                const SizedBox(height: 6),
                for (final d in c.pairedDevices)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: squircle(10, color: P.surface),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                tx(d.deviceName, 13, w: w600, c: P.ink),
                                tx(
                                  '${d.hosts.join(", ")}:${d.port}',
                                  11,
                                  w: w500,
                                  c: P.faint,
                                ),
                              ],
                            ),
                          ),
                          _SmallBtn(
                            label: c.activeRemotePeer?.deviceId == d.deviceId
                                ? '已连接'
                                : '连接',
                            accented: c.activeRemotePeer?.deviceId == d.deviceId,
                            onTap: () => c.connectToPeer(d),
                          ),
                          const SizedBox(width: 6),
                          _SmallBtn(
                            label: '移除',
                            onTap: () => c.revokeDevice(d.deviceId),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
              const SizedBox(height: 14),
              tx('快速配对（粘贴 ypmconnect:// 配对串）', 12, w: w600, c: P.muted),
              const SizedBox(height: 6),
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
                    label: '配对',
                    accented: true,
                    onTap: () => c.pairWithUri(_uriCtrl.text),
                  ),
                ],
              ),
            ],
          ),
        );
      },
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
  String _feedback = '';

  @override
  void initState() {
    super.initState();
    _portCtrl.text = '$ypmConnectDefaultPort';
    _listenPortCtrl.text = '${widget.connect.config.port}';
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
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final pairUri = c.buildPairingUri();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            tx('跨端无缝接力（Connect）', 22, w: w700, c: P.ink),
            const SizedBox(height: 6),
            tx(
              '使用自签 TLS（wss:// + 证书指纹钉扎）进行局域网与跨网遥控接力，100% 兼容上游社区插件。',
              13,
              w: w500,
              c: P.muted,
              lines: 3,
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: squircle(14, color: P.surface, side: BorderSide(color: P.line)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            tx('启用 Connect 加密服务', 14, w: w700, c: P.ink),
                            const SizedBox(height: 2),
                            tx(
                              c.isServerRunning
                                  ? '监听端口 ${c.listeningPort} · 指纹 ${c.fingerprintShort}'
                                  : '默认关闭；开启后允许已配对设备控制本机并接力音频',
                              12,
                              w: w500,
                              c: P.muted,
                              lines: 2,
                            ),
                          ],
                        ),
                      ),
                      Toggle(
                        value: c.config.enabled,
                        onChanged: (v) => c.setEnabled(v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      tx('监听端口：', 12, w: w600, c: P.muted),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 96,
                        child: _TextInputField(
                          controller: _listenPortCtrl,
                          hint: '$ypmConnectDefaultPort',
                        ),
                      ),
                      const SizedBox(width: 8),
                      _SmallBtn(
                        label: '应用端口',
                        onTap: () {
                          final p = int.tryParse(_listenPortCtrl.text.trim());
                          if (p != null) c.setPort(p);
                        },
                      ),
                      const SizedBox(width: 8),
                      _SmallBtn(
                        label: '刷新网卡地址',
                        onTap: () => c.refreshAddresses(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (pairUri != null) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(18),
                decoration: squircle(14, color: P.surface, side: BorderSide(color: P.line)),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: squircle(12, color: white),
                      child: QrImageView(
                        data: pairUri,
                        size: 136,
                        backgroundColor: white,
                      ),
                    ),
                    const SizedBox(width: 18),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          tx('扫码配对 / 6 位配对码', 14, w: w700, c: P.ink),
                          const SizedBox(height: 6),
                          tx(
                            c.pairingCode.isEmpty ? '------' : c.pairingCode,
                            28,
                            w: w800,
                            c: accent,
                            tnum: true,
                          ),
                          const SizedBox(height: 6),
                          tx(
                            '候选地址：${c.candidateHosts.join(", ")}',
                            11,
                            w: w500,
                            c: P.faint,
                            lines: 3,
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              _SmallBtn(
                                label: '复制配对串',
                                accented: true,
                                onTap: () {
                                  Clipboard.setData(ClipboardData(text: pairUri));
                                  setState(() => _feedback = '已复制配对串');
                                },
                              ),
                              _SmallBtn(
                                label: '刷新配对码',
                                onTap: c.rotatePairingCode,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: squircle(14, color: P.surface, side: BorderSide(color: P.line)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  tx('手动配对远端设备', 14, w: w700, c: P.ink),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _TextInputField(
                          controller: _uriCtrl,
                          hint: '粘贴 ypmconnect://v1?... 配对串',
                        ),
                      ),
                      const SizedBox(width: 8),
                      _SmallBtn(
                        label: '粘贴配对',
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
                          hint: 'IP / IPv6 / Tailscale IP',
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _TextInputField(
                          controller: _portCtrl,
                          hint: '端口',
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _TextInputField(
                          controller: _codeCtrl,
                          hint: '6 位码',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _TextInputField(
                          controller: _fpCtrl,
                          hint: '目标证书 SHA-256 指纹（64 位十六进制）',
                        ),
                      ),
                      const SizedBox(width: 8),
                      _SmallBtn(
                        label: '发起配对',
                        onTap: () {
                          final port =
                              int.tryParse(_portCtrl.text.trim()) ??
                              ypmConnectDefaultPort;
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
                ],
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: squircle(14, color: P.surface, side: BorderSide(color: P.line)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: tx('网络自检与诊断面板', 14, w: w700, c: P.ink)),
                      _SmallBtn(
                        label: '回环健康自测',
                        onTap: () async {
                          final ok = await c.runLoopbackHealthCheck();
                          if (!mounted) return;
                          setState(
                            () => _feedback = ok ? '回环 /health 自测通过' : '自测失败，请检查服务是否开启',
                          );
                        },
                      ),
                      const SizedBox(width: 8),
                      _SmallBtn(
                        label: '复制日志',
                        onTap: () {
                          Clipboard.setData(
                            ClipboardData(text: c.diagnostics.asText()),
                          );
                          setState(() => _feedback = '已复制诊断日志');
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  tx(
                    'mDNS: ${c.mdnsStatus}  ·  已连入设备: ${c.serverPeers.length}  ·  RTT: ${c.lastRttMs}ms',
                    12,
                    w: w500,
                    c: P.muted,
                  ),
                  if (!c.firewallAllowed && c.firewallHint.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: squircle(10, color: const Color(0x28F6C453)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          tx(
                            '检测到 Windows 防火墙尚未添加入站放行规则，管理员终端可执行：',
                            12,
                            w: w600,
                            c: P.ink,
                          ),
                          const SizedBox(height: 4),
                          tx(c.firewallHint, 11, w: w500, c: P.muted, lines: 2),
                        ],
                      ),
                    ),
                  ],
                  if (_feedback.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    tx(_feedback, 12, w: w600, c: accent),
                  ],
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(minHeight: 80, maxHeight: 160),
                    padding: const EdgeInsets.all(10),
                    decoration: squircle(10, color: P.ground, side: BorderSide(color: P.line)),
                    child: SingleChildScrollView(
                      child: tx(
                        c.diagnostics.entries.isEmpty
                            ? '暂无信令日志'
                            : c.diagnostics.asText(),
                        11,
                        w: w500,
                        c: P.faint,
                        lines: null,
                      ),
                    ),
                  ),
                ],
              ),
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
    return Tap(
      onTap: onTap,
      builder: (_, h, p) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: squircle(
          10,
          color: accented
              ? accent.withValues(alpha: p ? 0.78 : (h ? 0.9 : 1.0))
              : (p ? P.hover : P.raised),
        ),
        child: tx(
          label,
          12,
          w: w600,
          c: accented ? (P.dark ? darkInk : white) : P.ink,
          align: TextAlign.center,
        ),
      ),
    );
  }
}

class _TextInputField extends StatefulWidget {
  const _TextInputField({required this.controller, required this.hint});

  final TextEditingController controller;
  final String hint;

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
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: squircle(
        10,
        color: P.ground,
        side: BorderSide(color: P.dark ? wa(0.14) : ba(0.14)),
      ),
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
            style: ts(12, w: w500, c: P.ink),
            cursorColor: accent,
            backgroundCursorColor: P.raised,
          ),
        ],
      ),
    );
  }
}
