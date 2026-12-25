// Update checks.
//
// Official macOS / Windows releases (built with --dart-define=YPM_SPARKLE=true) use
// Sparkle / WinSparkle: periodic background checks, with download, signature verification, install and relaunch in system dialogs.
// Otherwise (Linux, self-built versions) check the latest Release on GitHub, and when there's a new version
// show it in Settings → About; clicking opens the download page.

import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:auto_updater/auto_updater.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:ypm_extensions_core/net/updater_helpers.dart';

import 'l10n/l10n.dart';
import 'net/proxy.dart';
import 'state.dart';
import 'system.dart';

const _repo = 'Sw1m813/Sonara';
const forkReleaseTag = 'v1.6.0';
const _sparkle = bool.fromEnvironment('YPM_SPARKLE');
const _androidWindowChannel = MethodChannel('yesplaymusic/window');

/// Compares two semantic release tags (supports `v` prefix and `-rc.N` / `-beta.N` prereleases).
int compareReleaseTags(String a, String b) {
  ({List<int> core, String pre, int preNum}) parse(String raw) {
    final s = raw.trim().replaceFirst(RegExp(r'^v'), '');
    final dash = s.indexOf('-');
    final corePart = dash >= 0 ? s.substring(0, dash) : s;
    final prePart = dash >= 0 ? s.substring(dash + 1) : '';
    final core = [
      for (final seg in corePart.split('.')) int.tryParse(seg) ?? 0,
    ];
    while (core.length < 3) {
      core.add(0);
    }
    final m = RegExp(r'^([a-zA-Z]+)\.?(\d+)?').firstMatch(prePart);
    return (
      core: core.take(3).toList(),
      pre: (m?.group(1) ?? '').toLowerCase(),
      preNum: int.tryParse(m?.group(2) ?? '') ?? 0,
    );
  }

  final pa = parse(a);
  final pb = parse(b);
  for (var i = 0; i < 3; i++) {
    final d = pa.core[i] - pb.core[i];
    if (d != 0) return d;
  }
  if (pa.pre.isEmpty && pb.pre.isEmpty) return 0;
  if (pa.pre.isEmpty) return 1;
  if (pb.pre.isEmpty) return -1;
  final c = pa.pre.compareTo(pb.pre);
  if (c != 0) return c;
  return pa.preNum - pb.preNum;
}

/// Intel and Windows ARM64 use separate feeds; Apple Silicon and Windows x64
/// keep the existing feed URLs for compatibility with already installed apps.
String appcastFileName(Abi abi) => switch (abi) {
  Abi.macosX64 => 'appcast-macos-x64.xml',
  Abi.macosArm64 => 'appcast-macos.xml',
  Abi.windowsArm64 => 'appcast-windows-arm64.xml',
  _ => 'appcast-windows.xml',
};

class Updater extends ChangeNotifier {
  Updater._();
  static final instance = Updater._();

  static const repoPage = 'https://github.com/$_repo';
  static const releasesPage = 'https://github.com/$_repo/releases';

  /// Auto-update with Sparkle / WinSparkle.
  bool get native => _sparkle && (Platform.isMacOS || Platform.isWindows);

  /// Automatically check for updates (can be turned off in Settings).
  bool autoCheck = true;

  /// The newer version found, its download page, and optional Android APK URL.
  String? latest;
  String? latestPage;
  String? latestApkUrl;
  String? latestApkName;
  String skippedVersion = '';
  bool checking = false;
  bool downloading = false;
  double? downloadProgress;
  String downloadError = '';

  bool get hasActionableUpdate =>
      latest != null && latest!.isNotEmpty && latest != skippedVersion;

  /// Result of the last manual check, shown on the settings page.
  String _statusKind = '';
  String _statusVer = '';

  String statusText(AppLocalizations l) => switch (_statusKind) {
    'checking' => l.aboutChecking,
    'new' => l.updaterNewVersion(_statusVer),
    'upToDate' => l.updaterUpToDate,
    'failed' => l.updaterCheckFailed,
    _ => '',
  };

