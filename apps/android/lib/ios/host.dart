// SwiftUI owns navigation and rendering. This host uses the same AppState,
// sources, QuickJS runtimes, player and extensions as the Android app.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:intl/date_symbol_data_local.dart';
import 'package:path/path.dart' as p;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../cache/image_cache.dart';
import '../cache/requests.dart';
import '../cover_color.dart';
import '../extensions/room_acoustics_controller.dart';
import '../data.dart';
import '../l10n/l10n.dart';
import '../log.dart';
import '../music/eq.dart';
import '../music/models.dart' as m;
import '../music/player.dart';
import '../music/replay_gain.dart';
import '../music/source.dart';
import '../pages/plugin_ui.dart' show officialPlugins;
import '../pages/remote.dart' show greet;
import '../plugin/installer.dart';
import '../plugin/locale.dart';
import '../plugin/manifest.dart';
import '../plugin/plugin_source.dart';
import '../state.dart';
import '../theme.dart' show activeTheme, appRenderPause;
import '../ui/frame_clock.dart';
import '../ui/misc.dart' show toast;
import 'lyric_cues.dart';
import 'mac_calibration.dart';
import 'room.dart';
import 'storage.dart';
import 'watch_endpoints.dart';
import 'watch_library.dart';
import 'watch_playback.dart';

part 'catalog.dart';
part 'extensions.dart';

const _channel = MethodChannel('com.Fclosesource.sonara/ios');

void _applyLanguage(String code) {
  final language = AppLanguage.byCode(switch (code) {
    'zh-Hans' => 'zh',
    'zh-Hant' => 'zh_Hant',
    _ => code,
  });
  final locale =
      language.locale ??
      resolveAppLocale(
        WidgetsBinding.instance.platformDispatcher.locales,
        AppLocalizations.supportedLocales,
      );
  currentLocale = locale;
  L = lookupAppLocalizations(locale);
  onGlobalLocaleChanged?.call(locale);
}

Future<void> startIOS() async {
  try {
    final config = await _channel.invokeMapMethod<String, String>('configure');
    final docs = config!['documents']!;
    AppState.iosDocumentsDir = docs;
    AppState.activateIOSAudio = () =>
        _channel.invokeMethod<void>('activateAudio');
    Directory(docs).createSync(recursive: true);
    AppLog.start(p.join(AppState.supportDir(), 'logs'));
    final storage = IOSStorage(p.dirname(docs), AppState.supportDir());
    storage.prepare();
    storage.read();
    _applyLanguage(config['language'] ?? 'system');
    await initializeDateFormatting();
    CoverColors.instance.initDiskCache(
      p.join(AppState.resolvedCacheRoot(), 'cover_colors.json'),
    );
    AudioEngine.init(silentSimulator: config['silentClock'] == '1');
    final app = AppState();
    app.musicFolders = [docs];
    app.liked.addAll(storage.favorites);
    app.savedAlbums.addAll(storage.albums);
    final host = _IOSHost(app, storage);
    await host.start();
  } catch (error, stack) {
    debugPrint('Sonara initialization failed: $error\n$stack');
    await _channel.invokeMethod<void>('failure', '$error');
  }
}

typedef _Json = Map<String, Object?>;

class _IOSHost {
  _IOSHost(this.app, this.storage);
  final AppState app;
  final IOSStorage storage;
  late final macCalibration = MacCalibration(app, changed);
  final _catalog = <String, Track>{};
  final _sent = <String, String>{};
  Object? _libraryStamp;
  List<Track> _queue = [];
  final _lyrics = IOSLyricTimeline();
  PluginPackage? _staged;
  Timer? _pending;
  Timer? _seekUpdate;
  String? _lastKey;
  String? _lastEndpoints;
  bool _background = false;

