// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';
import 'package:sonara/extensions/tv_pairing.dart';

void main() {
  test('TvPairingTarget validates private IPv4, port, and lowercase 64-hex key', () {
    final keyHex = List.filled(64, 'a').join();
    final valid = TvPairingTarget.tryParse(
      'ypmconnect://tv1?host=192.168.1.42&port=41234&key=$keyHex',
    );
    expect(valid, isNotNull);
    expect(valid!.host, '192.168.1.42');
    expect(valid.port, 41234);
    expect(valid.key.length, 32);

    // Reject public IP, loopback, uppercase hex, bad port
    expect(
      TvPairingTarget.tryParse(
        'ypmconnect://tv1?host=8.8.8.8&port=41234&key=$keyHex',
      ),
      isNull,
    );
    expect(
      TvPairingTarget.tryParse(
        'ypmconnect://tv1?host=127.0.0.1&port=41234&key=$keyHex',
      ),
      isNull,
    );
    expect(
      TvPairingTarget.tryParse(
        'ypmconnect://tv1?host=192.168.1.42&port=80&key=$keyHex',
      ),
      isNull,
    );
    expect(
      TvPairingTarget.tryParse(
        'ypmconnect://tv1?host=192.168.1.42&port=41234&key=${keyHex.toUpperCase()}',
      ),
      isNull,
    );
  });

  test('sendInvitation encrypts with AES-256-GCM (SonaraTV/1) and 2-byte BE length', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);

    final keyBytes = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
    final target = TvPairingTarget(
      host: '127.0.0.1',
      port: server.port,
      key: keyBytes,
    );
    final invitation =
        'ypmconnect://v1?hosts=192.168.1.10&port=37421&fp=${'b' * 64}&code=123456&id=android-1&name=Phone';

    final receivedFuture = server.first.then((client) async {
      final chunks = <int>[];
      await for (final data in client) {
        chunks.addAll(data);
        if (chunks.length >= 2) {
          final expectedLen = (chunks[0] << 8) | chunks[1];
          if (chunks.length >= 2 + expectedLen) {
            client.add([1]);
            await client.flush();
            await client.close();
            return Uint8List.fromList(chunks.sublist(2, 2 + expectedLen));
          }
        }
      }
      throw StateError('Client closed before sending full frame');
    });

    await target.sendInvitation(invitation);
    final packet = await receivedFuture;
    final nonce = packet.sublist(0, 12);
    final ctAndTag = packet.sublist(12);

    final decryptor = GCMBlockCipher(AESEngine())
      ..init(
        false,
        AEADParameters(
          KeyParameter(keyBytes),
          128,
          nonce,
          Uint8List.fromList(utf8.encode('SonaraTV/1')),
        ),
      );
    final plaintext = decryptor.process(ctAndTag);
    expect(utf8.decode(plaintext), invitation);
  });
}
