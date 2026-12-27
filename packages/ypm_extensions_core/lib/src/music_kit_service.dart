import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Errors at this boundary never include a URL, response body or credentials.
enum DeveloperServiceIssue {
  address,
  unavailable,
  rejected,
  malformed,
  expired,
  restrictedOrigin,
  appleRejected,
  appleUnavailable,
}

/// Used only by the app, outside the plugin runtime. Nothing from a plugin
/// or a listener's Apple account is sent to the developer's token service.
final class MusicKitDeveloperService {
  MusicKitDeveloperService(String address, {HttpClient Function()? makeClient})
    : _endpoint = validateAddress(address),
      _makeClient = makeClient ?? HttpClient.new;

  final Uri _endpoint;
  final HttpClient Function() _makeClient;
  static const _timeout = Duration(seconds: 15);
  static const _maxBytes = 32768;

  static Uri validateAddress(String address) {
    try {
      final endpoint = Uri.parse(address);
      if (endpoint.scheme == 'https' &&
          endpoint.host.isNotEmpty &&
          endpoint.userInfo.isEmpty &&
          !endpoint.authority.contains('@') &&
          !endpoint.hasFragment &&
          !endpoint.hasQuery &&
          endpoint.port == 443 &&
          !address.contains(RegExp(r'[\s\\]'))) {
        return endpoint;
      }
    } catch (_) {
      // Don't let Uri.parse include the service address in a diagnostic.
    }
    throw DeveloperServiceIssue.address;
  }

  /// Check the response shape and lifetime locally. Apple validates the
  /// signature. A user token, OAuth token or private key is not a substitute.
  static String readResponse(String body, {DateTime? now}) {
    try {
      String text = body.trim();
      if (text.startsWith('{') || text.startsWith('"')) {
        final json = jsonDecode(text);
        text =
            (json is Map ? json['developerToken'] ?? json['token'] : json)
                as String;
      }
      text = text.trim();
      if (text.length > 16384 ||
          !RegExp(r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$')
              .hasMatch(text)) {
        throw DeveloperServiceIssue.malformed;
      }
      final parts = text.split('.');
      Map<String, dynamic> decode(String part) =>
          jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(part))))
              as Map<String, dynamic>;
      final header = decode(parts[0]);
      final claims = decode(parts[1]);
      final timestamp = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
      final iat = claims['iat'];
      final exp = claims['exp'];
      if (header['alg'] != 'ES256' ||
          header['kid'] is! String ||
          (header['kid'] as String).isEmpty ||
          claims['iss'] is! String ||
          (claims['iss'] as String).isEmpty ||
          iat is! int ||
          exp is! int ||
          exp <= iat) {
        throw DeveloperServiceIssue.malformed;
      }
      if (timestamp >= exp || iat > timestamp + 300) {
        throw DeveloperServiceIssue.expired;
      }
      if (claims.containsKey('origin')) {
        // This is a native app. Never impersonate a website's origin.
        throw DeveloperServiceIssue.restrictedOrigin;
      }
      return text;
    } on DeveloperServiceIssue {
      rethrow;
    } catch (_) {
      throw DeveloperServiceIssue.malformed;
    }
  }

  Future<String> obtain() async {
    final client = _makeClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      return await _request(client).timeout(_timeout);
    } on DeveloperServiceIssue {
      rethrow;
    } catch (_) {
      throw DeveloperServiceIssue.unavailable;
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _request(HttpClient client) async {
    final req = await client.getUrl(_endpoint);
    req.followRedirects = false;
    req.headers.set(HttpHeaders.acceptHeader, 'application/json, text/plain');
    req.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    final response = await req.close();
    if (response.statusCode != HttpStatus.ok) {
      throw DeveloperServiceIssue.rejected;
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (chunk.length + bytes.length > _maxBytes) {
        throw DeveloperServiceIssue.malformed;
      }
      bytes.addAll(chunk);
    }
    try {
      return readResponse(utf8.decode(bytes));
    } on FormatException {
      throw DeveloperServiceIssue.malformed;
    }
  }

  /// Optional, explicit setup check. It never requests media or a user token.
  Future<void> checkWithApple() async {
    final developer = await obtain();
    final client = _makeClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client
          .getUrl(Uri.https('api.music.apple.com', '/v1/storefronts/us'))
          .timeout(_timeout);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $developer');
      final response = await req.close().timeout(_timeout);
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw DeveloperServiceIssue.appleRejected;
      }
      if (response.statusCode != HttpStatus.ok) {
        throw DeveloperServiceIssue.appleUnavailable;
      }
      final json = await response
          .transform(utf8.decoder)
          .join()
          .timeout(_timeout);
      final rows = (jsonDecode(json) as Map)['data'] as List;
      if (rows.length != 1 || rows.first['id'] != 'us') {
        throw DeveloperServiceIssue.appleUnavailable;
      }
    } on DeveloperServiceIssue {
      rethrow;
    } catch (_) {
      throw DeveloperServiceIssue.appleUnavailable;
    } finally {
      client.close(force: true);
    }
  }
}
