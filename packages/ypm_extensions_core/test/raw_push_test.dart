// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:ypm_extensions_core/connect/connect.dart';
import 'package:ypm_extensions_core/connect/raw_push.dart';
import 'package:ypm_extensions_core/music/playback_models.dart'
    show AudioStream;

class _Socket implements WebSocket {
  final packets = <Object>[];
  final firstFrame = Completer<void>();
  @override
  int get readyState => WebSocket.open;
  @override
  void add(dynamic data) {
    packets.add(data as Object);
    if (data is Uint8List && !firstFrame.isCompleted) firstFrame.complete();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final mode in [
    'success',
    'cancel',
    'other peer',
    'unlisted',
    'unsupported',
  ]) {
    test('raw push $mode', () async {
      final socket = _Socket();
      final peer = ConnectedPeerSession(
        socket: socket,
        record: const PairedDeviceRecord(
          deviceId: 'tv',
          deviceName: 'TV',
          hosts: [],
          port: 1,
          fingerprintSha256: '',
          token: '',
          pairedAtMs: 0,
        ),
        negotiated: const NegotiatedSession(
          protocolVersion: 1,
          capabilities: {ConnectCapability.rawPush},
          peerDeviceId: 'tv',
          peerDeviceName: 'TV',
        ),
      );
      final dir = await Directory.systemTemp.createTemp('sonara-test-raw-');
      addTearDown(() => dir.delete(recursive: true));
      final bytes = Uint8List(262188)..setAll(0, 'ID3'.codeUnits);
      final file = await File('${dir.path}/test.mp3').writeAsBytes(bytes);
      final registry = LocalMediaWhitelist();
      var calls = 0;
      final key = registry.registerPlugin(
        peerId: mode == 'other peer' ? 'other' : 'tv',
        resolve: () async {
          calls++;
          return AudioStream(
            url: file.uri.toString(),
            type: mode == 'unsupported' ? 'hls' : 'mp3',
          );
        },
        decodeToWave: (a, b) async => fail('Phone must not decode'),
      );
      const id = '12345678-0000-0000-0000-000000000000';
      final push = RawPush();
      Future<void> post(String action, [int? offset]) => push.handle(
        peer,
        ConnectMessage(
          type: ConnectMessageType.rawAudio,
          id: id,
          payload: {'action': action, 'streamId': key, 'offset': offset},
        ),
        registry,
        (k) => mode != 'unlisted' && k == key,
      );
      final pending = post('start');
      if (['other peer', 'unlisted', 'unsupported'].contains(mode)) {
        await pending;
        if (mode == 'unsupported') {
          expect(
            ConnectMessage.tryDecode(socket.packets.single as String)?.payload,
            {'action': 'error', 'status': 415},
          );
        } else {
          expect(calls, 0);
          expect(socket.packets, isEmpty);
        }
        return;
      }
      await socket.firstFrame.future.timeout(const Duration(seconds: 3));
      await post('ack', 12);
      expect(socket.packets.length, 2);
      if (mode == 'cancel') {
        push.cancelPeer('tv');
        await pending;
        expect(socket.packets.length, 2);
        return;
      }
      await post('ack', 262144);
      for (int i = 0; i < 100 && socket.packets.length < 3; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      final frames = socket.packets.whereType<Uint8List>().toList();
      expect(frames.length, 2);
      expect(ByteData.sublistView(frames.last).getUint32(36), 262144);
      expect(frames.expand((f) => f.skip(40)), orderedEquals(bytes));
      await post('ack', bytes.length);
      await pending;
      expect(
        ConnectMessage.tryDecode(socket.packets.last as String)
            ?.payload['sha256'],
        sha256.convert(bytes).toString(),
      );
      expect(calls, 1);
    });
  }
}
