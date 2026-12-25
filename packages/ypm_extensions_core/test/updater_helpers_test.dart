import 'package:test/test.dart';
import 'package:ypm_extensions_core/net/updater_helpers.dart';

void main() {
  group('parseLatestReleaseRedirect', () {
    test('parses absolute GitHub tag redirect', () {
      final res = parseLatestReleaseRedirect(
        'https://github.com/Sw1m813/Sonara/releases/tag/v1.4.0',
      );
      expect(res, isNotNull);
      expect(res!.tag, 'v1.4.0');
      expect(
        res.pageUrl,
        'https://github.com/Sw1m813/Sonara/releases/tag/v1.4.0',
      );
    });

    test('parses relative redirect path', () {
      final res = parseLatestReleaseRedirect(
        '/Sw1m813/Sonara/releases/tag/v1.3.2-beta.1',
      );
      expect(res, isNotNull);
      expect(res!.tag, 'v1.3.2-beta.1');
    });

    test('rejects releases index without tag', () {
      expect(
        parseLatestReleaseRedirect(
          'https://github.com/Sw1m813/Sonara/releases',
        ),
        isNull,
      );
      expect(parseLatestReleaseRedirect(''), isNull);
      expect(parseLatestReleaseRedirect(null), isNull);
    });

    test('rejects non-github redirect hosts', () {
      expect(
        parseLatestReleaseRedirect(
          'https://example.com/Sw1m813/Sonara/releases/tag/v1.4.0',
        ),
        isNull,
      );
    });

    test('builds android apk name and asset url', () {
      expect(androidReleaseApkName('v1.4.0'), 'Sonara-1.4.0-android-arm64.apk');
      expect(
        githubReleaseAssetUrl(
          'Sw1m813/Sonara',
          'v1.4.0',
          'Sonara-1.4.0-android-arm64.apk',
        ),
        'https://github.com/Sw1m813/Sonara/releases/download/v1.4.0/Sonara-1.4.0-android-arm64.apk',
      );
    });
  });

  group('parseWindowsRegistryProxy', () {
    test('returns null when ProxyEnable is 0x0', () {
      const reg = '''
HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings
    ProxyEnable    REG_DWORD    0x0
    ProxyServer    REG_SZ    127.0.0.1:7890
''';
      expect(parseWindowsRegistryProxy(reg), isNull);
    });

    test('parses host:port and semicolon exceptions', () {
      const reg = '''
HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings
    ProxyEnable    REG_DWORD    0x1
    ProxyServer    REG_SZ    127.0.0.1:7897
    ProxyOverride  REG_SZ    localhost;127.*;*.local;<local>
''';
      final res = parseWindowsRegistryProxy(reg);
      expect(res, isNotNull);
      expect(res!.host, '127.0.0.1');
      expect(res.port, 7897);
      expect(res.exceptions, ['localhost', '127.*', '*.local', '<local>']);
    });

    test('parses per-protocol map preferring https over http', () {
      const reg = '''
HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings
    ProxyEnable    REG_DWORD    0x1
    ProxyServer    REG_SZ    http=127.0.0.1:8080;https=127.0.0.1:8443;socks=127.0.0.1:1080
''';
      final res = parseWindowsRegistryProxy(reg);
      expect(res, isNotNull);
      expect(res!.host, '127.0.0.1');
      expect(res.port, 8443);
    });

    test('returns null for socks-only proxy', () {
      const reg = '''
HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings
    ProxyEnable    REG_DWORD    0x1
    ProxyServer    REG_SZ    socks=127.0.0.1:1080
''';
      expect(parseWindowsRegistryProxy(reg), isNull);
    });

    test('parses scheme-prefixed http proxy', () {
      const reg = '''
HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings
    ProxyEnable    REG_DWORD    0x1
    ProxyServer    REG_SZ    http://127.0.0.1:10809
''';
      final res = parseWindowsRegistryProxy(reg);
      expect(res, isNotNull);
      expect(res!.host, '127.0.0.1');
      expect(res.port, 10809);
    });
  });
}
