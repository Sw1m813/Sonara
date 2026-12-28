// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

/// Scope watch access to one desktop and the lifetime of a single pairing.
/// The watch never receives the credential used for full Connect sessions.
String watchAccessToken(String pairingToken, String desktopId) => Hmac(
  sha256,
  utf8.encode(pairingToken),
).convert(utf8.encode('sonara-watch-v1:$desktopId')).toString();

/// Persisted self-signed TLS identity used for pinned `wss://` / `https://`.
class SelfSignedTlsIdentity {
  const SelfSignedTlsIdentity({
    required this.certDer,
    required this.certPem,
    required this.privateKeyPem,
    required this.fingerprintSha256,
  });

  final Uint8List certDer;
  final String certPem;
  final String privateKeyPem;
  final String fingerprintSha256;

  /// Human-readable colon-separated short fingerprint for display in pairing UI.
  String get shortFingerprint {
    final upper = fingerprintSha256.toUpperCase();
    final prefix = upper.length >= 16 ? upper.substring(0, 16) : upper;
    final buf = StringBuffer();
    for (var i = 0; i < prefix.length; i += 4) {
      if (i > 0) buf.write(':');
      final end = (i + 4 <= prefix.length) ? i + 4 : prefix.length;
      buf.write(prefix.substring(i, end));
    }
    return buf.toString();
  }

  /// Generates a fresh RSA-2048 self-signed X.509 v3 certificate.
  static SelfSignedTlsIdentity generate({
    String commonName = 'MusicPlayerNext-Connect',
    Duration validity = const Duration(days: 3650),
  }) {
    final secureRandom = _fortunaRandom();
    final keyGen = RSAKeyGenerator()
      ..init(
        ParametersWithRandom(
          RSAKeyGeneratorParameters(BigInt.from(65537), 2048, 64),
          secureRandom,
        ),
      );
    final pair = keyGen.generateKeyPair();
    final pub = pair.publicKey;
    final priv = pair.privateKey;

    final now = DateTime.now().toUtc().subtract(const Duration(minutes: 5));
    final notAfter = now.add(validity);
    final serialBytes = Uint8List.fromList(
      List<int>.generate(16, (_) => secureRandom.nextUint8()),
    );
    serialBytes[0] &= 0x7F;
    if (serialBytes[0] == 0) serialBytes[0] = 1;

    final tbsCert = _buildTbsCertificate(
      serial: serialBytes,
      commonName: commonName,
      notBefore: now,
      notAfter: notAfter,
      publicKey: pub,
    );

    final signer = RSASigner(SHA256Digest(), '0609608648016503040201')
      ..init(true, PrivateKeyParameter<RSAPrivateKey>(priv));
    final sig = signer.generateSignature(tbsCert).bytes;

    final sha256WithRsaAlgId = _derSeq([
      _derOid([1, 2, 840, 113549, 1, 1, 11]),
      _derNull(),
    ]);
    final certDer = _derSeq([tbsCert, sha256WithRsaAlgId, _derBitString(sig)]);

    final pkcs1PrivDer = _buildPkcs1PrivateKeyDer(priv);
    final certPem = _encodePem('CERTIFICATE', certDer);
    final privPem = _encodePem('RSA PRIVATE KEY', pkcs1PrivDer);
    final fp = sha256.convert(certDer).toString().toLowerCase();

    return SelfSignedTlsIdentity(
      certDer: certDer,
      certPem: certPem,
      privateKeyPem: privPem,
      fingerprintSha256: fp,
    );
  }

  /// Loads identity from disk or generates & persists a new one under [dir].
  static Future<SelfSignedTlsIdentity> loadOrCreate(Directory dir) async {
    await dir.create(recursive: true);
    final certFile = File(
      '${dir.path}${Platform.pathSeparator}connect_cert.pem',
    );
    final keyFile = File('${dir.path}${Platform.pathSeparator}connect_key.pem');
    if (await certFile.exists() && await keyFile.exists()) {
      try {
        final certPem = await certFile.readAsString();
        final keyPem = await keyFile.readAsString();
        final certDer = _decodePem(certPem, 'CERTIFICATE');
        if (certDer != null && keyPem.contains('PRIVATE KEY')) {
          final fp = sha256.convert(certDer).toString().toLowerCase();
          return SelfSignedTlsIdentity(
            certDer: certDer,
            certPem: certPem,
            privateKeyPem: keyPem,
            fingerprintSha256: fp,
          );
        }
      } catch (_) {
        // Regenerate corrupted identity cleanly.
      }
    }
    final generated = generate();
    await certFile.writeAsString(generated.certPem);
    await keyFile.writeAsString(generated.privateKeyPem);
    return generated;
  }

