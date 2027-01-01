// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// Parsed destination displayed on Sonara TV's QR pairing screen (`ypmconnect://tv1?...`).
/// Exact Dart port of `TVPairing.swift` using AES-256-GCM with AAD `"SonaraTV/1"`.
class TvPairingTarget {
  const TvPairingTarget({
    required this.host,
    required this.port,
    required this.key,
  });

  final String host;
  final int port;
  final Uint8List key;

  static final Uint8List aad = Uint8List.fromList(utf8.encode('SonaraTV/1'));

  static TvPairingTarget? tryParse(String raw) {
    const prefix = 'ypmconnect://tv1?';
    if (utf8.encode(raw).length > 160 || !raw.startsWith(prefix)) return null;
    final fields = raw.substring(prefix.length).split('&');
    if (fields.length != 3) return null;
    final values = <String, String>{};
    for (final field in fields) {
      final pair = field.split('=');
      if (pair.length != 2 || values.containsKey(pair[0])) return null;
      values[pair[0]] = pair[1];
    }
    final host = values['host'];
    final portText = values['port'];
    final hexKey = values['key'];
    if (host == null || !_isPrivateIpv4(host)) return null;
    if (portText == null) return null;
    final port = int.tryParse(portText);
    if (port == null || port < 1024 || port > 65535 || '$port' != portText) {
      return null;
    }
    if (hexKey == null || hexKey.length != 64) return null;
    final keyBytes = Uint8List(32);
    for (var i = 0; i < 32; i++) {
      final hi = _hexNibble(hexKey.codeUnitAt(i * 2));
      final lo = _hexNibble(hexKey.codeUnitAt(i * 2 + 1));
      if (hi < 0 || lo < 0) return null;
      keyBytes[i] = (hi << 4) | lo;
    }
    return TvPairingTarget(host: host, port: port, key: keyBytes);
  }

  /// Encrypts [pairingUri] using AES-256-GCM and sends `[2-byte BE length][nonce(12)|ct|tag(16)]`.
  Future<void> sendInvitation(
    String pairingUri, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final plainBytes = Uint8List.fromList(utf8.encode(pairingUri));
    if (plainBytes.isEmpty || plainBytes.length > 4096) {
      throw const FormatException('Invalid pairing URI length');
    }
    final rng = Random.secure();
    final nonce = Uint8List.fromList(
      List<int>.generate(12, (_) => rng.nextInt(256)),
    );
    final cipher = GCMBlockCipher(AESEngine())
      ..init(true, AEADParameters(KeyParameter(key), 128, nonce, aad));
    final encrypted = cipher.process(plainBytes);
    final payloadLen = nonce.length + encrypted.length;
    final frame = Uint8List(2 + payloadLen);
    frame[0] = (payloadLen >> 8) & 0xFF;
    frame[1] = payloadLen & 0xFF;
    frame.setRange(2, 2 + nonce.length, nonce);
    frame.setRange(2 + nonce.length, 2 + payloadLen, encrypted);

    Socket? socket;
    try {
      socket = await Socket.connect(host, port, timeout: timeout);
      socket.add(frame);
      await socket.flush();
      final ack = await _readOneByte(socket, timeout);
      if (ack != 1) {
        throw const SocketException('TV rejected pairing invitation');
      }
    } finally {
      await socket?.close().catchError((_) {});
      socket?.destroy();
    }
  }

  static Future<int> _readOneByte(Socket socket, Duration timeout) {
    final completer = Completer<int>();
    late StreamSubscription<Uint8List> sub;
    sub = socket.listen(
      (chunk) {
        if (chunk.isNotEmpty && !completer.isCompleted) {
          completer.complete(chunk[0]);
          unawaited(sub.cancel());
        }
      },
      onError: (Object e, StackTrace st) {
        if (!completer.isCompleted) completer.completeError(e, st);
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.completeError(const SocketException('TV closed socket'));
        }
      },
      cancelOnError: true,
    );
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        unawaited(sub.cancel());
        throw TimeoutException('Timed out waiting for TV acknowledgment');
      },
    );
  }

  static bool _isPrivateIpv4(String host) {
    final parts = host.split('.');
    if (parts.length != 4) return false;
    final octets = <int>[];
    for (final p in parts) {
      final v = int.tryParse(p);
      if (v == null || v < 0 || v > 255 || '$v' != p) return false;
      octets.add(v);
    }
    final a = octets[0];
    final b = octets[1];
    return a == 10 ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168);
  }

  static int _hexNibble(int code) {
    if (code >= 48 && code <= 57) return code - 48; // 0-9
    if (code >= 97 && code <= 102) return code - 87; // a-f
    return -1;
  }
}