  Future<void> start() async {
    app.connect.libraryHandler = (request, connected) =>
        localWatchLibrary(app, request, connected);
    _channel.setMethodCallHandler((call) async {
      final a = (call.arguments as Map? ?? const {}).cast<String, Object?>();
      try {
        // A watch refresh must not cause another player publication.
        if (call.method == 'watchEndpoints') {
          return watchEndpoints(app.connect);
        }
        if (call.method == 'watchActive') {
          if (a case {'value': bool active, 'background': bool background}) {
            app.connect.setWatchActive(active, background: background);
          }
          return null;
        }
        if (call.method == 'watchState') {
          if (a['action'] == 'state') await app.connect.prepareWatchSnapshot();
          app.connect.ensureInboundSnapshot();
          return jsonEncode(watchState(app));
        }
        if (call.method == 'watchCommand') {
          final result = watchCommand(app, a);
          if (a['action'] == 'seek' && !result.containsKey('error')) {
            sendPosition();
          }
          return jsonEncode(result);
        }
        if (call.method == 'watchLibrary') {
          return jsonEncode(await watchLibrary(app, a));
        }
        if (call.method == 'logs.export') {
          return jsonEncode(await AppLog.exportText());
        }
        if (call.method == 'artwork') {
          final url = ImageVariants.resolve(
            a['url'] as String,
            a['width'] as int,
          );
          if (!['https', 'http'].contains(Uri.tryParse(url)?.scheme)) {
            return null;
          }
          return await ImageDiskCache.instance.bytes(url);
        }
        // A live drag only updates the playhead. Publish the rest of the
        // player once, on release, when the engine actually seeks.
        if (call.method == 'scrub') {
          final value = a['value'];
          if (value is num &&
              !app.connect.isControllingRemote &&
              app.hasQueue &&
              _matchesPlaybackTarget(a)) {
            app.scrub(value.toDouble());
          } else {
            app.cancelScrub();
          }
          sendPosition();
          return null;
        }
        final result = await perform(call.method, a);
        changed();
        return result == null ? null : jsonEncode(result);
      } catch (e) {
        final message = switch (e) {
          SourceError(:final reason) when reason.isNotEmpty => reason,
          InstallError(:final message) => message,
          _ => '$e',
        };
        throw PlatformException(code: call.method, message: message);
      }
    });
    app.addListener(changed);
    app.pos.addListener(positionChanged);
    app.onLyricClockReady = positionChanged;
    app.audioPro.addListener(changed);
    app.roomAcoustics.addListener(changed);
    app.connect.onCompanionChanged = () =>
        _channel.invokeMethod<void>('watchChanged').ignore();
    app.connect.addListener(() {
      // The local slider can disappear before its release gesture arrives.
      if (app.connect.isControllingRemote) app.cancelScrub();
      changed();
    });
    app.themeEngine.addListener(changed);
    app.pluginUi.addListener(changed);
    toast.addListener(() {
      if (toast.value case final text?) {
        _channel.invokeMethod<void>('notice', text).ignore();
      }
    });
    macCalibration.init();
    app.initExtensions();
    final library = app.initLocalLibrary();
    final plugins = app.loadPlugins();
    publish();
    await Future.wait([library, plugins]);
    changed();
    if (app.hasQueue && !app.hasLyrics && !app.lyricsLoading) {
      await app.reloadLyrics();
    }
  }

  // Coalesce the bursts of changes that occur when a song opens or a page
  // of library results arrives. Progress never sends the library or queue.
  void changed() {
    _pending ??= Timer(const Duration(milliseconds: 25), () {
      _pending = null;
      publish();
    });
  }

  void positionChanged() {
    // AppState already samples the engine at about 10 Hz. Don't add a second
    // 120 ms delay before anchoring the native display clock.
    _seekUpdate ??= Timer(
      _background ? const Duration(seconds: 1) : Duration.zero,
      () {
        _seekUpdate = null;
        // Publish any new timeline before its first periodic clock sample.
        if (_pending == null) sendPosition();
      },
    );
  }

