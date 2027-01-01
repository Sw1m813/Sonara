// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../music/playback_models.dart' show AudioStream;

const _audioLimit = 256 << 20;
const _artLimit = 8 << 20;
const _wait = Duration(seconds: 15);

/// Only a host-created resolver can choose an upstream URL or private file.
class PluginMedia {
  PluginMedia({
    required this.peerId,
    required this.resolve,
    required this.decodeToWave,
    this.artworkUrl,
    this.lyrics,
    this.isAllowed,
    this.authorizeHelper,
  });

  final String peerId;
  final Future<AudioStream> Function() resolve;
  final Future<void> Function(String inputPath, String outputPath) decodeToWave;
  final String? artworkUrl;
  final Future<String> Function()? lyrics;

  Future<void> serveLyrics(HttpResponse response, bool Function() authorized) async {
    bool live() => !_disposed && authorized() && (isAllowed?.call() ?? true);
    response.headers.set('Cache-Control', 'no-store');
    response.statusCode = 404;
    try {
      if (!live()) {
        response.statusCode = 401;
      } else if (lyrics != null) {
        final text = await lyrics!().timeout(const Duration(seconds: 10));
        final bytes = utf8.encode(text);
        if (!live()) {
          response.statusCode = 401;
        } else if (bytes.isNotEmpty && bytes.length <= 1 << 20) {
          response.statusCode = 200;
          response.headers.contentType = ContentType.text;
          response.contentLength = bytes.length;
          response.add(bytes);
        }
      }
    } catch (_) {
      // Do not expose plugin errors or account data.
    } finally {
      await response.close();
    }
  }
  final bool Function()? isAllowed;
  final Future<bool> Function(Uri)? authorizeHelper;
  final _active = <_Transfer>{};
  bool _disposed = false;

  void dispose() {
    _disposed = true;
    for (final transfer in _active) {
      transfer.cancel();
    }
  }

  Future<void> _resolveAudio(_Transfer transfer) async {
    final audio = await resolve().timeout(_wait);
    transfer.check();
    if (audio.size > _audioLimit) throw const _Failure(413);
    if (_unsupported(audio.type)) throw _Failure.unsupported(_formatReason(audio.type));
    transfer.stage = _Stage.fetch;
    final uri = Uri.parse(audio.url);
    if (uri.scheme == 'file') {
      transfer.stage = _Stage.file;
      // PluginSource.stream validates file ownership before returning.
      if (uri.authority.isNotEmpty ||
          !uri.hasAbsolutePath ||
          uri.hasQuery ||
          uri.hasFragment) {
        throw const _Failure(415);
      }
      final file = File.fromUri(uri);
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw const _Failure(415);
      }
      await transfer.file(file);
    } else {
      await transfer.fetch(
        uri,
        audio.headers,
        authorizeHelper: authorizeHelper,
      );
    }
  }

  Future<void> pushOriginal({
    required bool Function() authorized,
    required _OriginalSender send,
  }) async {
    final transfer = _Transfer(
      null,
      false,
      () => !_disposed && authorized(),
      isAllowed,
      decodeToWave,
      send,
    );
    _active.add(transfer);
    final timer = Timer(const Duration(minutes: 2), transfer.cancel);
    try {
      transfer.check();
      if (_active.length > 2) throw const RawFailure(429);
      await _resolveAudio(transfer);
    } on _Failure catch (e) {
      throw RawFailure(e.status);
    } finally {
      timer.cancel();
      _active.remove(transfer);
      transfer.cancel();
      await transfer.cleanup();
    }
  }

  Future<void> serve(
    HttpResponse response, {
    required bool artwork,
    required bool Function() authorized,
  }) async {
    final transfer = _Transfer(
      response,
      artwork,
      () => !_disposed && authorized(),
      isAllowed,
      decodeToWave,
    );
    _active.add(transfer);
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    unawaited(
      response.done.then<void>(
        (_) => transfer.cancel(),
        onError: (Object _) => transfer.cancel(),
      ),
    );
    final timer = Timer(const Duration(minutes: 2), transfer.cancel);
    try {
      transfer.check();
      if (_active.length > 2) throw const _Failure(429);
      if (artwork) {
        final url = artworkUrl;
        if (url == null || url.isEmpty) throw const _Failure(404);
        await transfer.fetch(Uri.parse(url), const {});
      } else {
        await _resolveAudio(transfer);
      }
    } catch (error) {
      // No upstream exceptions, URLs, response headers or plugin diagnostics
      // belong on the wire or in Connect's general request error log.
      if (!transfer.started) {
        response.statusCode = switch (error) {
          _Failure e => e.status,
          TimeoutException _ => 504,
          _ => 502,
        };
        // Only fixed stages and an optional four-byte box identifier in hex. Never forward a plugin or OS error string.
        if (!artwork && (response.statusCode == 415 || response.statusCode == 502)) {
          response.headers.set(
            'X-Sonara-Relay-Error',
            error is _Failure && error.trackBox != null
                ? 'trackExtension-${error.trackBox!.toRadixString(16).padLeft(8, '0')}'
                : ((error is _Failure ? error.reason : null) ?? transfer.stage).name,
          );
        }
        response.contentLength = 0;
      }
    } finally {
      timer.cancel();
      _active.remove(transfer);
      transfer.cancel();
      await transfer.cleanup();
      try {
        await response.close().timeout(_wait);
      } catch (_) {
        // A dropped receiver or an interrupted fixed-length body.
      }
    }
  }
}

