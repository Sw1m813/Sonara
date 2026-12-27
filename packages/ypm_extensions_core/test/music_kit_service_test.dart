import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:ypm_extensions_core/music_kit.dart';

const address = 'https://developer.example.com/musickit';
const apple = 'https://api.music.apple.com/v1/storefronts/us';

String example({int? iat, int? exp, bool webOnly = false}) {
  final seconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  String encode(Object data) =>
      base64Url.encode(utf8.encode(jsonEncode(data))).replaceAll('=', '');
  final header = encode({'alg': 'ES256', 'kid': 'DEMO000001'});
  final claims = encode({
    'iss': 'EXAMPLE001',
    'iat': iat ?? seconds - 120,
    'exp': exp ?? seconds + 240,
    if (webOnly) 'origin': ['https://developer.example.com'],
  });
  return [header, claims, 'synthetic'].join('.');
}

class _Stub {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Headers extends _Stub implements HttpHeaders {
  final values = <String, String>{};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name.toLowerCase()] = value.toString();
  }
}

class _Response extends StreamView<List<int>> implements HttpClientResponse {
  _Response(this.statusCode, String body)
    : super(Stream.value(utf8.encode(body)));
  @override
  final int statusCode;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Request extends _Stub implements HttpClientRequest {
  _Request(this.response);
  final _Response response;
  @override
  bool followRedirects = true;
  @override
  final _Headers headers = _Headers();
  @override
  Future<HttpClientResponse> close() async => response;
}

class _Client extends _Stub implements HttpClient {
  _Client(this.request);
  final _Request request;
  final urls = <Uri>[];
  bool closed = false;
  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    urls.add(url);
    return request;
  }

  @override
  void close({bool force = false}) {
    closed = force;
  }
}