  void sendPosition() {
    // A seek or foreground resume must supersede the slower background timer.
    _seekUpdate?.cancel();
    _seekUpdate = null;
    _channel.invokeMethod<void>('position', iosPlaybackPosition(app)).ignore();
  }

  void send(String method, Object data) {
    final encoded = jsonEncode(data);
    if (_sent[method] == encoded) return;
    _sent[method] = encoded;
    _channel.invokeMethod<void>(method, encoded).ignore();
  }

  void publish() {
    final c = app.connect;
    final remote = c.shouldShowRemotePlayer;
    if (!remote && app.hasQueue && app.playing && app.track.key != _lastKey) {
      _lastKey = app.track.key;
      storage.record(app.track.key);
    }
    publishCatalog();
    if (remote) {
      c.ensureRemoteQueueRequested();
      send('queue', [for (final r in c.remoteQueue) remoteSong(r)]);
    } else if (!_sent.containsKey('queue') ||
        !listEquals(_queue, app.queue) ||
        _sent['remote'] == 'true') {
      _queue = List.of(app.queue);
      send('queue', [for (final track in _queue) song(track)]);
    }
    _sent['remote'] = '$remote';
    if (_lyrics.update(app) case final lines?) send('lyrics', lines);
    send('player', {
      'track': remote
          ? remoteSong(c.remoteTrack!)
          : app.hasQueue
          ? song(app.track)
          : null,
      'playing': remote ? c.remotePlaying : app.playing,
      'index': remote ? c.remoteSnapshot!.queueIndex : app.index,
      'shuffle': remote ? c.remoteShuffle : app.shuffle,
      'loop': (remote ? c.remoteRepeatMode : app.repeatMode).name,
      'volume': remote ? c.remoteVolume : app.volume,
      'muted': remote ? c.remoteMuted : app.muted,
      'remote': remote ? c.remoteDeviceLabel : '',
      'peer': remote ? c.connectedPeerId : null,
      'offset': app.lyricOffsetMs,
      'loadingLyrics': app.lyricsLoading,
      'lyricImportKey': remote ? null : app.lyricImportKey,
      'hasImportedLyrics': !remote && app.hasImportedLyrics,
      'lyricMode': app.lyricMode.name,
      'karaoke': app.simulateKaraokeLrc,
      'sleepAt': app.sleepAt?.millisecondsSinceEpoch,
      'sleepAfterTrack': app.sleepAfterTrack,
      'comments': !remote && app.hasQueue && app.canComments,
      'similar': !remote && app.hasQueue && app.canSimilar,
      'type': app.currentStreamType,
    });
    send('collection', {
      'liked': app.liked.toList(),
      'recent': storage.recent,
      'queries': app.searchQueries,
      'hits': [
        for (final hit in app.searchHits)
          if (hit.source == app.effectiveSourceId) searchHit(hit),
      ],
      'scanning': app.scanning,
      'scanCount': app.scanProgress,
      'source': app.effectiveSourceId,
      'sourceName': app.sources[app.sourceId]?.info.name ?? L.sourceLocal,
      'ops': app.sources[app.sourceId]?.ops.toList() ?? <String>[],
      'searchKinds': [
        for (final kind
            in app.sources[app.sourceId]?.searchKinds ?? const <m.SearchKind>{})
          kind.name,
        if (app.localMode) 'playlists',
      ],
      'loaded': app.pluginsLoaded,
      'lyricsSource': app.lyricsSourceId,
      'defaultTab': app.libraryDefaultTab.name,
      'account': app.accounts[app.sourceId]?.name ?? '',
      'greeting': greet(DateTime.now(), L),
      'date': formatHomeDate(DateTime.now(), currentLocale),
    });
    send('audio', {
      'eq': app.eq.enabled,
      'preset': app.eq.preset.name,
      'bands': app.eq.gains,
      'preamp': app.eq.manualPreampDb,
      'gain': app.gainMode.name,
      'ceiling': app.audioPro.volumeCeiling,
      'bypass': app.audioPro.bitPerfectEnabled,
      'cacheLimit': app.cacheLimitBytes,
      'presets': [for (final preset in app.eq.savedPresets) preset.toJson()],
    });
    send('room', {...iosRoomState(app.roomAcoustics), ...macCalibration.state});
    publishExtensions();
    // The visible player can stay unchanged when a paired Mac moves to a
    // different address, rotates credentials, or is removed from the list.
    final endpoints = watchEndpoints(c);
    if (endpoints != null && endpoints != _lastEndpoints) {
      _lastEndpoints = endpoints;
      _channel.invokeMethod<void>('watchChanged').ignore();
    }
    sendPosition();
  }

