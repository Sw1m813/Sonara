// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

/// Decides whether a plugin-provided audio stream can be offered to a paired
/// television as an L1 direct URL.
///
/// The television loads the URL itself with AVPlayer, so only HTTPS URLs that
/// need no custom request headers qualify.  Progressive audio and HLS
/// playlists are allowed; protected/DRM sources are rejected.
class DirectAudioOffer {
  DirectAudioOffer._();

  // Match tvOS. A helper's loopback address names a different host on TV.
  static bool _validHost(String host) {
    if (host == 'localhost' || host.endsWith('.localhost')) return false;
    final ip = InternetAddress.tryParse(host);
    if (ip == null) {
      if (RegExp(r'^(?:0x[0-9a-f]+|[0-9]+)(?:\.(?:0x[0-9a-f]+|[0-9]+))*$')
          .hasMatch(host))
        return false;
      return host
          .split('.')
          .every(
            (s) =>
                s.isNotEmpty &&
                s.length <= 63 &&
                !s.startsWith('-') &&
                !s.endsWith('-') &&
                !RegExp('[^a-z0-9-]').hasMatch(s),
          );
    }
    if (ip.isLoopback ||
        ip.isMulticast ||
        ip.isLinkLocal ||
        host.contains('%')) {
      return false;
    }
    final raw = ip.rawAddress;
    if (raw.length == 16 && raw.take(10).any((b) => b != 0)) return true;
    final first = raw[raw.length - 4];
    return first > 0 &&
        first != 127 &&
        first < 224 &&
        !(first == 169 && raw[raw.length - 3] == 254);
  }

  static final _drmType = RegExp(
    r'm4p|fairplay|widevine|playready|drm|encrypted',
    caseSensitive: false,
  );
  static final _drmPath = RegExp(
    r'\.(?:m4p|mpd)$|fairplay|widevine|playready',
    caseSensitive: false,
  );

  /// [type] is the plugin's stream type (mp3, m4a, flac, hls, …).
  /// [headers] must be empty: the television cannot attach custom headers.
  /// [expiresAt] is a Unix-epoch-millisecond expiry (0 = no expiry).
  static bool eligible({
    required String url,
    required String type,
    Map<String, String> headers = const {},
    int expiresAt = 0,
    int? nowMs,
  }) {
    if (url.isEmpty || url.length > 4096 || headers.isNotEmpty) return false;
    if (type.isNotEmpty && _drmType.hasMatch(type)) return false;
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
      return false;
    }
    if (_drmPath.hasMatch(uri.path) ||
        !_validHost(uri.host.toLowerCase()) ||
        utf8.encode(url).length > 4096 ||
        RegExp(r'[\x00-\x20\x7f\\]').hasMatch(url) ||
        uri.hasFragment ||
        uri.authority.contains('@') ||
        uri.queryParameters.keys.any(
          (key) => const {
            'authorization',
            'cookie',
            'password',
            'access_token',
            'refresh_token',
            'user_token',
            'music-user-token',
            'developer_token',
            'sessionid',
          }.contains(key.toLowerCase()),
        ))
      return false;
    if (expiresAt > 0 &&
        (nowMs ?? DateTime.now().millisecondsSinceEpoch) >= expiresAt) {
      return false;
    }
    return true;
  }
}
