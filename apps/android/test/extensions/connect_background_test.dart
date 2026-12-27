// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/connect_controller.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../helpers/fakes.dart';

class _Identity extends Fake implements SelfSignedTlsIdentity {
  @override
  String get fingerprintSha256 => 'test';
}

class _Server extends Fake implements ConnectServer {
  @override
  final identity = _Identity();
  @override
  bool isRunning = false;
  var stopped = Completer<void>();

  @override
  Future<int> start({
    int port = ypmConnectDefaultPort,
    InternetAddress? bindAddress,
    bool fallbackToEphemeral = true,
  }) async {
    if (stopped.isCompleted) stopped = Completer<void>();
    isRunning = true;
    return port;
  }

  @override
  Future<void> stop() async {
    isRunning = false;
    if (!stopped.isCompleted) stopped.complete();
  }
}

class _Socket extends Fake implements RawDatagramSocket {
  bool closed = false;

  @override
  void joinMulticast(InternetAddress group, [NetworkInterface? interface]) {}
  @override
  StreamSubscription<RawSocketEvent> listen(
    void Function(RawSocketEvent)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => const Stream<RawSocketEvent>.empty().listen(onData);
  @override
  int send(List<int> buffer, InternetAddress address, int port) =>
      buffer.length;
  @override
  void close() => closed = true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/sonara/connect/background');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late ConnectController connect;
  late _Server server;
  late ConnectMdnsDiscovery discovery;
  late Future<_Socket> Function() bind;
  late Future<bool> Function() acquire;
  late List<String> calls;
  late bool disposed;

  void dispose() {
    if (disposed) return;
    disposed = true;
    connect.dispose();
  }

  setUp(() {
    disposed = false;
    calls = [];
    acquire = () async => true;
    bind = () async => _Socket();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setRemoteVolumeMode') return null;
      calls.add(call.method);
      if (call.method == 'acquireMulticastLock') return acquire();
      return null;
    });
    useFakeEngine(FakePlaybackEngine());
    connect = ConnectController(createTestApp());
    server = _Server();
    discovery = ConnectMdnsDiscovery(
      localDeviceId: 'test',
      bindSocket: (port) async {
        if (port != ConnectMdnsDiscovery.mdnsPort) {
          throw const SocketException('busy');
        }
        return bind();
      },
    );
    // Simulate backgrounding during async config/TLS loading.
    connect.setAppBackgrounded(true);
    connect.attachAndroidVolumeChannel(channel);
    connect.debugAttachService(server, discovery);
    addTearDown(() async {
      dispose();
      await server.stopped.future;
      messenger.setMockMethodCallHandler(channel, null);
    });
  });

  test(
    'background before init keeps the listener but pauses periodic probes',
    () async {
      await connect.startService();
      expect(discovery.isRunning, isTrue);
      expect(discovery.isLowPower, isTrue);
      expect(discovery.isPaused, isTrue);
      expect(calls, ['acquireMulticastLock', 'ensureForeground']);
      connect.setAppBackgrounded(false);
      expect(discovery.isPaused, isFalse);
      expect(discovery.isLowPower, isFalse);
      connect.debugSetClientConnection(true, null);
      connect.setAppBackgrounded(true);
      expect(discovery.isLowPower, isTrue);
      expect(discovery.isPaused, isFalse);
      dispose();
      await server.stopped.future;
      expect(discovery.isRunning, isFalse);
      expect(calls.last, 'releaseMulticastLock');
    },
  );

  test(
    'failed UDP bind releases the lock, then retry takes just one',
    () async {
      bind = () async => throw const SocketException('busy');
      await connect.startService();
      expect(discovery.isRunning, isFalse);
      expect(server.isRunning, isTrue);
      expect(calls, [
        'acquireMulticastLock',
        'ensureForeground',
        'releaseMulticastLock',
      ]);
      calls.clear();
      bind = () async => _Socket();
      await connect.startService();
      await connect.startService();
      expect(discovery.isRunning, isTrue);
      await connect.stopService();
      expect(calls.where((method) => method.endsWith('MulticastLock')), [
        'acquireMulticastLock',
        'releaseMulticastLock',
      ]);
    },
  );

  test(
    'a denied lock does not block foreground service or UDP listening',
    () async {
      acquire = () async => throw PlatformException(code: 'unavailable');
      await connect.startService();
      expect(discovery.isRunning, isTrue);
      expect(calls, ['acquireMulticastLock', 'ensureForeground']);
    },
  );

  test('stop and restart wait for an outstanding lock request', () async {
    final pending = Completer<bool>();
    final entered = Completer<void>();
    acquire = () {
      entered.complete();
      return pending.future;
    };
    final first = connect.startService();
    await entered.future;
    final stop = connect.stopService();
    final restart = connect.startService();
    acquire = () async => true;
    pending.complete(true);
    await Future.wait([first, stop, restart]);
    expect(calls, [
      'acquireMulticastLock',
      'releaseMulticastLock',
      'acquireMulticastLock',
      'ensureForeground',
    ]);
    expect(server.isRunning, isTrue);
    expect(discovery.isRunning, isTrue);
    expect(discovery.isPaused, isTrue);
  });

  test(
    'dispose during an asynchronous UDP bind closes the late socket',
    () async {
      final pending = Completer<_Socket>();
      final entered = Completer<void>();
      bind = () {
        entered.complete();
        return pending.future;
      };
      final start = connect.startService();
      await entered.future;
      dispose();
      final socket = _Socket();
      pending.complete(socket);
      await start;
      await server.stopped.future;
      expect(socket.closed, isTrue);
      expect(discovery.isRunning, isFalse);
      expect(calls, [
        'acquireMulticastLock',
        'ensureForeground',
        'releaseMulticastLock',
      ]);
    },
  );
}
