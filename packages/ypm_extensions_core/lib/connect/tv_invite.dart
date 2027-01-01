// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'tls_security.dart';

extension TVReceiver on PairedDeviceRecord {
  // Android TV also uses the tv- prefix but does not listen for invitations.
  bool get isAppleTVReceiver =>
      deviceId.startsWith('tv-') &&
      !deviceName.toLowerCase().contains('android tv');
}

// Only the existing TV pairing can authenticate this request. The token never
// travels in the datagram. The TV still verifies the pinned TLS certificate.
List<int> tvInvitePacket(PairedDeviceRecord tv, String source, int port) {
  final random = Random.secure();
  final payload = jsonEncode({
    'kind': 'sonara.tv.connect.v1',
    'tv': tv.deviceId,
    'source': source,
    'port': port,
    'time': DateTime.now().millisecondsSinceEpoch,
    'nonce': base64Encode(List.generate(16, (_) => random.nextInt(256))),
  });
  final mac = Hmac(sha256, utf8.encode(tv.token)).convert(utf8.encode(payload));
  return utf8.encode(jsonEncode([payload, base64Encode(mac.bytes)]));
}

Future<bool> inviteTV(
  PairedDeviceRecord tv,
  String source,
  int port, {
  required bool Function() live,
  required bool Function() connected,
}) async {
  if (!tv.deviceId.startsWith('tv-') || tv.token.length != 64 || port <= 0) {
    return false;
  }
  final targets = <InternetAddress>{
    if (Platform.isMacOS) InternetAddress.loopbackIPv4,
    for (final host in tv.hosts.take(8))
      if (InternetAddress.tryParse(host.replaceFirst(RegExp(r'^::ffff:'), ''))
          case final address?)
        if (address.type == InternetAddressType.IPv4 && !address.isMulticast)
          address,
  };
  if (targets.isEmpty) return false;
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  try {
    final packet = tvInvitePacket(tv, source, port);
    for (var i = 0; i < 32 && live(); i++) {
      if (connected()) return true;
      if (i % 8 == 0) {
        for (final target in targets) {
          try {
            socket.send(packet, target, 37423);
          } on SocketException {
            continue;
          }
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return live() && connected();
  } finally {
    socket.close();
  }
}
