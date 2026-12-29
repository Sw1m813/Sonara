import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:sonara_flutter/cover_palette.dart';

import 'cache/image_cache.dart';
import 'music/images.dart';

export 'package:sonara_flutter/cover_palette.dart';

class _CoverColorRequest {
  _CoverColorRequest(this.coverId, this.foreground);

  final String coverId;
  final completer = Completer<CoverPalette>();
  bool foreground;
  bool queued = true;
}

/// Cover color cache with optional lightweight disk persistence.
///
/// At launch [initDiskCache] hydrates previously extracted colors synchronously,
/// and [preload] warms any remaining covers; uncached covers are computed
/// asynchronously and notify listeners to rebuild when done.
class CoverColors extends ChangeNotifier {
  CoverColors._();
  static final instance = CoverColors._();

  // 2: colors are sampled from the small size variant instead of `imageUrl`, so
  // colors cached by an older build may not describe the image the UI shows.
  static const _schemaVersion = 2;
  static const _maxConcurrentExtractions = 6;
  static const _notifyBatchWindow = Duration(milliseconds: 100);
  static const defaultMaxEntries = 2000;
  static const defaultSaveDebounce = Duration(milliseconds: 500);

  final _cache = <String, CoverPalette>{};
  final _requests = <String, _CoverColorRequest>{};
  final _foregroundQueue = Queue<_CoverColorRequest>();
  final _preloadQueue = Queue<_CoverColorRequest>();
  var _runningExtractions = 0;
  bool _preloadPaused = false;
  // Insertion-ordered map (oldest first, most recently used last) for LRU eviction.
  final _diskEntries = <String, int>{};

  String? _diskPath;
  String? get diskPath => _diskPath;
  int _maxEntries = defaultMaxEntries;
  Duration _saveDebounce = defaultSaveDebounce;
  Timer? _saveTimer;
  Timer? _notifyTimer;
  Future<void> _writing = Future.value();

  /// Test hook to override cover extraction without touching disk or network.
  @visibleForTesting
  Future<CoverPalette?> Function(String coverId)? debugExtractor;

