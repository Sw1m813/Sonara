// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:test/test.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

class _DiscoverySocket extends Stream<RawSocketEvent>
    implements RawDatagramSocket {
  final _events = StreamController<RawSocketEvent>();
  final _datagrams = Queue<Datagram>();
  final firstSend = Completer<void>();
  bool routeAvailable = false;
  int successfulSends = 0;
  bool closed = false;

  @override
  StreamSubscription<RawSocketEvent> listen(
    void Function(RawSocketEvent)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _events.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  int send(List<int> buffer, InternetAddress address, int port) {
    if (!routeAvailable) {
      // macOS may report send errors on the stream instead of throwing here.
      _events.addError(
        SocketException('No route to host', address: address, port: port),
        StackTrace.current,
      );
    } else {
      successfulSends++;
    }
    if (!firstSend.isCompleted) firstSend.complete();
    return routeAvailable ? buffer.length : 0;
  }

  void receivePeer(Datagram datagram) {
    _datagrams.add(datagram);
    _events.add(RawSocketEvent.read);
  }

  @override
  Datagram? receive() => _datagrams.isEmpty ? null : _datagrams.removeFirst();

  @override
  set broadcastEnabled(bool value) {}

  @override
  void joinMulticast(InternetAddress group, [NetworkInterface? interface]) {}

  @override
  void close() {
    closed = true;
    unawaited(_events.close());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final receivingPort in [
    ypmConnectDiscoveryPort,
    ConnectMdnsDiscovery.mdnsPort,
  ]) {
    test(
      'discovery recovers from async routing errors on $receivingPort',
      () async {
        final sockets = <int, _DiscoverySocket>{};
        final received = Completer<List<DiscoveredPeer>>();
        final discovery = ConnectMdnsDiscovery(
          localDeviceId: 'local',
          bindSocket: (port) async => sockets[port] = _DiscoverySocket(),
          onPeersChanged: (peers) {
            if (!received.isCompleted) received.complete(peers);
          },
        );
        addTearDown(discovery.stop);
        await discovery.start(
          deviceName: 'Local',
          hostProvider: () => '192.168.1.10',
          portProvider: () => 37421,
          fingerprintSha256: 'ab' * 32,
        );
        await Future.wait(
          sockets.values.map((socket) => socket.firstSend.future),
        );
        await pumpEventQueue();

        expect(
          sockets.keys,
          unorderedEquals([
            ypmConnectDiscoveryPort,
            ConnectMdnsDiscovery.mdnsPort,
          ]),
        );
        expect(discovery.isRunning, isTrue);
        expect(discovery.lastError, contains('No route to host'));
        expect(sockets.values.every((socket) => !socket.closed), isTrue);

        for (final socket in sockets.values) {
          socket.routeAvailable = true;
        }
        final socket = sockets[receivingPort]!;
        socket.receivePeer(
          Datagram(
            ConnectMdnsDiscovery.encodeBeaconPacket(
              deviceId: 'peer',
              deviceName: 'Peer',
              host: '192.168.1.20',
              port: 37421,
              fingerprintSha256: 'cd' * 32,
              probe: true,
            ),
            InternetAddress('192.168.1.20'),
            receivingPort,
          ),
        );
        final peers = await received.future;
        expect(peers.single.deviceId, 'peer');
        expect(
          socket.successfulSends,
          1,
          reason: 'Probe replies resume after recovery',
        );
        discovery.stop();
        expect(discovery.isRunning, isFalse);
        expect(sockets.values.every((socket) => socket.closed), isTrue);
      },
    );
  }
}