enum _Stage { source, fetch, denied, file, unsupported, playlist, protected, fragment, segmentType, segmentIndex, fragmentLayout, movieExtension, trackExtension, sampleGroup, container, decoder, pcm }

class _Failure implements Exception {
  final int? trackBox;
  const _Failure(this.status) : reason = null, trackBox = null;
  const _Failure.unsupported([this.reason = _Stage.unsupported, this.trackBox]) : status = 415;
  final int status;
  final _Stage? reason;
}

_Stage _formatReason(String type) =>
    RegExp(r'm3u8?|mpegurl|hls|dash|mpd',caseSensitive:false).hasMatch(type)
      ? _Stage.playlist : _Stage.protected;

bool _unsupported(String value) => RegExp(
  r'm3u8?|mpegurl|hls|dash|mpd|m4p|fairplay|drm|widevine|encrypted',
  caseSensitive: false,
).hasMatch(value);

class RawFailure implements Exception {
  const RawFailure(this.status);
  final int status;
}

typedef _OriginalSender = Future<void> Function(
  RandomAccessFile,
  String,
  void Function(),
);

class _Transfer {
  _Transfer(
    this._response,
    this.artwork,
    this.authorized,
    this.isAllowed,
    this.decodeToWave, [
    this.original,
  ]);
  final _OriginalSender? original;
  final HttpResponse? _response;
  HttpResponse get output => _response!;
  final bool artwork;
  final bool Function() authorized;
  final bool Function()? isAllowed;
  final Future<void> Function(String inputPath, String outputPath) decodeToWave;
  final _sincePolicyCheck = Stopwatch()..start();
  final _cancelled = Completer<void>();
  Directory? _work;
  int get limit => artwork ? _artLimit : _audioLimit;
  bool started = false, cancelled = false;
  _Stage stage = _Stage.source;
  HttpClient? client;

  void cancel() {
    if (cancelled) return;
    cancelled = true;
    _cancelled.complete();
    client?.close(force: true);
    client = null;
  }

  Future<Directory> _folder() async =>
      _work ??= await Directory.systemTemp.createTemp('sonara-relay-');

