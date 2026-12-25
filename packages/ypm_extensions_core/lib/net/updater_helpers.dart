// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

/// Pure helpers for GitHub release redirect checks and Windows system proxy parsing.
library updater_helpers;

/// Parsed Windows system proxy configuration from `reg query`.
typedef WindowsProxyConfig = ({String host, int port, List<String> exceptions});

/// Extracts `(tag, pageUrl)` from a GitHub `releases/latest` HTTP redirect `Location`.
///
/// Accepts both absolute URLs (`https://github.com/owner/repo/releases/tag/v1.4.0`)
/// and relative paths (`/owner/repo/releases/tag/v1.4.0`). Returns `null` when
/// [location] does not point to a concrete release tag page.
({String tag, String pageUrl})? parseLatestReleaseRedirect(
  String? location, {
  String repo = 'Sw1m813/Sonara',
}) {
  final raw = location?.trim() ?? '';
  if (raw.isEmpty) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null) return null;
  final normalized = uri.hasScheme
      ? uri
      : Uri.parse('https://github.com').resolveUri(uri);
  if (normalized.host.toLowerCase() != 'github.com') return null;
  final segments = normalized.pathSegments;
  // Expected: [owner, repo, 'releases', 'tag', '<tag>']
  if (segments.length < 5) return null;
  if (segments[2] != 'releases' || segments[3] != 'tag') return null;
  final tag = Uri.decodeComponent(segments.sublist(4).join('/')).trim();
  if (tag.isEmpty) return null;
  final cleanUrl =
      'https://github.com/$repo/releases/tag/${Uri.encodeComponent(tag)}';
  return (tag: tag, pageUrl: cleanUrl);
}

/// Builds the expected release asset download URL for an Android arm64 APK.
String androidReleaseApkName(String tag) {
  final bare = tag.replaceFirst(RegExp(r'^[vV]'), '');
  return 'Sonara-$bare-android-arm64.apk';
}

/// Builds the direct GitHub release download URL for a tag and asset name.
String githubReleaseAssetUrl(String repo, String tag, String assetName) {
  return 'https://github.com/$repo/releases/download/${Uri.encodeComponent(tag)}/${Uri.encodeComponent(assetName)}';
}

/// Parses output of:
/// `reg query "HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings"`
///
/// Returns `null` when `ProxyEnable` is missing/0 or `ProxyServer` is absent/invalid.
/// Supports `host:port`, `http://host:port`, and per-protocol entries such as
/// `http=127.0.0.1:7890;https=127.0.0.1:7890;socks=127.0.0.1:7891` (prefers `https`,
/// then `http`, and skips `socks`-only proxies because Dart's HttpClient only speaks HTTP).
WindowsProxyConfig? parseWindowsRegistryProxy(String regOutput) {
  String? valueOf(String key) {
    final re = RegExp(
      r'^\s*' + RegExp.escape(key) + r'\s+REG_\w+\s+(.+)$',
      multiLine: true,
      caseSensitive: false,
    );
    return re.firstMatch(regOutput)?.group(1)?.trim();
  }

  final enableRaw = valueOf('ProxyEnable')?.toLowerCase();
  final enabled =
      enableRaw == '0x1' || enableRaw == '1' || enableRaw == '0x00000001';
  if (!enabled) return null;

  final serverRaw = valueOf('ProxyServer');
  if (serverRaw == null || serverRaw.isEmpty) return null;

  String? picked;
  if (serverRaw.contains('=')) {
    final map = <String, String>{};
    for (final part in serverRaw.split(';')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      final scheme = part.substring(0, idx).trim().toLowerCase();
      final val = part.substring(idx + 1).trim();
      if (val.isNotEmpty) map[scheme] = val;
    }
    picked = map['https'] ?? map['http'];
  } else {
    picked = serverRaw;
  }
  if (picked == null || picked.isEmpty) return null;

  final parsed = _parseHostPort(picked);
  if (parsed == null) return null;

  final overrideRaw = valueOf('ProxyOverride') ?? '';
  final exceptions = overrideRaw
      .split(';')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList(growable: false);

  return (host: parsed.host, port: parsed.port, exceptions: exceptions);
}

({String host, int port})? _parseHostPort(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return null;
  if (!s.contains('://')) {
    s = 'http://$s';
  }
  final uri = Uri.tryParse(s);
  if (uri == null || uri.host.isEmpty) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  final port = uri.hasPort ? uri.port : (scheme == 'https' ? 443 : 80);
  if (port <= 0 || port > 65535) return null;
  return (host: uri.host, port: port);
}