  /// Builds a server-side `SecurityContext` holding this certificate and key.
  SecurityContext toSecurityContext() {
    final ctx = SecurityContext(withTrustedRoots: false);
    ctx.useCertificateChainBytes(utf8.encode(certPem));
    ctx.usePrivateKeyBytes(utf8.encode(privateKeyPem));
    return ctx;
  }

  static bool verifyDerFingerprint(Uint8List certDer, String expectedHex) {
    final expected = expectedHex.trim().toLowerCase();
    if (expected.length != 64) return false;
    final actual = sha256.convert(certDer).toString().toLowerCase();
    return constantTimeEquals(actual, expected);
  }

  static bool constantTimeEquals(String a, String b) {
    final ba = utf8.encode(a);
    final bb = utf8.encode(b);
    if (ba.length != bb.length) return false;
    var diff = 0;
    for (var i = 0; i < ba.length; i++) {
      diff |= ba[i] ^ bb[i];
    }
    return diff == 0;
  }

  static FortunaRandom _fortunaRandom() {
    final rng = Random.secure();
    final seed = Uint8List.fromList(
      List<int>.generate(32, (_) => rng.nextInt(256)),
    );
    return FortunaRandom()..seed(KeyParameter(seed));
  }

  static Uint8List _buildTbsCertificate({
    required Uint8List serial,
    required String commonName,
    required DateTime notBefore,
    required DateTime notAfter,
    required RSAPublicKey publicKey,
  }) {
    final version = _derTag(0xA0, _derIntBytes(Uint8List.fromList([2]))); // v3
    final serialDer = _derIntBytes(serial);
    final sigAlg = _derSeq([
      _derOid([1, 2, 840, 113549, 1, 1, 11]),
      _derNull(),
    ]);
    final name = _derSeq([
      _derSet([
        _derSeq([
          _derOid([2, 5, 4, 3]), // CN
          _derUtf8String(commonName),
        ]),
      ]),
    ]);
    final validity = _derSeq([_derUtcTime(notBefore), _derUtcTime(notAfter)]);
    final rsaPubSeq = _derSeq([
      _derBigInt(publicKey.modulus!),
      _derBigInt(publicKey.exponent!),
    ]);
    final spki = _derSeq([
      _derSeq([
        _derOid([1, 2, 840, 113549, 1, 1, 1]), // rsaEncryption
        _derNull(),
      ]),
      _derBitString(rsaPubSeq),
    ]);
    return _derSeq([version, serialDer, sigAlg, name, validity, name, spki]);
  }

  static Uint8List _buildPkcs1PrivateKeyDer(RSAPrivateKey priv) {
    final n = priv.modulus!;
    final e = priv.publicExponent!;
    final d = priv.privateExponent!;
    final p = priv.p!;
    final q = priv.q!;
    final dp = d % (p - BigInt.one);
    final dq = d % (q - BigInt.one);
    final qInv = q.modInverse(p);
    return _derSeq([
      _derBigInt(BigInt.zero),
      _derBigInt(n),
      _derBigInt(e),
      _derBigInt(d),
      _derBigInt(p),
      _derBigInt(q),
      _derBigInt(dp),
      _derBigInt(dq),
      _derBigInt(qInv),
    ]);
  }

  static String _encodePem(String label, Uint8List der) {
    final b64 = base64.encode(der);
    final buf = StringBuffer('-----BEGIN $label-----\n');
    for (var i = 0; i < b64.length; i += 64) {
      final end = (i + 64 <= b64.length) ? i + 64 : b64.length;
      buf.writeln(b64.substring(i, end));
    }
    buf.writeln('-----END $label-----');
    return buf.toString();
  }