  /// Configures the disk cache file path and synchronously hydrates cached colors.
  /// Pass `null` to disable disk persistence (e.g. in tests).
  void initDiskCache(
    String? filePath, {
    int maxEntries = defaultMaxEntries,
    Duration saveDebounce = defaultSaveDebounce,
  }) {
    _saveTimer?.cancel();
    _saveTimer = null;
    _diskPath = filePath;
    _maxEntries = math.max(1, maxEntries);
    _saveDebounce = saveDebounce;
    _diskEntries.clear();
    if (filePath == null) return;

    try {
      final file = File(filePath);
      if (!file.existsSync()) return;
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map || decoded['v'] != _schemaVersion) return;
      final entries = decoded['entries'];
      if (entries is! Map) return;
      for (final entry in entries.entries) {
        final key = entry.key;
        final val = entry.value;
        if (key is String && key.isNotEmpty && val is int) {
          _diskEntries.remove(key);
          _diskEntries[key] = val;
          _cache[key] = CoverPalette.fromColor(Color(val));
        }
      }
      _trimDiskEntries();
    } catch (_) {
      // Silently ignore corrupted or unreadable cache files.
      _diskEntries.clear();
    }
  }

  /// Return cached colors immediately. Only a visible view should initiate a
  /// decode on a cache miss. Explicit loads can still run while hidden.
  CoverPalette? peek(String coverId) {
    if (coverId.isEmpty) return null;
    final hit = _cache[coverId];
    if (hit == null) {
      if (!_preloadPaused) load(coverId);
      return null;
    }
    final argb = _diskEntries.remove(coverId);
    if (argb != null) _diskEntries[coverId] = argb;
    return hit;
  }

  Future<CoverPalette> load(String coverId) => _load(coverId, foreground: true);

  Future<CoverPalette> _load(String coverId, {required bool foreground}) {
    if (coverId.isEmpty) return SynchronousFuture(CoverPalette.fallback);
    final hit = _cache[coverId];
    if (hit != null) {
      final argb = _diskEntries.remove(coverId);
      if (argb != null) _diskEntries[coverId] = argb;
      return SynchronousFuture(hit);
    }
    final existing = _requests[coverId];
    if (existing != null) {
      if (foreground && existing.queued && !existing.foreground) {
        existing.foreground = true;
        _foregroundQueue.add(existing);
        _pumpQueue();
      }
      return existing.completer.future;
    }
    final request = _CoverColorRequest(coverId, foreground);
    _requests[coverId] = request;
    (foreground ? _foregroundQueue : _preloadQueue).add(request);
    _pumpQueue();
    return request.completer.future;
  }

  /// Stop speculative work while hidden. An explicit load (for example the
  /// current track) may still promote a queued thumbnail and finish normally.
  void setPreloadPaused(bool paused) {
    if (_preloadPaused == paused) return;
    _preloadPaused = paused;
    if (!paused) _pumpQueue();
  }

  Future<void> preload(Iterable<String> coverIds) {
    // Do not accumulate cover requests as the queue advances in the tray.
    if (_preloadPaused) return Future.value();
    final seen = <String>{};
    final futures = <Future<CoverPalette>>[];
    for (final coverId in coverIds) {
      if (seen.add(coverId)) {
        final future = _load(coverId, foreground: false);
        // _load may return a SynchronousFuture (empty id or cache hit), which
        // triggers a crash in Dart's Future.wait when registered after an async
        // future (future.dart:589 error!/stackTrace! on null). Already-resolved
        // entries need no wait.
        if (future is! SynchronousFuture<CoverPalette>) futures.add(future);
      }
    }
    return futures.isEmpty ? Future.value() : Future.wait(futures);
  }

  /// Flushes any debounced disk write and waits for in-flight writes to finish.
  Future<void> flush() async {
    if (_saveTimer != null) {
      _saveTimer!.cancel();
      _saveTimer = null;
      _enqueueWrite();
    }
    await _writing;
  }

  /// Bytes used by the on-disk cover color cache file.
  Future<int> size() async {
    final path = _diskPath;
    if (path == null) return 0;
    try {
      final f = File(path);
      if (!await f.exists()) return 0;
      return await f.length();
    } on FileSystemException {
      return 0;
    }
  }

  /// Clears both memory and disk cover color caches.
  Future<void> clear() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    _cache.clear();
    _diskEntries.clear();
    final path = _diskPath;
    if (path != null) {
      _writing = _writing.then((_) async {
        for (final target in [path, '$path.tmp']) {
          try {
            final f = File(target);
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
      });
      await _writing;
    }
    _notifyNow();
  }

  /// Resets all in-memory state and test hooks without deleting any disk file.
  @visibleForTesting
  void resetForTest() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _notifyTimer?.cancel();
    _notifyTimer = null;
    _cache.clear();
    _requests.clear();
    _foregroundQueue.clear();
    _preloadQueue.clear();
    _preloadPaused = false;
    _diskEntries.clear();
    _diskPath = null;
    _maxEntries = defaultMaxEntries;
    _saveDebounce = defaultSaveDebounce;
    debugExtractor = null;
  }

  /// Seeds a palette in memory (and schedules disk persistence if enabled).
  @visibleForTesting
  void debugPut(String coverId, CoverPalette palette) {
    _cache[coverId] = palette;
    _recordDiskEntry(coverId, palette.dominant.toARGB32());
    _notifyNow();
  }

  void _pumpQueue() {
    while (_runningExtractions < _maxConcurrentExtractions) {
      final request = _dequeueRequest();
      if (request == null) return;
      request.queued = false;
      _startExtraction(request);
    }
  }

  _CoverColorRequest? _dequeueRequest() {
    while (_foregroundQueue.isNotEmpty) {
      final request = _foregroundQueue.removeFirst();
      if (request.queued) return request;
    }
    while (!_preloadPaused && _preloadQueue.isNotEmpty) {
      final request = _preloadQueue.removeFirst();
      if (request.queued) return request;
    }
    return null;
  }

  void _startExtraction(_CoverColorRequest request) {
    _runningExtractions++;
    () async {
      try {
        final extracted = await _runExtract(request.coverId);
        final palette = extracted ?? CoverPalette.fallback;
        _cache[request.coverId] = palette;
        _requests.remove(request.coverId);
        if (extracted != null) {
          _recordDiskEntry(request.coverId, extracted.dominant.toARGB32());
        }
        _scheduleNotify();
        request.completer.complete(palette);
      } catch (error, stackTrace) {
        _requests.remove(request.coverId);
        request.completer.completeError(error, stackTrace);
      } finally {
        _runningExtractions--;
        _pumpQueue();
      }
    }();
  }

  void _scheduleNotify() {
    if (_notifyTimer != null) return;
    _notifyTimer = Timer(_notifyBatchWindow, () {
      _notifyTimer = null;
      notifyListeners();
    });
  }

  void _notifyNow() {
    _notifyTimer?.cancel();
    _notifyTimer = null;
    notifyListeners();
  }

  void _recordDiskEntry(String coverId, int argb) {
    _diskEntries.remove(coverId);
    _diskEntries[coverId] = argb;
    _trimDiskEntries();
    _scheduleSave();
  }

  void _trimDiskEntries() {
    while (_diskEntries.length > _maxEntries) {
      final oldest = _diskEntries.keys.first;
      _diskEntries.remove(oldest);
      _cache.remove(oldest);
    }
  }

  void _scheduleSave() {
    if (_diskPath == null) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(_saveDebounce, () {
      _saveTimer = null;
      _enqueueWrite();
    });
  }

  void _enqueueWrite() {
    final path = _diskPath;
    if (path == null) return;
    final snapshot = JsonUtf8Encoder().convert({
      'v': _schemaVersion,
      'entries': _diskEntries,
    });
    _writing = _writing.then((_) async {
      File? tmp;
      try {
        final file = File(path);
        await file.parent.create(recursive: true);
        tmp = File('$path.tmp');
        await tmp.writeAsBytes(snapshot, flush: true);
        await tmp.rename(path);
      } catch (_) {
        try {
          if (tmp != null && await tmp.exists()) await tmp.delete();
        } catch (_) {}
      }
    });
  }

  Future<CoverPalette?> _runExtract(String coverId) {
    final custom = debugExtractor;
    if (custom != null) return custom(coverId);
    return _extract(coverId);
  }

  static Future<Uint8List> _bytes(String id) async {
    if (id.startsWith('http://') || id.startsWith('https://')) {
      // Shares the disk cache with cover display, downloads only once
      return ImageDiskCache.instance.bytes(id);
    }
    final path = id.startsWith('file://') ? Uri.parse(id).toFilePath() : id;
    return File(path).readAsBytes();
  }

  /// Reads the cover color from the small size variant the UI draws in lists when
  /// the source provides one: a 48×48 thumbnail needs no more, it is the same
  /// picture the user sees, and it is a fraction of the bytes of the original
  /// `imageUrl` (usually already in the image disk cache, since the cards that led
  /// here were drawn from it). The original stays as the fallback, so covers
  /// without variants behave exactly as before.
  static Future<CoverPalette?> _extract(String coverId) async {
    final small = ImageVariants.resolve(coverId, ImageSet.smallPx);
    for (final id in {small, coverId}) {
      final palette = await _extractFrom(id);
      if (palette != null) return palette;
    }
    return null;
  }

  static Future<CoverPalette?> _extractFrom(String coverId) async {
    ui.Codec? codec;
    ui.Image? image;
    try {
      codec = await ui.instantiateImageCodec(
        await _bytes(coverId),
        targetWidth: 48,
        targetHeight: 48,
      );
      final frame = await codec.getNextFrame();
      image = frame.image;
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (bytes == null) return null;
      return CoverPalette.fromPixels(bytes.buffer.asUint8List());
    } catch (_) {
      return null;
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }
}

