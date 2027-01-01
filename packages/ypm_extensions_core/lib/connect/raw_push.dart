// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'local_media_registry.dart';
import 'plugin_media.dart';
import 'protocol.dart';
import 'server.dart';

/// One credit per durable write bounds the socket backlog, even on a slow TV.
class RawPush {
  final _jobs = <(ConnectedPeerSession, String), _PushJob>{};

  void cancelPeer(String id) {
    for (final job in _jobs.values.where((j) => j.peer.record.deviceId == id)) {
      job.cancel();
    }
  }

  Future<void> handle(
    ConnectedPeerSession peer,
    ConnectMessage msg,
    LocalMediaWhitelist media,
    bool Function(String) allowed,
  ) async {
    final key = (peer, msg.id);
    final current = _jobs[key];
    final action = msg.payload['action'];
    if (action == 'ack') {
      current?.accept(msg.payload['offset']);
      return;
    }
    if (action == 'cancel') {
      current?.cancel();
      return;
    }
    final stream = msg.payload['streamId'];
    if (action != 'start' ||
        current != null ||
        stream is! String ||
        msg.id.length != 36 ||
        !RegExp(r'^[a-fA-F0-9-]+$').hasMatch(msg.id) ||
        !allowed(stream))
      return;
    final job = _PushJob(peer, msg.id, () => allowed(stream));
    if (_jobs.values.where((j) => identical(j.peer, peer)).length >= 2) {
      job.reply('error', {'status': 429});
      return;
    }
    _jobs[key] = job;
    final timer = Timer(const Duration(minutes: 2), job.cancel);
    try {
      final plugin = media.lookupPlugin(stream);
      if (plugin != null) {
        if (plugin.peerId != peer.record.deviceId) return;
        await plugin.pushOriginal(authorized: job.live, send: job.send);
      } else {
        final local = media.lookup(stream);
        if (local == null) throw const RawFailure(404);
        final file = await File(local.filePath).open();
        try {
          await job.send(file, await checkedAudioType(file), job.check);
        } finally {
          await file.close();
        }
      }
    } catch (error) {
      final status = switch (error) {
        RawFailure e => e.status,
        FormatException _ => 415,
        RangeError _ => 413,
        TimeoutException _ => 504,
        _ => 502,
      };
      if (job.live()) job.reply('error', {'status': status});
    } finally {
      timer.cancel();
      _jobs.remove(key);
    }
  }
}

class _PushJob implements Sink<Digest> {
  _PushJob(this.peer, this.id, this.allowed);
  final ConnectedPeerSession peer;
  final String id;
  final bool Function() allowed;
  bool cancelled = false;
  int next = 0;
  Completer<bool>? credit;
  late Digest digest;

  @override
  void add(Digest data) {
    digest = data;
  }

  @override
  void close() {}

  bool live() =>
      !cancelled && peer.socket.readyState == WebSocket.open && allowed();
  void check() {
    if (!live()) throw const RawFailure(401);
  }

  void cancel() {
    cancelled = true;
    accept(next);
  }

  void accept(Object? offset) {
    final pending = credit;
    if (pending != null && !pending.isCompleted && offset == next)
      pending.complete(!cancelled);
  }

  void reply(String action, Map<String, Object?> payload) {
    if (live())
      peer.socket.add(
        ConnectMessage(
          type: ConnectMessageType.rawAudio,
          id: id,
          payload: {'action': action, ...payload},
        ).encode(),
      );
  }

  Future<void> send(
    RandomAccessFile source,
    String mime,
    void Function() policy,
  ) async {
    final length = await source.length();
    if (length < 12 || length > 256 << 20) throw const RawFailure(413);
    check();
    reply('begin', {'size': length, 'mime': mime});
    final hash = sha256.startChunkedConversion(this);
    while (next < length) {
      final chunk = await source.read(256 << 10);
      policy();
      check();
      if (chunk.isEmpty || next + chunk.length > length)
        throw const RawFailure(502);
      final frame = Uint8List(40 + chunk.length)
        ..setRange(0, 36, id.codeUnits)
        ..setRange(40, 40 + chunk.length, chunk);
      ByteData.sublistView(frame).setUint32(36, next);
      hash.add(chunk);
      next += chunk.length;
      final ack = credit = Completer<bool>();
      peer.socket.add(frame);
      if (!await ack.future.timeout(const Duration(seconds: 10))) return;
    }
    policy();
    hash.close();
    reply('end', {'sha256': digest.toString()});
  }
}
