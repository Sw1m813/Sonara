// SPDX-License-Identifier: GPL-3.0-or-later
// macOS fixture for the tvOS simulator, from the repository root:
// dart --packages=packages/ypm_extensions_core/.dart_tool/package_config.json \
//   apps/tvos/Tests/Loopback.dart <new-file-in-a-private-directory> [--phone]
import 'dart:async';
import 'package:ypm_extensions_core/connect/tv_invite.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:ypm_extensions_core/connect/apple_pcm.dart'
    show decodeAppleWave;
import 'package:ypm_extensions_core/connect/connect.dart';
import 'package:ypm_extensions_core/connect/plugin_catalog.dart';
import 'package:ypm_extensions_core/connect/plugin_media.dart'
    show pcmWaveHeader;
import 'package:ypm_extensions_core/music/playback_models.dart'
    show AudioStream;

final _tracks = [
  for (final (title, id, local) in [
    ('Tide One', 'demo-1', false),
    ('Tide Two', 'local-2', true),
    ('Tide Three', 'demo-3', false),
  ])
    ConnectTrackRef(
      title: title,
      artist: 'Sonara',
      album: 'After The Tide',
      sourceId: local ? 'local' : 'test.sonara',
      trackId: id,
      durationMs: 48000,
      isLocal: local,
    ),
];

class _Gate {
  final prefix = Completer<void>();
  final releaseTail = Completer<void>();
  int requests = 0;
  int decodes = 0;
  bool get passed =>
      requests == 1 &&
      decodes == 1 &&
      prefix.isCompleted &&
      releaseTail.isCompleted;
}

// Keep the real paired HTTPS server, source decoder and PCM validation. Only
// pause the response after flushing 3 s of handoff offset + ~2.5 s of audio.
class _GatedResponse implements HttpResponse {
  _GatedResponse(this.output, this.gate);
  final HttpResponse output;
  final _Gate gate;
  int sent = 0;
  bool held = false;

  @override
  void add(List<int> data) {
    output.add(data);
    sent += data.length;
  }

  @override
  Future<void> flush() async {
    await output.flush();
    if (held || sent < 44 + 96000 * 5.25) return;
    held = true;
    if (!gate.prefix.isCompleted) gate.prefix.complete();
    stdout.writeln('PCM prefix flushed, waiting for the TV');
    await Future.wait([
      gate.releaseTail.future,
      Future<void>.delayed(const Duration(seconds: 2)),
    ]).timeout(const Duration(seconds: 12));
  }