  Track trackFor(Object? key) {
    final t = _catalog[key];
    if (t == null || t.ref == null) throw StateError(L.sourceNotFound);
    return t;
  }

  // The selected device can change between touch-down and release, even
  // when the new device has the same display name as the previous one.
  bool _matchesPlaybackTarget(_Json args) {
    final c = app.connect;
    if (c.isControllingRemote != c.shouldShowRemotePlayer) return false;
    if (args['targetPeer'] case final String target) {
      if (target != (c.isControllingRemote ? c.connectedPeerId : '')) {
        return false;
      }
    }
    if (args['targetTrack'] case final String target) {
      if (c.shouldShowRemotePlayer) {
        final t = c.remoteTrack!;
        return target == '${t.sourceId}:${t.trackId}';
      }
      return app.hasQueue && target == app.track.key;
    }
    return true;
  }

  Future<Object?> perform(String method, _Json args) async {
    final value = args['value'];
    final id = args['id'] as String? ?? '';
    switch (method) {
      case 'lifecycle':
        _background = value == 'background';
        // The headless engine has no widget lifecycle listener. Relay the
        // actual scene visibility so speculative downloads pause with the UI.
        appRenderPause.setWindowHidden(_background);
        CoverColors.instance.setPreloadPaused(_background);
        FrameClock.instance.setPaused(_background);
        app.connect.setAppBackgrounded(_background);
        if (_background) app.hintPluginsIdleGc();
        await app.roomAcoustics.iosEnvironmentChanged(background: _background);
        if (_background) {
          await macCalibration.cancel();
          app.cancelScrub();
          await app.flushPlayerState();
        } else {
          app.onAppResume();
          app.refreshLibrary();
          sendPosition();
        }
      case 'rescan':
        if (app.remote && value != 'import') {
          app.reloadLibrary();
        } else {
          if (value == 'import' && !app.localMode) app.setSource('local');
          await app.loadLibrary(forceFull: value == 'full');
        }
      case 'stopScan':
        app.cancelScan();
      case 'source':
        app.setSource(id);
      case 'language':
        _applyLanguage(id);
        _libraryStamp = null;
      case 'defaultTab':
        app.setLibraryDefaultTab(LibraryDefaultTab.values.byName(id));
      case 'coverTone':
        // Reuse Android's sampled cover color and the same disk cache. Only
        // allow local covers inside this app's container.
        if (id.isNotEmpty &&
            !id.startsWith('https://') &&
            !id.startsWith('http://')) {
          final location = id.startsWith('file://')
              ? Uri.parse(id).toFilePath()
              : id;
          final resolved = await File(location).resolveSymbolicLinks();
          final home = await Directory(storage.home).resolveSymbolicLinks();
          if (!p.isWithin(home, resolved)) return null;
        }
        final tone = await CoverColors.instance.load(id);
        return {
          'deep': tone.deep.toARGB32(),
          'card': tone.card.toARGB32(),
          'ink': tone.onCard.toARGB32(),
        };
      case 'playList':
        final list = (args['keys'] as List).map(trackFor).toList();
        app.playList(
          list,
          start: args['index'] as int? ?? 0,
          shuffled: args['shuffle'] as bool?,
          name: args['title'] as String? ?? '',
          from: args['from'] as String? ?? '',
        );
      case 'play':
        app.play();
      case 'pause':
        app.pause();
      case 'toggle':
        app.togglePlay();
      case 'cycleMode':
        if (app.connect.shouldShowRemotePlayer) {
          app.connect.remoteCyclePlayMode();
        } else if (app.shuffle) {
          app
            ..toggleShuffle()
            ..setLoopMode(LoopMode.off);
        } else {
          switch (app.repeatMode) {
            case LoopMode.off:
              app.setLoopMode(LoopMode.all);
            case LoopMode.all:
              app.setLoopMode(LoopMode.one);
            case LoopMode.one:
              app
                ..setLoopMode(LoopMode.off)
                ..toggleShuffle();
          }
        }
      case 'prev':
        app.prev();
      case 'next':
        app.next();
      case 'shuffle':
        app.toggleShuffle();
      case 'repeat':
        app.toggleRepeat();
      case 'seek':
        if (!_matchesPlaybackTarget(args)) {
          app.cancelScrub();
          sendPosition();
          return null;
        }
        app.seekTo((value as num).toDouble());
        sendPosition();
        _channel.invokeMethod<void>('watchChanged').ignore();
      case 'volume':
      case 'mute':
        if (!_matchesPlaybackTarget(args)) return null;
        if (method == 'mute') {
          app.toggleMute();
        } else {
          app.setVolume((value as num).toDouble());
        }
      case 'queueAt':
        final index = value as int;
        if (index >= 0 &&
            index <
                (app.connect.shouldShowRemotePlayer
                    ? app.connect.remoteQueue.length
                    : app.queue.length)) {
          app.playQueueAt(index);
        }
      case 'addNext':
        app.addNext(trackFor(id));
      case 'append':
        app.addToQueue(trackFor(id));
      case 'appendList':
        app.addToQueueMany((args['keys'] as List).map(trackFor).toList());
      case 'moveQueue':
        app.moveQueueItem(args['from'] as int, args['to'] as int);
      case 'removeQueue':
        app.removeQueueAt(value as int);
      case 'clearQueue':
        app.clearQueue();
      case 'like':
        final track = trackFor(id);
        app.toggleLike(track);
        if (track.ref?.source == 'local') {
          storage.favorites = app.liked
              .where((k) => k.startsWith('local:'))
              .toList();
          storage.save();
        }
      case 'clearRecents':
        storage.recent.clear();
        storage.save();
      case 'remember':
        app.rememberQuery(id);
        final track = args['track'];
        if (track != null) {
          app.rememberHit(SearchHit.ofTrack(trackFor(track).ref!));
        } else if (args['item'] case final String item) {
          app.rememberHit(
            SearchHit(
              kind: args['kind'] as String,
              source: app.effectiveSourceId,
              id: item,
              title: args['title'] as String,
              sub: args['subtitle'] as String,
              cover: args['cover'] as String,
            ),
          );
        }
      case 'forgetHit':
        final hit = app.searchHits.where((h) => h.key == id).firstOrNull;
        if (hit != null) app.forgetHit(hit);
      case 'clearQueries':
        app.clearSearchQueries();
      case 'sleep':
        if (value == -1) {
          app.setSleepAfterTrack();
        } else {
          app.setSleepTimer(
            value == 0 ? null : Duration(minutes: value as int),
          );
        }
      case 'offset':
        app.setLyricOffset(value as int);
      case 'lyricMode':
        app.setLyricMode(LyricMode.values.byName(id));
      case 'karaoke':
        app.setSimulateKaraokeLrc(value as bool);
      case 'lyricSource':
        app.setLyricsSourceId(id);
      case 'reloadLyrics':
        if (id.isEmpty ||
            (id == app.lyricImportKey && !app.hasImportedLyrics)) {
          await app.reloadLyrics();
        }
      case 'importLrc':
      case 'removeLrc':
        if (app.connect.shouldShowRemotePlayer || id != app.lyricImportKey) {
          return 'changed';
        }
        try {
          if (method == 'importLrc') {
            if (value is! Uint8List) return 'invalid';
            await app.importCurrentLrc(id, value);
          } else {
            await app.removeCurrentLrc(id);
          }
          return 'ok';
        } on FormatException {
          return 'invalid';
        } on StateError {
          return 'changed';
        } on FileSystemException {
          return 'failed';
        }
      case 'copyLyrics':
        return app.formatCurrentLyricsForCopy();
      case 'eq':
        app.setEq(app.eq.copyWith(enabled: value as bool));
      case 'preset':
        app.setEq(
          app.eq.copyWith(
            preset: EqPreset.values.byName(id),
            clearCustomPresetId: true,
          ),
        );
      case 'band':
        final gains = List<double>.of(app.eq.gains);
        gains[args['index'] as int] = clampEqDb((value as num).toDouble());
        app.setEq(
          app.eq.copyWith(
            preset: EqPreset.custom,
            custom: gains,
            clearCustomPresetId: true,
          ),
        );
      case 'preamp':
        app.setEq(app.eq.copyWith(manualPreampDb: (value as num).toDouble()));
      case 'savePreset':
        if (id.trim().isEmpty) return null;
        final preset = CustomEqPreset(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          name: id.trim(),
          gains: app.eq.gains,
          preampDb: app.eq.manualPreampDb,
        );
        app.setEq(
          app.eq.copyWith(
            preset: EqPreset.custom,
            custom: preset.gains,
            customPresetId: preset.id,
            savedPresets: [...app.eq.savedPresets, preset],
          ),
        );
      case 'usePreset':
        final preset = app.eq.savedPresets.firstWhere((e) => e.id == id);
        app.setEq(
          app.eq.copyWith(
            preset: EqPreset.custom,
            custom: preset.gains,
            manualPreampDb: preset.preampDb,
            customPresetId: id,
          ),
        );
      case 'deletePreset':
        app.setEq(
          app.eq.copyWith(
            savedPresets: app.eq.savedPresets.where((e) => e.id != id).toList(),
            clearCustomPresetId: app.eq.customPresetId == id,
          ),
        );
      case 'gain':
        app.setGainMode(GainMode.values.byName(id));
      case 'ceiling':
        await app.audioPro.setVolumeCeiling((value as num).toDouble());
      case 'bypass':
        await app.audioPro.setBitPerfect(value as bool);
      case 'signal':
        await app.audioPro.refreshSignalPath();
        final info = app.audioPro.signalPath;
        return {
          'source': info.sourceLabel,
          'codec': info.codec,
          'sampleRate': info.inputSampleRate,
          'depth': info.inputBitDepth,
          'channels': info.channels,
          'bitrate': info.bitrateKbps,
          'outputRate': info.outputSampleRate,
          'format': info.outputFormat,
          'driver': info.aoDriver,
          'gain': info.replayGainActive,
          'eq': info.eqActive,
          'volume': info.volumePercent,
        };
      case 'cacheLimit':
        await app.setCacheLimitBytes(value as int);
      case 'cacheSizes':
        final sizes = await app.cacheSizes();
        return {for (final k in CacheCategory.values) k.name: sizes[k]};
      case 'clearCache':
        await app.clearCache(
          categories: id.isEmpty ? null : {CacheCategory.values.byName(id)},
        );
      default:
        if (method.startsWith('room.')) {
          if (method == 'room.macAccept') {
            if (value is int) await macCalibration.accept(value);
          } else if (method == 'room.macCancel') {
            await macCalibration.cancel();
          } else if (!macCalibration.busy ||
              method == 'room.route' ||
              method == 'room.cancel') {
            await iosRoomCommand(app.roomAcoustics, method, value);
          }
          return null;
        }
        if (method.startsWith('catalog.')) return catalogCommand(method, args);
        return extensionCommand(method, args);
    }
    return null;
  }
}