  static Uint8List? _decodePem(String pem, String label) {
    final begin = '-----BEGIN $label-----';
    final end = '-----END $label-----';
    final startIdx = pem.indexOf(begin);
    final endIdx = pem.indexOf(end);
    if (startIdx < 0 || endIdx < 0 || endIdx <= startIdx) return null;
    final body = pem
        .substring(startIdx + begin.length, endIdx)
        .replaceAll(RegExp(r'\s+'), '');
    return Uint8List.fromList(base64.decode(body));
  }

  static Uint8List _derLength(int len) {
    if (len < 0x80) return Uint8List.fromList([len]);
    final bytes = <int>[];
    var v = len;
    while (v > 0) {
      bytes.insert(0, v & 0xFF);
      v >>= 8;
    }
    return Uint8List.fromList([0x80 | bytes.length, ...bytes]);
  }

  static Uint8List _derTag(int tag, Uint8List content) {
    final lenBytes = _derLength(content.length);
    final out = BytesBuilder(copy: false)
      ..addByte(tag)
      ..add(lenBytes)
      ..add(content);
    return out.takeBytes();
  }

  static Uint8List _derSeq(List<Uint8List> items) {
    final b = BytesBuilder(copy: false);
    for (final item in items) {
      b.add(item);
    }
    return _derTag(0x30, b.takeBytes());
  }

  static Uint8List _derSet(List<Uint8List> items) {
    final b = BytesBuilder(copy: false);
    for (final item in items) {
      b.add(item);
    }
    return _derTag(0x31, b.takeBytes());
  }

  static Uint8List _derNull() => Uint8List.fromList([0x05, 0x00]);

  static Uint8List _derBitString(Uint8List bytes) {
    final b = BytesBuilder(copy: false)
      ..addByte(0x00)
      ..add(bytes);
    return _derTag(0x03, b.takeBytes());
  }

  static Uint8List _derUtf8String(String s) =>
      _derTag(0x0C, Uint8List.fromList(utf8.encode(s)));

  static Uint8List _derUtcTime(DateTime utc) {
    String two(int v) => v.toString().padLeft(2, '0');
    final yy = two(utc.year % 100);
    final s =
        '$yy${two(utc.month)}${two(utc.day)}${two(utc.hour)}${two(utc.minute)}${two(utc.second)}Z';
    return _derTag(0x17, Uint8List.fromList(ascii.encode(s)));
  }

  static Uint8List _derOid(List<int> arcs) {
    final out = BytesBuilder(copy: false)..addByte(arcs[0] * 40 + arcs[1]);
    for (var i = 2; i < arcs.length; i++) {
      var v = arcs[i];
      if (v < 0x80) {
        out.addByte(v);
      } else {
        final stack = <int>[v & 0x7F];
        v >>= 7;
        while (v > 0) {
          stack.insert(0, (v & 0x7F) | 0x80);
          v >>= 7;
        }
        out.add(stack);
      }
    }
    return _derTag(0x06, out.takeBytes());
  }

  static Uint8List _derIntBytes(Uint8List raw) {
    var start = 0;
    while (start < raw.length - 1 && raw[start] == 0) {
      start++;
    }
    final slice = raw.sublist(start);
    if ((slice[0] & 0x80) != 0) {
      return _derTag(0x02, Uint8List.fromList([0x00, ...slice]));
    }
    return _derTag(0x02, slice);
  }

  static Uint8List _derBigInt(BigInt value) {
    if (value == BigInt.zero) return _derIntBytes(Uint8List.fromList([0]));
    final hex = value.toRadixString(16);
    final padded = hex.length.isOdd ? '0$hex' : hex;
    final bytes = Uint8List(padded.length ~/ 2);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = int.parse(padded.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return _derIntBytes(bytes);
  }
}

/// Persisted trusted peer record created after successful pairing.
class PairedDeviceRecord {
  const PairedDeviceRecord({
    required this.deviceId,
    required this.deviceName,
    required this.hosts,
    required this.port,
    required this.fingerprintSha256,
    required this.token,
    required this.pairedAtMs,
  });

  final String deviceId;
  final String deviceName;
  final List<String> hosts;
  final int port;
  final String fingerprintSha256;
  final String token;
  final int pairedAtMs;

  Map<String, Object?> toJson() => {
    'deviceId': deviceId,
    'deviceName': deviceName,
    'hosts': hosts,
    'port': port,
    'fingerprintSha256': fingerprintSha256,
    'token': token,
    'pairedAtMs': pairedAtMs,
  };