void main() {
  test(
    'the Flutter preference commits only a verified URL and can be reset',
    () async {
      Object? stored = 'http://obsolete.invalid';
      final pref = MusicKitServiceSetting(
        read: () => stored,
        write: (value) => stored = value,
      );
      addTearDown(() => MusicKitSource.configureService(''));
      pref.restore();
      expect(pref.address, isEmpty);
      final token = example();
      final requests = [
        _Client(_Request(_Response(200, token))),
        _Client(_Request(_Response(200, '{"data":[{"id":"us"}]}'))),
        _Client(_Request(_Response(200, token))),
        _Client(_Request(_Response(403, 'private Apple response'))),
      ];
      await HttpOverrides.runZoned(() async {
        await pref.save('  $address ', editable: () => true);
        expect(stored, address);
        expect(pref.address, address);
        pref.restore();
        await expectLater(
          pref.save('$address/other', editable: () => true),
          throwsA(DeveloperServiceIssue.appleRejected),
        );
        expect(stored, address);
        expect(pref.address, address);
        await pref.save('', editable: () => true);
        expect(stored, '');
        expect(pref.address, isEmpty);
      }, createHttpClient: (_) => requests.removeAt(0));
      expect(requests, isEmpty);
    },
  );

  test(
    'a closed, disabled or reloaded editor cannot commit credentials',
    () async {
      final pref = MusicKitServiceSetting(
        read: () => null,
        write: (_) => fail('unexpected preference write'),
      );
      addTearDown(() => MusicKitSource.configureService(''));
      await expectLater(
        pref.save(address, editable: () => false),
        throwsA(DeveloperServiceIssue.unavailable),
      );
      for (final reload in [true, false]) {
        final requests = [
          _Client(_Request(_Response(200, example()))),
          _Client(_Request(_Response(200, '{"data":[{"id":"us"}]}'))),
        ];
        await HttpOverrides.runZoned(() async {
          var open = true;
          final pending = pref.save(address, editable: () => open);
          if (reload) {
            pref.restore();
          } else {
            open = false;
          }
          await expectLater(
            pending,
            throwsA(DeveloperServiceIssue.unavailable),
          );
          expect(pref.address, isEmpty);
        }, createHttpClient: (_) => requests.removeAt(0));
        expect(requests, isEmpty);
      }
    },
  );

  test(
    'an empty service uses only native MusicKit and clears on sign-out',
    () async {
      final folder = Directory.systemTemp.createTempSync('kit-native-');
      addTearDown(() {
        MusicKitSource.configureService('');
        folder.deleteSync(recursive: true);
      });
      MusicKitSource.configureService('');
      final calls = <Map<String, Object?>>[];
      final source = MusicKitSource(
        folder.path,
        (options) async {
          calls.add(options);
          return {'developerToken': 'native-dev', 'userToken': 'native-user'};
        },
        reviewed: true,
        network: true,
      );
      final client = _Client(_Request(_Response(500, 'unreachable')));
      final result = await HttpOverrides.runZoned(
        () => source.link<bool>(
          interactive: true,
          alive: () => true,
          deliver: (grant) async {
            expect(grant['developerToken'], 'native-dev');
            expect(grant['userToken'], 'native-user');
            expect(grant['sessionId'], isNotEmpty);
            return true;
          },
        ),
        createHttpClient: (_) => client,
      );
      expect(result, isTrue);
      expect(calls, [
        {'interactive': true},
      ]);
      expect(client.urls, isEmpty);
      for (final file in folder.listSync().whereType<File>()) {
        expect(file.readAsStringSync(), '1');
      }
      source.disconnect();
      expect(folder.listSync(), isEmpty);
    },
  );

  test(
    'changing the developer service requires a fresh user sign-in',
    () async {
      final folder = Directory.systemTemp.createTempSync('kit-bridge-');
      addTearDown(() {
        MusicKitSource.configureService('');
        folder.deleteSync(recursive: true);
      });
      final token = example();
      final client = _Client(
        _Request(_Response(200, jsonEncode({'token': token}))),
      );
      var count = 0;
      MusicKitSource source() => MusicKitSource(
        folder.path,
        (options) async {
          expect(options['developerToken'], token);
          expect(options['interactive'], isTrue);
          count++;
          return {'developerToken': token, 'userToken': 'synthetic-user'};
        },
        reviewed: true,
        network: true,
      );
      Future<bool?> signIn(bool interactive) => source().link<bool>(
        interactive: interactive,
        alive: () => true,
        deliver: (grant) async {
          expect(grant['developerToken'], token);
          expect(grant['userToken'], 'synthetic-user');
          return true;
        },
      );
      await HttpOverrides.runZoned(() async {
        MusicKitSource.configureService(address);
        expect(await signIn(true), isTrue);
        MusicKitSource.configureService('https://developer.example.com/other');
        expect(await signIn(false), isNull);
        expect(count, 1);
        expect(client.urls, [Uri.parse(address)]);
      }, createHttpClient: (_) => client);
      for (final file in folder.listSync().whereType<File>()) {
        final contents = file.readAsStringSync();
        expect(contents, isNot(contains(address)));
        expect(contents, isNot(contains(token)));
        expect(contents, isNot(contains('synthetic-user')));
      }
    },
  );

  test('only accepts a plain HTTPS endpoint without secrets', () {
    expect(
      MusicKitDeveloperService.validateAddress(address).host,
      'developer.example.com',
    );
    for (final uri in [
      '',
      'file:///tmp/token',
      'http://developer.example.com',
      'https://example.com:8080/token',
      'https://username:private@example.com/t',
      'https://example.com/t?apikey=private',
      'https://example.com/t#private',
      'https://example.com/private path',
      'https://:bad',
    ]) {
      expect(
        () => MusicKitDeveloperService(uri),
        throwsA(DeveloperServiceIssue.address),
      );
    }
  });

  test('common service formats deliver exactly the same token', () {
    final jwt = example();
    for (final body in [
      jwt,
      '  $jwt\n',
      jsonEncode(jwt),
      jsonEncode({'developerToken': jwt}),
      jsonEncode({'token': jwt}),
    ]) {
      expect(MusicKitDeveloperService.readResponse(body), jwt);
    }
  });

  test('invalid, expired and website-only results are redacted', () {
    for (final bad in [
      '<html>private</html>',
      'test.private.result',
      '{"userToken":"private"}',
      'Bearer private',
      '{"developerToken":12}',
      '{"developerToken":"private\n',
      '',
    ]) {
      expect(
        () => MusicKitDeveloperService.readResponse(bad),
        throwsA(DeveloperServiceIssue.malformed),
      );
    }
    expect(
      () => MusicKitDeveloperService.readResponse(example(iat: 1, exp: 2)),
      throwsA(DeveloperServiceIssue.expired),
    );
    expect(
      () => MusicKitDeveloperService.readResponse(example(webOnly: true)),
      throwsA(DeveloperServiceIssue.restrictedOrigin),
    );
  });

  test(
    'service gets no credentials and only Apple receives the developer token',
    () async {
      final token = example();
      final service = _Client(
        _Request(_Response(200, jsonEncode({'developerToken': token}))),
      );
      final api = _Client(_Request(_Response(200, '{"data":[{"id":"us"}]}')));
      final clients = [service, api];
      await MusicKitDeveloperService(
        address,
        makeClient: () => clients.removeAt(0),
      ).checkWithApple();
      expect(service.urls.single.toString(), address);
      expect(api.urls.single.toString(), apple);
      expect(
        service.request.headers.values.keys,
        unorderedEquals(['accept', 'cache-control']),
      );
      expect(api.request.headers.values, {'authorization': 'Bearer $token'});
      for (final c in [service, api]) {
        expect(c.request.followRedirects, isFalse);
        expect(c.closed, isTrue);
      }
    },
  );

  test('does not follow a redirect or accept an oversized response', () async {
    for (final code in [300, 302, 307, 401, 429, 503, 200]) {
      final remote = _Client(_Request(_Response(code, 'x' * 32769)));
      final svc = MusicKitDeveloperService(address, makeClient: () => remote);
      await expectLater(
        svc.obtain(),
        throwsA(
          code == 200
              ? DeveloperServiceIssue.malformed
              : DeveloperServiceIssue.rejected,
        ),
      );
      expect(remote.request.followRedirects, isFalse);
      expect(remote.urls, hasLength(1));
      expect(remote.closed, isTrue);
    }
  });

  test(
    'Apple API failures are distinguished from the signing service',
    () async {
      for (final code in [401, 403, 429, 500, 302, 200]) {
        final clients = [
          _Client(_Request(_Response(200, example()))),
          _Client(_Request(_Response(code, 'private error detail'))),
        ];
        await expectLater(
          MusicKitDeveloperService(
            address,
            makeClient: () => clients.removeAt(0),
          ).checkWithApple(),
          throwsA(
            code == 401 || code == 403
                ? DeveloperServiceIssue.appleRejected
                : DeveloperServiceIssue.appleUnavailable,
          ),
        );
      }
    },
  );
}