/// Picks colors from the cover and transitions smoothly when the cover changes.
///
/// While switching to a new cover whose palette is still loading, keeps the last
/// valid palette so the background transitions directly to the new cover's color
/// instead of flashing back to [CoverPalette.fallback].
///
/// ```dart
/// CoverTone(coverId: al.cover, builder: (context, p) => Container(color: p.deep))
/// ```
class CoverTone extends StatefulWidget {
  const CoverTone({
    super.key,
    required this.coverId,
    required this.builder,
    this.duration = const Duration(milliseconds: 500),
    this.curve = Curves.easeOutCubic,
  });

  final String coverId;
  final Widget Function(BuildContext context, CoverPalette palette) builder;
  final Duration duration;
  final Curve curve;

  @override
  State<CoverTone> createState() => _CoverToneState();
}

class _CoverToneState extends State<CoverTone> {
  CoverPalette? _lastValid;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: CoverColors.instance,
      builder: (context, _) {
        final CoverPalette target;
        if (widget.coverId.isEmpty) {
          _lastValid = null;
          target = CoverPalette.fallback;
        } else {
          final hit = CoverColors.instance.peek(widget.coverId);
          if (hit != null) {
            _lastValid = hit;
          }
          target = hit ?? _lastValid ?? CoverPalette.fallback;
        }
        return TweenAnimationBuilder<CoverPalette>(
          tween: _PaletteTween(end: target),
          duration: widget.duration,
          curve: widget.curve,
          builder: (context, v, _) => widget.builder(context, v),
        );
      },
    );
  }
}

class _PaletteTween extends Tween<CoverPalette> {
  _PaletteTween({super.end});

  @override
  CoverPalette lerp(double t) {
    final a = begin ?? end!, b = end!;
    return CoverPalette(
      dominant: Color.lerp(a.dominant, b.dominant, t)!,
      deep: Color.lerp(a.deep, b.deep, t)!,
      card: Color.lerp(a.card, b.card, t)!,
      // Text color doesn't animate; it switches halfway
      onCard: t < 0.5 ? a.onCard : b.onCard,
    );
  }
}
