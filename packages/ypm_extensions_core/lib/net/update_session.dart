// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'github_updates.dart';

enum UpdatePhase {
  idle,
  checking,
  current,
  noPackage,
  ready,
  downloading,
  downloaded,
  installing,
  opened,
  checkFailed,
  downloadFailed,
  integrityFailed,
  installFailed,
  permissionRequired,
  notWritable,
}

/// External installers need the verified file until they finish reading it.
enum InstallResult { external, restart, externalRestart }

class InstallException implements Exception {
  const InstallException(this.reason);
  final UpdatePhase reason;
}

/// Non-UI state shared by Android and desktop. Only explicit user actions can
/// move from [UpdatePhase.ready] to downloading, and then from
/// [UpdatePhase.downloaded] to launching the installer and optional delayed exit.
class UpdateSession {
  UpdateSession({
    required this.target,
    required this.client,
    required this.preferences,
    required this.cache,
    required this.install,
    required this.onChanged,
    required this.onAvailable,
    required this.onError,
    this.onRestart,
    this.exitDelay = const Duration(seconds: 5),
  });

  final UpdateTarget? target;
  final GitHubUpdates Function() client;
  final File preferences;
  final Directory cache;
  final Future<InstallResult> Function(ReleaseUpdate, File) install;
  final void Function() onChanged;
  final void Function(String) onAvailable;
  final void Function(Object) onError;
  final Future<void> Function()? onRestart;
  final Duration exitDelay;

  bool autoCheck = true;
  String _skipped = '';
  String? _announced;
  UpdatePhase phase = UpdatePhase.idle;
  ReleaseUpdate? available;
  int percent = 0;
  bool exiting = false;
  int exitSecondsRemaining = 0;
  File? _downloadedFile;
  Directory? _downloadedDir;
  String? _downloadedTag;
  String? _downloadedName;
  bool get hasDownloaded {
    final update = available;
    final file = _downloadedFile;
    if (update == null || file == null) return false;
    if (_downloadedTag != update.tag || _downloadedName != update.name) {
      return false;
    }
    return file.existsSync();
  }

  bool get isDownloaded => phase == UpdatePhase.downloaded || hasDownloaded;
  bool get busy =>
      phase == UpdatePhase.checking ||
      phase == UpdatePhase.downloading ||
      phase == UpdatePhase.installing ||
      exiting;
  Timer? _timer;
  Timer? _exitTimer;
  Timer? _countdownTimer;
  Completer<void>? _exitWait;
  GitHubUpdates? _download;
  bool _cancelled = false;
  bool _scheduled = true;
  bool _disposed = false;

  Future<void> start({bool schedule = true}) async {
    _scheduled = schedule;
    try {
      final j = jsonDecode(await preferences.readAsString());
      if (j is Map) {
        if (j['autoCheck'] is bool) autoCheck = j['autoCheck'] as bool;
        if (j['skippedVersion'] is String)
          _skipped = j['skippedVersion'] as String;
      }
    } on FileSystemException {
      // New install or read-only preferences.
    } on FormatException catch (error) {
      onError(error);
    }
    onChanged();
    _schedule();
    unawaited(_cleanOldDownloads());
  }

  Future<void> _cleanOldDownloads() async {
    try {
      if (!await cache.exists()) return;
      final cutoff = DateTime.now().subtract(const Duration(days: 1));
      await for (final entity in cache.list(followLinks: false)) {
        if (entity is Directory &&
            p.basename(entity.path).startsWith('sonara-update-') &&
            (await entity.stat()).modified.isBefore(cutoff)) {
          await entity.delete(recursive: true);
        }
      }
    } on FileSystemException catch (error) {
      onError(error);
    }
  }

  void _schedule() {
    _timer?.cancel();
    if (!_scheduled || !autoCheck) return;
    _timer = Timer(const Duration(seconds: 30), () {
      unawaited(check());
      _timer = Timer.periodic(const Duration(days: 1), (_) => check());
    });
  }

  Future<void> _save() async {
    try {
      await preferences.parent.create(recursive: true);
      await preferences.writeAsString(
        jsonEncode({'autoCheck': autoCheck, 'skippedVersion': _skipped}),
        flush: true,
      );
    } on FileSystemException catch (error) {
      onError(error);
    }
  }

  Future<void> setAutoCheck(bool value) async {
    autoCheck = value;
    _schedule();
    onChanged();
    await _save();
  }

  Future<void> _clearDownloaded({bool deleteDir = true}) async {
    final dir = _downloadedDir;
    _downloadedFile = null;
    _downloadedDir = null;
    _downloadedTag = null;
    _downloadedName = null;
    if (deleteDir && dir != null) {
      try {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      } on FileSystemException catch (error) {
        onError(error);
      }
    }
  }

  Future<File?> _findCachedDownload(ReleaseUpdate update) async {
    if (hasDownloaded &&
        _downloadedTag == update.tag &&
        _downloadedName == update.name) {
      return _downloadedFile;
    }
    final expectedHash = update.sha256Hex;
    if (expectedHash == null || expectedHash.isEmpty) return null;
    try {
      if (!await cache.exists()) return null;
      await for (final entity in cache.list(followLinks: false)) {
        if (entity is! Directory ||
            !p.basename(entity.path).startsWith('sonara-update-')) {
          continue;
        }
        final candidate = File(p.join(entity.path, update.name));
        if (!await candidate.exists()) continue;
        final length = await candidate.length();
        if (length != update.size) continue;
        final digest = await sha256.bind(candidate.openRead()).first;
        if (digest.toString().toLowerCase() == expectedHash.toLowerCase()) {
          _downloadedDir = entity;
          _downloadedFile = candidate;
          _downloadedTag = update.tag;
          _downloadedName = update.name;
          return candidate;
        }
      }
    } on FileSystemException catch (error) {
      onError(error);
    }
    return null;
  }