  Future<void> cleanup() async {
    final work = _work;
    if (work == null) return;
    try {
      await work.delete(recursive: true);
    } on FileSystemException {
      // Some platforms hold a handle until the native decoder returns.
      // Retry once its pending callback has unwound.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      try {
        await work.delete(recursive: true);
      } on FileSystemException {}
    }
  }

  void check({bool chunk = false}) {
    if (cancelled || !authorized()) throw const _Failure(401);
    // The host may read plugin settings from disk. Revalidate at each
    // boundary and periodically during streaming, not on every socket read.
    if (!chunk || _sincePolicyCheck.elapsedMilliseconds >= 250) {
      if (isAllowed?.call() == false) throw const _Failure(401);
      _sincePolicyCheck.reset();
    }
  }

  void _start(int size, String mime) {
    check();
    output.headers.set(HttpHeaders.contentTypeHeader, mime);
    output.contentLength = size;
    started = true;
  }

  Future<void> file(File file, {bool staged = false}) async {
    if (artwork) return _send(file);
    stage = _Stage.container;
    final source = await file.open();
    try {
      final applePCM = original == null && (Platform.isMacOS || Platform.isIOS);
      // A plugin can replace its cache while decoding. Validate and decode
      // the same private snapshot, just as for a completed network transfer.
      if (applePCM && !staged) {
        final size = await source.length();
        if (size > limit) throw const _Failure(413);
        final prefix = await source.read(12);
        if (prefix.length != 12) throw const _Failure(415);
        if (_mime(prefix, false) == 'audio/mp4') {
          final work = await _folder();
          final copy = File('${work.path}/input.m4a');
          final sink = await copy.open(mode: FileMode.writeOnly);
          try {
            await source.setPosition(0);
            var remaining = size;
            while (remaining > 0) {
              check(chunk: true);
              final block = await source.read(remaining.clamp(1, 64 << 10));
              if (block.isEmpty) throw const _Failure(415);
              await sink.writeFrom(block);
              remaining -= block.length;
            }
            if (await source.length() != size) throw const _Failure(415);
          } finally {
            await sink.close();
          }
          check();
          await this.file(copy, staged: true);
          return;
        }
      }
      final mime = await _inspectAudio(
        source,
        allowFragments: staged && applePCM,
      );
      if (original != null) {
        check();
        await original!(source, mime, () => check(chunk: true));
        return;
      }
    } on RangeError {
      throw const _Failure(413);
    } on FormatException {
      throw const _Failure(415);
    } finally {
      await source.close();
    }

    final work = await _folder();
    final wave = File('${work.path}/decoded.wav');
    stage = _Stage.decoder;
    check();
    // Platform decoders also enforce the size limit as they write. Bound the
    // lifetime of the response independently, including a stalled callback.
    final invalid = Completer<void>();
    final guard = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (invalid.isCompleted) return;
      try {
        check();
        if (wave.statSync().size > _audioLimit) throw const _Failure(413);
      } catch (e) {
        invalid.completeError(e);
      }
    });
    try {
      await Future.any<void>([
        decodeToWave(file.path, wave.path),
        invalid.future,
        _cancelled.future.then((_) => throw const _Failure(401)),
      ]).timeout(const Duration(seconds: 20));
    } on RangeError {
      throw const _Failure(413);
    } on FormatException {
      throw const _Failure(415);
    } finally {
      guard.cancel();
    }
    check();
    stage = _Stage.pcm;
    if (await FileSystemEntity.type(wave.path, followLinks: false) !=
        FileSystemEntityType.file)
      throw const _Failure(415);
    await _send(wave);
  }

  Future<void> _send(File file) async {
    final source = await file.open();
    try {
      final size = await source.length();
      if (size > limit) throw const _Failure(413);
      if (size < 12) throw const _Failure(415);
      var left = size;
      if (artwork) {
        final mime = _mime(await source.read(12), true);
        await source.setPosition(0);
        _start(size, mime);
      } else {
        // Only a validated PCM payload and a clean header cross the wire.
        // Never forward tags, decoder paths or an unsupported source format.
        final pcm = await _readPCM(source, size);
        left = pcm.length;
        await source.setPosition(pcm.offset);
        _start(44 + left, 'audio/wav');
        output.add(pcmWaveHeader(pcm.channels, left));
      }
      while (left > 0) {
        final bytes = await source.read(left.clamp(1, 64 << 10));
        if (bytes.isEmpty) throw const _Failure(502);
        check(chunk: true);
        output.add(bytes);
        await output.flush().timeout(_wait);
        left -= bytes.length;
      }
    } finally {
      await source.close();
    }
  }

  Future<void> fetch(
    Uri uri,
    Map<String, String> headers, {
    Future<bool> Function(Uri)? authorizeHelper,
  }) async {
    for (var hop = 0; hop <= 4; hop++) {
      check();
      if (!{'https', 'http'}.contains(uri.scheme) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          uri.port < 1 ||
          uri.port > 65535 ||
          uri.host.contains('%') ||
          uri.host.endsWith('.local') ||
          uri.host == 'localhost') {
        throw const _Failure(415);
      }
      if (RegExp(
        r'\.(?:m3u8?|mpd|m4p)$',
        caseSensitive: false,
      ).hasMatch(uri.path)) {
        throw _Failure.unsupported(_formatReason(uri.path.split(".").last));
      }
      // Only a plugin's own live child can supply a loopback audio stream.
      // A cover or redirect never receives this permission. Pin the socket
      // to IPv4 loopback and send no provider headers to local services.
      final helper = uri.host == '127.0.0.1' && authorizeHelper != null;
      if (helper &&
          (artwork ||
              hop != 0 ||
              uri.scheme != 'http' ||
              uri.port < 1024 ||
              uri.hasFragment ||
              !await authorizeHelper(uri))) {
        throw const _Failure(403);
      }
      check();
      final http = HttpClient()
        ..autoUncompress = false
        ..connectionTimeout = _wait
        ..findProxy = ((_) => 'DIRECT')
        ..connectionFactory = helper
            ? (u, _, _) =>
                  Socket.startConnect(InternetAddress.loopbackIPv4, u.port)
            : _publicSocket;
      client = http;
      final request = await http.getUrl(uri).timeout(_wait);
      if (helper && !await authorizeHelper(uri)) throw const _Failure(403);
      check();
      request.followRedirects = false;
      request.headers.set('accept-encoding', 'identity');
      if (!helper) {
        for (final h in headers.entries) {
          if (!_blockedHeaders.contains(h.key.toLowerCase())) {
            request.headers.set(h.key, h.value);
          }
        }
      }
      final response = await request.close().timeout(_wait);
      check();
      if (response.isRedirect) {
        if (helper) throw const _Failure(403);
        final location = response.headers.value('location');
        if (location == null) throw const _Failure(502);
        final next = uri.resolve(location);
        if (uri.scheme == 'https' && next.scheme != 'https') {
          throw const _Failure(415);
        }
        if (next.origin != uri.origin) headers = const {};
        http.close(force: true);
        uri = next;
        continue;
      }
      final length = response.contentLength;
      final completeRange =
          response.statusCode == 206 &&
          length > 0 &&
          response.headers.value('content-range') ==
              'bytes 0-${length - 1}/$length';
      if (response.statusCode == 401 || response.statusCode == 403) {
        stage = _Stage.denied;
      }
      if (response.statusCode != 200 && !completeRange)
        throw const _Failure(502);
      if (response.contentLength > limit) throw const _Failure(413);
      final encoding = response.headers
          .value('content-encoding')
          ?.toLowerCase();
      if (encoding != null && encoding != 'identity') throw const _Failure(415);
      if (_unsupported(response.headers.contentType?.mimeType ?? '')) {
        throw _Failure.unsupported(_formatReason(response.headers.contentType?.mimeType ?? ''));
      }
      stage = _Stage.container;
      return _relay(response);
    }
    throw const _Failure(502);
  }

  Future<void> _relay(HttpClientResponse source) async {
    final size = source.contentLength;
    final prefix = BytesBuilder(copy: false);
    File? staged;
    RandomAccessFile? sink;
    var total = 0;
    try {
      await for (final chunk in source.timeout(_wait)) {
        check(chunk: true);
        total += chunk.length;
        if (total > limit) throw const _Failure(413);
        if (started) {
          output.add(chunk);
          await output.flush().timeout(_wait);
        } else if (sink != null) {
          await sink.writeFrom(chunk);
        } else {
          prefix.add(chunk);
          if (prefix.length < 12) continue;
          final first = prefix.takeBytes();
          final mime = _mime(first, artwork);
          if (!artwork || size < 0) {
            final work = await _folder();
            final suffix = artwork ? 'img' : _extensions[mime]!;
            staged = File('${work.path}/input.$suffix');
            sink = await staged.open(mode: FileMode.write);
            await sink.writeFrom(first);
          } else {
            _start(size, mime);
            output.add(first);
            await output.flush().timeout(_wait);
          }
        }
      }
      if (total < 12 || (size >= 0 && total != size)) throw const _Failure(502);
      if (sink != null) {
        await sink.close();
        sink = null;
        await file(staged!, staged: true);
      }
    } finally {
      await sink?.close();
    }
  }
}

