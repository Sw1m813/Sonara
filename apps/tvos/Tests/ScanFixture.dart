// SPDX-License-Identifier: GPL-3.0-or-later
// A temporary, empty Connect server. Its invitation goes only to ScanSender.
import 'dart:async';
import 'dart:io';
import 'package:ypm_extensions_core/connect/connect.dart';

Future<void> main(List<String> args) async {
  final host = args.single;
  if (!(await listCandidateAddresses()).contains(host)) {
    throw StateError('Expected a local simulator address');
  }
  final identity = SelfSignedTlsIdentity.generate();
  final pairing = PairingManager();
  final connected = Completer<void>();
  final server = ConnectServer(
    identity: identity,
    pairingManager: pairing,
    mediaWhitelist: LocalMediaWhitelist(),
    deviceId: 'test-qr-phone',
    deviceName: 'Sonara iPhone Loopback',
    capabilities: {
      ConnectCapability.l3Stream,
      ConnectCapability.pluginRelay,
      ConnectCapability.artworkProxy,
    },
    diagnostics: DiagnosticLog(),
    onPeersChanged: (peers) {
      if (peers.isNotEmpty && !connected.isCompleted) connected.complete();
    },
  );
  try {
    final port = await server.start(port: 0, bindAddress: InternetAddress(host));
    stdout.writeln(PairingPayload(
      hosts: [host],
      port: port,
      fingerprintSha256: identity.fingerprintSha256,
      code: pairing.activeCode,
      deviceId: server.deviceId,
      deviceName: server.deviceName,
    ).toUriString());
    await connected.future.timeout(const Duration(seconds: 35));
    await Future<void>.delayed(const Duration(seconds: 4));
    if (pairing.devices.length != 1) throw StateError('Unexpected pair count');
  } finally {
    await server.stop();
  }
}
