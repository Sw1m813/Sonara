// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:ypm_extensions_core/connect/tv_invite.dart';

import 'package:ypm_extensions_core/connect/tv_lyrics.dart';

import 'package:ypm_extensions_core/connect/tv_session.dart';
import 'package:ypm_extensions_core/connect/tv_archive.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:ypm_extensions_core/connect/apple_pcm.dart'
    show decodeAppleWave;
import 'package:ypm_extensions_core/connect/plugin_catalog.dart';
import 'package:ypm_extensions_core/connect/raw_push.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../data.dart';
import '../music/models.dart' as m;
import '../music/source.dart';
import '../plugin/plugin_source.dart' show PluginSource;
import '../state.dart';

typedef PeerLibraryHandler = Future<Map<String, Object?>> Function(
  Map<String, Object?> request,
  bool Function() stillConnected,
);

/// Persisted Connect configuration stored under `<supportDir>/connect/config.json`.
class ConnectConfig {
  const ConnectConfig({
    this.enabled = true,
    required this.port,
    required this.deviceId,
    required this.deviceName,
    this.pairedDevices = const [],
    this.v2AutoEnabled = true,
  });

  final bool enabled;
  final int port;
  final String deviceId;
  final String deviceName;
  final List<PairedDeviceRecord> pairedDevices;
  final bool v2AutoEnabled;

  ConnectConfig copyWith({
    bool? enabled,
    int? port,
    String? deviceId,
    String? deviceName,
    List<PairedDeviceRecord>? pairedDevices,
    bool? v2AutoEnabled,
  }) => ConnectConfig(
    enabled: enabled ?? this.enabled,
    port: port ?? this.port,
    deviceId: deviceId ?? this.deviceId,
    deviceName: deviceName ?? this.deviceName,
    pairedDevices: pairedDevices ?? this.pairedDevices,
    v2AutoEnabled: v2AutoEnabled ?? this.v2AutoEnabled,
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'port': port,
    'deviceId': deviceId,
    'deviceName': deviceName,
    'pairedDevices': pairedDevices.map((d) => d.toJson()).toList(),
    'v2AutoEnabled': v2AutoEnabled,
  };

  factory ConnectConfig.fromJson(
    Map<String, Object?> json, {
    required String fallbackId,
    required String fallbackName,
  }) {
    final parsedPaired = ((json['pairedDevices'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => PairedDeviceRecord.fromJson(e.cast<String, Object?>()))
        .toList();
    final hasV2Flag = json['v2AutoEnabled'] is bool;
    final rawEnabled = (json['enabled'] as bool?) ?? true;
    // One-time upgrade for untouched RC1 installs where Connect defaulted to OFF.
    final migratedEnabled = (!hasV2Flag && !rawEnabled && parsedPaired.isEmpty)
        ? true
        : rawEnabled;
    return ConnectConfig(
      enabled: migratedEnabled,
      port: ((json['port'] as num?)?.toInt() ?? ypmConnectDefaultPort).clamp(
        1024,
        65535,
      ),
      deviceId: ((json['deviceId'] as String?) ?? '').isNotEmpty
          ? json['deviceId'] as String
          : fallbackId,
      deviceName: ((json['deviceName'] as String?) ?? '').isNotEmpty
          ? json['deviceName'] as String
          : fallbackName,
      pairedDevices: parsedPaired,
      v2AutoEnabled: true,
    );
  }
}

/// Manages the cross-device Connect server, pinned TLS client, mDNS discovery,
/// peer dual-write arbitration, L1/L2/L3 handoff, and diagnostics for one app.
class ConnectController extends ChangeNotifier {
  ConnectController(this.app);

  static const String l3SourceId = 'connect_l3';
  static const MethodChannel _androidChannel = MethodChannel(
    'yesplaymusic/connect',
  );

  final AppState app;
  final DiagnosticLog diagnostics = DiagnosticLog(capacity: 50);
  final LocalMediaWhitelist mediaWhitelist = LocalMediaWhitelist();
  final HandoffGuard handoffGuard = HandoffGuard();
  final LoopbackTlsProxy loopbackProxy = LoopbackTlsProxy();

  PeerStateArbiter _arbiter = PeerStateArbiter(localDeviceId: 'pending');
  ConnectConfig config = ConnectConfig(
    enabled: !Platform.isIOS,
    port: ypmConnectDefaultPort,
    deviceId: 'pending',
    deviceName: _defaultDeviceName(),
  );
  SelfSignedTlsIdentity? identity;
  PairingManager? _pairingManager;
  ConnectServer? _server;
  ConnectClient? _client;
  ConnectCalibrationTransport? _calibration;
  ConnectMdnsDiscovery? _discovery;
  Future<void> _serviceTransition = Future<void>.value();
  int _serviceGeneration = 0;
  MethodChannel? _multicastChannel;

  bool _initialized = false;
  bool _initializing = false;
  bool _disposed = false;
  bool _suppressLocalEmit = false;
  bool _suppressRemoteIntercept = false;
  String? _activeOutputPeerId;
  bool _wasLocalPlaying = false;
  final Map<String, bool> _lastPeerPlaying = {};
  final Map<String, String> _lastPeerTrackKey = {};
  int _lastQueueReqVersion = -1;
  int _lastQueueReqAtMs = 0;
  final List<String> _l3TempCoverFiles = [];
  MethodChannel? _nativeChannel;
  ({String? peerId, int volume, bool muted})? _lastVolumeMode;
  Timer? _volumeModeRetry;
  bool _firewallAllowed = true;
  String _firewallHint = '';
  String _statusMessage = '';
  String _lastHandoffTier = '';
  bool _isRemoteL3Playback = false;
  List<String> candidateHosts = const [];
  List<DiscoveredPeer> discoveredPeers = const [];
  List<ConnectedPeerSession> serverPeers = const [];
  PlaybackSnapshot? remoteSnapshot;
  PeerLibraryHandler? libraryHandler;
  VoidCallback? onCompanionChanged;
  final _companionStates = Expando<PlaybackSnapshot>();
  NegotiatedSession? _outboundSession;
  final _libraryRequests =
      <
        String,
        ({NegotiatedSession session, Completer<Map<String, Object?>> reply})
      >{};
  bool clientConnected = false;
  PairedDeviceRecord? activeRemotePeer;
  IncomingPairRequest? activePairPrompt;
  int lastRttMs = 0;

  bool _userDisconnected = false;
  bool _autoConnecting = false;
  bool _appInBackground = false;
  bool _watchActive = false;
  Future<void>? _restoringPeer;
  int _restoreGeneration = 0;
  final _lastRestore = Stopwatch();
  int _progressUiWatchers = 0;
  Timer? _pairPromptTimer;
  Timer? _autoReconnectTimer;

  final Map<String, String> _l3StreamUrls = {};
  final Map<String, String> _l3StreamTypes = {};
  final Map<String, String> _l3Lyrics = {};
  final Map<String, String> _pluginRelaySources = {};
  final Map<String, ({List<Track> queue, int index})> _pluginRelaySongs = {};
  bool _pluginRelayBusy = false;

  final Map<String, Set<String>> _offeredRoutes = {};
  final Map<String, m.Track> _l1TrackCache = {};

  Timer? _seekThrottle;
  Timer? _driftTimer;
  Timer? _interpTimer;
  int _queueVersion = 0;
  String _lastQueueSig = '';
  String _lastBroadcastSig = '';
  double _lastPositionSent = -1;
  int _lastPositionSentAtMs = 0;

  bool get initialized => _initialized;
  bool get isServerRunning => _server?.isRunning ?? false;
  int get listeningPort => _server?.port ?? 0;
  String get pairingCode => _pairingManager?.activeCode ?? '';
  String get fingerprintShort => identity?.shortFingerprint ?? '';
  String get fingerprintFull => identity?.fingerprintSha256 ?? '';
  String get statusMessage => _statusMessage;
  String get lastHandoffTier => _lastHandoffTier;
  bool get isRemoteL3Playback => _isRemoteL3Playback;
  bool get firewallAllowed => _firewallAllowed;
  String get firewallHint => _firewallHint;
  String get mdnsStatus => _discovery == null
      ? 'stopped'
      : _discovery!.isRunning
      ? 'running'
      : (_discovery!.lastError.isNotEmpty ? _discovery!.lastError : 'idle');

  List<PairedDeviceRecord> get pairedDevices =>
      _pairingManager?.devices ?? config.pairedDevices;

  void Function(NegotiatedSession, ConnectMessage)? onCalibrationMessage;

  ConnectCalibrationTransport? get _activeCalibration =>
      !_disposed && config.enabled ? _calibration : null;

  Map<NegotiatedSession, String> get calibrationPeers =>
      _activeCalibration?.peers ?? const {};

  bool sendCalibration(NegotiatedSession session, ConnectMessage msg) =>
      _activeCalibration?.send(session, msg) ?? false;

  bool get isAnyPeerConnected => clientConnected || serverPeers.isNotEmpty;
  bool get isInterpTimerRunning => _interpTimer != null;
  bool get isDiscoveryLowPower => _discovery?.isLowPower ?? false;
  bool get suppressRemoteIntercept => _suppressRemoteIntercept;

  /// True when the active Spotify Connect output device is the connected peer.
  bool get isControllingRemote =>
      isAnyPeerConnected &&
      _activeOutputPeerId != null &&
      _activeOutputPeerId == connectedPeerId;

  /// True when the main player bar / Now Playing should display the remote track.
  bool get shouldShowRemotePlayer =>
      isControllingRemote && remoteSnapshot?.currentTrack != null;

  /// Pause keeps the remote session. Clearing its queue releases the phone's
  /// volume keys even when the peer stays selected for future playback.
  bool get shouldInterceptAndroidVolume =>
      !_disposed && shouldShowRemotePlayer && !app.playing;

  String get remoteDeviceLabel =>
      connectedPeerName ?? ExtStrings.of(app.lang).connectRemoteFallback;
  ConnectTrackRef? get remoteTrack => remoteSnapshot?.currentTrack;
  bool get remotePlaying => remoteSnapshot?.playing ?? false;
  double get remotePositionSec => interpolatedRemotePositionMs / 1000.0;
  double get remoteDurationSec => (remoteSnapshot?.durationMs ?? 0) / 1000.0;
  double get remoteProgress => remoteDurationSec > 0
      ? (remotePositionSec / remoteDurationSec).clamp(0.0, 1.0)
      : 0.0;
  double get remoteVolume => (remoteSnapshot?.volume ?? 0.5).clamp(0.0, 1.0);
  bool get remoteMuted => remoteSnapshot?.muted == true || remoteVolume == 0;
  double get remoteEffectiveVolume => remoteMuted ? 0.0 : remoteVolume;
  bool get remoteShuffle => remoteSnapshot?.shuffle ?? false;
  List<ConnectTrackRef> get remoteQueue => remoteSnapshot?.queue ?? const [];
  int get remoteQueueIndex => remoteSnapshot?.queueIndex ?? 0;
  LoopMode get remoteRepeatMode =>
      switch (remoteSnapshot?.repeatMode ?? ConnectRepeatMode.off) {
        ConnectRepeatMode.all => LoopMode.all,
        ConnectRepeatMode.one => LoopMode.one,
        ConnectRepeatMode.off => LoopMode.off,
      };

  PairedDeviceRecord? get _outputPeer =>
      serverPeers
          .where((p) => p.record.deviceId == _activeOutputPeerId)
          .firstOrNull
          ?.record ??
      activeRemotePeer ??
      serverPeers.firstOrNull?.record;

  String? get connectedPeerId => _outputPeer?.deviceId;

  String? get connectedPeerName => _outputPeer?.deviceName;

  Set<String> get onlineDeviceIds => {
    for (final p in discoveredPeers) p.deviceId,
    if (activeRemotePeer != null) activeRemotePeer!.deviceId,
    for (final s in serverPeers) s.record.deviceId,
  };

  List<DiscoveredPeer> get unpairedDiscoveredPeers {
    final pairedIds = {for (final d in pairedDevices) d.deviceId};
    return discoveredPeers
        .where((p) => !pairedIds.contains(p.deviceId))
        .toList(growable: false);
  }

  List<PairedDeviceRecord> get sortedPairedDevices {
    final online = onlineDeviceIds;
    final activeId = connectedPeerId;
    int rank(PairedDeviceRecord d) {
      if (d.deviceId == activeId) return 0;
      if (online.contains(d.deviceId)) return 1;
      return 2;
    }

    final list = List<PairedDeviceRecord>.of(pairedDevices);
    list.sort((a, b) {
      final ra = rank(a);
      final rb = rank(b);
      if (ra != rb) return ra.compareTo(rb);
      return a.deviceName.compareTo(b.deviceName);
    });
    return list;
  }

  Set<ConnectCapability> get _localCapabilities => {
    ConnectCapability.pluginDirect,
    ConnectCapability.pluginRelay,
    ConnectCapability.crossSourceSearch,
    ConnectCapability.l3Stream,
    ConnectCapability.artworkProxy,
    ConnectCapability.lyricsProxy,
    ConnectCapability.remoteVolume,
    if (Platform.isIOS) ...{
      ConnectCapability.roomCalibration,
      ConnectCapability.roomCalibrationMicrophone,
    },
    if (libraryHandler != null) ConnectCapability.playlistLibrary,
  };

  Directory get _connectDir =>
      Directory(p.join(AppState.supportDir(), 'connect'));
  File get _configFile => File(p.join(_connectDir.path, 'config.json'));

  String? resolveL3StreamUrl(String streamKey) => _l3StreamUrls[streamKey];
  String resolveL3StreamType(String streamKey) =>
      _l3StreamTypes[streamKey] ?? 'flac';
  String? resolveL3Lyrics(String streamKey) => _l3Lyrics[streamKey];

  static String _streamTypeFromMimeOrPath(String mimeType, String streamPath) {
    final m = mimeType.toLowerCase();
    if (m.contains('mpeg') || m.contains('mp3')) return 'mp3';
    if (m.contains('mp4') || m.contains('m4a') || m.contains('aac')) {
      return 'm4a';
    }
    if (m.contains('opus')) return 'opus';
    if (m.contains('ogg') || m.contains('vorbis')) return 'ogg';
    if (m.contains('wav')) return 'wav';
    if (m.contains('aiff')) return 'aiff';
    if (m.contains('flac')) return 'flac';
    final ext = p.extension(streamPath).toLowerCase().replaceFirst('.', '');
    if (ext.isNotEmpty) return ext;
    return 'flac';
  }

  /// Current estimated clock offset (`remoteMs - localMs`) from active Connect peer.
  int get clockOffsetMs => _client?.clockOffsetMs ?? 0;

  int get interpolatedRemotePositionMs {
    final s = remoteSnapshot;
    if (s == null) return 0;
    final adjustedNow = DateTime.now().millisecondsSinceEpoch + clockOffsetMs;
    return PeerStateArbiter.interpolatePositionMs(s, adjustedNow);
  }

  String? buildPairingUri() {
    final id = identity;
    final pm = _pairingManager;
    final port = listeningPort;
    if (id == null || pm == null || port <= 0 || candidateHosts.isEmpty) {
      return null;
    }
    if (!pm.hasValidCode) pm.rotateCode();
    return PairingPayload(
      hosts: candidateHosts,
      port: port,
      fingerprintSha256: id.fingerprintSha256,
      code: pm.activeCode,
      deviceId: config.deviceId,
      deviceName: config.deviceName,
    ).toUriString();
  }

  Future<void> init({bool loopbackOnly = false}) async {
    if (_initialized || _initializing || _disposed) return;
    _initializing = true;
    try {
      await _connectDir.create(recursive: true);
      config = await _loadConfig();
      _arbiter = PeerStateArbiter(localDeviceId: config.deviceId);
      identity = await SelfSignedTlsIdentity.loadOrCreate(_connectDir);
      _pairingManager = PairingManager(initialDevices: config.pairedDevices);
      _pairingManager!.rotateCode();
      candidateHosts = loopbackOnly
          ? [InternetAddress.loopbackIPv4.address]
          : await listCandidateAddresses();
      if (_disposed) return;

      _server = ConnectServer(
        identity: identity!,
        pairingManager: _pairingManager!,
        mediaWhitelist: mediaWhitelist,
        deviceId: config.deviceId,
        deviceName: config.deviceName,
        // Only this server can serve plugin-backed routes. The outbound
        // desktop client still uses the original direct-source negotiation.
        capabilities: {
          ..._localCapabilities,
          ConnectCapability.tvPlugin,
          if (Platform.isMacOS || Platform.isIOS || Platform.isAndroid)
            ConnectCapability.pluginRelay,
          if (Platform.isMacOS || Platform.isIOS || Platform.isAndroid)
            ConnectCapability.rawPush,
        },
        diagnostics: diagnostics,
        onSnapshotRequested: buildLocalSnapshot,
        onMessage: _handleServerMessage,
        onPeersChanged: (peers) {
          if (_disposed) return;
          final previousPeerId = connectedPeerId;
          for (final previous in serverPeers) {
            if (!peers.contains(previous)) {
              _pendingInstall.remove(previous);
              _installWaiters.remove(previous)?.complete(false);
              _batchSyncing.remove(previous);
              _installResult.remove(previous.record.deviceId);
              _sessionTVs.remove(previous);
              _releaseOfferedRoutes(previous.record.deviceId);
            }
          }
          serverPeers = peers;
          _clearChangedPeer(previousPeerId);
          _expireLibraryRequests();
          onCompanionChanged?.call();
          if (peers.isNotEmpty) {
            _ensureTimersRunning();
          } else if (!clientConnected) {
            _activeOutputPeerId = null;
          }
          _syncPowerProfile();
          _syncInterpTimer();
          unawaited(_syncAndroidRemoteVolume());
          _notify();
        },
        onPairRequested: _onIncomingPairRequested,
        onDevicePaired: _onRemoteDevicePaired,
      );

      _client = ConnectClient(
        deviceId: config.deviceId,
        deviceName: config.deviceName,
        capabilities: _localCapabilities,
        diagnostics: diagnostics,
        onMessage: _handleClientMessage,
        onConnectionChanged: _onClientConnectionChanged,
        onRttUpdated: (rtt) {
          lastRttMs = rtt;
          _notify();
        },
      );

      _calibration = ConnectCalibrationTransport(_client!, _server!);
      _discovery = ConnectMdnsDiscovery(
        localDeviceId: config.deviceId,
        onPeersChanged: _onDiscoveredPeersChanged,
      );
      _syncPowerProfile();

      if (Platform.isAndroid) {
        attachAndroidVolumeChannel(_androidChannel);
      } else if (Platform.isWindows) {
        unawaited(_checkWindowsFirewall());
      }

      app.addListener(_onAppStateChanged);
      _initialized = true;

      if (config.enabled && loopbackOnly) {
        await _server!.start(
          port: 0,
          bindAddress: InternetAddress.loopbackIPv4,
        );
      } else if (config.enabled) {
        await startService();
      }
      _notify();
    } catch (e) {
      diagnostics.add('E', 'init', 'Connect init failed: $e');
      _statusMessage = 'Init error: $e';
      _notify();
    } finally {
      _initializing = false;
    }
  }

  Future<ConnectConfig> _loadConfig() async {
    final fallbackId = _randomId(
      Platform.isIOS
          ? 'ios'
          : Platform.isAndroid
          ? 'android'
          : 'desktop',
    );
    final fallbackName = Platform.isAndroid
        ? 'Android Phone'
        : Platform.isIOS
        ? 'Sonara · iOS'
        : Platform.localHostname.isNotEmpty
        ? Platform.localHostname
        : 'Desktop Player';
    try {
      if (await _configFile.exists()) {
        final raw = await _configFile.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return ConnectConfig.fromJson(
            decoded.cast<String, Object?>(),
            fallbackId: fallbackId,
            fallbackName: fallbackName,
          );
        }
      }
    } catch (e) {
      diagnostics.add('W', 'config', 'Failed to read config: $e');
    }
    return ConnectConfig(
      // Wait until the user opts into local network access on iOS.
      enabled: !Platform.isIOS,
      port: ypmConnectDefaultPort,
      deviceId: fallbackId,
      deviceName: fallbackName,
      v2AutoEnabled: true,
    );
  }

  Future<void> _saveConfig() async {
    try {
      config = config.copyWith(pairedDevices: pairedDevices);
      await _connectDir.create(recursive: true);
      await _configFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(config.toJson()),
      );
    } catch (e) {
      diagnostics.add('W', 'config', 'Failed to save config: $e');
    }
  }