const _extensions = {
  'audio/mpeg': 'mp3',
  'audio/mp4': 'm4a',
  'audio/flac': 'flac',
  'audio/wav': 'wav',
  'audio/aac': 'aac',
  'audio/aiff': 'aiff',
};

Future<({int offset, int length, int channels})> _readPCM(
  RandomAccessFile source,
  int size,
) async {
  const invalid = _Failure(415);
  final riff = await source.read(12);
  if (riff.length != 12 ||
      _mime(riff, false) != 'audio/wav' ||
      ByteData.sublistView(riff).getUint32(4, Endian.little) != size - 8) {
    throw invalid;
  }
  var at = 12, channels = 0, offset = 0, length = 0;
  for (var n = 0; at + 8 <= size && n < 128; n++) {
    await source.setPosition(at);
    final chunk = await source.read(8);
    if (chunk.length != 8) throw invalid;
    final id = latin1.decode(chunk.sublist(0, 4));
    final bytes = ByteData.sublistView(chunk).getUint32(4, Endian.little);
    at += 8;
    if (bytes > size - at) throw invalid;
    if (id == 'fmt ') {
      if (channels != 0 || bytes < 16) throw invalid;
      final fmt = ByteData.sublistView(await source.read(bytes.clamp(16, 40)));
      int u16(int i) => fmt.getUint16(i, Endian.little);
      int u32(int i) => fmt.getUint32(i, Endian.little);
      channels = u16(2);
      final pcm =
          u16(0) == 1 ||
          (u16(0) == 0xfffe &&
              bytes >= 40 &&
              u16(16) == 22 &&
              u16(18) == 16 &&
              u32(24) == 1 &&
              u32(28) == 0x00100000 &&
              u32(32) == 0xaa000080 &&
              u32(36) == 0x719b3800);
      if (!pcm ||
          channels < 1 ||
          channels > 2 ||
          u32(4) != 48000 ||
          u32(8) != 96000 * channels ||
          u16(12) != 2 * channels ||
          u16(14) != 16) {
        throw invalid;
      }
    } else if (id == 'data') {
      if (channels == 0 ||
          offset != 0 ||
          bytes == 0 ||
          bytes % (channels * 2) != 0) {
        throw invalid;
      }
      offset = at;
      length = bytes;
    }
    at += bytes + (bytes & 1);
  }
  if (at != size || length == 0) throw invalid;
  return (offset: offset, length: length, channels: channels);
}

