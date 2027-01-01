// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/music/source.dart' show SourceError;
import 'package:sonara/plugin/plugin_source.dart';
import 'package:ypm_extensions_core/connect/apple_pcm.dart'
    show decodeAppleWave;
import 'package:ypm_extensions_core/connect/connect.dart';

// A test-only helper, with no external media, payload files or accounts.
// Count all requests, even rejected ones, so denial at the helper itself
// cannot be mistaken for denial by the relay.
const _helper = r'''
import io, json, pathlib, secrets, signal, socketserver, subprocess, wave
from http.server import BaseHTTPRequestHandler

signal.alarm(45)
secret = secrets.token_hex(16)
hits = pathlib.Path(__file__).with_name('hits')
buf = io.BytesIO()
with wave.open(buf, 'wb') as w:
    w.setparams((1, 2, 24000, 0, 'NONE', ''))
    w.writeframes(bytes(2400) + b'\x00\x20' + bytes(2398))
wav = hits.with_name('pulse.wav')
wav.write_bytes(buf.getvalue())
m4a = hits.with_name('pulse.m4a')
subprocess.run(['/usr/bin/afconvert', '-f', 'm4af', '-d', 'aac', str(wav), str(m4a)],
               check=True, stdout=subprocess.DEVNULL)

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass
    def do_GET(self):
        with hits.open('ab') as log:
            log.write(b'x')
        if self.headers.get('Authorization') or self.headers.get('Cookie'):
            return self.send_error(403)
        if self.path == '/' + secret + '/audio/redirect.wav':
            self.send_response(302)
            self.send_header('Location', '/' + secret + '/audio/123.wav')
            self.end_headers()
            return
        is_m4a = self.path in (
            '/' + secret + '/aac/123.m4a',
            '/' + secret + '/apple-music/stream-amdl?adamId=123&level=standard',
        )
        if not is_m4a and self.path != '/' + secret + '/audio/123.wav':
            return self.send_error(404)
        data = m4a.read_bytes() if is_m4a else buf.getvalue()
        self.send_response(200)
        self.send_header('Content-Type', 'audio/mp4' if is_m4a else 'audio/wav')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

with socketserver.TCPServer(('127.0.0.1', 0), Handler) as server:
    print(json.dumps(dict(port=server.server_address[1], secret=secret)), flush=True)
    server.serve_forever()
''';