  Timer? _timer;

  static String get _file => p.join(AppState.supportDir(), 'updater.json');

  Future<void> start() async {
    try {
      final j = jsonDecode(await File(_file).readAsString());
      if (j is Map) {
        if (j['autoCheck'] is bool) autoCheck = j['autoCheck'] as bool;
        if (j['skippedVersion'] is String) {
          skippedVersion = j['skippedVersion'] as String;
        }
      }
    } catch (_) {}
    if (native) {
      await autoUpdater.setFeedURL(
        'https://github.com/$_repo/releases/latest/download/${appcastFileName(Abi.current())}',
      );
      await autoUpdater.setScheduledCheckInterval(autoCheck ? 86400 : 0);
      if (autoCheck) await autoUpdater.checkForUpdates(inBackground: true);
      return;
    }
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (!autoCheck) return;
    // Check once shortly after launch, then once a day
    _timer = Timer(const Duration(seconds: 30), () {
      check();
      _timer = Timer.periodic(const Duration(days: 1), (_) => check());
    });
  }

  Future<void> _saveState() async {
    try {
      final f = File(_file);
      await f.parent.create(recursive: true);
      await f.writeAsString(
        jsonEncode({'autoCheck': autoCheck, 'skippedVersion': skippedVersion}),
      );
    } catch (_) {}
  }

  Future<void> setAutoCheck(bool on) async {
    autoCheck = on;
    notifyListeners();
    await _saveState();
    if (native) {
      await autoUpdater.setScheduledCheckInterval(on ? 86400 : 0);
    } else {
      _schedule();
    }
  }

  Future<void> skipCurrentUpdate() async {
    if (latest == null) return;
    skippedVersion = latest!;
    notifyListeners();
    await _saveState();
  }

  /// Checks for updates. [manual] means the user clicked "Check for updates": Sparkle shows a result dialog.
  Future<void> check({bool manual = false}) async {
    if (native) {
      await autoUpdater.checkForUpdates(inBackground: !manual);
      return;
    }
    if (checking) return;
    checking = true;
    if (manual) _statusKind = 'checking';
    notifyListeners();
    try {
      final r = await _latestRelease();
      if (r != null && compareReleaseTags(r.tag, forkReleaseTag) > 0) {
        latest = r.tag;
        latestPage = r.pageUrl;
        latestApkUrl = r.apkUrl;
        latestApkName = r.apkName;
        _statusKind = 'new';
        _statusVer = r.tag;
      } else {
        latest = latestPage = latestApkUrl = latestApkName = null;
        _statusKind = 'upToDate';
      }
    } catch (e) {
      _statusKind = 'failed';
      debugPrint('updater: $e');
    } finally {
      checking = false;
      notifyListeners();
    }
  }

