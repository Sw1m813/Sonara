// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../extensions/connect_controller.dart';

final _desktop = RegExp(r'^desktop-[a-zA-Z0-9_-]{1,64}$');
final _fingerprint = RegExp(r'^[0-9a-f]{64}$');
final _controls = RegExp(r'[\p{Cc}\p{Cf}]', unicode: true);
final _localName = RegExp(
  r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+local$',
);

bool _privateHost(String host) {
  if (host.length > 253 || host.contains('%')) return false;
  if (_localName.hasMatch(host)) return true;
  final ip = InternetAddress.tryParse(host);
  if (ip == null) return false;
  final octets = ip.rawAddress;
  if (ip.type == InternetAddressType.IPv6) return (octets[0] & 0xfe) == 0xfc;
  if (octets.join('.') != host) return false;
  return octets[0] == 10 ||
      (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) ||
      (octets[0] == 192 && octets[1] == 168);
}

/// A null reply leaves the watch's last good configuration intact. An empty
/// array explicitly revokes it. Pairings outlive individual Connect sessions.
String? watchEndpoints(ConnectController connect) {
  if (!connect.initialized) return null;
  if (!connect.config.enabled) return '[]';
  final endpoints = <Map<String, Object>>[];
  for (final record in connect.pairedDevices) {
    final id = record.deviceId;
    final fingerprint = record.fingerprintSha256.toLowerCase();
    if (!_desktop.hasMatch(id) ||
        !_fingerprint.hasMatch(fingerprint) ||
        record.token.isEmpty ||
        record.port < 1 ||
        record.port > 65535) {
      continue;
    }
    final hosts = record.hosts
        .map((host) => host.trim().toLowerCase())
        .where(_privateHost)
        .toSet()
        .take(6)
        .toList();
    if (hosts.isEmpty) continue;
    final name = record.deviceName.replaceAll(_controls, ' ').trim();
    endpoints.add({
      'id': 'peer:$id',
      'name': name.isEmpty || name.contains(record.token)
          ? id
          : String.fromCharCodes(name.runes.take(64)),
      'hosts': hosts,
      'port': record.port,
      'fingerprint': fingerprint,
      'token': watchAccessToken(record.token, id),
    });
  }
  return jsonEncode(endpoints);
}