  @override
  HttpHeaders get headers => output.headers;
  @override
  set contentLength(int value) => output.contentLength = value;
  @override
  set statusCode(int value) => output.statusCode = value;
  @override
  Future<void> get done => output.done;
  @override
  Future<void> close() => output.close();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _GatedPlugin implements PluginMedia {
  _GatedPlugin(this.media, this.gate);
  final PluginMedia media;
  final _Gate gate;
  @override
  String get peerId => media.peerId;
  @override
  Future<void> serveLyrics(HttpResponse response, bool Function() authorized) =>
      media.serveLyrics(response, authorized);
  @override
  Future<void> serve(
    HttpResponse response, {
    required bool artwork,
    required bool Function() authorized,
  }) => media.serve(
    artwork ? response : _GatedResponse(response, gate),
    artwork: artwork,
    authorized: authorized,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LoopbackMedia extends LocalMediaWhitelist {
  final gates = <String, _Gate>{};
  int localStreams = 0;

  @override
  PluginMedia? lookupPlugin(String id) {
    final plugin = super.lookupPlugin(id);
    return plugin == null ? null : _GatedPlugin(plugin, gates[id]!);
  }

  @override
  LocalMediaEntry? lookup(String id) {
    final entry = super.lookup(id);
    return entry == null ? null : _CountedEntry(entry, () => localStreams++);
  }
}

// Only /stream opens filePath. Counting /artwork would race the independent
// cover request if the test advances immediately after the audio is ready.
class _CountedEntry extends LocalMediaEntry {
  _CountedEntry(LocalMediaEntry entry, this.opened)
    : super(
        streamId: entry.streamId,
        filePath: entry.filePath,
        mimeType: entry.mimeType,
        artworkPath: entry.artworkPath,
        artworkBytes: entry.artworkBytes,
        artworkMimeType: entry.artworkMimeType,
        lyricsText: entry.lyricsText,
      );
  final void Function() opened;
  @override
  String get filePath {
    opened();
    return super.filePath;
  }
}

Future<void> main(List<String> args) async {
  final phone = args.length == 2 && args.last == '--phone';
  if ((!phone && args.length != 1) ||
      FileSystemEntity.typeSync(args.first, followLinks: false) !=
          FileSystemEntityType.notFound) {
    stderr.writeln(
      'Supply one new pairing file path. Existing paths are refused.',
    );
    exitCode = 64;
    return;
  }
  final output = File(args.first).absolute;
  final id = phone ? 'sonara-tv-loopback-phone' : 'sonara-tv-loopback';
  final name = phone ? 'Sonara iPhone Loopback' : 'Sonara Loopback';
  final phoneSessions = Set<NegotiatedSession>.identity();
  int phoneLists = 0;
  final audio = File.fromUri(
    Platform.script.resolve('../SonaraTV/AfterTheTide.mp3'),
  );
  final cover = File.fromUri(
    Platform.script.resolve('../SonaraTV/AfterTheTide.png'),
  );
  if (!audio.existsSync() || !cover.existsSync()) {
    throw StateError('The bundled SonaraTV audio and artwork are required.');
  }

  final identity = SelfSignedTlsIdentity.generate();
  final pairing = PairingManager();
  final media = _LoopbackMedia();
  late final File pulse;
  final key = media.register(
    filePath: audio.path,
    artworkPath: cover.path,
    artworkMimeType: 'image/png',
  );
  final paths = TrackHandoffMatcher.buildL3Paths(key);
  final catalogs = Expando<PluginCatalog<ConnectTrackRef>>();
  final source = Object();
  Iterable<SharedSource<ConnectTrackRef>> available() => [
    (
      name: phone ? 'Phone Music' : 'Loopback Music',
      instance: source,
      search: (query) async => [
        if (query == 'Tide')
          (
            title: phone ? 'Phone Tide' : _tracks.first.title,
            artist: _tracks.first.artist,
            value: _tracks.first,
          ),
      ],
    ),
  ];
  final first = _Gate();
  final third = _Gate();
  var sawPluginPreload = false;
  var accepted = false;
  var revision = 0;
  PlaybackSnapshot snapshot() {
    final now = DateTime.now().millisecondsSinceEpoch;
    return PlaybackSnapshot(
      originDeviceId: id,
      revision: ++revision,
      timestampMs: now,
      playing: true,
      positionMs: 3000,
      positionCapturedAtMs: now,
      durationMs: _tracks.first.durationMs,
      volume: 1,
      muted: false,
      shuffle: false,
      repeatMode: ConnectRepeatMode.off,
      currentTrack: _tracks.first,
      queueVersion: 1,
      queueTotal: _tracks.length,
      queue: _tracks,
    );
  }

  final done = Completer<void>();
  void finish() {
    if (!done.isCompleted) done.complete();
  }

  final played = <int>{};
  Timer? grace;
  late final ConnectServer server;
  server = ConnectServer(
    identity: identity,
    pairingManager: pairing,
    mediaWhitelist: media,
    deviceId: id,
    deviceName: name,
    capabilities: {
      ConnectCapability.l3Stream,
      ConnectCapability.artworkProxy,
      ConnectCapability.pluginRelay,
    },
    diagnostics: DiagnosticLog(),
    onSnapshotRequested: snapshot,
    onDevicePaired: (_) => stdout.writeln('Paired'),
    onMessage: (peer, message) async {
      if (phone &&
          (message.type == ConnectMessageType.stateUpdate ||
              message.type == ConnectMessageType.handoffAck ||
              message.payload['action'] == 'pluginPlay')) {
        stderr.writeln('Unexpected playback traffic sent to the phone.');
        exitCode = 1;
        finish();
        return;
      }
      switch (message.type) {
        case ConnectMessageType.libraryRequest:
          final session = peer.negotiated;
          bool connected() =>
              peer.socket.readyState == WebSocket.open &&
              peer.helloReceived &&
              identical(session, peer.negotiated) &&
              session.supports(ConnectCapability.l3Stream) &&
              session.supports(ConnectCapability.pluginRelay);
          if (!connected() || message.payload['scope'] != 'pluginRelay') return;
          // A list refresh while a plugin plays releases its own tail. During
          // the local item, wait for an actual HTTP preload before replying.
          if (!phone && message.payload['action'] == 'pluginList') {
            if (played.length == 1 && !first.releaseTail.isCompleted) {
              if (media.localStreams != 0 || third.requests != 0) {
                stderr.writeln(
                  'The next item was requested during the short prefix.',
                );
                exitCode = 1;
              }
              first.releaseTail.complete();
            } else if (played.length == 2) {
              await third.prefix.future.timeout(
                const Duration(seconds: 6),
                onTimeout: () {
                  stderr.writeln('The plugin preload did not send its prefix.');
                  exitCode = 1;
                },
              );
              sawPluginPreload = third.prefix.isCompleted;
            } else if (played.length == 3 && !third.releaseTail.isCompleted) {
              third.releaseTail.complete();
            }
          }
          final catalog = catalogs[session] ??=
              PluginCatalog<ConnectTrackRef>();
          final result = await catalog.request(
            message.payload,
            available: available,
            connected: connected,
            play: (tracks, index) async {
              // Append the mixed queue only after a real catalogue selection.
              if (index != 0 || !identical(tracks.single, _tracks.first)) {
                throw StateError('Expected the plugin song first.');
              }
              HandoffL3Track plugin(int index, _Gate gate) {
                final pluginKey = media.registerPlugin(
                  peerId: peer.record.deviceId,
                  isAllowed: connected,
                  lyrics: () async => "[00:00.00]First\n[00:02.50]Second",
                  resolve: () async {
                    gate.requests++;
                    return AudioStream(url: pulse.uri.toString(), type: 'wav');
                  },
                  decodeToWave: (input, output) async {
                    await decodeAppleWave(input, output);
                    gate.decodes++;
                  },
                );
                media.gates[pluginKey] = gate;
                return HandoffL3Track(
                  queueIndex: index,
                  streamToken: media.issueStreamToken(pluginKey),
                  lyricsPath: "/lyrics/$pluginKey",
                  streamPath: TrackHandoffMatcher.buildL3Paths(pluginKey)
                      .streamPath,
                  mimeType: 'audio/wav',
                );
              }

              final routes = [
                plugin(0, first),
                HandoffL3Track(
                  queueIndex: 1,
                  streamToken: media.issueStreamToken(key),
                  streamPath: paths.streamPath,
                  artworkPath: paths.artworkPath,
                  mimeType: 'audio/mpeg',
                ),
                plugin(2, third),
              ];
              final state = snapshot().forPluginRelay();
              final request = HandoffRequestPayload(
                handoffId: 'tv-${state.revision}',
                snapshot: state,
                streamToken: routes.first.streamToken,
                l3StreamPath: routes.first.streamPath,
                l3Tracks: routes,
              );
              peer.socket.add(
                ConnectMessage(
                  type: ConnectMessageType.handoffRequest,
                  id: request.handoffId,
                  payload: request.toJson(),
                ).encode(),
              );
              stdout.writeln('Sent queue');
            },
          );
          if (connected()) {
            peer.socket.add(
              ConnectMessage(
                type: ConnectMessageType.libraryResponse,
                id: message.id,
                payload: result,
              ).encode(),
            );
            if (phone) phoneSessions.add(session);
            if (phone && phoneLists == 1 && message.payload['action'] == 'pluginList') {
              void scene(bool background) => peer.socket.add(ConnectMessage(
                type: ConnectMessageType.tvPlugin,
                id: 'test-scene',
                payload: {'action': 'scene', 'background': background},
              ).encode());
              scene(true);
              await Future<void>.delayed(const Duration(milliseconds: 250));
              // Suspend the fixture isolate beyond the old WebSocket timeout.
              sleep(const Duration(seconds: 23));
              scene(false);
            }
            if (phone &&
                message.payload['action'] == 'pluginList' &&
                ++phoneLists == 3) {
              if (phoneSessions.length != 2) throw StateError('Phone was not kept online');
              await Future<void>.delayed(const Duration(milliseconds: 900));
              await inviteTV(peer.record,id,server.port,live:()=>!done.isCompleted,
                connected:()=>server.peers.any((p)=>p != peer && p.helloReceived));
            }
            if (phone && phoneLists == 4 && message.payload['action'] == 'pluginList') {
              if (phoneSessions.length != 3) throw StateError('TV invitation did not open a new session');
              grace = Timer(const Duration(seconds: 2), finish);
            }
          }
          stdout.writeln(message.payload['action']);
        case ConnectMessageType.handoffAck:
          final ack = HandoffAckPayload.fromJson(message.payload);
          accepted = ack.accepted && ack.tier == HandoffTier.l3;
          stdout.writeln(accepted ? 'Accepted L3' : 'Handoff rejected');
        case ConnectMessageType.stateUpdate:
          final raw = message.payload['snapshot'];
          if (raw is! Map) return;
          final state = PlaybackSnapshot.fromJson(raw.cast<String, Object?>());
          final i = state.queueIndex;
          if (!state.playing ||
              i < 0 ||
              i >= _tracks.length ||
              state.currentTrack?.title != _tracks[i].title ||
              state.currentTrack?.sourceId != _tracks[i].sourceId ||
              state.currentTrack?.isLocal != _tracks[i].isLocal ||
              i != played.length ||
              !played.add(i)) {
            return;
          }
          stdout.writeln(
            'Playing ${_tracks[i].title} at ${state.positionMs} ms',
          );
          // Allow the held tail, offline replay and source-switch checks.
          if (played.length == _tracks.length) {
            grace = Timer(const Duration(seconds: 7), () {
              if (!accepted ||
                  !sawPluginPreload ||
                  !first.passed ||
                  !third.passed ||
                  media.localStreams != 1) {
                stderr.writeln(
                  'Expected one request per item. Plugin requests: '
                  '${first.requests}, ${third.requests}. Decodes: '
                  '${first.decodes}, ${third.decodes}. '
                  '${media.localStreams} local streams (accepted: $accepted, '
                  'plugin preloaded: $sawPluginPreload).',
                );
                exitCode = 1;
              }
              finish();
            });
          }
        default:
          break;
      }
    },
  );

  final signals = [
    for (final signal in [ProcessSignal.sigterm, ProcessSignal.sigint])
      signal.watch().listen((_) => finish()),
  ];
  final deadline = Timer(const Duration(minutes: 3), () {
    stderr.writeln(
      phone
          ? 'Timed out waiting for three phone catalogue requests'
          : 'Timed out waiting for all three tracks',
    );
    exitCode = 1;
    finish();
  });
  final directory = output.parent.createTempSync('.sonara-loopback-');
  final staged = File('${directory.path}/invitation');
  pulse = File('${directory.path}/pulse.wav');
  try {
    if (!phone) {
      // Quiet synthetic impulses only. The local second item remains the
      // bundled MP3 so that switching exercises a different playback path.
      final pcm = Uint8List(48 * 96000);
      for (var i = 1; i < pcm.length; i += 96000) {
        pcm[i] = 1;
      }
      pulse
        ..createSync(exclusive: true)
        ..writeAsBytesSync(pcmWaveHeader(1, pcm.length))
        ..writeAsBytesSync(pcm, mode: FileMode.append);
    }
    final port = await server.start(
      port: 0,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    final invitation = PairingPayload(
      hosts: [InternetAddress.loopbackIPv4.address],
      port: port,
      fingerprintSha256: identity.fingerprintSha256,
      code: pairing.activeCode,
      deviceId: id,
      deviceName: name,
    );
    // link(2) publishes the complete mode-0600 file atomically and never
    // replaces an existing path, even if another process won the race.
    staged.createSync(exclusive: true);
    if (Process.runSync('/bin/chmod', ['600', staged.path]).exitCode != 0) {
      throw StateError('Cannot secure pairing file.');
    }
    staged.writeAsStringSync(invitation.toUriString(), flush: true);
    if (Process.runSync('/bin/link', [staged.path, output.path]).exitCode !=
        0) {
      throw StateError('Cannot publish the new pairing file.');
    }
    stdout.writeln('Ready');
    await done.future;
  } finally {
    deadline.cancel();
    grace?.cancel();
    if (FileSystemEntity.typeSync(output.path, followLinks: false) ==
            FileSystemEntityType.file &&
        staged.existsSync() &&
        FileSystemEntity.identicalSync(output.path, staged.path)) {
      output.deleteSync();
    }
    if (staged.existsSync()) staged.deleteSync();
    if (pulse.existsSync()) pulse.deleteSync();
    directory.deleteSync();
    await server.stop().timeout(const Duration(seconds: 2), onTimeout: () {});
    for (final signal in signals) {
      await signal.cancel();
    }
  }
}
