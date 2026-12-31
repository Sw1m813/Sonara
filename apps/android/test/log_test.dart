import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/log.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('ypm_log_'));
  tearDown(() {
    AppLog.close();
    tmp.deleteSync(recursive: true);
  });

  String read() => File(p.join(tmp.path, 'app.log')).readAsStringSync();

  test('masks bearer values without consuming neighboring fields', () {
    expect(
      AppLog.redact('access_token: Bearer opaque-value, status=200'),
      'access_token: ***, status=200',
    );
    expect(AppLog.redact('token=bEaReR\tabc+def/==&id=3'), 'token=***&id=3');
    expect(
      jsonDecode(
        AppLog.redact(
          '{"token":"Bearer one","message":"Bearer two","status":200}',
        ),
      ),
      {'token': '***', 'message': '***', 'status': 200},
    );
    expect(
      jsonDecode(AppLog.redact('{"Authorization":"Bearer abc","status":401}')),
      {'Authorization': '***', 'status': 401},
    );
  });

  test('masks structured headers and plugin credentials before writing', () {
    AppLog.init(tmp.path);
    AppLog.write('W', '{"Authorization":"Bearer abc-secret"}');
    AppLog.write('W', 'music-user-token: leaked-value');
    AppLog.write('W', 'api_key = "private key"');
    AppLog.write('W', "token: 'two words'");
    AppLog.write('W', 'MUSIC_U=session-value; __csrf=private-code');
    AppLog.write('W', 'received eyJhbGciOi.testpayload.testsignature');
    AppLog.write('W', 'token: Bearer opaque-secret');
    AppLog.write('W', 'status=403');
    final text = read();
    for (final secret in [
      'abc-secret',
      'leaked-value',
      'private key',
      'two words',
      'session-value',
      'private-code',
      'testsignature',
      'opaque-secret',
    ]) {
      expect(text, isNot(contains(secret)));
    }
    expect(text, contains('status=403'));
  });

  test(
    'exports recent and rotated logs without unrelated files or private data',
    () async {
      final previous = File(p.join(tmp.path, 'app.1.log'));
      previous.writeAsStringSync(
        'earlier error\nCookie: sid=old-session\n'
        'https://someone:password@example.org/play?signature=private-query\n'
        'file:///var/mobile/Containers/Data/Application/unique/Documents/music.flac\n'
        'read /storage/emulated/0/Secret Folder/song.mp3\n'
        'account person@example.net\n'
        'MUSIC_U=old-cookie; __csrf=old-code\n'
        'eyJhbGciOi.testpayload.oldsig\n'
        'access_token: Bearer old-access-value\n'
        '{"accessToken":"hidden-token"}\n',
      );
      File(p.join(tmp.path, 'prefs.json'))
          .writeAsStringSync('private-settings');
      AppLog.init(tmp.path);
      AppLog.write('I', '本次播放 seek 42s');
      final text = await AppLog.exportText();
      expect(text, startsWith('Sonara '));
      expect(text, contains(Platform.operatingSystem));
      expect(text, contains('earlier error'));
      expect(
        text.indexOf('earlier error'),
        lessThan(text.indexOf('本次播放 seek 42s')),
      );
      for (final secret in [
        'old-session',
        'someone',
        'private-query',
        'unique',
        'Secret Folder',
        'person@example.net',
        'old-cookie',
        'old-code',
        'oldsig',
        'old-access-value',
        'hidden-token',
        'private-settings',
      ]) {
        expect(text, isNot(contains(secret)));
      }
      expect(previous.readAsStringSync(), contains('old-session'));
      AppLog.write('I', 'still recording');
      expect(read(), contains('still recording'));
      expect(AppLog.exportFilename(), matches(r'^Sonara-Logs-[0-9-]+\.txt$'));
    },
  );

  test('caps UTF-8 output and keeps the newest complete lines', () async {
    final log = File(p.join(tmp.path, 'app.log'));
    log.writeAsStringSync('very old issue\n${'錯誤：讀取失敗\n' * 20000}');
    AppLog.init(tmp.path);
    AppLog.write('E', '最新问题');
    final text = await AppLog.exportText();
    expect(utf8.encode(text).length, lessThanOrEqualTo(256 * 1024));
    expect(text, isNot(contains('very old issue')));
    expect(text, isNot(contains('\uFFFD')));
    expect(text, contains('最新问题'));
  });

  test('skips linked log files and reports an unavailable logger', () async {
    await expectLater(AppLog.exportText(), throwsStateError);
    final other = File(p.join(tmp.path, 'private.txt'))
      ..writeAsStringSync('unrelated');
    Link(p.join(tmp.path, 'app.1.log')).createSync(other.path);
    AppLog.init(tmp.path);
    AppLog.write('I', 'current message');
    final text = await AppLog.exportText();
    expect(text, contains('current message'));
    expect(text, isNot(contains('unrelated')));
  }, skip: Platform.isWindows);

  // debugPrint and unhandled exceptions are written to the file; close restores the original callbacks.
  test('captures debugPrint and uncaught errors', () {
    final printBefore = debugPrint;
    final platformBefore = PlatformDispatcher.instance.onError;
    AppLog.init(tmp.path);
    AppLog.captureErrors();
    debugPrint('你好 log');
    expect(
      PlatformDispatcher.instance.onError!(
        StateError('boom'),
        StackTrace.current,
      ),
      isTrue,
    );
    final text = read();
    expect(text, contains(' I 你好 log'));
    expect(text, contains(' E Bad state: boom'));
    AppLog.close();
    expect(debugPrint, same(printBefore));
    expect(PlatformDispatcher.instance.onError, same(platformBefore));
  });

  // An old log over 1 MB is rotated to app.1.log at launch.
  test('rotates a big log on start', () {
    File(p.join(tmp.path, 'app.log'))
        .writeAsStringSync('x' * (AppLog.rotateBytes + 1));
    AppLog.init(tmp.path);
    AppLog.write('I', 'new');
    expect(
      File(p.join(tmp.path, 'app.1.log')).lengthSync(),
      AppLog.rotateBytes + 1,
    );
    expect(read(), endsWith(' I new\n'));
  });

  // After 5 MB in one run, only one notice line is left and nothing more is written.
  test('caps one session', () {
    AppLog.init(tmp.path);
    final big = 'y' * (1 << 20);
    for (var i = 0; i < 6; i++) {
      AppLog.write('I', big);
    }
    AppLog.write('I', 'after');
    final text = read();
    expect(text.length, lessThan(AppLog.sessionBytes + 200));
    expect(text, contains('Log limit reached'));
    expect(text, isNot(contains('after')));
  });

  // Credentials are masked before writing; everything else is unchanged.
  test('redacts credentials', () {
    expect(
      AppLog.redact('Cookie: MUSIC_U=abc; os=pc\nnext line'),
      'Cookie: ***\nnext line',
    );
    expect(
      AppLog.redact('headers {authorization: Bearer xyz}'),
      'headers {authorization: ***',
    );
    expect(
      AppLog.redact('GET /a?access_token=t1&id=3&password=p%40ss done'),
      'GET /a?access_token=***&id=3&password=*** done',
    );
    expect(
      AppLog.redact('{"token": "t2", "name": "晚风", "Password":"x"}'),
      '{"token": "***", "name": "晚风", "Password":"***"}',
    );
    expect(AppLog.redact('播放 晚风 失败：404'), '播放 晚风 失败：404');

    AppLog.init(tmp.path);
    AppLog.write('I', 'set-cookie: sid=1');
    expect(read(), endsWith(' I set-cookie: ***\n'));
    expect(AppLog.dir, tmp.path);
  });
}