  Future<void> setEnabled(bool enabled) async {
    config = config.copyWith(enabled: enabled);
    _syncPowerProfile();
    await _saveConfig();
    if (_disposed || config.enabled != enabled) return;
    if (enabled) {
      await startService();
    } else {
      await stopService();
    }
    _notify();
  }

  Future<void> setDeviceName(String name) async {
    final clean = name.trim();
    if (clean.isEmpty) return;
    config = config.copyWith(deviceName: clean);
    await _saveConfig();
    _notify();
  }

  Future<void> setPort(int port) async {
    final clamped = port.clamp(1024, 65535);
    config = config.copyWith(port: clamped);
    await _saveConfig();
    if (!_disposed && isServerRunning && config.port == clamped) {
      await stopService();
      // A second edit during shutdown should bind the latest configured port.
      if (!_disposed && config.enabled) await startService();
    }
    _notify();
  }

  void rotatePairingCode() {
    _pairingManager?.rotateCode();
    if (activePairPrompt != null && _pairingManager != null) {
      final prev = activePairPrompt!;
      activePairPrompt = IncomingPairRequest(
        deviceId: prev.deviceId,
        deviceName: prev.deviceName,
        remoteIp: prev.remoteIp,
        code: _pairingManager!.activeCode,
        expiresAtMs: _pairingManager!.activeCodeExpiresAtMs,
      );
      _schedulePairPromptExpiry(activePairPrompt!.expiresAtMs);
    }
    _notify();
  }

  void dismissPairPrompt({bool reject = false}) {
    _pairPromptTimer?.cancel();
    _pairPromptTimer = null;
    activePairPrompt = null;
    if (reject) {
      _pairingManager?.rotateCode();
    }
    _notify();
  }

  void _onIncomingPairRequested(IncomingPairRequest prompt) {
    if (_disposed) return;
    activePairPrompt = prompt;
    _schedulePairPromptExpiry(prompt.expiresAtMs);
    _notify();
  }

  void _schedulePairPromptExpiry(int expiresAtMs) {
    _pairPromptTimer?.cancel();
    final delayMs = (expiresAtMs - DateTime.now().millisecondsSinceEpoch).clamp(
      1000,
      600000,
    );
    _pairPromptTimer = Timer(Duration(milliseconds: delayMs), () {
      activePairPrompt = null;
      _notify();
    });
  }

  void _onRemoteDevicePaired(PairedDeviceRecord record) {
    if (_disposed) return;
    _pairPromptTimer?.cancel();
    _pairPromptTimer = null;
    activePairPrompt = null;
    _userDisconnected = false;
    _syncPowerProfile();
    unawaited(_saveConfig());
    _statusMessage = ExtStrings.of(app.lang)
        .connectRememberedToast(record.deviceName);
    _notify();
  }

  Timer? _listenerTimer;
  Future<void>? _repairing;
  Future<void> ensureListener() {
    if (!(Platform.isIOS || Platform.isAndroid) ||
        !config.enabled ||
        _disposed ||
        _appInBackground) {
      return Future.value();
    }
    final generation = _serviceGeneration;
    bool live() =>
        !_disposed &&
        config.enabled &&
        !_appInBackground &&
        generation == _serviceGeneration;
    return _repairing ??=
        _serializeService(() async {
              final server = _server;
              if (server == null || !live()) return;
              if (server.isRunning) {
                for (var attempt = 0; attempt < 2; attempt++) {
                  if (await ConnectClient.checkHealth(
                    host: '127.0.0.1',
                    port: server.port,
                    expectedFingerprintSha256:
                        server.identity.fingerprintSha256,
                  )) {
                    return;
                  }
                  if (!live()) return;
                  await Future<void>.delayed(const Duration(milliseconds: 250));
                }
              }
              if (!live()) return;
              _discovery?.stop();
              await server.stop();
              if (live()) await _startService(generation);
            })
            .catchError((Object error) {
              diagnostics.add(
                'W',
                'server',
                'Listener recovery failed: $error',
              );
            })
            .whenComplete(() => _repairing = null);
  }

  void triggerDiscoveryScan() {
    unawaited(ensureListener());
    unawaited(
      refreshAddresses().then((_) {
        if (!_disposed && config.enabled) _discovery?.sendProbeNow();
      }),
    );
    unawaited(_restorePeer());
  }

  bool get _mayRestore =>
      _initialized &&
      !_disposed &&
      config.enabled &&
      !_userDisconnected &&
      (!_appInBackground || _watchActive) &&
      pairedDevices.isNotEmpty;

  // iOS can resume the watch bridge without delivering a LAN beacon. Verify
  // the saved address first so an absent computer does not start a permanent
  // reconnect loop. Connecting here never selects an output or hands off audio.
  Future<void> _restorePeer() {
    if (!_mayRestore) return Future.value();
    return _restoringPeer ??= _resumeConnection(_restoreGeneration)
        .whenComplete(() => _restoringPeer = null);
  }

  Future<void> _resumeConnection(int generation) async {
    final client = _client;
    if (client == null) return;
    await client.checkAfterResume();
    bool canDial() =>
        generation == _restoreGeneration &&
        _mayRestore &&
        !isAnyPeerConnected &&
        !_autoConnecting &&
        !client.isConnecting;
    if (!canDial()) return;
    final candidates =
        pairedDevices
            .where(
              (p) =>
                  p.hosts.isNotEmpty &&
                  p.token.isNotEmpty &&
                  p.fingerprintSha256.length == 64,
            )
            .toList()
          ..sort((a, b) => b.pairedAtMs.compareTo(a.pairedAtMs));
    if (candidates.isEmpty) return;
    _lastRestore
      ..reset()
      ..start();
    final preferred = candidates.firstWhere(
      (p) => p.deviceId == client.activePeer?.deviceId,
      orElse: () => candidates.first,
    );
    final available = await ConnectClient.checkHealth(
      host: preferred.hosts.first,
      port: preferred.port,
      expectedFingerprintSha256: preferred.fingerprintSha256,
    );
    if (!available || !canDial()) return;
    await _autoConnect(preferred);
  }

  Future<void> _autoConnect(PairedDeviceRecord peer) async {
    final current = pairedDevices
        .where(
          (p) =>
              p.deviceId == peer.deviceId &&
              p.token == peer.token &&
              p.fingerprintSha256 == peer.fingerprintSha256,
        )
        .firstOrNull;
    if (current == null || _client?.isConnecting == true) return;
    _autoConnecting = true;
    try {
      await connectToPeer(current);
    } finally {
      _autoConnecting = false;
    }
  }