  /// Downloads the release APK into `<cacheDir>/updates/` and launches Android's installer.
  Future<bool> downloadAndInstallApk() async {
    final url = latestApkUrl;
    if (!Platform.isAndroid || url == null || url.isEmpty || downloading) {
      return false;
    }
    downloading = true;
    downloadProgress = 0.0;
    downloadError = '';
    notifyListeners();

    final proxy = systemProxy();
    final http = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..userAgent = 'Sonara/$forkReleaseTag';
    if (proxy != null) http.findProxy = proxy.findProxy;
    try {
      final req = await http.getUrl(Uri.parse(url));
      final res = await req.close().timeout(const Duration(seconds: 45));
      if (res.statusCode != HttpStatus.ok) {
        throw HttpException('HTTP ${res.statusCode}');
      }
      final baseCache =
          AppState.androidCacheDir ?? AppState.resolvedCacheRoot();
      final updatesDir = Directory(p.join(baseCache, 'updates'));
      await updatesDir.create(recursive: true);
      final outFile = File(p.join(updatesDir.path, 'update.apk'));
      final sink = outFile.openWrite();
      final total = res.contentLength;
      var received = 0;
      try {
        await for (final chunk in res) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) {
            downloadProgress = (received / total).clamp(0.0, 1.0);
            notifyListeners();
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      downloadProgress = 1.0;
      notifyListeners();
      final launched = await _androidWindowChannel.invokeMethod<bool>(
        'installApk',
        outFile.path,
      );
      if (launched != true) {
        downloadError = '无法唤起系统安装器，请检查允许安装未知应用权限';
        return false;
      }
      return true;
    } catch (e) {
      downloadError = '下载失败：$e';
      debugPrint('updater apk: $e');
      return false;
    } finally {
      http.close(force: true);
      downloading = false;
      notifyListeners();
    }
  }

  /// Opens the download page for the new version (or all versions).
  void openDownload() => openExternal(latestPage ?? releasesPage);

  /// The latest non-draft release on GitHub.
  static Future<
    ({String tag, String pageUrl, String? apkUrl, String? apkName})?
  >
  _latestRelease() async {
    final proxy = systemProxy(refresh: true);
    final http = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..userAgent = 'Sonara/$forkReleaseTag';
    if (proxy != null) http.findProxy = proxy.findProxy;
    try {
      // Primary: HEAD /releases/latest (no REST API rate limit).
      try {
        final headReq = await http.headUrl(
          Uri.parse('https://github.com/$_repo/releases/latest'),
        );
        headReq.followRedirects = false;
        final headRes = await headReq.close().timeout(
          const Duration(seconds: 15),
        );
        final location = headRes.headers.value(HttpHeaders.locationHeader);
        await headRes.drain<void>().timeout(const Duration(seconds: 5));
        if (headRes.statusCode >= 300 && headRes.statusCode < 400) {
          final parsed = parseLatestReleaseRedirect(location, repo: _repo);
          if (parsed != null) {
            final expectedName = androidReleaseApkName(parsed.tag);
            final expectedUrl = githubReleaseAssetUrl(
              _repo,
              parsed.tag,
              expectedName,
            );
            String? apkUrl;
            String? apkName;
            try {
              final assetReq = await http.headUrl(Uri.parse(expectedUrl));
              assetReq.followRedirects = false;
              final assetRes = await assetReq.close().timeout(
                const Duration(seconds: 10),
              );
              await assetRes.drain<void>().timeout(const Duration(seconds: 5));
              if (assetRes.statusCode == HttpStatus.ok ||
                  (assetRes.statusCode >= 300 && assetRes.statusCode < 400)) {
                apkUrl = expectedUrl;
                apkName = expectedName;
              }
            } catch (_) {
              // Asset probe failed; still return tag & page URL so user can open browser.
            }
            return (
              tag: parsed.tag,
              pageUrl: parsed.pageUrl,
              apkUrl: apkUrl,
              apkName: apkName,
            );
          }
        }
      } catch (e) {
        debugPrint('updater redirect check fallback: $e');
      }

      // Fallback: GitHub REST API.
      final req = await http.getUrl(
        Uri.parse('https://api.github.com/repos/$_repo/releases?per_page=10'),
      );
      req.headers.set('Accept', 'application/vnd.github+json');
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode == 404) return null;
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final list = jsonDecode(
        await res
            .transform(utf8.decoder)
            .join()
            .timeout(const Duration(seconds: 30)),
      );
      if (list is! List) return null;
      for (final item in list) {
        if (item is! Map || item['draft'] == true) continue;
        final tag = '${item['tag_name'] ?? ''}';
        if (tag.isEmpty) continue;
        String? apkUrl;
        String? apkName;
        final assets = item['assets'];
        if (assets is List) {
          for (final a in assets) {
            if (a is! Map) continue;
            final name = '${a['name'] ?? ''}';
            if (name.toLowerCase().endsWith('.apk')) {
              apkName = name;
              apkUrl = '${a['browser_download_url'] ?? ''}';
              break;
            }
          }
        }
        return (
          tag: tag,
          pageUrl: '${item['html_url'] ?? releasesPage}',
          apkUrl: apkUrl,
          apkName: apkName,
        );
      }
      return null;
    } finally {
      http.close(force: true);
    }
  }
}
