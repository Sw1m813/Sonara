// Native MusicKit is an optional companion capability, not a generic
// credentials API for third-party QuickJS code.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'src/music_kit_pins.dart';
import 'src/music_kit_service.dart';

export 'src/music_kit_service.dart';

typedef MusicKitAuthorize = Future<Map<String, String>?> Function(
  Map<String, Object?> options,
);

/// Device-local preference for Flutter hosts. This value must never be
/// included in plugin.settings or passed to the plugin's testConnection.
class MusicKitServiceSetting {
  MusicKitServiceSetting({required this.read, required this.write});

  final Object? Function() read;
  final void Function(String) write;
  int _revision = 0;
  String _address = '';
  String get address => _address;

  void restore() {
    _revision++;
    final stored = read();
    try {
      _address = stored is String ? stored : '';
      MusicKitSource.configureService(_address);
    } on DeveloperServiceIssue {
      _address = '';
      MusicKitSource.configureService('');
    }
  }

  /// A settings dialog can close, or another sign-in can start, while the
  /// endpoint is being checked. Only a live editor may commit a result.
  Future<void> save(String input, {required bool Function() editable}) async {
    if (!editable()) throw DeveloperServiceIssue.unavailable;
    final request = ++_revision;
    final value = input.trim();
    if (value.isNotEmpty) {
      await MusicKitDeveloperService(value).checkWithApple();
    }
    if (request != _revision || !editable()) {
      throw DeveloperServiceIssue.unavailable;
    }
    write(value);
    if (read() != value) throw DeveloperServiceIssue.unavailable;
    MusicKitSource.configureService(value);
    _address = value;
  }
}

/// Only a signed application can decide which exact JS may receive a Music
/// User Token. Plugin ids or in-package checksums are not proof of identity.
class MusicKitSource {
  static const id = 'rhinemor.apple-music';

  /// Verify and load the *same bytes*. The isolate never reloads authenticated
  /// code from disk (including dynamic imports) after this point.
  static Map<String, String>? reviewedModules(String dir, String manifest) {
    try {
      if (sha256.convert(utf8.encode(manifest)).toString() !=
          musicKitPins['plugin.json']) {
        return null;
      }
      final modules = <String, String>{};
      for (final entry in musicKitPins.entries) {
        if (entry.key == 'plugin.json') continue;
        final file = File(p.join(dir, entry.key));
        if (file.lengthSync() > 512 * 1024) return null;
        final bytes = file.readAsBytesSync();
        if (sha256.convert(bytes).toString() != entry.value) return null;
        modules[entry.key] = utf8.decode(bytes);
      }

      // Private packages contain an optional user-supplied metadata table.
      // Parse only JSON, then emit our own literal. Never run its JS.
      final personal = File(p.join(dir, 'personal.mjs'));
      if (personal.lengthSync() > 8 * 1024 * 1024) return null;
      final text = personal.readAsStringSync().trim();
      const header = 'export const media = ';
      final literal = text.replaceFirst(
        "// Empty in the distributable. The offline packer can add a user's own files.\n",
        '',
      );
      if (!literal.startsWith(header) || !literal.endsWith(';')) return null;
      final media = jsonDecode(
        literal.substring(header.length, literal.length - 1),
      );
      if (media is! Map<String, dynamic> ||
          media.keys.any((k) => !RegExp(r'^[1-9][0-9]{0,17}$').hasMatch(k))) {
        return null;
      }
      for (final row in media.values) {
        if (row is! Map<String, dynamic> ||
            row.keys.any(
              (k) => !const {
                'type',
                'title',
                'artist',
                'album',
                'duration',
                'lrc',
                'translation',
              }.contains(k),
            ) ||
            row.values.any((v) => v is! String && v is! num)) {
          return null;
        }
      }
      modules['personal.mjs'] =
          'export const media = JSON.parse(' +
          jsonEncode(jsonEncode(media)) +
          ');';
      return modules;
    } on Object {
      return null;
    }
  }

  MusicKitSource(
    this._dataDir,
    this._native, {
    required this.reviewed,
    required this.network,
  });
  final String _dataDir;
  final MusicKitAuthorize _native;
  final bool reviewed;
  final bool network;
  int _generation = 0;
  bool _attemptedRestore = false;
  File get _consent => File(p.join(_dataDir, '.music-kit-consent'));
  static const _defaultService = String.fromEnvironment(
    'SONARA_MUSICKIT_DEVELOPER_URL',
  );
  static String _service = _defaultService;

  /// Only the application's settings UI may select a developer service.
  /// The plugin cannot set this through its manifest or its storage.
  static void configureService(String address) {
    _service = address.isEmpty
        ? _defaultService
        : MusicKitDeveloperService.validateAddress(address).toString();
  }

  static String _consentFor(String address) =>
      address.isEmpty ? '1' : sha256.convert(utf8.encode(address)).toString();

  bool _canRestore(String address) {
    try {
      return _consent.existsSync() &&
          _consent.lengthSync() <= 64 &&
          _consent.readAsStringSync() == _consentFor(address);
    } on FileSystemException {
      return false;
    }
  }

  static String _sessionId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  /// Invoked by the host account UI. Only a non-secret opt-in is retained
  /// for a silent refresh through the OS after a successful interactive link.
  Future<T?> link<T>({
    required bool interactive,
    required Future<T?> Function(Map<String, String> grant) deliver,
    required bool Function() alive,
  }) async {
    final service = _service;
    if (!interactive &&
        (_attemptedRestore ||
            !reviewed ||
            !network ||
            !Platform.isIOS && !Platform.isMacOS ||
            !_canRestore(service))) {
      return null;
    }
    _attemptedRestore = true;
    final generation = ++_generation;
    bool valid() => alive() && generation == _generation && service == _service;
    Future<T?> failed(String code) async {
      if (!interactive || !valid()) return null;
      return deliver({'failure': code});
    }

    if (!reviewed) return failed('unverified');
    if (!network) return failed('network');
    final options = <String, Object?>{'interactive': interactive};
    if (service.isNotEmpty) {
      try {
        options['developerToken'] = await MusicKitDeveloperService(service)
            .obtain();
      } catch (_) {
        return failed('developerTokenRequestFailed');
      }
    }
    if (!valid()) return null;
    Map<String, String>? grant;
    try {
      grant = await _native(options);
    } catch (_) {
      return failed('unsupported');
    }
    if (!valid()) return null;
    if (grant == null) return failed('unsupported');
    if (grant['failure'] != null) {
      if (const [
        'userTokenRevoked',
        'permissionDenied',
        'restricted',
        'userNotSignedIn',
      ].contains(grant['failure'])) {
        _forget();
      }
      return failed(grant['failure']!);
    }
    final developer = grant['developerToken'], user = grant['userToken'];
    if (developer == null ||
        user == null ||
        developer.isEmpty ||
        user.isEmpty) {
      return failed('userTokenRequestFailed');
    }
    final result = await deliver({
      'userToken': user,
      'developerToken': developer,
      'sessionId': _sessionId(),
    });
    if (!valid() || result == null) return null;
    if (interactive && (Platform.isIOS || Platform.isMacOS)) {
      try {
        _consent.parent.createSync(recursive: true);
        _consent.writeAsStringSync(_consentFor(service));
      } on FileSystemException {
        // The active in-memory login can still be used on a read-only volume.
      }
    }
    return result;
  }

  void _forget() {
    if (_consent.existsSync()) _consent.deleteSync();
  }

  void disconnect() {
    _generation++;
    _attemptedRestore = true;
    _forget();
  }
}