  factory PairedDeviceRecord.fromJson(Map<String, Object?> json) =>
      PairedDeviceRecord(
        deviceId: (json['deviceId'] as String?) ?? '',
        deviceName: (json['deviceName'] as String?) ?? 'Music Player',
        hosts: ((json['hosts'] as List?) ?? const [])
            .whereType<String>()
            .toList(),
        port: (json['port'] as num?)?.toInt() ?? 37421,
        fingerprintSha256: (json['fingerprintSha256'] as String?) ?? '',
        token: (json['token'] as String?) ?? '',
        pairedAtMs: (json['pairedAtMs'] as num?)?.toInt() ?? 0,
      );
}

/// Manages short-lived 6-digit pairing codes with rate limiting and peer tokens.
class PairingManager {
  PairingManager({
    List<PairedDeviceRecord> initialDevices = const [],
    Random? random,
    this.maxAttempts = 6,
    this.codeTtl = const Duration(minutes: 5),
  }) : _rng = random ?? Random.secure() {
    for (final d in initialDevices) {
      if (d.deviceId.isNotEmpty && d.token.isNotEmpty) {
        _devices[d.deviceId] = d;
      }
    }
  }

  final Random _rng;
  final int maxAttempts;
  final Duration codeTtl;
  final Map<String, PairedDeviceRecord> _devices = {};

  String _activeCode = '';
  int _codeExpiresAtMs = 0;
  int _attemptsUsed = 0;

  List<PairedDeviceRecord> get devices =>
      _devices.values.toList(growable: false);
  String get activeCode => _activeCode;
  int get activeCodeExpiresAtMs => _codeExpiresAtMs;
  bool get hasValidCode =>
      _activeCode.isNotEmpty &&
      _attemptsUsed < maxAttempts &&
      DateTime.now().millisecondsSinceEpoch <= _codeExpiresAtMs;

  /// Generates or rotates a fresh 6-digit pairing code.
  String rotateCode({int? nowMs}) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    _activeCode = _rng.nextInt(1000000).toString().padLeft(6, '0');
    _codeExpiresAtMs = now + codeTtl.inMilliseconds;
    _attemptsUsed = 0;
    return _activeCode;
  }

  /// Validates a pairing code and issues a random 32-byte hex Bearer token.
  /// Returns `null` if expired, locked out, or mismatched.
  PairedDeviceRecord? completePairing({
    required String submittedCode,
    required String peerDeviceId,
    required String peerDeviceName,
    required List<String> peerHosts,
    required int peerPort,
    required String peerFingerprintSha256,
    int? nowMs,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    if (_activeCode.isEmpty || now > _codeExpiresAtMs) return null;
    if (_attemptsUsed >= maxAttempts) return null;
    _attemptsUsed++;
    if (!SelfSignedTlsIdentity.constantTimeEquals(
      submittedCode.trim(),
      _activeCode,
    )) {
      return null;
    }
    final token = _randomHex(32);
    final record = PairedDeviceRecord(
      deviceId: peerDeviceId,
      deviceName: peerDeviceName.isEmpty ? 'Music Player' : peerDeviceName,
      hosts: peerHosts,
      port: peerPort,
      fingerprintSha256: peerFingerprintSha256.toLowerCase(),
      token: token,
      pairedAtMs: now,
    );
    _devices[peerDeviceId] = record;
    rotateCode(nowMs: now);
    return record;
  }

  /// Registers a peer record directly (e.g., outbound client pairing result).
  void upsertDevice(PairedDeviceRecord record) {
    _devices[record.deviceId] = record;
  }

  void revokeDevice(String deviceId) {
    _devices.remove(deviceId);
  }

  /// Verifies an incoming `Authorization: Bearer <token>` header value.
  PairedDeviceRecord? verifyBearerHeader(String? authHeader) {
    if (authHeader == null) return null;
    final trimmed = authHeader.trim();
    if (!trimmed.toLowerCase().startsWith('bearer ')) return null;
    final token = trimmed.substring(7).trim();
    if (token.isEmpty) return null;
    for (final d in _devices.values) {
      if (SelfSignedTlsIdentity.constantTimeEquals(token, d.token)) {
        return d;
      }
    }
    return null;
  }

  String _randomHex(int byteCount) {
    final bytes = List<int>.generate(byteCount, (_) => _rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}