const _plugin = r'''
let proc, hello;
export async function stream({id}) {
  if (!proc) {
    proc = host.spawn('python3', ['-I', '-B', host.dir + '/helper.py']);
    hello = JSON.parse(await proc.readLine());
  }
  const key = id === 'mismatch'
      ? (hello.secret[0] === '0' ? '1' : '0') + hello.secret.slice(1)
      : hello.secret;
  const path = id === 'localMedia'
      ? '/apple-music/stream-amdl?adamId=123&level=standard'
      : id === 'aac' ? '/aac/123.m4a' :
               id === 'redirect' ? '/audio/redirect.wav' : '/audio/123.wav';
  return {type: id === 'aac' || id === 'localMedia' ? 'm4a' : 'wav',
          url: 'http://127.0.0.1:' + hello.port + '/' + key + path,
          headers: {Authorization:'Bearer fixture-secret', Cookie:'test=fixture'}};
}
export async function stop() {
  proc.kill();
  await proc.wait();
}
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('only the live spawning plugin can relay its loopback audio', () async {
    final old = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = old);
    final root = await Directory.systemTemp.createTemp('sonara-helper-');
    addTearDown(() => root.delete(recursive: true));

    Future<PluginSource> fixture(String id, {bool allow = true}) async {
      final dir = Directory(p.join(root.path, id))..createSync();
      File(p.join(dir.path, 'plugin.json')).writeAsStringSync(
        jsonEncode({
          'id': id,
          'name': id,
          'main': 'index.js',
          'permissions': {
            'process': ['python3'],
            'network': ['127.0.0.1'],
          },
        }),
      );
      File(p.join(dir.path, 'helper.py')).writeAsStringSync(_helper);
      File(p.join(dir.path, 'index.js')).writeAsStringSync(_plugin);
      final plugin = await PluginSource.start(
        dir.path,
        dataRoot: p.join(root.path, 'data'),
        allowPrograms: allow,
      );
      addTearDown(plugin.close);
      return plugin;
    }

    final owner = await fixture('jdxb.apple-music');
    final input = await owner.stream('123');
    final uri = Uri.parse(input.url);
    expect(uri.host, '127.0.0.1');
    expect(uri.path, matches(RegExp(r'^/[a-f0-9]{32}/audio/123\.wav$')));
    final key = uri.pathSegments.first;
    final wrong = Uri.parse((await owner.stream('mismatch')).url);
    expect(await owner.ownsHelperMedia(uri), isTrue);
    expect(await owner.ownsHelperMedia(wrong), isFalse);
    expect(await owner.ownsHelperMedia(uri.replace(port: 37421)), isFalse);
    expect(
      await owner.ownsHelperMedia(uri.replace(path: '/$key/status')),
      isFalse,
    );
    final denied = await fixture('denied', allow: false);
    await expectLater(denied.stream('123'), throwsA(isA<SourceError>()));
    expect(await denied.ownsHelperMedia(uri), isFalse);
    final other = await fixture('other');
    expect(await other.ownsHelperMedia(uri), isFalse);
    // Exercise the file-less local audio route with a synthetic pulse only.
    final otherUri = Uri.parse((await other.stream('localMedia')).url);
    expect(await other.ownsHelperMedia(otherUri), isFalse);
    final endpoint = Uri.parse((await owner.stream('localMedia')).url);
    for (final bad in [
      endpoint.replace(query: 'adamId=123&level=standard&url=extra'),
      endpoint.replace(query: 'adamId=123&level=standard&level=second'),
      endpoint.replace(query: 'adamId=123&level=..%2Fstatus'),
      endpoint.replace(query: 'adamId=abc&level=standard'),
      endpoint.replace(path: '/$key/apple-music/status'),
      endpoint.replace(path: '/$key/apple-music/stream-amdl/other'),
      endpoint.replace(fragment: 'x'),
      endpoint.replace(port: 37421),
    ]) {
      expect(await owner.ownsHelperMedia(bad), isFalse);
    }
    expect(await owner.ownsHelperMedia(otherUri), isFalse);

    final media = LocalMediaWhitelist();
    final pairs = PairingManager();
    final peer = pairs.completePairing(
      submittedCode: pairs.rotateCode(),
      peerDeviceId: 'tv',
      peerDeviceName: 'TV',
      peerHosts: const ['127.0.0.1'],
      peerPort: 37421,
      peerFingerprintSha256: 'a' * 64,
    )!;
    final identity = SelfSignedTlsIdentity.generate();
    final server = ConnectServer(
      identity: identity,
      pairingManager: pairs,
      mediaWhitelist: media,
      deviceId: 'desk',
      deviceName: 'Desk',
      capabilities: {ConnectCapability.l3Stream, ConnectCapability.pluginRelay},
      diagnostics: DiagnosticLog(),
      onSnapshotRequested: () => PlaybackSnapshot.fromJson(const {}),
    );
    addTearDown(server.stop);
    final port = await server.start(
      port: 0,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    final client = createPinnedHttpClient(identity.fingerprintSha256);
    addTearDown(() => client.close(force: true));
    Future<Uint8List> fetch(
      PluginSource plugin, {
      bool allowed = false,
      String song = '123',
    }) async {
      final id = media.registerPlugin(
        peerId: peer.deviceId,
        resolve: () => owner.stream(song),
        authorizeHelper: plugin.ownsHelperMedia,
        decodeToWave: decodeAppleWave,
      );
      final request = await client.getUrl(
        Uri.parse('https://127.0.0.1:$port/stream/$id'),
      );
      request.headers.set('Authorization', 'Bearer ${peer.token}');
      final response = await request.close();
      final body = await response.fold(
        BytesBuilder(),
        (out, chunk) => out..add(chunk),
      );
      expect(response.headers.toString(), isNot(contains(key)));
      if (allowed) {
        expect(response.statusCode, 200);
        expect(response.headers.contentType?.mimeType, 'audio/wav');
      } else {
        expect(response.statusCode, 403);
        expect(body.length, 0);
      }
      return body.takeBytes();
    }

    final hits = File(p.join(owner.dir, 'hits'));
    await fetch(denied);
    await fetch(other);
    await fetch(owner, song: 'mismatch');
    expect(hits.existsSync(), isFalse);
    final wav = await fetch(owner, allowed: true);
    final pcm = ByteData.sublistView(wav);
    expect(ascii.decode(wav.sublist(0, 4)), 'RIFF');
    expect(pcm.getUint32(24, Endian.little), 48000);
    expect(pcm.getUint16(34, Endian.little), 16);
    expect(wav.skip(44).any((b) => b != 0), isTrue);
    expect(hits.lengthSync(), 1);
    final decoded = await fetch(owner, song: 'aac', allowed: true);
    expect(ascii.decode(decoded.sublist(0, 4)), 'RIFF');
    final header = ByteData.sublistView(decoded);
    expect(header.getUint32(24, Endian.little), 48000);
    expect(header.getUint16(34, Endian.little), 16);
    expect(decoded.skip(44).any((b) => b != 0), isTrue);
    final local = await fetch(owner, song: 'localMedia', allowed: true);
    expect(local, decoded);
    await fetch(owner, song: 'redirect');
    expect(hits.lengthSync(), 4);
    await owner.invoke('stop');
    expect(await owner.ownsHelperMedia(endpoint), isFalse);
    expect(await owner.ownsHelperMedia(uri), isFalse);
  }, skip: !Platform.isMacOS);
}