  // Keep the iOS background request alive through a short reconnect. If the
  // Mac is away, return the phone promptly. A later helloAck triggers a push.
  Future<void> prepareWatchSnapshot() async {
    if (!_watchActive || !_mayRestore) return;
    if (_restoringPeer == null &&
        !isAnyPeerConnected &&
        _lastRestore.isRunning &&
        _lastRestore.elapsed < const Duration(seconds: 8)) {
      return;
    }
    await _restorePeer()
        .then((_) async {
          // The WebSocket upgrade precedes the helloAck carrying the player.
          for (
            var i = 0;
            i < 12 && clientConnected && _outboundSession == null;
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
        })
        .timeout(const Duration(milliseconds: 1250), onTimeout: () {});
  }

  void _onDiscoveredPeersChanged(List<DiscoveredPeer> peers) {
    if (_disposed) return;
    discoveredPeers = peers;
    var updatedAny = false;
    PairedDeviceRecord? autoReconnectTarget;

    for (final p in peers) {
      PairedDeviceRecord? match;
      for (final d in pairedDevices) {
        if (d.deviceId == p.deviceId &&
            d.fingerprintSha256.toLowerCase() ==
                p.fingerprintSha256.toLowerCase()) {
          match = d;
          break;
        }
      }
      if (match == null) continue;
      final mergedHosts = <String>[...p.hosts, ...match.hosts]
          .where(
            (h) =>
                h.isNotEmpty && !isExcludedAddress(h, isIpv6: h.contains(':')),
          )
          .toSet()
          .take(6)
          .toList();
      final changed =
          match.deviceName != p.deviceName ||
          match.port != p.port ||
          !listEquals(match.hosts, mergedHosts);
      final updated = changed
          ? PairedDeviceRecord(
              deviceId: match.deviceId,
              deviceName: p.deviceName.isNotEmpty
                  ? p.deviceName
                  : match.deviceName,
              hosts: mergedHosts.isNotEmpty ? mergedHosts : match.hosts,
              port: p.port > 0 ? p.port : match.port,
              fingerprintSha256: match.fingerprintSha256,
              token: match.token,
              pairedAtMs: match.pairedAtMs,
            )
          : match;
      if (changed) {
        _pairingManager?.upsertDevice(updated);
        updatedAny = true;
      }
      autoReconnectTarget ??= updated;
    }

    if (updatedAny) {
      unawaited(_saveConfig());
    }
    if (autoReconnectTarget != null &&
        config.enabled &&
        _autoReconnectTimer?.isActive != true &&
        !isAnyPeerConnected &&
        !_userDisconnected &&
        !_autoConnecting) {
      final target = autoReconnectTarget;
      final initiateImmediately =
          config.deviceId.compareTo(target.deviceId) < 0;
      _autoReconnectTimer = Timer(
        Duration(milliseconds: initiateImmediately ? 150 : 2500),
        () {
          if (_disposed ||
              !config.enabled ||
              isAnyPeerConnected ||
              _userDisconnected ||
              _autoConnecting) {
            return;
          }
          unawaited(_autoConnect(target));
        },
      );
    }
    _notify();
  }

  /// Triggers an AirPlay-style PIN prompt on a discovered peer.
  /// Returns `null` on success, or an error description on failure.
  Future<String?> requestPairWithDiscovered(DiscoveredPeer peer) async {
    try {
      if (!_initialized) await init();
      await ConnectClient.requestPairingPrompt(
        hosts: peer.hosts,
        port: peer.port,
        expectedFingerprintSha256: peer.fingerprintSha256,
        localDeviceId: config.deviceId,
        localDeviceName: config.deviceName,
      );
      return null;
    } catch (e) {
      diagnostics.add(
        'W',
        'pair',
        'PIN request failed for ${peer.deviceName}: $e',
      );
      return '$e';
    }
  }

  /// Completes pairing with a discovered peer using the 6-digit PIN shown on its screen.
  Future<PairedDeviceRecord?> pairWithDiscoveredPin(
    DiscoveredPeer peer,
    String pin,
  ) => pairManual(
    hosts: peer.hosts,
    port: peer.port,
    fingerprintSha256: peer.fingerprintSha256,
    code: pin,
  );

  /// Spotify Connect-style one-tap switch to a paired peer.
  Future<void> switchOutputToPeer(PairedDeviceRecord peer) async {
    _userDisconnected = false;
    final onlineMatch = discoveredPeers
        .where((p) => p.deviceId == peer.deviceId)
        .firstOrNull;
    final target = onlineMatch == null
        ? peer
        : PairedDeviceRecord(
            deviceId: peer.deviceId,
            deviceName: peer.deviceName,
            hosts: {...onlineMatch.hosts, ...peer.hosts}.toList(),
            port: onlineMatch.port > 0 ? onlineMatch.port : peer.port,
            fingerprintSha256: peer.fingerprintSha256,
            token: peer.token,
            pairedAtMs: peer.pairedAtMs,
          );
    // A receiver such as Apple TV connects to our server and does not
    // expose a Connect server of its own.
    bool connected() =>
        activeRemotePeer?.deviceId == target.deviceId ||
        serverPeers.any(
          (p) =>
              p.record.deviceId == target.deviceId &&
              p.socket.readyState == WebSocket.open,
        );
    if (!connected()) {
      if (!target.isAppleTVReceiver && target.fingerprintSha256.length != 64) {
        _statusMessage = 'Waiting for ${target.deviceName} to reconnect';
        _notify();
        return;
      }
      await connectToPeer(target);
      for (var i = 0; i < 40 && !connected(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    if (connected()) {
      _activeOutputPeerId = target.deviceId;
      _syncInterpTimer();
      unawaited(_syncAndroidRemoteVolume());
      if (app.playing ||
          (app.hasQueue && !(remoteSnapshot?.playing ?? false))) {
        await handoffToActivePeer(targetPeer: target);
      } else {
        _notify();
      }
    } else {
      _notify();
    }
  }

  /// Switches playback back to this device when a remote peer is playing.
  void switchOutputToThisDevice() {
    final shouldPull =
        remoteSnapshot?.currentTrack != null && isAnyPeerConnected;
    if (shouldPull) {
      requestRemotePullHandoff();
    }
    _activeOutputPeerId = null;
    app.restoreSystemVolume();
    _syncInterpTimer();
    unawaited(_syncAndroidRemoteVolume());
    _notify();
  }

  Future<void> refreshAddresses() async {
    candidateHosts = await listCandidateAddresses();
    if (Platform.isWindows) {
      await _checkWindowsFirewall();
    }
    _notify();
  }

  @visibleForTesting
  void debugAttachService(
    ConnectServer server,
    ConnectMdnsDiscovery discovery,
  ) {
    _server = server;
    _discovery = discovery;
  }

  // The native lock is not reference counted. A late stop must finish before
  // another start can acquire the lock and bind the same discovery sockets.
  Future<void> _serializeService(Future<void> Function() change) {
    final operation = _serviceTransition.then((_) => change());
    _serviceTransition = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> startService() {
    final generation = _serviceGeneration;
    return _serializeService(() => _startService(generation));
  }

  Future<void> _startService(int generation) async {
    bool cancelled() => _disposed || generation != _serviceGeneration;
    final server = _server;
    final discovery = _discovery;
    if (cancelled() || server == null || discovery == null) return;
    try {
      candidateHosts = await listCandidateAddresses();
      if (cancelled()) return;
      final boundPort = await server.start(port: config.port);
      if (cancelled()) return;
      final channel = _nativeChannel;
      if (channel != null) {
        if (_multicastChannel == null) {
          try {
            if (await channel.invokeMethod<bool>('acquireMulticastLock') ==
                true) {
              _multicastChannel = channel;
            }
          } catch (_) {}
        }
        if (cancelled()) return;
        try {
          await channel.invokeMethod('ensureForeground');
        } catch (_) {}
        if (cancelled()) return;
      }
      // The app may have gone into the background before discovery existed.
      _syncPowerProfile();
      await discovery.start(
        deviceName: config.deviceName,
        hostProvider: () =>
            candidateHosts.isNotEmpty ? candidateHosts.first : '',
        hostsProvider: () => candidateHosts,
        portProvider: () => boundPort,
        fingerprintSha256: server.identity.fingerprintSha256,
      );
      if (cancelled()) return;
      _ensureTimersRunning();
      _statusMessage = 'Running on port $boundPort';
      if (channel == null && Platform.isWindows) {
        unawaited(_checkWindowsFirewall());
      }
      if (Platform.isIOS || _watchActive) unawaited(_restorePeer());
    } catch (e) {
      diagnostics.add('E', 'server', 'Start failed: $e');
      _statusMessage = 'Start failed: $e';
    } finally {
      if (cancelled() || !discovery.isRunning) await _releaseMulticastLock();
    }
    _notify();
  }

  Future<void> _releaseMulticastLock() async {
    final channel = _multicastChannel;
    if (channel == null) return;
    _multicastChannel = null;
    try {
      await channel.invokeMethod('releaseMulticastLock');
    } catch (_) {}
  }

  Future<void> stopService() {
    _serviceGeneration++;
    return _serializeService(_stopService);
  }

  Future<void> _stopService() async {
    _restoreGeneration++;
    _stopTimers();
    _pairPromptTimer?.cancel();
    _autoReconnectTimer?.cancel();
    _discovery?.stop();
    await _releaseMulticastLock();
    await _client?.disconnect(suppressCallback: _disposed);
    await _server?.stop();
    _activeOutputPeerId = null;
    await _syncAndroidRemoteVolume();
    _statusMessage = 'Stopped';
    _notify();
  }

  /// Attaches an active Connect progress UI viewer (enables 500ms interpolation).
  void attachProgressUi() {
    _progressUiWatchers++;
    _syncInterpTimer();
  }

  /// Detaches a Connect progress UI viewer (stops 500ms timer when 0 watchers remain).
  void detachProgressUi() {
    if (_progressUiWatchers > 0) _progressUiWatchers--;
    _syncInterpTimer();
  }

  /// Adjusts background discovery backoff and timers when the window/app hides or resumes.
  void setAppBackgrounded(bool backgrounded) {
    if (_appInBackground == backgrounded) return;
    _appInBackground = backgrounded;
    if (backgrounded) {
      _listenerTimer?.cancel();
      _listenerTimer = null;
    } else {
      _ensureTimersRunning();
      unawaited(ensureListener());
    }
    if (Platform.isIOS) {
      for (final peer in serverPeers) {
        if (!peer.negotiated.supports(ConnectCapability.tvPlugin)) continue;
        _server?.sendTo(
          peer.record.deviceId,
          ConnectMessage(
            type: ConnectMessageType.tvPlugin,
            id: _randomId('scene'),
            payload: {'action': 'scene', 'background': backgrounded},
          ),
        );
      }
    }
    if (!backgrounded && shouldInterceptAndroidVolume) {
      _lastVolumeMode = null;
      unawaited(_syncAndroidRemoteVolume());
    }
    _syncPowerProfile();
    _syncDriftTimer();
    _syncInterpTimer();
    if (!backgrounded) unawaited(_restorePeer());
  }

  // A watch request can wake the phone before its first scene lifecycle event.
  // Only discovery needs to be active. UI timers still follow the phone.
  void setWatchActive(bool active, {required bool background}) {
    if (_disposed) return;
    final waking = active && (!_watchActive || background != _appInBackground);
    _watchActive = active;
    if (_appInBackground != background) {
      setAppBackgrounded(background);
    } else {
      _syncPowerProfile();
    }
    if (waking) {
      if (_watchNeedsDiscovery) _discovery?.sendProbeNow();
      unawaited(_restorePeer());
    }
  }

  bool get _watchNeedsDiscovery =>
      _watchActive &&
      config.enabled &&
      !_userDisconnected &&
      !isAnyPeerConnected &&
      pairedDevices.isNotEmpty;

  void _syncPowerProfile() {
    final connected = isAnyPeerConnected;
    _discovery?.setLowPowerMode(
      (_appInBackground && !_watchNeedsDiscovery) || connected,
    );
    _discovery?.setPaused(
      (_appInBackground && !_watchNeedsDiscovery) && !connected,
    );
  }

  void _syncInterpTimer() {
    final shouldRun =
        !_appInBackground &&
        isAnyPeerConnected &&
        remoteSnapshot?.playing == true &&
        (_progressUiWatchers > 0 || shouldShowRemotePlayer);
    if (shouldRun) {
      _interpTimer ??= Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (!isAnyPeerConnected || remoteSnapshot?.playing != true) {
          _interpTimer?.cancel();
          _interpTimer = null;
          return;
        }
        _notify();
      });
    } else {
      _interpTimer?.cancel();
      _interpTimer = null;
    }
  }

  void _syncDriftTimer() {
    final shouldRun = app.playing && isAnyPeerConnected;
    if (shouldRun) {
      _driftTimer ??= Timer.periodic(const Duration(seconds: 6), (_) {
        if (!app.playing || !isAnyPeerConnected) {
          _driftTimer?.cancel();
          _driftTimer = null;
          return;
        }
        emitLocalState(force: true);
      });
    } else {
      _driftTimer?.cancel();
      _driftTimer = null;
    }
  }

  void _ensureTimersRunning() {
    if (Platform.isIOS && config.enabled && !_appInBackground) {
      _listenerTimer ??= Timer.periodic(
        const Duration(seconds: 30),
        (_) => unawaited(ensureListener()),
      );
    }
    _syncDriftTimer();
    _syncInterpTimer();
  }

  void _stopTimers() {
    _listenerTimer?.cancel();
    _listenerTimer = null;
    _driftTimer?.cancel();
    _driftTimer = null;
    _interpTimer?.cancel();
    _interpTimer = null;
    _seekThrottle?.cancel();
    _seekThrottle = null;
  }

  Future<PairedDeviceRecord?> pairWithUri(String rawUri) async {
    final payload = PairingPayload.tryParse(rawUri);
    if (payload == null) {
      _statusMessage = 'Invalid pairing URI';
      _notify();
      return null;
    }
    return pairManual(
      hosts: payload.hosts,
      port: payload.port,
      fingerprintSha256: payload.fingerprintSha256,
      code: payload.code,
    );
  }

  Future<PairedDeviceRecord?> pairManual({
    required List<String> hosts,
    required int port,
    required String fingerprintSha256,
    required String code,
  }) async {
    try {
      if (!_initialized) await init();
      _statusMessage = 'Pairing...';
      _notify();
      final record = await ConnectClient.pairWithHost(
        hosts: hosts,
        port: port,
        expectedFingerprintSha256: fingerprintSha256,
        code: code,
        localDeviceId: config.deviceId,
        localDeviceName: config.deviceName,
        localPort: listeningPort,
        localFingerprintSha256: identity!.fingerprintSha256,
        localHosts: candidateHosts,
      );
      _pairingManager!.upsertDevice(record);
      _userDisconnected = false;
      await _saveConfig();
      await connectToPeer(record);
      _statusMessage = 'Paired with ${record.deviceName}';
      _notify();
      return record;
    } catch (e) {
      diagnostics.add('E', 'pair', 'Manual pairing failed: $e');
      _statusMessage = 'Pairing failed: $e';
      _notify();
      return null;
    }
  }

  Future<void> connectToPeer(PairedDeviceRecord peer) async {
    if (peer.isAppleTVReceiver) {
      if (_disposed || !config.enabled) return;
      try {
        await ensureListener();
        _statusMessage = 'Connecting to ${peer.deviceName}...';
        _notify();
        final ok = await inviteTV(
          peer,
          config.deviceId,
          listeningPort,
          live: () =>
              !_disposed &&
              config.enabled &&
              pairedDevices.any(
                (p) => p.deviceId == peer.deviceId && p.token == peer.token,
              ),
          connected: () => _serverPeer(peer.deviceId)?.helloReceived == true,
        );
        if (_disposed) return;
        _statusMessage = ok
            ? 'Connected to ${peer.deviceName}'
            : 'Open Sonara on Apple TV and check the local network.';
      } catch (_) {
        _statusMessage = 'Apple TV connection failed';
      }
      if (!_disposed) _notify();
      return;
    }
    _restoreGeneration++;
    _autoReconnectTimer?.cancel();
    try {
      // ConnectClient suppresses the old socket's disconnect callback when
      // replacing it. Release its keys even if the next connection fails.
      if (clientConnected && activeRemotePeer?.deviceId != peer.deviceId) {
        _onClientConnectionChanged(false, activeRemotePeer);
      }
      _statusMessage = 'Connecting to ${peer.deviceName}...';
      _notify();
      final replacing =
          _client?.negotiated?.supports(ConnectCapability.roomCalibration) ??
          false;
      final pending = _client?.connect(peer);
      // connect() detaches the old socket synchronously, including when
      // reconnecting to the same device without an intervening disconnect.
      if (replacing) _notify();
      await pending;
    } catch (e) {
      diagnostics.add('W', 'client', 'Connect error: $e');
      _statusMessage = 'Connection failed: $e';
      _notify();
    }
  }

  // An explicit reconnect must not perform switchOutputToPeer's handoff.
  Future<void> reconnectToPeer(String id) async {
    if (_disposed ||
        !config.enabled ||
        (isAnyPeerConnected && !id.startsWith('tv-'))) {
      return;
    }
    final saved = pairedDevices.where((p) => p.deviceId == id).firstOrNull;
    if (saved == null) return;
    _userDisconnected = false;
    _syncPowerProfile();
    await connectToPeer(saved);
  }

  Future<void> disconnectClient() async {
    _restoreGeneration++;
    _userDisconnected = true;
    _syncPowerProfile();
    _autoReconnectTimer?.cancel();
    _autoReconnectTimer = null;
    final inboundIds = serverPeers.map((p) => p.record.deviceId).toList();
    await _client?.disconnect();
    for (final id in inboundIds) {
      await _server?.disconnectPeer(id);
    }
    await _cleanupL3Resources();
    remoteSnapshot = null;
    activeRemotePeer = null;
    clientConnected = false;
    _activeOutputPeerId = null;
    if (!app.playing) app.restoreSystemVolume();
    _lastQueueReqVersion = -1;
    _lastPeerPlaying.clear();
    _lastPeerTrackKey.clear();
    if (!isServerRunning) _stopTimers();
    await _syncAndroidRemoteVolume();
    _statusMessage = 'Disconnected';
    _notify();
  }

  Future<void> revokeDevice(String deviceId) async {
    _restoreGeneration++;
    if (activeRemotePeer?.deviceId == deviceId ||
        _client?.activePeer?.deviceId == deviceId) {
      await disconnectClient();
    }
    await _server?.disconnectPeer(deviceId);
    _lastPeerPlaying.remove(deviceId);
    _lastPeerTrackKey.remove(deviceId);
    _pairingManager?.revokeDevice(deviceId);
    _syncPowerProfile();
    await _saveConfig();
    _notify();
  }

  Future<bool> runLoopbackHealthCheck() async {
    final port = listeningPort;
    if (port <= 0 || identity == null) return false;
    final ok = await ConnectClient.checkHealth(
      host: '127.0.0.1',
      port: port,
      expectedFingerprintSha256: identity!.fingerprintSha256,
    );
    diagnostics.add(
      ok ? 'I' : 'W',
      'diag',
      'Loopback /health check on port $port: ${ok ? 'OK' : 'FAILED'}',
    );
    _notify();
    return ok;
  }

  /// Sends a remote control command to the connected peer.
  void sendRemoteCommand(
    ConnectCommandAction action, {
    Map<String, Object?> extra = const {},
  }) {
    _sendToActivePeer(_command(action, extra));
  }

  ConnectMessage _command(
    ConnectCommandAction action,
    Map<String, Object?> extra,
  ) => ConnectMessage(
    type: ConnectMessageType.command,
    id: _client?.nextId('cmd') ?? 'cmd',
    payload: {'action': action.name, ...extra},
  );

  /// Unlike the main player, a companion can browse every connected peer.
  /// Prefer one connection per device, and do not treat discovery as a session.
  Iterable<NegotiatedSession> get companionSessions sync* {
    final ids = {
      if (clientConnected && activeRemotePeer != null)
        activeRemotePeer!.deviceId,
      for (final peer in serverPeers) peer.record.deviceId,
    };
    for (final id in ids) {
      if (sessionForPeer(id) case final session?) yield session;
    }
  }

  String? get companionOutput => _activeOutputPeerId;

  NegotiatedSession? sessionForPeer(String id) {
    if (clientConnected &&
        _client?.isConnected == true &&
        _client?.activePeer?.deviceId == id &&
        _outboundSession?.peerDeviceId == id &&
        identical(_outboundSession, _client?.negotiated)) {
      return _outboundSession;
    }
    return serverPeers
        .where(
          (p) =>
              p.record.deviceId == id && p.socket.readyState == WebSocket.open,
        )
        .firstOrNull
        ?.negotiated;
  }

  PlaybackSnapshot? companionSnapshot(NegotiatedSession session) =>
      _companionStates[session];

  // Each peer has an independent revision sequence and clock. Capture before
  // the primary player's cross-device arbitration and omit queue contents.
  void _rememberCompanionState(
    PlaybackSnapshot state,
    ConnectedPeerSession? inbound,
  ) {
    if (libraryHandler == null) return;
    final session = inbound?.negotiated ?? _outboundSession;
    if (session == null ||
        state.originDeviceId != session.peerDeviceId ||
        (inbound != null && !serverPeers.contains(inbound))) {
      return;
    }
    final old = _companionStates[session];
    if (old != null &&
        (state.revision < old.revision ||
            (state.revision == old.revision &&
                state.timestampMs <= old.timestampMs))) {
      return;
    }
    _companionStates[session] = state.copyWith(
      positionCapturedAtMs: DateTime.now().millisecondsSinceEpoch,
      queue: const [],
    );
    onCompanionChanged?.call();
  }

  final _requestedInboundState = Expando<String>();

  /// Only the server sends its snapshot in the Connect handshake. When a
  /// paused desktop connects to us, request its state once per connection
  /// using the existing read-only queue request. Never switch outputs.
  void ensureInboundSnapshot() {
    for (final peer in serverPeers) {
      if (_companionStates[peer.negotiated] != null ||
          _requestedInboundState[peer] != null ||
          peer.socket.readyState != WebSocket.open) {
        continue;
      }
      final request = _randomId('watch-q');
      _requestedInboundState[peer] = request;
      _server?.sendTo(
        peer.record.deviceId,
        ConnectMessage(type: ConnectMessageType.queueRequest, id: request),
      );
    }
  }

  /// A companion may be controlling a different player from the phone's
  /// current output. Never use the active-output fallback for a named target.
  bool sendCommandToPeer(
    String id,
    ConnectCommandAction action,
    Map<String, Object?> extra,
  ) => _sendToPeer(id, _command(action, extra));

  bool _sendToPeer(String id, ConnectMessage message) {
    final session = sessionForPeer(id);
    if (session == null) return false;
    if (identical(session, _outboundSession)) {
      return _client!.send(message);
    }
    final server = _server;
    if (server == null) return false;
    server.sendTo(id, message);
    return true;
  }

  // Match a response to both the request and the live negotiated session.
  // A reconnect or a different peer must not complete an earlier request.
  Future<Map<String, Object?>> requestLibrary(
    NegotiatedSession session,
    Map<String, Object?> payload,
  ) async {
    final id = session.peerDeviceId;
    if (_disposed || !identical(sessionForPeer(id), session)) {
      return {'error': 'disconnected'};
    }
    if (!session.supports(ConnectCapability.playlistLibrary)) {
      return {'error': 'unsupported'};
    }
    if (_libraryRequests.length >= 8) return {'error': 'unavailable'};
    final message = ConnectMessage(
      type: ConnectMessageType.libraryRequest,
      id: _client?.nextId('library') ?? _randomId('library'),
      payload: payload,
    );
    final reply = Completer<Map<String, Object?>>();
    _libraryRequests[message.id] = (session: session, reply: reply);
    try {
      if (!_sendToPeer(id, message)) return {'error': 'disconnected'};
      return await reply.future.timeout(
        const Duration(seconds: 9),
        onTimeout: () => {'error': 'unavailable'},
      );
    } finally {
      _libraryRequests.remove(message.id);
    }
  }

  void _expireLibraryRequests() {
    for (final entry in _libraryRequests.values) {
      if (entry.reply.isCompleted) continue;
      final session = sessionForPeer(entry.session.peerDeviceId);
      if (_disposed || !identical(entry.session, session)) {
        entry.reply.complete({'error': 'disconnected'});
      }
    }
    _pluginRelaySources.clear();
    _pluginRelaySongs.clear();
  }

  /// Sends a command to the selected output peer only.
  ///
  /// A device may have an outgoing client connection and one or more incoming
  /// server connections at the same time. Commands must follow
  /// [_activeOutputPeerId] instead of whichever connection happens to be
  /// present first, otherwise a control can affect the wrong device or every
  /// incoming peer.
  void _sendToActivePeer(ConnectMessage msg) {
    final targetId = _activeOutputPeerId ?? connectedPeerId;
    if (targetId != null) {
      if (clientConnected && activeRemotePeer?.deviceId == targetId) {
        _client?.send(msg);
        return;
      }
      final peers = _server?.peers ?? const <ConnectedPeerSession>[];
      for (final peer in peers) {
        if (peer.record.deviceId == targetId) {
          _server?.sendTo(targetId, msg);
          return;
        }
      }
    }
    // Preserve the single-client fallback during connection setup, while
    // avoiding a broadcast when the selected peer cannot be found.
    if (clientConnected) {
      _client?.send(msg);
    } else {
      final peers = _server?.peers ?? const <ConnectedPeerSession>[];
      if (peers.length == 1) _server?.sendTo(peers.first.record.deviceId, msg);
    }
  }

  void _remoteCmd(
    ConnectCommandAction a, [
    Map<String, Object?> extra = const {},
  ]) {
    if (isAnyPeerConnected) sendRemoteCommand(a, extra: extra);
  }

  void remoteTogglePlay() => _remoteCmd(ConnectCommandAction.toggle);
  void remoteNext() => _remoteCmd(ConnectCommandAction.next);
  void remotePrev() => _remoteCmd(ConnectCommandAction.prev);

  void remoteSeek(double seconds) {
    if (!isAnyPeerConnected) return;
    final dur = remoteDurationSec;
    final clamped = dur > 0
        ? seconds.clamp(0.0, dur)
        : seconds.clamp(0.0, double.infinity);
    final now = DateTime.now().millisecondsSinceEpoch + clockOffsetMs;
    if (remoteSnapshot case final snap?) {
      remoteSnapshot = snap.copyWith(
        positionMs: (clamped * 1000).round(),
        positionCapturedAtMs: now,
      );
      _notify();
    }
    sendRemoteCommand(ConnectCommandAction.seek, extra: {'value': clamped});
  }

  void remoteSetVolume(double v) {
    if (!v.isFinite) return;
    final clamped = v.clamp(0.0, 1.0);
    _sendVolumeChange(
      ConnectCommandAction.setVolume,
      clamped,
      volume: clamped,
      muted: clamped == 0,
    );
  }

  /// Keep key repeats relative on the wire. An earlier snapshot can arrive
  /// between two key presses and is only a baseline for the local preview.
  void remoteVolumeBy(double delta) {
    if (!delta.isFinite || delta == 0 || (remoteMuted && delta < 0)) return;
    final step = delta.clamp(-1.0, 1.0);
    if (remoteMuted) {
      // Older peers apply deltas to their stored pre-mute volume. Start
      // explicitly at the first audible step before sending relative repeats.
      remoteSetVolume(step);
      return;
    }
    final next = (remoteEffectiveVolume + step).clamp(0.0, 1.0);
    _sendVolumeChange(
      ConnectCommandAction.volumeDelta,
      step,
      volume: next <= 1e-9 ? 0.0 : next,
      muted: next <= 1e-9,
    );
  }

  void remoteToggleMute() => _remoteSetMute(!remoteMuted);

  void _remoteSetMute(bool muted) {
    if (muted == remoteMuted) return;
    if (!muted && remoteVolume == 0) {
      remoteSetVolume(.1);
      return;
    }
    _sendVolumeChange(
      ConnectCommandAction.setMute,
      muted,
      volume: remoteVolume,
      muted: muted,
    );
  }

  void _sendVolumeChange(
    ConnectCommandAction action,
    Object value, {
    required double volume,
    required bool muted,
  }) {
    if (_disposed || !isAnyPeerConnected || connectedPeerId == null) return;
    if (_activeOutputPeerId != null && !isControllingRemote) return;
    sendRemoteCommand(action, extra: {'value': value});
    if (remoteSnapshot case final snap?) {
      remoteSnapshot = snap.copyWith(volume: volume, muted: muted);
      unawaited(_syncAndroidRemoteVolume());
      _notify();
    }
  }

  void remoteToggleShuffle() =>
      _remoteCmd(ConnectCommandAction.setShuffle, {'value': !remoteShuffle});

  void remoteToggleRepeat() {
    final next = switch (remoteRepeatMode) {
      LoopMode.off => ConnectRepeatMode.all,
      LoopMode.all => ConnectRepeatMode.one,
      LoopMode.one => ConnectRepeatMode.off,
    };
    _remoteCmd(ConnectCommandAction.setRepeat, {'value': next.name});
  }

  void remoteSetRepeatMode(LoopMode mode) =>
      _remoteCmd(ConnectCommandAction.setRepeat, {
        'value': switch (mode) {
          LoopMode.all => ConnectRepeatMode.all.name,
          LoopMode.one => ConnectRepeatMode.one.name,
          LoopMode.off => ConnectRepeatMode.off.name,
        },
      });

  void remoteCyclePlayMode() {
    if (!isAnyPeerConnected) return;
    if (remoteShuffle) {
      sendRemoteCommand(
        ConnectCommandAction.setShuffle,
        extra: {'value': false},
      );
      sendRemoteCommand(
        ConnectCommandAction.setRepeat,
        extra: {'value': ConnectRepeatMode.off.name},
      );
      return;
    }
    switch (remoteRepeatMode) {
      case LoopMode.off:
        sendRemoteCommand(
          ConnectCommandAction.setRepeat,
          extra: {'value': ConnectRepeatMode.all.name},
        );
      case LoopMode.all:
        sendRemoteCommand(
          ConnectCommandAction.setRepeat,
          extra: {'value': ConnectRepeatMode.one.name},
        );
      case LoopMode.one:
        sendRemoteCommand(
          ConnectCommandAction.setRepeat,
          extra: {'value': ConnectRepeatMode.off.name},
        );
        sendRemoteCommand(
          ConnectCommandAction.setShuffle,
          extra: {'value': true},
        );
    }
  }

  void remotePlayQueueAt(int index) =>
      _remoteCmd(ConnectCommandAction.playQueueAt, {'index': index});

  void ensureRemoteQueueRequested() {
    final snap = remoteSnapshot;
    if (!isAnyPeerConnected || snap == null || remoteQueue.isNotEmpty) return;
    if (snap.queueTotal <= 0) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (snap.queueVersion == _lastQueueReqVersion &&
        now - _lastQueueReqAtMs < 5000) {
      return;
    }
    _lastQueueReqVersion = snap.queueVersion;
    _lastQueueReqAtMs = now;
    requestRemoteQueue();
  }

  void requestRemoteQueue() {
    if (!isAnyPeerConnected) return;
    final msg = ConnectMessage(
      type: ConnectMessageType.queueRequest,
      id: _client?.nextId('q') ?? _randomId('q'),
    );
    _sendToActivePeer(msg);
  }

  Future<void> _cleanupL3Resources() async {
    loopbackProxy.clearRoutes();
    _l3StreamUrls.clear();
    _l3StreamTypes.clear();
    _l3Lyrics.clear();
    for (final path in List<String>.of(_l3TempCoverFiles)) {
      try {
        final f = File(path);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    _l3TempCoverFiles.clear();
  }

  ConnectedPeerSession? _serverPeer(String id) =>
      _server?.peers.where((p) => p.record.deviceId == id).firstOrNull;

  bool _needsPrivateSnapshot(ConnectedPeerSession? peer) =>
      peer != null &&
      (!peer.helloReceived ||
          peer.negotiated.supports(ConnectCapability.pluginRelay));

  final _sessionTVs = <ConnectedPeerSession>{};
  final _pendingInstall = <ConnectedPeerSession, String>{};
  final _installWaiters = <ConnectedPeerSession, Completer<bool>>{};
  final _batchSyncing = <ConnectedPeerSession>{};
  final _installResult = <String, bool>{};

  void _sendTVSyncOffer(
    ConnectedPeerSession peer, {
    bool explicitRequest = false,
  }) {
    final id = peer.record.deviceId;
    if (!identical(_relayPeer(id), peer) || !_sessionTVs.contains(peer)) return;
    final list = tvPlugins.where((p) => !p.relay).take(12).toList();
    if (list.isEmpty) {
      if (explicitRequest) {
        _server?.sendTo(
          id,
          ConnectMessage(
            type: ConnectMessageType.tvPlugin,
            id: _randomId('sync'),
            payload: const {'action': 'syncEmpty'},
          ),
        );
      }
      return;
    }
    _server?.sendTo(
      id,
      ConnectMessage(
        type: ConnectMessageType.tvPlugin,
        id: _randomId('sync'),
        payload: {
          'action': 'syncOffer',
          'plugins': [
            for (final p in list) {'id': p.id, 'name': p.name},
          ],
        },
      ),
    );
  }

  Future<void> _syncAllTVPlugins(ConnectedPeerSession peer) async {
    if (!_batchSyncing.add(peer)) return;
    try {
      final list = tvPlugins.where((p) => !p.relay).take(12).toList();
      var sentCount = 0;
      for (final item in list) {
        final id = peer.record.deviceId;
        if (!identical(_relayPeer(id), peer) || !_sessionTVs.contains(peer)) {
          break;
        }
        final waiter = Completer<bool>();
        _installWaiters[peer] = waiter;
        final started = await sendInstalledTVPlugin(peer, item.id);
        if (!started) {
          if (identical(_installWaiters[peer], waiter)) {
            _installWaiters.remove(peer);
          }
          continue;
        }
        final ok = await waiter.future.timeout(
          const Duration(seconds: 30),
          onTimeout: () => false,
        );
        if (ok) sentCount++;
      }
      final id = peer.record.deviceId;
      if (identical(_relayPeer(id), peer)) {
        _server?.sendTo(
          id,
          ConnectMessage(
            type: ConnectMessageType.tvPlugin,
            id: _randomId('sync'),
            payload: {
              'action': 'syncDone',
              'sent': sentCount,
              'total': list.length,
            },
          ),
        );
      }
    } finally {
      _installWaiters.remove(peer);
      _batchSyncing.remove(peer);
    }
  }

  bool? tvInstallResult(String id) => _installResult[id];

  bool _enabledForTV(PluginSource source) =>
      !app.pluginSafeMode &&
      source.stopped == null &&
      identical(app.sources[source.id], source) &&
      !app.disabledPlugins.values.any((p) => p.id == source.id);

  bool _relayOnly(PluginSource source) =>
      const {'apple-music-catalog', 'jdxb.apple-music'}.contains(source.id) &&
      (source.manifest.process.isNotEmpty || source.manifest.ipc.isNotEmpty);

  Iterable<({String id, String name, bool relay})> get tvPlugins sync* {
    for (final source in app.plugins) {
      final m = source.manifest;
      if (!_enabledForTV(source) ||
          !source.can(Op.stream) ||
          !source.can(Op.search)) {
        continue;
      }
      final relay = _relayOnly(source);
      if (!relay && (m.process.isNotEmpty || m.ipc.isNotEmpty)) {
        continue;
      }
      yield (id: source.id, name: source.info.name, relay: relay);
    }
  }

  Future<bool> sendInstalledTVPlugin(
    ConnectedPeerSession peer,
    String pluginId,
  ) async {
    final source = app.plugins.where((p) => p.id == pluginId).firstOrNull;
    if (source == null || !tvPlugins.any((item) => item.id == pluginId)) {
      return false;
    }
    return sendTVPlugin(peer, '', installed: source);
  }

  Future<bool> sendTVPlugin(
    ConnectedPeerSession peer,
    String path, {
    PluginSource? installed,
  }) async {
    final id = peer.record.deviceId;
    final session = peer.negotiated;
    bool valid() =>
        identical(_relayPeer(id), peer) &&
        identical(session, peer.negotiated) &&
        _sessionTVs.contains(peer) &&
        !app.pluginSafeMode &&
        session.supports(ConnectCapability.tvPlugin) &&
        (installed == null || _enabledForTV(installed));
    if (!valid()) return false;
    final bytes = await tvArchive(
      installed?.dir ?? path,
      installed: installed != null,
    );
    if (!valid() || bytes.isEmpty || bytes.length > maxTVArchive) return false;
    // Inspect exactly the same bytes we send, even if the picked file changes.
    final tmp = await Directory.systemTemp.createTemp('sonara-tv-');
    try {
      final file = await File(p.join(tmp.path, 'plugin.zip'))
          .writeAsBytes(bytes);
      final pkg = await app.fetchPluginZip(file.path);
      try {
        final m = pkg.manifest;
        if (pkg.blocked != null || !valid()) return false;
        final source = app.plugins.where((p) => p.id == m.id).firstOrNull;
        if (installed != null && !identical(source, installed)) return false;
        final payload = <String, Object?>{
          'action': 'offer',
          'id': m.id,
          'name': m.info.name,
          'version': m.raw['version'],
          'main': m.main,
          'zipSHA256': tvDigest(bytes),
          'zipLength': bytes.length,
        };
        if (source != null && _relayOnly(source)) {
          if (!_sharedSources().any(
            (s) => identical(s.instance, source) && s.search != null,
          )) {
            return false;
          }
          final catalog = _catalogs[session] ??= PluginCatalog<Track>();
          payload['relayHandle'] = catalog.shortcut(source);
        } else if (m.process.isNotEmpty ||
            m.ipc.isNotEmpty ||
            !(m.main.endsWith('.js') || m.main.endsWith('.mjs'))) {
          return false;
        }
        if (source != null) {
          if (!_enabledForTV(source)) return false;
          await verifyTVTree(source.dir, pkg.dir);
          if (!payload.containsKey('relayHandle')) {
            payload.addAll(await readTVState(source.dataDir));
          }
          if (!_enabledForTV(source)) return false;
        }
        if (!valid()) return false;
        final msg = ConnectMessage(
          type: ConnectMessageType.tvPlugin,
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          payload: payload,
        );
        final encoded = msg.encode();
        if (utf8.encode(encoded).length > 8 << 20) return false;
        _pendingInstall[peer] = msg.id;
        _installResult.remove(id);
        for (final part in tvFrames(bytes)) {
          if (!valid() || _pendingInstall[peer] != msg.id) return false;
          peer.socket.add(
            ConnectMessage(
              type: ConnectMessageType.tvPlugin,
              id: msg.id,
              payload: part,
            ).encode(),
          );
          await Future<void>.delayed(Duration.zero);
        }
        if (!valid() ||
            _pendingInstall[peer] != msg.id ||
            (source != null && !_enabledForTV(source))) {
          return false;
        }
        peer.socket.add(encoded);
        notifyListeners();
        return true;
      } finally {
        await pkg.discard();
      }
    } finally {
      await tmp.delete(recursive: true);
    }
  }

  ConnectedPeerSession? _relayPeer(String id) {
    if (_disposed || !config.enabled) return null;
    final peer = _serverPeer(id);
    if (peer == null ||
        !peer.helloReceived ||
        peer.socket.readyState != WebSocket.open ||
        peer.negotiated.peerDeviceId != id ||
        !peer.negotiated.supports(ConnectCapability.l3Stream) ||
        !peer.negotiated.supports(ConnectCapability.pluginRelay)) {
      return null;
    }
    // A replacement pairing must invalidate any old socket immediately.
    final current = pairedDevices.any(
      (record) =>
          record.deviceId == id &&
          record.token.isNotEmpty &&
          SelfSignedTlsIdentity.constantTimeEquals(
            record.token,
            peer.record.token,
          ),
    );
    return current ? peer : null;
  }

  // Local tracks may share a registry ID. Replacing one queue must not clear
  // the other receivers' routes or publish a stale, partially prepared queue.
  final _rawPush = RawPush();

  void _releaseOfferedRoutes(String peerId) {
    _rawPush.cancelPeer(peerId);
    final old = _offeredRoutes.remove(peerId);
    if (old == null) return;
    for (final id in old) {
      if (!_offeredRoutes.values.any((routes) => routes.contains(id))) {
        mediaWhitelist.remove(id);
      }
    }
  }

  static Future<void> _decodePluginWave(
    String inputPath,
    String outputPath,
  ) async {
    if (Platform.isAndroid) {
      await const MethodChannel('sonara/plugin-pcm').invokeMethod<void>(
        'decode',
        {'input': inputPath, 'output': outputPath},
      );
      return;
    }
    await decodeAppleWave(inputPath, outputPath);
  }

  HandoffL3Track? _registerPluginTrack(
    Track track,
    int index,
    ConnectedPeerSession peer,
    Set<String> routes,
  ) {
    final ref = track.ref;
    if (ref == null || ref.id.isEmpty || ref.unavailable) return null;
    final source = app.sources[ref.source];
    if (source is! PluginSource ||
        source.id == 'rhinemor.apple-music' ||
        source.id == 'rhinemor.apple-music-token') {
      return null;
    }
    final session = peer.negotiated;
    final peerId = peer.record.deviceId;
    // This predicate runs during streaming. Stay in memory here; disabling
    // or reloading a plugin removes its instance from the source registry.
    bool allowed() =>
        identical(_offeredRoutes[peerId], routes) &&
        identical(_relayPeer(peerId), peer) &&
        identical(peer.negotiated, session) &&
        identical(app.sources[ref.source], source) &&
        source.stopped == null &&
        app.plugins.contains(source) &&
        source.can(Op.stream);
    bool enabled() {
      final disabled = app.disabledPlugins.values;
      return allowed() &&
          !app.pluginSafeMode &&
          !disabled.any((manifest) => manifest.id == source.id);
    }

    if (!allowed()) return null;
    final artwork = Uri.tryParse(track.cover);
    final cover =
        source.allowNetwork &&
            artwork != null &&
            (artwork.scheme == 'https' || artwork.scheme == 'http') &&
            artwork.host.isNotEmpty &&
            artwork.userInfo.isEmpty
        ? track.cover
        : null;
    // Resolve only the requested item. The plugin validates file ownership.
    // Its URL and headers stay in this process, including on failure.
    final id = mediaWhitelist.registerPlugin(
      peerId: peerId,
      artworkUrl: cover,
      isAllowed: allowed,
      decodeToWave: _decodePluginWave,
      lyrics: () async {
        if (!enabled()) return '';
        String timed(int ms, String text) {
          if (ms < 0) return text;
          final sec = ((ms ~/ 1000) % 60).toString().padLeft(2, '0');
          final frac = (ms % 1000).toString().padLeft(3, '0');
          return '[${ms ~/ 60000}:$sec.$frac]$text';
        }

        if (app.track.key == track.key && app.lyricLines.isNotEmpty) {
          if (session.supports(ConnectCapability.tvPlugin)) {
            return _tvCurrentLyrics();
          }
          return app.lyricLines.map((l) => timed(l.start, l.text)).join('\n');
        }
        if (!source.can(Op.lyrics)) return '';
        final value = await source.lyrics(ref.id);
        if (!enabled()) return '';
        if (session.supports(ConnectCapability.tvPlugin)) {
          return tvLyrics(
            value.lines,
            lrc: value.lrc,
            translation: value.translation,
          );
        }
        if (value.lines.isEmpty) return value.lrc;
        return value.lines.map((l) => timed(l.start, l.text)).join('\n');
      },
      resolve: () async {
        if (!enabled()) throw StateError('Inactive plugin relay');
        final stream = await app.sources.stream(ref);
        final uri = Uri.parse(stream.url);
        if (!enabled() ||
            (uri.scheme != 'file' &&
                (!source.allowNetwork ||
                    !app.policyForPlugin(source.id).allowNetwork)) ||
            stream.isExpiredAt(
              DateTime.now().millisecondsSinceEpoch,
              safetyMarginMs: 0,
            )) {
          throw StateError('Unavailable plugin stream');
        }
        return stream;
      },
    );
    routes.add(id);
    final paths = TrackHandoffMatcher.buildL3Paths(id);
    return HandoffL3Track(
      queueIndex: index,
      streamToken: mediaWhitelist.issueStreamToken(id),
      streamPath: paths.streamPath,
      artworkPath: cover == null ? '' : paths.artworkPath,
      lyricsPath: paths.lyricsPath,
      mimeType: 'audio/wav',
    );
  }

  Future<List<HandoffL3Track>?> _prepareQueueL3Tracks(
    List<Track> queue, {
    required String peerId,
    required ConnectedPeerSession? relay,
    required Set<String> routes,
    required int startIndex,
    int limit = 200,
  }) async {
    final session = relay?.negotiated;
    bool current() =>
        !_disposed &&
        identical(_offeredRoutes[peerId], routes) &&
        (relay == null ||
            (identical(_relayPeer(peerId), relay) &&
                identical(relay.negotiated, session)));
    final out = <HandoffL3Track>[];
    final disabled = {for (final p in app.disabledPlugins.values) p.id};
    final legacy =
        relay != null && !relay.negotiated.supports(ConnectCapability.tvPlugin);
    final canRelay = relay != null && !app.pluginSafeMode;
    final total = queue.length;
    final anchor = relay == null ? startIndex : 0;
    for (var step = 0; step < total && out.length < limit; step++) {
      if (relay != null && step >= limit) break;
      final i = (anchor + step) % total;
      if (queue[i].ref?.source != 'local' && !legacy) {
        if (canRelay && !disabled.contains(queue[i].ref?.source)) {
          if (Platform.isAndroid) {
            final l3 = _preparePluginProxyL3Payload(
              queue[i],
              tvLyricsFormat:
                  session?.supports(ConnectCapability.tvPlugin) == true,
            );
            if (l3.token.isNotEmpty && l3.streamPath.isNotEmpty) {
              out.add(
                HandoffL3Track(
                  queueIndex: i,
                  streamToken: l3.token,
                  streamPath: l3.streamPath,
                  artworkPath: l3.artPath,
                  lyricsPath: l3.lyrPath,
                  mimeType: l3.mimeType,
                ),
              );
            }
          } else {
            final plugin = _registerPluginTrack(queue[i], i, relay, routes);
            if (plugin != null) out.add(plugin);
          }
        }
        continue;
      }
      final l3 = queue[i].ref?.source != 'local'
          ? _preparePluginProxyL3Payload(queue[i])
          : await _prepareLocalL3Payload(
              queue[i],
              routes,
              current,
              session?.supports(ConnectCapability.tvPlugin) == true,
            );
      if (!current()) return null;
      if (l3.token.isEmpty || l3.streamPath.isEmpty) continue;
      out.add(
        HandoffL3Track(
          queueIndex: i,
          streamToken: l3.token,
          streamPath: l3.streamPath,
          artworkPath: l3.artPath,
          lyricsPath: l3.lyrPath,
          mimeType: l3.mimeType,
        ),
      );
    }
    return current() ? out : null;
  }

  /// Resolves plugin streams that the paired television can open itself (L1).
  ///
  /// Only HTTPS URLs without custom request headers qualify; AVPlayer also
  /// handles HLS playlists, so segmented audio becomes playable this way.
  /// Resolution is bounded so a slow plugin cannot hold the handoff beyond the
  /// television's 25-second start deadline.
  Future<List<HandoffL1Track>> _prepareQueueL1Tracks(
    List<Track> queue, {
    required String peerId,
    required ConnectedPeerSession? relay,
    required int selected,
    required Set<String> routes,
    int limit = 200,
  }) async {
    final session = relay?.negotiated;
    if (relay == null ||
        session == null ||
        !session.supports(ConnectCapability.pluginDirect) ||
        app.pluginSafeMode) {
      return const [];
    }
    bool live() =>
        !_disposed &&
        identical(_offeredRoutes[peerId], routes) &&
        identical(_relayPeer(peerId), relay) &&
        identical(relay.negotiated, session);
    final cap = queue.length < limit ? queue.length : limit;
    if (cap == 0 || selected < 0 || selected >= cap) return const [];
    final disabled = {for (final p in app.disabledPlugins.values) p.id};
    // Resolve the selected song first, then the next few entries, then fill
    // from the start of the queue. 24 candidates keeps handoff latency bounded.
    final order = <int>[];
    void offer(int i) {
      if (i >= 0 && i < cap && !order.contains(i)) order.add(i);
    }

    offer(selected);
    for (var d = 1; d <= 12; d++) {
      offer(selected + d);
    }
    offer(selected - 1);
    for (var i = 0; i < cap && order.length < 24; i++) {
      offer(i);
    }
    if (order.length > 24) order.removeRange(24, order.length);

    final offers =
        <({HandoffL1Track track, PluginSource source, int expiry})>[];
    bool enabled(PluginSource source) =>
        !app.pluginSafeMode &&
        identical(app.sources[source.id], source) &&
        source.stopped == null &&
        app.plugins.contains(source) &&
        source.can(Op.stream) &&
        source.allowNetwork &&
        app.policyForPlugin(source.id).allowNetwork &&
        !app.disabledPlugins.values.any((p) => p.id == source.id);
    final clock = Stopwatch()..start();
    const budget = Duration(seconds: 6);
    var next = 0;
    Future<void> worker() async {
      while (next < order.length && live() && clock.elapsed < budget) {
        final index = order[next++];
        final track = queue[index];
        final ref = track.ref;
        if (ref == null ||
            ref.id.isEmpty ||
            ref.unavailable ||
            ref.source == 'local') {
          continue;
        }
        final source = app.sources[ref.source];
        if (source is! PluginSource ||
            source.id == 'rhinemor.apple-music' ||
            source.id == 'rhinemor.apple-music-token' ||
            disabled.contains(source.id) ||
            !enabled(source)) {
          continue;
        }
        try {
          final left = budget - clock.elapsed;
          if (left <= Duration.zero) return;
          const perTrack = Duration(seconds: 3);
          final stream = await app.sources
              .stream(ref)
              .timeout(left < perTrack ? left : perTrack);
          if (!live()) return;
          if (!DirectAudioOffer.eligible(
            url: stream.url,
            type: stream.type,
            headers: stream.headers,
            expiresAt: stream.expiresAt,
          )) {
            continue;
          }
          offers.add((
            source: source,
            expiry: stream.expiresAt,
            track: HandoffL1Track(
              queueIndex: index,
              url: stream.url,
              mimeType: stream.type,
              durationMs: track.seconds * 1000,
            ),
          ));
        } catch (_) {
          // An unresolvable or protected stream keeps its existing relay path.
        }
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
    if (!live()) return const [];
    // A plugin can be disabled or reloaded while another track resolves.
    // Recheck the whole batch before sharing any of its URLs.
    final cutoff = DateTime.now().millisecondsSinceEpoch + 15000;
    final out = [
      for (final o in offers)
        if (enabled(o.source) && (o.expiry == 0 || o.expiry > cutoff)) o.track,
    ];
    out.sort((a, b) => a.queueIndex.compareTo(b.queueIndex));
    return out;
  }

  String? _formatCurrentLyrics(Track current) {
    if (current.key != app.track.key || app.lyricLines.isEmpty) return null;
    return app.lyricLines
        .map((l) {
          if (l.start >= 0) {
            final mm = (l.start ~/ 60000).toString().padLeft(2, '0');
            final ss = ((l.start % 60000) ~/ 1000).toString().padLeft(2, '0');
            final cs = ((l.start % 1000) ~/ 10).toString().padLeft(2, '0');
            return '[$mm:$ss.$cs]${l.text}';
          }
          return l.text;
        })
        .join('\n');
  }

  ({
    String token,
    String streamPath,
    String artPath,
    String lyrPath,
    String mimeType,
  })
  _preparePluginProxyL3Payload(Track current, {bool tvLyricsFormat = false}) {
    final ref = current.ref;
    if (ref == null || ref.source.isEmpty || ref.source == 'local') {
      return (
        token: '',
        streamPath: '',
        artPath: '',
        lyrPath: '',
        mimeType: '',
      );
    }
    final artworkUrl = current.cover.startsWith('http') ? current.cover : null;
    final loadedLyrics =
        tvLyricsFormat &&
            current.key == app.track.key &&
            app.lyricLines.isNotEmpty
        ? _tvCurrentLyrics()
        : _formatCurrentLyrics(current);
    final src = app.sources[ref.source];
    final canFetchLyrics = src != null && src.can(Op.lyrics);
    final streamId = mediaWhitelist.registerProxy(
      resolveAudio: () async {
        final audio = await app.sources
            .stream(ref)
            .timeout(const Duration(seconds: 10));
        return ProxyAudioResolution(
          url: audio.url,
          headers: audio.headers,
          mimeType: _mimeFromAudioType(audio.type),
        );
      },
      artworkUrl: artworkUrl,
      lyricsText: loadedLyrics,
      resolveLyrics: canFetchLyrics
          ? () async {
              final l = await src.lyrics(ref.id);
              if (tvLyricsFormat) {
                return tvLyrics(
                  l.lines,
                  lrc: l.lrc,
                  translation: l.translation,
                );
              }
              return l.lrc.isNotEmpty ? l.lrc : null;
            }
          : null,
    );
    final token = mediaWhitelist.issueStreamToken(streamId);
    final paths = TrackHandoffMatcher.buildL3Paths(streamId);
    return (
      token: token,
      streamPath: paths.streamPath,
      artPath: artworkUrl != null ? paths.artworkPath : '',
      lyrPath: paths.lyricsPath,
      mimeType: '',
    );
  }

  String _tvCurrentLyrics() => tvLyrics([
    for (final l in app.lyricLines)
      m.LyricLine(
        start: l.start,
        end: l.end,
        text: l.text,
        translation: l.trans,
        words: [
          for (final w in l.words)
            m.LyricWord(start: w.start, end: w.end, text: w.text),
        ],
      ),
  ]);

  Future<
    ({
      String token,
      String streamPath,
      String artPath,
      String lyrPath,
      String mimeType,
    })
  >
  _prepareLocalL3Payload(
    Track current,
    Set<String> routes,
    bool Function() live,
    bool tv,
  ) async {
    var streamToken = '';
    var streamPath = '';
    var artPath = '';
    var lyrPath = '';
    var mimeType = '';
    final ref = current.ref;
    if (ref != null && ref.source == 'local') {
      try {
        final audio = await app.sources.stream(ref);
        if (live() && audio.url.startsWith('file:')) {
          final filePath = Uri.parse(audio.url).toFilePath();
          String? artworkPath;
          if (current.cover.isNotEmpty && !current.cover.startsWith('http')) {
            artworkPath = current.cover.startsWith('file://')
                ? Uri.parse(current.cover).toFilePath()
                : current.cover;
          }
          // Only attach currently loaded lyrics when preparing that exact track.
          final lyrText =
              tv && current.key == app.track.key && app.lyricLines.isNotEmpty
              ? _tvCurrentLyrics()
              : _formatCurrentLyrics(current);
          final streamId = mediaWhitelist.register(
            filePath: filePath,
            artworkPath: artworkPath,
            lyricsText: lyrText,
          );
          routes.add(streamId);
          streamToken = mediaWhitelist.issueStreamToken(streamId);
          mimeType = LocalMediaWhitelist.inferAudioMimeType(filePath);
          final paths = TrackHandoffMatcher.buildL3Paths(streamId);
          streamPath = paths.streamPath;
          artPath = paths.artworkPath;
          lyrPath = paths.lyricsPath;
        }
      } catch (e) {
        diagnostics.add('W', 'handoff', 'Local L3 registration skipped: $e');
      }
    }
    return (
      token: streamToken,
      streamPath: streamPath,
      artPath: artPath,
      lyrPath: lyrPath,
      mimeType: mimeType,
    );
  }

  static String _randomHex32() {
    final rng = Random.secure();
    return List<int>.generate(
      16,
      (_) => rng.nextInt(256),
    ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static String _mimeFromAudioType(String type) {
    final t = type.toLowerCase();
    if (t.contains('flac')) return 'audio/flac';
    if (t.contains('mp3') || t.contains('mpeg')) return 'audio/mpeg';
    if (t.contains('m4a') || t.contains('mp4')) return 'audio/mp4';
    if (t.contains('aac')) return 'audio/aac';
    if (t.contains('wav')) return 'audio/wav';
    if (t.contains('ogg') || t.contains('opus')) return 'audio/ogg';
    return '';
  }

  Future<List<HandoffL1Track>> _prepareLegacyL1Tracks(
    List<Track> queue, {
    required int startIndex,
    required bool peerSupportsDirect,
  }) async {
    if (!peerSupportsDirect || queue.isEmpty) return const [];
    final out = <HandoffL1Track>[];
    final anchor = startIndex.clamp(0, queue.length - 1);
    final limit = min(queue.length, 6);
    for (var step = 0; step < limit; step++) {
      final i = (anchor + step) % queue.length;
      final track = queue[i];
      final ref = track.ref;
      if (ref == null || ref.source.isEmpty || ref.source == 'local') continue;
      try {
        final audio = await app.sources
            .stream(ref)
            .timeout(const Duration(seconds: 4));
        if (!DirectAudioOffer.eligible(
          url: audio.url,
          type: audio.type,
          headers: audio.headers,
          expiresAt: audio.expiresAt,
        )) {
          continue;
        }
        if (audio.url.toLowerCase().contains('.m3u8')) continue;
        if (utf8.encode(audio.url).length > 4096) continue;
        out.add(
          HandoffL1Track(
            queueIndex: i,
            url: audio.url,
            mimeType: _mimeFromAudioType(audio.type),
            durationMs: track.seconds * 1000,
          ),
        );
      } catch (e) {
        diagnostics.add('W', 'handoff', 'L1 direct URL skipped for idx=$i: $e');
      }
    }
    return out;
  }

  Future<Map<String, Object?>> _handlePluginRelayRequest(
    Map<String, Object?> payload,
    PairedDeviceRecord peer,
  ) async {
    if (_pluginRelayBusy) return {'error': 'busy'};
    final action = (payload['action'] as String?) ?? '';
    _pluginRelayBusy = true;
    try {
      switch (action) {
        case 'pluginList':
          _pluginRelaySources.clear();
          _pluginRelaySongs.clear();
          final items = <Map<String, Object?>>[];
          for (final src in app.sources.all) {
            if (src.id == 'local') continue;
            final hexId = _randomHex32();
            _pluginRelaySources[hexId] = src.id;
            items.add({
              'id': hexId,
              'title': src.info.name.isNotEmpty ? src.info.name : src.id,
              'artist': '',
              'search': src.can(Op.search),
            });
          }
          return {'items': items};
        case 'pluginSearch':
          final sourceKey = (payload['source'] as String?) ?? '';
          final sourceId = _pluginRelaySources[sourceKey];
          if (sourceId == null) return {'error': 'expired'};
          final query = ((payload['query'] as String?) ?? '').trim();
          if (query.isEmpty || query.length > 128) return {'error': 'query'};
          final src = app.sources.all
              .where((s) => s.id == sourceId)
              .firstOrNull;
          if (src == null || !src.can(Op.search)) return {'error': 'expired'};
          final res = await src
              .search(query, m.SearchKind.tracks)
              .timeout(const Duration(seconds: 12));
          final tracks = res.tracks
              .take(40)
              .map((t) => Track.of(t.withSource(sourceId)))
              .toList(growable: false);
          _pluginRelaySongs.clear();
          final items = <Map<String, Object?>>[];
          for (var i = 0; i < tracks.length; i++) {
            final t = tracks[i];
            final hexId = _randomHex32();
            _pluginRelaySongs[hexId] = (queue: tracks, index: i);
            items.add({
              'id': hexId,
              'title': t.title,
              'artist': t.artist,
              'search': false,
            });
          }
          return {'items': items};
        case 'pluginPlay':
          final songKey = (payload['song'] as String?) ?? '';
          final entry = _pluginRelaySongs[songKey];
          if (entry == null) return {'error': 'expired'};
          unawaited(
            playListOnRemote(entry.queue, start: entry.index, targetPeer: peer),
          );
          return {'accepted': true};
        default:
          return {'error': 'failed'};
      }
    } catch (e) {
      diagnostics.add('W', 'pluginRelay', 'Request failed ($action): $e');
      return {'error': 'failed'};
    } finally {
      _pluginRelayBusy = false;
    }
  }

  Future<void> playTrackOnRemote(Track t) => playListOnRemote([t], start: 0);

  Future<void> playListOnRemote(
    List<Track> ts, {
    int start = 0,
    bool? shuffled,
    PairedDeviceRecord? targetPeer,
  }) async {
    await _playOnPeer(
      ts,
      targetPeer ?? _outputPeer,
      start: start,
      shuffled: shuffled,
    );
  }

  Future<void> _playOnPeer(
    List<Track> ts,
    PairedDeviceRecord? peer, {
    required int start,
    bool? shuffled,
  }) async {
    if (ts.isEmpty) return;
    if (peer == null) return;
    final ordered = List<Track>.of(ts);
    int idx;
    if (shuffled == true && ordered.length > 1) {
      final first = ordered.removeAt(Random().nextInt(ordered.length));
      ordered.shuffle();
      ordered.insert(0, first);
      idx = 0;
    } else {
      idx = start.clamp(0, ordered.length - 1);
    }
    final selected = ordered[idx];
    final now = DateTime.now().millisecondsSinceEpoch;
    final handoffId = _randomId('sel');
    final snap = PlaybackSnapshot(
      originDeviceId: config.deviceId,
      revision: _arbiter.nextLocalRevision(),
      timestampMs: now,
      playing: true,
      positionMs: 0,
      positionCapturedAtMs: now,
      durationMs: selected.seconds * 1000,
      volume: remoteVolume,
      muted: remoteMuted,
      shuffle: shuffled ?? remoteShuffle,
      repeatMode: remoteSnapshot?.repeatMode ?? ConnectRepeatMode.off,
      currentTrack: _toTrackRef(selected),
      queueIndex: idx,
      queueVersion: ++_queueVersion,
      queueTotal: ordered.length,
      queue: ordered.map(_toTrackRef).toList(),
    );
    remoteSnapshot = snap;
    _activeOutputPeerId = peer.deviceId;
    _syncInterpTimer();
    unawaited(_syncAndroidRemoteVolume());
    _notify();

    await _sendHandoff(peer, handoffId, snap, ordered);
  }

  Future<void> handoffToActivePeer({PairedDeviceRecord? targetPeer}) async {
    final peer = targetPeer ?? _outputPeer;
    if (peer == null) {
      _statusMessage = 'No connected peer to hand off';
      _notify();
      return;
    }
    final snapshot = buildLocalSnapshot(includeQueue: true);
    if (snapshot.currentTrack == null) {
      _statusMessage = 'Nothing is playing to transfer';
      _notify();
      return;
    }

    // Capture the same ordering as the snapshot before the first local lookup.
    final sent = await _sendHandoff(
      peer,
      _randomId('ho'),
      snapshot,
      List<Track>.of(app.queue),
    );
    if (!sent) return;
    _statusMessage = 'Transferring playback to ${peer.deviceName}...';
    _notify();
  }

  Future<bool> _sendHandoff(
    PairedDeviceRecord peer,
    String handoffId,
    PlaybackSnapshot snapshot,
    List<Track> queue,
  ) async {
    final relay = _relayPeer(peer.deviceId);
    final legacy =
        relay != null && !relay.negotiated.supports(ConnectCapability.tvPlugin);
    _releaseOfferedRoutes(peer.deviceId);
    final routes = _offeredRoutes[peer.deviceId] = <String>{};
    final l3Tracks = await _prepareQueueL3Tracks(
      queue,
      peerId: peer.deviceId,
      startIndex: snapshot.queueIndex,
      relay: relay,
      routes: routes,
    );
    if (l3Tracks == null || !identical(_offeredRoutes[peer.deviceId], routes)) {
      return false;
    }
    if (relay != null && !identical(_relayPeer(peer.deviceId), relay)) {
      return false;
    }
    final push = relay?.negotiated.supports(ConnectCapability.rawPush) ?? false;
    final peerSession = sessionForPeer(peer.deviceId);
    final l1Tracks = legacy
        ? await _prepareLegacyL1Tracks(
            queue,
            startIndex: snapshot.queueIndex,
            peerSupportsDirect:
                peerSession?.supports(ConnectCapability.pluginDirect) == true,
          )
        : push
        ? const <HandoffL1Track>[]
        : await _prepareQueueL1Tracks(
            queue,
            peerId: peer.deviceId,
            relay: relay,
            selected: snapshot.queueIndex,
            routes: routes,
          );
    if (!identical(_offeredRoutes[peer.deviceId], routes) ||
        (relay != null && !identical(_relayPeer(peer.deviceId), relay))) {
      return false;
    }
    if (_needsPrivateSnapshot(_serverPeer(peer.deviceId))) {
      snapshot = snapshot.forPluginRelay();
    }

    final activeL3 = l3Tracks
        .where((e) => e.queueIndex == snapshot.queueIndex)
        .firstOrNull;

    final req = HandoffRequestPayload(
      handoffId: handoffId,
      snapshot: snapshot,
      streamToken: activeL3?.streamToken ?? '',
      l3StreamPath: activeL3?.streamPath ?? '',
      l3ArtworkPath: activeL3?.artworkPath ?? '',
      l3LyricsPath: activeL3?.lyricsPath ?? '',
      l3Tracks: l3Tracks,
      l1Tracks: l1Tracks,
    );
    final msg = ConnectMessage(
      type: ConnectMessageType.handoffRequest,
      id: handoffId,
      payload: {...req.toJson(), if (push) 'rawPush': true},
    );
    handoffGuard.registerOutgoing(handoffId);
    if (relay == null &&
        clientConnected &&
        activeRemotePeer?.deviceId == peer.deviceId) {
      _client!.send(msg);
    } else {
      _server?.sendTo(peer.deviceId, msg);
    }
    return true;
  }

  void requestRemotePullHandoff() {
    if (!clientConnected && (_server?.peers.isEmpty ?? true)) return;
    sendRemoteCommand(ConnectCommandAction.requestHandoff);
    _statusMessage = 'Requesting playback transfer from peer...';
    _notify();
  }

  PlaybackSnapshot buildLocalSnapshot({bool includeQueue = false}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final queueSig = app.queue.map((t) => t.key).join('|');
    if (queueSig != _lastQueueSig) {
      _lastQueueSig = queueSig;
      _queueVersion++;
    }
    final t = app.track;
    final trackRef = app.hasQueue && t.title.isNotEmpty ? _toTrackRef(t) : null;
    final rev = _arbiter.nextLocalRevision();
    final snap = PlaybackSnapshot(
      originDeviceId: config.deviceId,
      revision: rev,
      timestampMs: now,
      playing: app.playing,
      positionMs: (app.position * 1000).round(),
      positionCapturedAtMs: now,
      durationMs: (app.playbackDuration * 1000).round(),
      volume: app.volume,
      muted: app.muted,
      shuffle: app.shuffle,
      repeatMode: switch (app.repeatMode) {
        LoopMode.all => ConnectRepeatMode.all,
        LoopMode.one => ConnectRepeatMode.one,
        LoopMode.off => ConnectRepeatMode.off,
      },
      currentTrack: trackRef,
      queueIndex: app.index,
      queueVersion: _queueVersion,
      queueTotal: app.queue.length,
      queue: includeQueue ? app.queue.map(_toTrackRef).toList() : null,
    );
    _arbiter.recordLocalOutgoing(snap);
    return snap;
  }

  ConnectTrackRef _toTrackRef(Track t) {
    final ref = t.ref;
    final isLocal = ref?.source == 'local';
    return ConnectTrackRef(
      sourceId: ref?.source ?? '',
      trackId: ref?.id ?? '',
      title: t.title,
      artist: t.artist,
      album: t.album,
      durationMs: t.seconds * 1000,
      coverUrl: t.cover.startsWith('http') ? t.cover : '',
      isLocal: isLocal,
    );
  }

  String _currentBroadcastSig() =>
      '${app.track.key}|${app.playing}|${app.volume.toStringAsFixed(2)}|${app.muted}|${app.shuffle}|${app.repeatMode.name}|${app.index}|${app.queue.length}';

  void _onAppStateChanged() {
    if (_disposed || _suppressLocalEmit) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (app.playing && !_wasLocalPlaying) {
      if (_activeOutputPeerId != null) {
        _activeOutputPeerId = null;
        _syncInterpTimer();
      }
      unawaited(_syncAndroidRemoteVolume());
    } else if (!app.playing && _wasLocalPlaying) {
      unawaited(_syncAndroidRemoteVolume());
    }
    _wasLocalPlaying = app.playing;
    _syncDriftTimer();
    if (_server?.peers.isEmpty != false && !clientConnected) return;
    if (handoffGuard.shouldSuppressLocalPauseBroadcast() && !app.playing) {
      return;
    }
    final sig = _currentBroadcastSig();
    if (sig != _lastBroadcastSig) {
      _lastBroadcastSig = sig;
      _lastPositionSent = app.position;
      _lastPositionSentAtMs = nowMs;
      emitLocalState(force: true);
    } else {
      final elapsedSec = (app.playing && _lastPositionSentAtMs > 0)
          ? (nowMs - _lastPositionSentAtMs) / 1000.0
          : 0.0;
      final jumpDelta = ((app.position - _lastPositionSent) - elapsedSec).abs();
      if (_lastPositionSent >= 0 && jumpDelta >= 1.5) {
        _lastPositionSent = app.position;
        _lastPositionSentAtMs = nowMs;
        _seekThrottle?.cancel();
        _seekThrottle = Timer(const Duration(milliseconds: 100), () {
          emitLocalState(force: true);
        });
      }
    }
  }

  void emitLocalState({bool force = false}) {
    if (_disposed || (!force && _suppressLocalEmit)) return;
    _lastBroadcastSig = _currentBroadcastSig();
    _lastPositionSent = app.position;
    _lastPositionSentAtMs = DateTime.now().millisecondsSinceEpoch;
    final snap = buildLocalSnapshot();
    final msg = ConnectMessage(
      type: ConnectMessageType.stateUpdate,
      id: 'state-${snap.revision}',
      payload: {'snapshot': snap.toJson()},
    );
    for (final peer in serverPeers) {
      final id = peer.record.deviceId;
      if (clientConnected && activeRemotePeer?.deviceId == id) continue;
      _server?.sendTo(
        id,
        _needsPrivateSnapshot(peer)
            ? ConnectMessage(
                type: msg.type,
                id: msg.id,
                payload: {'snapshot': snap.forPluginRelay().toJson()},
              )
            : msg,
      );
    }
    if (clientConnected) {
      _client?.send(msg);
    }
  }

  void _clearChangedPeer(String? previousPeerId) {
    if (previousPeerId == connectedPeerId) return;
    // Connection callbacks precede helloAck. Never apply the previous peer's
    // playback state or its saved volume to the newly connected device.
    remoteSnapshot = null;
    _activeOutputPeerId = null;
    // A network drop must not suddenly unmute or boost a playing receiver.
    // A new local playback request will restore unity gain in that case.
    if (previousPeerId != null && !app.playing) app.restoreSystemVolume();
    _lastQueueReqVersion = -1;
    _lastPeerPlaying.remove(previousPeerId);
    _lastPeerTrackKey.remove(previousPeerId);
  }

  void _onClientConnectionChanged(bool connected, PairedDeviceRecord? peer) {
    final previousPeerId = connectedPeerId;
    clientConnected = connected;
    activeRemotePeer = connected ? peer : null;
    _clearChangedPeer(previousPeerId);
    _outboundSession = null;
    _expireLibraryRequests();
    onCompanionChanged?.call();
    if (connected) {
      _ensureTimersRunning();
      _syncPowerProfile();
      _statusMessage = 'Connected to ${peer?.deviceName ?? 'peer'}';
    } else {
      if (serverPeers.isEmpty) _activeOutputPeerId = null;
      _syncDriftTimer();
      _syncPowerProfile();
      if (!isServerRunning) _stopTimers();
      _syncPowerProfile();
      _statusMessage = 'Disconnected';
    }
    _syncInterpTimer();
    unawaited(_syncAndroidRemoteVolume());
    _notify();
  }

  @visibleForTesting
  void attachAndroidVolumeChannel(MethodChannel channel) {
    _nativeChannel = channel;
    channel.setMethodCallHandler(_handleAndroidCallback);
    _lastVolumeMode = null;
    unawaited(_syncAndroidRemoteVolume());
  }

  Future<void> _syncAndroidRemoteVolume({bool retry = true}) async {
    final channel = _nativeChannel;
    if (channel == null) return;
    final peerId = shouldInterceptAndroidVolume ? connectedPeerId : null;
    final enabled = peerId != null;
    final mode = (
      peerId: peerId,
      volume: ((enabled ? remoteVolume : app.volume) * 100).round().clamp(
        0,
        100,
      ),
      muted: enabled ? remoteMuted : app.muted,
    );
    if (_lastVolumeMode == mode) return;
    _volumeModeRetry?.cancel();
    _lastVolumeMode = mode;
    try {
      await channel.invokeMethod('setRemoteVolumeMode', {
        'enabled': enabled,
        'peerId': peerId,
        'volume': mode.volume,
        'muted': mode.muted,
        'maxVolume': 100,
      });
    } catch (_) {
      if (_disposed || _lastVolumeMode != mode) return;
      _lastVolumeMode = null;
      if (retry) {
        _volumeModeRetry = Timer(const Duration(milliseconds: 250), () {
          unawaited(_syncAndroidRemoteVolume(retry: false));
        });
      }
    }
  }

  Future<void> _handleAndroidCallback(MethodCall call) async {
    final event = call.arguments;
    if (!shouldInterceptAndroidVolume ||
        _lastVolumeMode?.peerId != connectedPeerId ||
        event is! Map ||
        event['peerId'] != connectedPeerId) {
      return;
    }
    final value = event['value'];
    switch (call.method) {
      case 'onRemoteVolumeChanged':
        if (value is int) remoteSetVolume(value / 100.0);
      case 'onRemoteVolumeDelta':
        if (value is int) remoteVolumeBy(value / 100.0);
      case 'onRemoteMuteChanged':
        if (value is bool) _remoteSetMute(value);
    }
  }

  @visibleForTesting
  Future<int> debugListenOnLoopback() =>
      _server!.start(port: 0, bindAddress: InternetAddress.loopbackIPv4);

  @visibleForTesting
  void debugSetClientConnection(bool connected, PairedDeviceRecord? peer) {
    _onClientConnectionChanged(connected, peer);
  }

  @visibleForTesting
  Future<void> debugReceiveMessage(
    ConnectMessage msg, {
    PairedDeviceRecord? fromPeer,
  }) => _dispatchIncoming(msg, fromPeer: fromPeer);

  void _applyIncomingRemoteSnapshot(
    PlaybackSnapshot snap, {
    PairedDeviceRecord? fromPeer,
  }) {
    final prev = remoteSnapshot;
    if (snap.queue == null &&
        prev?.queue != null &&
        snap.originDeviceId == prev!.originDeviceId &&
        snap.queueVersion == prev.queueVersion) {
      snap = snap.copyWith(queue: prev.queue);
    }
    remoteSnapshot = snap;
    final peerId = fromPeer?.deviceId ?? connectedPeerId;
    if (snap.playing &&
        peerId != null &&
        snap.originDeviceId != config.deviceId) {
      final trackId = snap.currentTrack?.trackId ?? '';
      final newlyStarted =
          !(_lastPeerPlaying[peerId] ?? false) ||
          trackId != (_lastPeerTrackKey[peerId] ?? '');
      if (!app.playing) {
        _activeOutputPeerId = peerId;
      } else if (newlyStarted &&
          !handoffGuard.shouldSuppressLocalPauseBroadcast()) {
        _suppressLocalEmit = true;
        _suppressRemoteIntercept = true;
        try {
          app.pause();
        } finally {
          _suppressRemoteIntercept = false;
          _suppressLocalEmit = false;
        }
        _wasLocalPlaying = false;
        _activeOutputPeerId = peerId;
      }
      _lastPeerPlaying[peerId] = true;
      _lastPeerTrackKey[peerId] = trackId;
    } else if (peerId != null && snap.originDeviceId != config.deviceId) {
      _lastPeerPlaying[peerId] = false;
      if (app.playing) _activeOutputPeerId = null;
    }
    _syncInterpTimer();
    unawaited(_syncAndroidRemoteVolume());
    _notify();
  }

  final _catalogs = Expando<PluginCatalog<Track>>();

  Iterable<SharedSource<Track>> _sharedSources() sync* {
    if (app.pluginSafeMode) return;
    for (final source in app.plugins) {
      if (source.stopped != null ||
          !identical(app.sources[source.id], source) ||
          source.id == 'rhinemor.apple-music' ||
          source.id == 'rhinemor.apple-music-token' ||
          app.disabledPlugins.values.any((p) => p.id == source.id) ||
          !source.can(Op.stream)) {
        continue;
      }
      Future<List<SharedSong<Track>>> search(String query) async {
        final page = await source.search(query, m.SearchKind.tracks);
        return [
          for (final t in page.tracks.take(40))
            if (!t.unavailable && t.id.isNotEmpty)
              (
                title: t.name,
                artist: t.artistNames,
                value: Track.of(t.withSource(source.id)),
              ),
        ];
      }

      yield (
        instance: source,
        name: source.info.name,
        search:
            source.can(Op.search) &&
                source.searchKinds.contains(m.SearchKind.tracks)
            ? search
            : null,
      );
    }
  }

  Future<void> _handleServerMessage(
    ConnectedPeerSession peer,
    ConnectMessage msg,
  ) async {
    if (msg.type == ConnectMessageType.rawAudio) {
      final id = peer.record.deviceId;
      final routes = _offeredRoutes[id];
      final session = peer.negotiated;
      if (routes != null &&
          session.supports(ConnectCapability.rawPush) &&
          identical(_relayPeer(id), peer)) {
        await _rawPush.handle(
          peer,
          msg,
          mediaWhitelist,
          (key) =>
              identical(_offeredRoutes[id], routes) &&
              routes.contains(key) &&
              identical(peer.negotiated, session) &&
              identical(_relayPeer(id), peer),
        );
      }
      return;
    }
    if (msg.type == ConnectMessageType.tvPlugin) {
      final id = peer.record.deviceId;
      if (!identical(_relayPeer(id), peer) ||
          !peer.negotiated.supports(ConnectCapability.tvPlugin)) {
        return;
      }
      if (msg.payload['action'] == 'ready') {
        if (Platform.isIOS && _appInBackground) {
          _server?.sendTo(
            id,
            ConnectMessage(
              type: ConnectMessageType.tvPlugin,
              id: _randomId('scene'),
              payload: const {'action': 'scene', 'background': true},
            ),
          );
        }
        if (msg.payload['sessionOnly'] == true &&
            msg.payload['zipV1'] == true) {
          _sessionTVs.add(peer);
          if (msg.payload['autoSync'] == true) {
            _sendTVSyncOffer(peer);
          }
        }
        notifyListeners();
      } else if (msg.payload['action'] == 'syncRequest') {
        if (_sessionTVs.contains(peer)) {
          _sendTVSyncOffer(peer, explicitRequest: true);
        }
      } else if (msg.payload['action'] == 'syncAccept') {
        if (_sessionTVs.contains(peer) && msg.payload['accepted'] == true) {
          unawaited(_syncAllTVPlugins(peer));
        }
      } else if (msg.payload['action'] == 'result' &&
          _pendingInstall[peer] == msg.id) {
        _pendingInstall.remove(peer);
        final ok = msg.payload['installed'] == true;
        _installResult[id] = ok;
        _installWaiters.remove(peer)?.complete(ok);
        notifyListeners();
      }
      return;
    }
    if (msg.type == ConnectMessageType.libraryRequest &&
        peer.negotiated.supports(ConnectCapability.tvPlugin) &&
        msg.payload['scope'] == 'pluginRelay') {
      final id = peer.record.deviceId;
      final session = peer.negotiated;
      bool live() =>
          identical(peer.negotiated, session) &&
          identical(_relayPeer(id), peer);
      if (msg.id.isEmpty || msg.id.length > 128 || !live()) return;
      final catalog = _catalogs[session] ??= PluginCatalog<Track>();
      final result = await catalog.request(
        msg.payload,
        available: _sharedSources,
        connected: live,
        play: (tracks, index) => _playOnPeer(tracks, peer.record, start: index),
      );
      if (live()) {
        _server?.sendTo(
          id,
          ConnectMessage(
            type: ConnectMessageType.libraryResponse,
            id: msg.id,
            payload: result,
          ),
        );
      }
      return;
    }
    await _dispatchIncoming(msg, fromPeer: peer.record, replyServer: peer);
  }

  Future<void> _handleClientMessage(ConnectMessage msg) async {
    await _dispatchIncoming(msg, fromPeer: activeRemotePeer);
  }

  Future<void> _dispatchIncoming(
    ConnectMessage msg, {
    PairedDeviceRecord? fromPeer,
    ConnectedPeerSession? replyServer,
  }) async {
    if (_disposed) return;
    if (msg.type.isCalibration) {
      final source = _activeCalibration?.sourceOf(msg, inbound: replyServer);
      if (source != null && source.peerDeviceId == fromPeer?.deviceId) {
        onCalibrationMessage?.call(source, msg);
      }
      return;
    }
    if (msg.type == ConnectMessageType.helloAck && replyServer == null) {
      _notify();
    }
    // A late update from another connection must not replace the active
    // device's volume, queue, or playback state.
    if (msg.type == ConnectMessageType.helloAck ||
        msg.type == ConnectMessageType.stateUpdate ||
        msg.type == ConnectMessageType.queueResponse) {
      final peerId = connectedPeerId;
      final raw = msg.payload['snapshot'];
      if (fromPeer != null && fromPeer.deviceId != peerId) {
        // Keep secondary watch players separate from the primary output.
        if (replyServer != null &&
            raw is Map &&
            (msg.type == ConnectMessageType.stateUpdate ||
                (msg.type == ConnectMessageType.queueResponse &&
                    _requestedInboundState[replyServer] == msg.id))) {
          _rememberCompanionState(
            PlaybackSnapshot.fromJson(raw.cast<String, Object?>()),
            replyServer,
          );
        }
        return;
      }
      if (peerId != null && raw is Map && raw['originDeviceId'] != peerId) {
        return;
      }
    }
    switch (msg.type) {
      case ConnectMessageType.libraryResponse:
        final request = _libraryRequests[msg.id];
        final session = replyServer?.negotiated ?? _client?.negotiated;
        if (request != null &&
            !request.reply.isCompleted &&
            identical(request.session, session) &&
            fromPeer?.deviceId == request.session.peerDeviceId) {
          request.reply.complete(msg.payload);
        }
      case ConnectMessageType.libraryRequest:
        final session = replyServer?.negotiated ?? _client?.negotiated;
        if (fromPeer != null &&
            session != null &&
            msg.id.isNotEmpty &&
            msg.id.length <= 128 &&
            fromPeer.deviceId == session.peerDeviceId &&
            msg.payload['scope'] == 'pluginRelay' &&
            session.supports(ConnectCapability.pluginRelay)) {
          final payload = await _handlePluginRelayRequest(
            msg.payload,
            fromPeer,
          );
          final reply = ConnectMessage(
            type: ConnectMessageType.libraryResponse,
            id: msg.id,
            payload: payload,
          );
          if (replyServer != null) {
            _server?.sendTo(fromPeer.deviceId, reply);
          } else {
            _client?.send(reply);
          }
          return;
        }
        final handler = libraryHandler;
        if (handler == null ||
            fromPeer == null ||
            session == null ||
            msg.id.isEmpty ||
            msg.id.length > 128 ||
            fromPeer.deviceId != session.peerDeviceId ||
            !session.supports(ConnectCapability.playlistLibrary)) {
          return;
        }
        bool connected() =>
            !_disposed &&
            pairedDevices.any(
              (device) => device.deviceId == fromPeer.deviceId,
            ) &&
            (replyServer == null
                ? clientConnected &&
                      activeRemotePeer?.deviceId == fromPeer.deviceId &&
                      identical(_client?.negotiated, session)
                : serverPeers.contains(replyServer) &&
                      identical(replyServer.negotiated, session) &&
                      replyServer.socket.readyState == WebSocket.open);
        if (!connected()) return;
        final payload = await handler(msg.payload, connected);
        if (!connected()) return;
        final reply = ConnectMessage(
          type: ConnectMessageType.libraryResponse,
          id: msg.id,
          payload: payload,
        );
        if (replyServer != null) {
          _server?.sendTo(fromPeer.deviceId, reply);
        } else {
          _client?.send(reply);
        }
      case ConnectMessageType.helloAck:
        if (replyServer == null) {
          _outboundSession = _client?.negotiated;
          _expireLibraryRequests();
          onCompanionChanged?.call();
        }
        final snapRaw = msg.payload['snapshot'];
        if (snapRaw is Map) {
          final snap = PlaybackSnapshot.fromJson(
            snapRaw.cast<String, Object?>(),
          );
          if (snap.originDeviceId != config.deviceId) {
            _rememberCompanionState(snap, replyServer);
            _arbiter.acceptAuthoritative(snap);
            _applyIncomingRemoteSnapshot(snap, fromPeer: fromPeer);
          }
        }
      case ConnectMessageType.stateUpdate:
        final snapRaw = msg.payload['snapshot'];
        if (snapRaw is Map) {
          final snap = PlaybackSnapshot.fromJson(
            snapRaw.cast<String, Object?>(),
          );
          _rememberCompanionState(snap, replyServer);
          final decision = _arbiter.evaluateIncoming(snap);
          if (decision == ArbitrationDecision.accept) {
            _applyIncomingRemoteSnapshot(snap, fromPeer: fromPeer);
          }
        }
      case ConnectMessageType.queueRequest:
        final full = buildLocalSnapshot(includeQueue: true);
        final relay = _needsPrivateSnapshot(replyServer);
        final reply = ConnectMessage(
          type: ConnectMessageType.queueResponse,
          id: msg.id,
          payload: {
            'snapshot': (relay ? full.forPluginRelay() : full).toJson(),
          },
        );
        if (replyServer != null) {
          _server?.sendTo(replyServer.record.deviceId, reply);
        } else {
          _client?.send(reply);
        }
      case ConnectMessageType.queueResponse:
        final snapRaw = msg.payload['snapshot'];
        if (snapRaw is Map) {
          final snap = PlaybackSnapshot.fromJson(
            snapRaw.cast<String, Object?>(),
          );
          // A watch probe is never allowed to replace the primary queue.
          if (msg.id.startsWith('watch-q-')) {
            if (replyServer != null &&
                _requestedInboundState[replyServer] == msg.id) {
              _rememberCompanionState(snap, replyServer);
            }
            return;
          }
          _rememberCompanionState(snap, replyServer);
          final prev = remoteSnapshot;
          if (prev != null && snap.originDeviceId == prev.originDeviceId) {
            remoteSnapshot = prev.copyWith(
              queue: snap.queue,
              queueIndex: snap.queueIndex,
              queueVersion: snap.queueVersion,
              queueTotal: snap.queueTotal,
            );
          } else {
            remoteSnapshot = snap;
            unawaited(_syncAndroidRemoteVolume());
          }
          _notify();
        }
      case ConnectMessageType.command:
        _applyRemoteCommand(msg, fromPeer: fromPeer);
      case ConnectMessageType.handoffRequest:
        final req = HandoffRequestPayload.fromJson(msg.payload);
        await _executeIncomingHandoff(
          req,
          fromPeer: fromPeer,
          replyServer: replyServer,
        );
      case ConnectMessageType.handoffAck:
        final ack = HandoffAckPayload.fromJson(msg.payload);
        if (handoffGuard.consumeAccepted(ack.handoffId) && ack.accepted) {
          _suppressLocalEmit = true;
          _suppressRemoteIntercept = true;
          try {
            app.pause();
          } finally {
            _suppressRemoteIntercept = false;
            _suppressLocalEmit = false;
          }
          _wasLocalPlaying = false;
          _activeOutputPeerId = fromPeer?.deviceId ?? connectedPeerId;
          _syncInterpTimer();
          unawaited(_syncAndroidRemoteVolume());
          _lastHandoffTier = ack.tier?.label ?? '';
          _statusMessage = 'Playing on peer (${ack.tier?.label ?? 'OK'})';
          _notify();
        } else if (!ack.accepted) {
          _statusMessage = 'Handoff rejected: ${ack.error}';
          _notify();
        }
      default:
        break;
    }
  }

  void _applyRemoteCommand(ConnectMessage msg, {PairedDeviceRecord? fromPeer}) {
    final action = ConnectCommandAction.fromWire(
      msg.payload['action'] as String?,
    );
    if (action == null) return;
    if (action == ConnectCommandAction.requestHandoff) {
      unawaited(handoffToActivePeer(targetPeer: fromPeer));
      return;
    }
    _suppressLocalEmit = true;
    try {
      applyLocalCommand(action, msg.payload);
    } finally {
      _suppressLocalEmit = false;
    }
    emitLocalState(force: true);
  }

  /// Execute synchronously on this player, even while the phone UI is
  /// controlling another output. The normal playback arbitration still runs.
  void runOnLocalPlayer(void Function() command) {
    final previous = _suppressRemoteIntercept;
    _suppressRemoteIntercept = true;
    try {
      command();
    } finally {
      _suppressRemoteIntercept = previous;
    }
  }

  void applyLocalCommand(
    ConnectCommandAction action,
    Map<String, Object?> payload,
  ) => runOnLocalPlayer(() {
    switch (action) {
      case ConnectCommandAction.play:
        app.play();
      case ConnectCommandAction.pause:
        app.pause();
      case ConnectCommandAction.toggle:
        app.togglePlay();
      case ConnectCommandAction.next:
        app.next();
      case ConnectCommandAction.prev:
        app.prev();
      case ConnectCommandAction.seek:
        final v = (payload['value'] as num?)?.toDouble();
        if (v != null) app.seekTo(v);
      case ConnectCommandAction.setVolume:
        final v = payload['value'];
        if (v is num && v.isFinite) app.setVolume(v.toDouble());
      case ConnectCommandAction.volumeDelta:
        final d = payload['value'];
        if (d is num && d.isFinite && d != 0) app.volumeBy(d.toDouble());
      case ConnectCommandAction.setMute:
        final b = payload['value'];
        if (b == null || (b is bool && b != app.muted)) app.toggleMute();
      case ConnectCommandAction.setShuffle:
        final b = payload['value'] as bool?;
        if (b == null || b != app.shuffle) app.toggleShuffle();
      case ConnectCommandAction.setRepeat:
        final mode = ConnectRepeatMode.fromWire(payload['value'] as String?);
        app.setLoopMode(switch (mode) {
          ConnectRepeatMode.all => LoopMode.all,
          ConnectRepeatMode.one => LoopMode.one,
          ConnectRepeatMode.off => LoopMode.off,
        });
      case ConnectCommandAction.playQueueAt:
        final i = (payload['index'] as num?)?.toInt();
        if (i != null) app.playQueueAt(i);
      case ConnectCommandAction.replaceQueue:
        break;
      case ConnectCommandAction.requestHandoff:
        break;
    }
  });

  Future<void> _executeIncomingHandoff(
    HandoffRequestPayload req, {
    PairedDeviceRecord? fromPeer,
    ConnectedPeerSession? replyServer,
  }) async {
    final target = req.snapshot.currentTrack;
    void sendAck(HandoffAckPayload ack) {
      final msg = ConnectMessage(
        type: ConnectMessageType.handoffAck,
        id: req.handoffId,
        payload: ack.toJson(),
      );
      if (replyServer != null) {
        _server?.sendTo(replyServer.record.deviceId, msg);
      } else {
        _client?.send(msg);
      }
    }

    if (target == null) {
      sendAck(
        HandoffAckPayload(
          handoffId: req.handoffId,
          accepted: false,
          error: 'empty_track',
        ),
      );
      return;
    }

    final availableSources = {for (final s in app.sources.all) s.id};
    Track? resolvedTrack;
    HandoffTier? usedTier;
    _isRemoteL3Playback = false;

    // L1: Direct plugin-source playback handoff (preserves 100% QuickJS plugin compatibility).
    if (TrackHandoffMatcher.canAttemptL1(target, availableSources)) {
      resolvedTrack = _buildTrackFromRef(target);
      usedTier = HandoffTier.l1;
    }

    // L2: Cross-source fuzzy metadata search fallback.
    if (resolvedTrack == null && !target.isLocal) {
      resolvedTrack = await _attemptL2Match(target);
      if (resolvedTrack != null) usedTier = HandoffTier.l2;
    }

    // L3: Local lossless raw HTTP Range stream via loopback TLS proxy + artwork/lyrics proxy.
    final l3ByIndex = <int, HandoffL3Track>{
      for (final entry in req.l3Tracks) entry.queueIndex: entry,
    };
    final activeIdx = req.snapshot.queueIndex;
    if (!l3ByIndex.containsKey(activeIdx) &&
        req.l3StreamPath.isNotEmpty &&
        req.streamToken.isNotEmpty) {
      l3ByIndex[activeIdx] = HandoffL3Track(
        queueIndex: activeIdx,
        streamToken: req.streamToken,
        streamPath: req.l3StreamPath,
        artworkPath: req.l3ArtworkPath,
        lyricsPath: req.l3LyricsPath,
      );
    }
    final registeredL3Queue = <int, Track>{};
    if (l3ByIndex.isNotEmpty && fromPeer != null) {
      final livePeer = discoveredPeers
          .where((p) => p.deviceId == fromPeer.deviceId)
          .firstOrNull;
      final candidateHosts =
          <String>[
                if (_client?.activeHost.isNotEmpty == true &&
                    activeRemotePeer?.deviceId == fromPeer.deviceId)
                  _client!.activeHost,
                if (livePeer != null) ...livePeer.hosts,
                ...fromPeer.hosts,
              ]
              .map((h) => h.trim().split('%').first)
              .where((h) => h.isNotEmpty)
              .toSet()
              .toList();
      final port = (livePeer != null && livePeer.port > 0)
          ? livePeer.port
          : fromPeer.port;
      final host = candidateHosts.isNotEmpty ? candidateHosts.first : '';
      if (host.isNotEmpty) {
        await _cleanupL3Resources();
        final incomingQueue = req.snapshot.queue;
        for (final entry in l3ByIndex.entries) {
          final idx = entry.key;
          final l3Item = entry.value;
          final qRef =
              (incomingQueue != null && idx >= 0 && idx < incomingQueue.length)
              ? incomingQueue[idx]
              : (idx == activeIdx ? target : null);
          if (qRef == null) continue;
          final key = 'l3_${req.handoffId}_$idx';
          final proxyUrl = await loopbackProxy.registerStream(
            remoteHost: host,
            remotePort: port,
            remotePath: l3Item.streamPath,
            fingerprintSha256: fromPeer.fingerprintSha256,
            streamToken: l3Item.streamToken,
          );
          _l3StreamUrls[key] = proxyUrl;
          _l3StreamTypes[key] = _streamTypeFromMimeOrPath(
            l3Item.mimeType,
            l3Item.streamPath,
          );

          var coverPath = '';
          if (l3Item.artworkPath.isNotEmpty &&
              _client != null &&
              idx == activeIdx) {
            final artBytes = await _client!.fetchBytes(
              host: host,
              port: port,
              path: l3Item.artworkPath,
              expectedFingerprintSha256: fromPeer.fingerprintSha256,
              queryToken: l3Item.streamToken,
            );
            if (artBytes != null && artBytes.isNotEmpty) {
              final artFile = File(
                p.join(_connectDir.path, 'l3_cover_$key.jpg'),
              );
              await artFile.writeAsBytes(artBytes);
              _l3TempCoverFiles.add(artFile.path);
              coverPath = artFile.path;
            }
          }
          if (l3Item.lyricsPath.isNotEmpty &&
              _client != null &&
              idx == activeIdx) {
            final lyrBytes = await _client!.fetchBytes(
              host: host,
              port: port,
              path: l3Item.lyricsPath,
              expectedFingerprintSha256: fromPeer.fingerprintSha256,
              queryToken: l3Item.streamToken,
            );
            if (lyrBytes != null && lyrBytes.isNotEmpty) {
              _l3Lyrics[key] = utf8.decode(lyrBytes, allowMalformed: true);
            }
          }
          registeredL3Queue[idx] = Track(
            title: qRef.title,
            artist: qRef.artist,
            album: qRef.album,
            cover: coverPath,
            seconds: (qRef.durationMs / 1000).round(),
            ref: m.Track(
              id: key,
              name: qRef.title,
              source: l3SourceId,
              artists: [m.Artist(id: '', name: qRef.artist)],
              album: m.Album(id: '', name: qRef.album, imageUrl: coverPath),
              duration: qRef.durationMs,
            ),
          );
        }
        if (resolvedTrack == null && registeredL3Queue.containsKey(activeIdx)) {
          resolvedTrack = registeredL3Queue[activeIdx];
          _isRemoteL3Playback = true;
          usedTier = HandoffTier.l3;
        }
      }
    }

    if (resolvedTrack == null || usedTier == null) {
      sendAck(
        HandoffAckPayload(
          handoffId: req.handoffId,
          accepted: false,
          error: 'no_matching_source',
        ),
      );
      _statusMessage = 'Handoff failed: no matching source for ${target.title}';
      _notify();
      return;
    }

    final effectiveDurMs = target.durationMs > 0
        ? target.durationMs
        : req.snapshot.durationMs;
    if (resolvedTrack.seconds <= 0 && effectiveDurMs > 0) {
      resolvedTrack = Track(
        title: resolvedTrack.title,
        artist: resolvedTrack.artist,
        album: resolvedTrack.album,
        cover: resolvedTrack.cover,
        seconds: (effectiveDurMs / 1000).round(),
        ref: resolvedTrack.ref,
      );
    }

    // Calibrate target seek after accounting for elapsed time and peer clock skew.
    final now = DateTime.now().millisecondsSinceEpoch + clockOffsetMs;
    final expectedMs = PeerStateArbiter.interpolatePositionMs(
      req.snapshot,
      now,
    );
    final startSec = expectedMs > 500 ? expectedMs / 1000.0 : 0.0;

    _suppressLocalEmit = true;
    _suppressRemoteIntercept = true;
    try {
      final incomingQueue = req.snapshot.queue;
      if (incomingQueue != null && incomingQueue.isNotEmpty) {
        final queueTracks = [
          for (var i = 0; i < incomingQueue.length; i++)
            registeredL3Queue[i] ?? _buildTrackFromRef(incomingQueue[i]),
        ];
        final targetIdx = req.snapshot.queueIndex.clamp(
          0,
          queueTracks.length - 1,
        );
        queueTracks[targetIdx] = resolvedTrack;
        app.playList(
          queueTracks,
          start: targetIdx,
          shuffled: req.snapshot.shuffle,
          preserveOrder: true,
          play: req.snapshot.playing,
          startPosition: startSec,
        );
      } else {
        app.playTrack(
          resolvedTrack,
          play: req.snapshot.playing,
          startPosition: startSec,
        );
      }
      app.setLoopMode(switch (req.snapshot.repeatMode) {
        ConnectRepeatMode.all => LoopMode.all,
        ConnectRepeatMode.one => LoopMode.one,
        ConnectRepeatMode.off => LoopMode.off,
      });
    } finally {
      _suppressRemoteIntercept = false;
      _suppressLocalEmit = false;
    }

    // Wait for stream resolution and engine open before confirming handoff.
    final opened = await app.waitForTrackOpened(resolvedTrack.key);
    if (!opened) {
      sendAck(
        HandoffAckPayload(
          handoffId: req.handoffId,
          accepted: false,
          error: 'playback_open_failed',
        ),
      );
      _statusMessage = 'Handoff failed: unable to open ${target.title}';
      diagnostics.add(
        'W',
        'handoff',
        'Rejected ${usedTier.label} for ${target.title}: engine did not open',
      );
      _notify();
      return;
    }

    _activeOutputPeerId = null;
    _wasLocalPlaying = req.snapshot.playing;
    _arbiter.syncRevision(req.snapshot.revision);
    _syncInterpTimer();
    unawaited(_syncAndroidRemoteVolume());

    _lastHandoffTier = usedTier.label;
    _statusMessage = 'Handoff active (${usedTier.label}): ${target.title}';
    sendAck(
      HandoffAckPayload(
        handoffId: req.handoffId,
        accepted: true,
        tier: usedTier,
        startedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    emitLocalState(force: true);
    diagnostics.add(
      'I',
      'handoff',
      'Accepted ${usedTier.label} for ${target.title}',
    );
    _notify();
  }

  /// Lazily resolves a cross-source handoff queue track whose original plugin
  /// source is unavailable on this device (P1-11).
  Future<Track?> resolveCrossSourceTrack(Track t) async {
    final r = t.ref;
    if (r == null || r.source == 'local' || r.source == l3SourceId) return null;
    return _attemptL2Match(
      ConnectTrackRef(
        sourceId: r.source,
        trackId: r.id,
        title: t.title,
        artist: t.artist,
        album: t.album,
        durationMs: t.seconds * 1000,
        coverUrl: t.cover,
      ),
    );
  }

  Track _buildTrackFromRef(ConnectTrackRef ref) => Track(
    title: ref.title,
    artist: ref.artist,
    album: ref.album,
    cover: ref.coverUrl,
    seconds: (ref.durationMs / 1000).round(),
    ref: m.Track(
      id: ref.trackId,
      name: ref.title,
      source: ref.sourceId,
      artists: [m.Artist(id: '', name: ref.artist)],
      album: m.Album(id: '', name: ref.album, imageUrl: ref.coverUrl),
      duration: ref.durationMs,
    ),
  );

  Future<Track?> _attemptL2Match(ConnectTrackRef target) async {
    final query = '${target.title} ${target.artist}'.trim();
    if (query.isEmpty) return null;
    for (final src in app.sources.all) {
      if (!src.can(Op.search) || src.id == 'local') continue;
      try {
        final res = await src.search(query, m.SearchKind.tracks);
        final candidates = <ConnectTrackRef>[];
        _l1TrackCache.clear();
        for (final t in res.tracks) {
          final resolvedSource = t.source.isNotEmpty ? t.source : src.id;
          _l1TrackCache['$resolvedSource:${t.id}'] = t.withSource(
            resolvedSource,
          );
          candidates.add(
            ConnectTrackRef(
              sourceId: resolvedSource,
              trackId: t.id,
              title: t.name,
              artist: t.artistNames,
              album: t.album.name,
              durationMs: t.duration,
              coverUrl: t.album.imageUrl,
            ),
          );
        }
        final best = TrackHandoffMatcher.pickBestL2Match(target, candidates);
        if (best != null) {
          final hit =
              _l1TrackCache['${best.candidate.sourceId}:${best.candidate.trackId}'];
          if (hit != null) return Track.of(hit);
        }
      } catch (e) {
        diagnostics.add('W', 'matcher', 'L2 search failed on ${src.id}: $e');
      }
    }
    return null;
  }

  Future<void> _checkWindowsFirewall() async {
    if (!Platform.isWindows) return;
    final port = listeningPort > 0 ? listeningPort : config.port;
    _firewallHint =
        'netsh advfirewall firewall add rule name="Sonara Connect TCP" dir=in action=allow profile=any protocol=TCP localport=$port';
    try {
      final res = await Process.run('netsh', [
        'advfirewall',
        'firewall',
        'show',
        'rule',
        'name=Sonara Connect TCP',
      ]);
      _firewallAllowed = res.exitCode == 0;
    } catch (_) {
      _firewallAllowed = false;
    }
  }

  static String _defaultDeviceName() => Platform.isAndroid
      ? 'Android Phone'
      : Platform.isIOS
      ? 'Sonara · iOS'
      : Platform.localHostname.isNotEmpty
      ? Platform.localHostname
      : 'Desktop Player';

  static String _randomId(String prefix) {
    final rng = Random.secure();
    final suffix = List<int>.generate(
      6,
      (_) => rng.nextInt(16),
    ).map((n) => n.toRadixString(16)).join();
    return '$prefix-$suffix';
  }

  bool _notifyScheduled = false;

  void _notify() {
    if (_disposed) return;
    try {
      final phase = SchedulerBinding.instance.schedulerPhase;
      if (phase == SchedulerPhase.persistentCallbacks ||
          phase == SchedulerPhase.midFrameMicrotasks) {
        if (_notifyScheduled) return;
        _notifyScheduled = true;
        SchedulerBinding.instance.addPostFrameCallback((_) {
          _notifyScheduled = false;
          if (!_disposed) notifyListeners();
        });
        return;
      }
    } catch (_) {}
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _calibration = null;
    onCalibrationMessage = null;
    _volumeModeRetry?.cancel();
    _nativeChannel?.setMethodCallHandler(null);
    unawaited(_syncAndroidRemoteVolume());
    _nativeChannel = null;
    _expireLibraryRequests();
    app.removeListener(_onAppStateChanged);
    _stopTimers();
    _pairPromptTimer?.cancel();
    _autoReconnectTimer?.cancel();
    unawaited(stopService());
    unawaited(_cleanupL3Resources());
    unawaited(loopbackProxy.stop());
    super.dispose();
  }
}