  Future<void> skip() async {
    if (busy || available == null) return;
    _skipped = available!.tag;
    await _clearDownloaded();
    available = null;
    _setPhase(UpdatePhase.idle);
    await _save();
  }

  void _setPhase(UpdatePhase value) {
    phase = value;
    onChanged();
  }

  Future<void> check({bool manual = false}) async {
    if (busy || (!manual && !autoCheck)) return;
    _setPhase(UpdatePhase.checking);
    try {
      final result = await client().check(target);
      final match = result.update;
      if (match == null) {
        await _clearDownloaded();
        available = null;
        _setPhase(
          result.hasNewerRelease ? UpdatePhase.noPackage : UpdatePhase.current,
        );
      } else if (!manual && match.tag == _skipped) {
        await _clearDownloaded();
        available = null;
        _setPhase(UpdatePhase.idle);
      } else {
        available = match;
        if (_downloadedTag != match.tag || _downloadedName != match.name) {
          await _clearDownloaded();
        }
        final cached = await _findCachedDownload(match);
        if (cached != null) {
          percent = 100;
          _setPhase(UpdatePhase.downloaded);
        } else {
          _setPhase(UpdatePhase.ready);
        }
        if (!manual && autoCheck && _announced != match.tag) {
          onAvailable(match.tag);
        }
        _announced = match.tag;
      }
    } catch (error) {
      onError(error);
      _setPhase(UpdatePhase.checkFailed);
    }
  }

  void cancel() {
    if (phase != UpdatePhase.downloading) return;
    _cancelled = true;
    _download?.cancel();
  }

  Future<void> download() async {
    final update = available;
    if (busy || update == null) return;
    if (hasDownloaded) {
      percent = 100;
      _setPhase(UpdatePhase.downloaded);
      return;
    }
    await _clearDownloaded();
    _cancelled = false;
    percent = 0;
    _setPhase(UpdatePhase.downloading);
    Directory? attempt;
    var result = UpdatePhase.ready;
    var keepDir = false;
    try {
      await cache.create(recursive: true);
      attempt = await cache.createTemp('sonara-update-');
      if (_cancelled) return;
      final source = _download = client();
      final file = await source.download(update, attempt, (fraction) {
        final next = (fraction * 100).floor();
        if (percent == next || _cancelled) return;
        percent = next;
        onChanged();
      });
      if (_cancelled) return;
      _downloadedDir = attempt;
      _downloadedFile = file;
      _downloadedTag = update.tag;
      _downloadedName = update.name;
      percent = 100;
      keepDir = true;
      result = UpdatePhase.downloaded;
    } catch (error) {
      if (!_cancelled) {
        onError(error);
        result = switch (error) {
          UpdateIntegrityException() => UpdatePhase.integrityFailed,
          _ => UpdatePhase.downloadFailed,
        };
      }
    } finally {
      _download = null;
      if (attempt != null && !keepDir) {
        try {
          await attempt.delete(recursive: true);
        } on FileSystemException catch (error) {
          onError(error);
        }
      }
      _setPhase(result);
    }
  }

  Future<void> installDownloaded() async {
    final update = available;
    if (busy || update == null) return;
    final file = _downloadedFile;
    if (!hasDownloaded || file == null) {
      await _clearDownloaded();
      await download();
      return;
    }
    _setPhase(UpdatePhase.installing);
    InstallResult outcome;
    try {
      outcome = await install(update, file);
    } catch (error) {
      onError(error);
      if (error is UpdateIntegrityException) {
        await _clearDownloaded(deleteDir: true);
        _setPhase(UpdatePhase.integrityFailed);
      } else if (error is InstallException) {
        _setPhase(error.reason);
      } else {
        _setPhase(UpdatePhase.installFailed);
      }
      return;
    }

    if (outcome == InstallResult.restart) {
      await _clearDownloaded(deleteDir: true);
    }

    if (onRestart != null) {
      exiting = true;
      exitSecondsRemaining = (exitDelay.inMilliseconds / 1000).ceil();
      _setPhase(UpdatePhase.opened);
      final wait = Completer<void>();
      _exitWait = wait;
      if (exitDelay >= const Duration(seconds: 1)) {
        _countdownTimer?.cancel();
        _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
          if (_disposed || wait.isCompleted) {
            timer.cancel();
            return;
          }
          if (exitSecondsRemaining > 1) {
            exitSecondsRemaining--;
            onChanged();
          }
        });
      }
      _exitTimer?.cancel();
      _exitTimer = Timer(exitDelay, () {
        if (!wait.isCompleted) wait.complete();
      });
      await wait.future;
      _exitTimer?.cancel();
      _exitTimer = null;
      _countdownTimer?.cancel();
      _countdownTimer = null;
      _exitWait = null;
      if (_disposed) {
        exiting = false;
        exitSecondsRemaining = 0;
        return;
      }
      try {
        await onRestart!();
        exiting = false;
        exitSecondsRemaining = 0;
      } catch (error) {
        exiting = false;
        exitSecondsRemaining = 0;
        onError(error);
        _setPhase(UpdatePhase.installFailed);
      }
    } else {
      _setPhase(UpdatePhase.opened);
    }
  }

  Future<void> downloadAndInstall() =>
      isDownloaded ? installDownloaded() : download();

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _exitTimer?.cancel();
    _countdownTimer?.cancel();
    if (_exitWait != null && !_exitWait!.isCompleted) {
      _exitWait!.complete();
    }
    cancel();
  }
}