/// Validate the container before invoking any platform decoder.
Future<String> checkedAudioType(RandomAccessFile source) async {
  try {
    return await _inspectAudio(source);
  } on _Failure {
    throw const FormatException('Unsupported audio container');
  }
}

Future<String> _inspectAudio(RandomAccessFile source, {bool allowFragments = false}) async {
  final size = await source.length();
  if (size > _audioLimit) throw RangeError('Source exceeds 256 MiB');
  if (size < 12) throw const FormatException('Truncated audio');
  await source.setPosition(0);
  try {
    final mime = _mime(await source.read(12), false);
    if (mime == 'audio/mp4') await _checkMP4(source, size, allowFragments);
    return mime;
  } finally {
    await source.setPosition(0);
  }
}

/// Standard 48 kHz signed 16-bit little-endian PCM. Length excludes the header.
Uint8List pcmWaveHeader(int channels, int length) {
  if (channels < 1 ||
      channels > 2 ||
      length < 0 ||
      length > _audioLimit - 44 ||
      length % (2 * channels) != 0) {
    throw RangeError('Invalid PCM size');
  }
  final header = Uint8List(44);
  header.setRange(0, 4, ascii.encode('RIFF'));
  header.setRange(8, 16, ascii.encode('WAVEfmt '));
  header.setRange(36, 40, ascii.encode('data'));
  ByteData.sublistView(header)
    ..setUint32(4, 36 + length, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, channels, Endian.little)
    ..setUint32(24, 48000, Endian.little)
    ..setUint32(28, channels * 96000, Endian.little)
    ..setUint16(32, channels * 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(40, length, Endian.little);
  return header;
}

const _blockedHeaders = {
  'host',
  'content-length',
  'transfer-encoding',
  'connection',
  'upgrade',
  'keep-alive',
  'proxy-authorization',
  'proxy-connection',
  'expect',
  'trailer',
  'accept-encoding',
  'te',
  'range',
  'if-range',
  'if-none-match',
  'if-modified-since',
};

// Resolve every hop once, then connect to the vetted address itself. Dart's
// InternetAddress.lookup results retain the DNS name for TLS verification.
Future<ConnectionTask<Socket>> _publicSocket(Uri uri, String? _, int? _) async {
  final addresses = await InternetAddress.lookup(uri.host).timeout(_wait);
  if (addresses.isEmpty || !addresses.every(_public)) throw const _Failure(415);
  final address = addresses.first;
  return uri.scheme == 'https'
      ? SecureSocket.startConnect(address, uri.port)
      : Socket.startConnect(address, uri.port);
}

bool _public(InternetAddress address) {
  final b = address.rawAddress;
  if (b.length == 16) {
    // Global unicast only. Exclude transition and documentation prefixes.
    final prefix = ByteData.sublistView(b).getUint32(0);
    return b[0] & 0xe0 == 0x20 &&
        prefix >> 16 != 0x2002 &&
        prefix >> 9 != 0x20010000 >> 9 &&
        prefix != 0x20010db8 &&
        prefix >> 12 != 0x3fff0;
  }
  final ip = ByteData.sublistView(b).getUint32(0);
  return !{0, 10, 127}.contains(b[0]) &&
      b[0] < 224 &&
      ip >> 22 != 0x191 &&
      ip >> 16 != 0xa9fe &&
      ip >> 20 != 0xac1 &&
      ip >> 16 != 0xc0a8 &&
      ip >> 15 != 0x18c24 &&
      !{0xc00000, 0xc00002, 0xc05863, 0xc63364, 0xcb0071}.contains(ip >> 8);
}

String _mime(List<int> first, bool artwork) {
  final tag = latin1.decode(first.sublist(0, 12));
  if (artwork) {
    if (tag.startsWith('\x89PNG\r\n\x1a\n')) return 'image/png';
    if (tag.startsWith('\xff\xd8\xff')) return 'image/jpeg';
    if (tag.startsWith('RIFF') && tag.endsWith('WEBP')) return 'image/webp';
    if (tag.startsWith('GIF87a') || tag.startsWith('GIF89a'))
      return 'image/gif';
  } else {
    if (tag.startsWith('ID3')) return 'audio/mpeg';
    if (tag.startsWith('fLaC')) return 'audio/flac';
    if (tag.startsWith('RIFF') && tag.endsWith('WAVE')) return 'audio/wav';
    if (tag.startsWith('FORM') &&
        (tag.endsWith('AIFF') || tag.endsWith('AIFC'))) {
      return 'audio/aiff';
    }
    if (tag.substring(4, 8) == 'ftyp') return 'audio/mp4';
    if (first[0] == 255 && first[1] & 0xf6 == 0xf0) return 'audio/aac';
    if (first[0] == 255 && first[1] & 0xe6 == 0xe2) return 'audio/mpeg';
  }
  throw const _Failure(415);
}

Future<void> _checkMP4(RandomAccessFile source, int length, bool allowFragments) async {
  var offset = 0;
  var movie = false, media = false;
  var fragmented = false, pending = false;
  var fragments = 0, metadata = 0;
  var needsFragment = false;
  for (var boxes = 0; offset < length && boxes < (allowFragments ? 8192 : 128); boxes++) {
    await source.setPosition(offset);
    final header = await source.read(8);
    if (header.length != 8) throw const _Failure(415);
    final kind = latin1.decode(header.sublist(4));
    var size = ByteData.sublistView(header).getUint32(0);
    final headerSize = size == 1 ? 16 : 8;
    if (size == 1) {
      final extended = await source.read(8);
      if (extended.length != 8) throw const _Failure(415);
      size = ByteData.sublistView(extended).getUint64(0);
      if (size < 16) throw const _Failure(415);
    }
    if (size == 0) size = length - offset;

    if (size < headerSize || size > length - offset) throw const _Failure(415);
    if (pending && kind != 'mdat') throw const _Failure(415);
    if (fragmented && kind == 'styp') {
      // A segment type is metadata, never a stand-alone playable segment.
      final n = size - headerSize;
      if (needsFragment || n < 8 || n > 4096 || n % 4 != 0) {
        throw const _Failure(415);
      }
      final brands = await source.read(n);
      if (brands.length != n) throw const _Failure(415);
      for (var i = 0; i < n; i += 4) {
        if (i == 4) continue;
        final brand = String.fromCharCodes(brands, i, i + 4);
        if (_unsupportedBoxes.contains(brand)) throw _boxFailure(brand);
      }
      needsFragment = true;
    } else if (fragmented && (kind == 'moof' || kind == 'mfra')) {
      metadata += size;
      if (metadata > 8 << 20 || (kind == 'mfra' && offset + size != length)) {
        throw const _Failure(415);
      }
      final bytes = await source.read(size - headerSize);
      if (bytes.length != size - headerSize) throw const _Failure(415);
      _fragmentBoxes(bytes, kind);
      if (kind == 'moof') {
        needsFragment = false;
        pending = true;
        fragments++;
      }
    } else if (fragmented && kind == 'sidx') {
      if (size - headerSize < 24 || size > 1 << 20) throw const _Failure(415);
      final index = await source.read(size - headerSize);
      if (index.length != size - headerSize || index.first > 1) throw const _Failure(415);
      final base = index.first == 0 ? 24 : 32;
      if (index.length < base || index.length != base + 12 * ByteData.sublistView(index).getUint16(base - 2)) {
        throw const _Failure(415);
      }
    } else if (_unsupportedBoxes.contains(kind)) {
      throw _boxFailure(kind);
    }
    if (kind == 'mdat' && size > headerSize) {
      if (fragmented && !pending) throw const _Failure(415);
      media = true;
      pending = false;
    }
    if (kind == 'moov' || kind == 'ftyp') {
      if (size > 8 << 20) throw const _Failure(415);
      final payload = await source.read(size - headerSize);
      if (payload.length != size - headerSize) throw const _Failure(415);
      if (kind == 'ftyp') {
        if (offset != 0 || payload.length < 8 || payload.length % 4 != 0)
          throw const _Failure(415);
        for (var i = 0; i < payload.length; i += 4) {
          // Major brand, minor version (not a brand), compatible brands.
          if (i != 4 &&
              _unsupportedBoxes.contains(
                String.fromCharCodes(payload, i, i + 4),
              ))
            throw _boxFailure(String.fromCharCodes(payload, i, i + 4));
        }
      } else {
        if (movie) throw const _Failure(415);
        fragmented = _checkMovie(payload, allowFragments && !media);
        movie = true;
      }
    }
    offset += size;
  }
  if (needsFragment || pending || (fragmented && fragments == 0) || !movie || !media || offset != length) throw const _Failure(415);
}

_Failure _boxFailure(String type) {
  if (type == 'styp') return const _Failure.unsupported(_Stage.segmentType);
  if (type == 'sidx') return const _Failure.unsupported(_Stage.segmentIndex);
  if (const {'moof', 'mvex', 'mfra'}.contains(type)) {
    return const _Failure.unsupported(_Stage.fragmentLayout);
  }
  if (const {'M4P ', 'drms', 'drmi', 'enca', 'encv', 'sinf', 'pssh', 'senc', 'tenc', 'ipro'}.contains(type)) {
    return const _Failure.unsupported(_Stage.protected);
  }
  return const _Failure(415);
}

const _unsupportedBoxes = {
  'M4P ',
  'drms',
  'drmi',
  'enca',
  'encv',
  'sinf',
  'pssh',
  'senc',
  'tenc',
  'schm',
  'schi',
  'ipro',
  'saiz',
  'saio',
  'uuid',
  'moof',
  'mvex',
  'mfra',
  'styp',
  'sidx',
  'cmov',
};

typedef _Mp4Box = ({String type, int start, int end});

// Inspect the actual media handlers and sample descriptions. Titles, cover
// images, codec configuration and other opaque payloads are not box names.
bool _checkMovie(Uint8List bytes, bool allowFragments) {
  const invalid = _Failure(415);
  final data = ByteData.sublistView(bytes);
  String tag(int at) => String.fromCharCodes(bytes, at, at + 4);
  var budget = 4096;
  List<_Mp4Box> children(_Mp4Box parent, [int skip = 0]) {
    final result = <_Mp4Box>[];
    var at = parent.start + skip;
    if (at > parent.end) throw invalid;
    while (at < parent.end) {
      if (--budget < 0 || parent.end - at < 8) throw invalid;
      final type = tag(at + 4);
      if (_unsupportedBoxes.contains(type) &&
          !(allowFragments && parent.type == 'moov' && type == 'mvex')) {
        throw _boxFailure(type);
      }
      var length = data.getUint32(at);
      final header = length == 1 ? 16 : 8;
      if (length == 1) {
        if (parent.end - at < 16) throw invalid;
        length = data.getUint64(at + 8);
      }
      if (length < header || length > parent.end - at) throw invalid;
      final start = at + header;
      at += length;
      if ((type == 'sgpd' || type == 'sbgp') &&
          (at - start < 8 || tag(start + 4) == 'seig'))
        throw invalid;
      result.add((type: type, start: start, end: at));
    }
    return result;
  }

  _Mp4Box one(List<_Mp4Box> boxes, String type) =>
      boxes.where((b) => b.type == type).singleOrNull ?? (throw invalid);

  final movie = children((type: 'moov', start: 0, end: bytes.length));
  final extensions = movie.where((box) => box.type == 'mvex');
  if (extensions.isNotEmpty) {
    final box = one(movie, 'mvex');
    _fragmentBoxes(Uint8List.sublistView(bytes, box.start, box.end), 'mvex');
  }
  final tracks = movie.where((box) => box.type == 'trak');
  if (tracks.isEmpty) throw invalid;
  for (final track in tracks) {
    final media = children(one(children(track), 'mdia'));
    final handler = one(media, 'hdlr');
    if (handler.end - handler.start < 24 || tag(handler.start + 8) != 'soun')
      throw invalid;
    final info = children(one(media, 'minf'));
    final table = children(one(info, 'stbl'));
    final descriptions = one(table, 'stsd');
    final samples = children(descriptions, 8);
    if (samples.isEmpty ||
        data.getUint32(descriptions.start) != 0 ||
        data.getUint32(descriptions.start + 4) != samples.length)
      throw invalid;
    for (final sample in samples) {
      if (!const {
            'mp4a',
            'alac',
            'ac-3',
            'ec-3',
            'Opus',
            'fLaC',
            'lpcm',
            'sowt',
            'twos',
            'in24',
            'in32',
            'fl32',
            'fl64',
            '.mp3',
            'samr',
            'sawb',
            'ulaw',
            'alaw',
            'ima4',
            'raw ',
          }.contains(sample.type) ||
          sample.end - sample.start < 28)
        throw invalid;
      // QuickTime AudioSampleEntry versions add fixed fields before extensions.
      final header = switch (data.getUint16(sample.start + 8)) {
        0 => 28,
        1 => 44,
        2 => 64,
        _ => throw invalid,
      };
      for (final extension in children(sample, header)) {
        if (extension.type == 'wave') children(extension);
      }
    }
  }
  return extensions.isNotEmpty;
}

// Only staged, complete files going to the Apple PCM decoder reach this path.
// No unknown fragment extensions, auxiliary data or protected sample groups.
void _fragmentBoxes(Uint8List bytes, String parent) {
  const invalid = _Failure(415);
  final allowed = switch (parent) {
    'mvex' => const {'trex', 'mehd'},
    'moof' => const {'mfhd', 'traf'},
    'traf' => const {'tfhd', 'tfdt', 'trun', 'sgpd', 'sbgp', 'sdtp'},
    'mfra' => const {'tfra', 'mfro'},
    _ => throw invalid,
  };
  final view = ByteData.sublistView(bytes);
  final seen = <String>{};
  var count = 0, samples = 0;
  int? dependencies;
  for (var at = 0; at < bytes.length;) {
    if (++count > 4096 || bytes.length - at < 8) throw invalid;
    final size = view.getUint32(at);
    final type = String.fromCharCodes(bytes, at + 4, at + 8);
    if (size < 8 || size > bytes.length - at) throw invalid;
    if (parent == 'traf' && (type == 'free' || type == 'skip')) {
      at += size;
      continue;
    }
    if (!allowed.contains(type)) {
      if (_unsupportedBoxes.contains(type)) throw _boxFailure(type);
      if (parent == 'traf') {
        throw _Failure.unsupported(_Stage.trackExtension, view.getUint32(at + 4));
      }
      throw _Failure.unsupported(switch (parent) {
        'mvex' => _Stage.movieExtension,
        _ => _Stage.fragment,
      });
    }
    if (type == 'sdtp') {
      if (dependencies != null || size < 12 || view.getUint32(at + 8) != 0) throw invalid;
      dependencies = size - 12;
    } else if (size < 16) {
      throw invalid;
    }
    if (type == 'trun') samples += view.getUint32(at + 12);
    if (type == 'sgpd' || type == 'sbgp') {
      final group = String.fromCharCodes(bytes, at + 12, at + 16);
      if (group == 'seig') throw const _Failure.unsupported(_Stage.protected);
      if (group != 'roll' && group != 'prol') {
        throw const _Failure.unsupported(_Stage.sampleGroup);
      }
      final version = bytes[at + 8];
      if (version > 1) throw invalid;
      final countAt = at + 16 + 4 * version;
      if (countAt + 4 > at + size) throw invalid;
      if (type == 'sgpd' && version == 1 && view.getUint32(at + 16) != 2) {
        throw invalid;
      }
      final count = view.getUint32(countAt);
      if (countAt + 4 + count * (type == 'sgpd' ? 2 : 8) != at + size) {
        throw invalid;
      }
    }
    if (type == 'traf') {
      _fragmentBoxes(Uint8List.sublistView(bytes, at + 8, at + size), type);
    }
    seen.add(type);
    at += size;
  }
  if (dependencies != null && dependencies != samples) throw invalid;
  if (!(switch (parent) {
    'mvex' => seen.contains('trex'),
    'moof' => seen.containsAll(['mfhd','traf']),
    'traf' => seen.containsAll(['tfhd','trun']),
    _ => seen.contains('mfro'),
  })) throw invalid;
}
