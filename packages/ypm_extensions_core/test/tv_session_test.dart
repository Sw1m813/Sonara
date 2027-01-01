import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:test/test.dart';
import 'package:ypm_extensions_core/connect/tv_session.dart';
import 'package:ypm_extensions_core/connect/tv_archive.dart';
import 'package:ypm_extensions_core/connect/plugin_catalog.dart';

void main() {
  test(
    'account sharing requires matching files including binary resources',
    () async {
      final root = await Directory.systemTemp.createTemp('tv-state-');
      addTearDown(() => root.delete(recursive: true));
      final dir = await Directory('${root.path}/code').create();
      final staged = await Directory('${root.path}/copy').create();
      for (final d in [dir, staged]) {
        await File('${d.path}/plugin.json').writeAsString('{}');
        await File('${d.path}/index.js').writeAsString('original');
        await File('${d.path}/binary').writeAsBytes([255]);
      }
      await File('${root.path}/settings.json')
          .writeAsString('{"token":"fixture"}');
      final store = File('${root.path}/storage.json');
      await store.writeAsString('{"login":{"id":7}}');
      await verifyTVTree(dir.path, staged.path);
      expect(await readTVState(root.path), {
        'settings': {'token': 'fixture'},
        'storage': {
          'login': {'id': 7},
        },
      });
      await File('${staged.path}/binary').writeAsBytes([0]);
      await expectLater(
        verifyTVTree(dir.path, staged.path),
        throwsFormatException,
      );
      await store.delete();
      expect(await readTVState(root.path), isNot(contains('storage')));
    },
  );
  test(
    'full directory, original ZIP and multiple frames preserve every byte',
    () async {
      final root = await Directory.systemTemp.createTemp('tv-zip-');
      addTearDown(() => root.delete(recursive: true));
      final dir = await Directory('${root.path}/code').create();
      await Directory('${dir.path}/test/empty').create(recursive: true);
      final rnd = Random(42);
      final asset = List.generate(320000, (_) => rnd.nextInt(256));
      await File('${dir.path}/test/图.bin').writeAsBytes(asset);
      await File('${dir.path}/plugin.json').writeAsString(
        '{"id":"fixture","version":"1","name":"Fixture","main":"index.js"}',
      );
      await File('${dir.path}/index.js').writeAsString(
        'export function search(){return {tracks:[{id:"1",name:host.setting("fixture") + host.storage.get("name")}]}} export function stream(){return {}}',
      );
      final zip = await tvArchive(dir.path, installed: true);
      final parsed = ZipDecoder().decodeBytes(zip);
      expect(parsed.findFile('test/图.bin')!.content, asset);
      expect(parsed.files.any((e) => e.name.startsWith('test/empty')), true);
      final original = Uint8List.fromList([
        ...zip.sublist(0, zip.length - 2),
        3,
        0,
        97,
        98,
        99,
      ]);
      final path = '${root.path}/original.zip';
      await File(path).writeAsBytes(original);
      final bytes = await tvArchive(path, installed: false);
      final rebuilt = BytesBuilder();
      for (final frame in tvFrames(bytes)) {
        expect(frame['offset'], rebuilt.length);
        rebuilt.add(base64Decode(frame['bytes'] as String));
      }
      expect(tvFrames(bytes).length, greaterThan(1));
      expect(rebuilt.takeBytes(), original);
      expect(tvDigest(bytes), tvDigest(original));
      final output = Platform.environment['TV_FIXTURE_OUT'];
      if (output != null) await File(output).writeAsBytes(bytes);
    },
  );
  test(
    'relay remains scoped to the negotiated catalogue and live source',
    () async {
      final catalog = PluginCatalog<int>();
      final instance = Object();
      final key = catalog.shortcut(instance);
      var live = true;
      Future<Map<String, Object?>> search(PluginCatalog<int> c) => c.request(
        {'action': 'pluginSearch', 'source': key, 'query': 'test'},
        available: () => [
          if (live)
            (
              name: 'fixture',
              instance: instance,
              search: (String q) async => [(title: q, artist: '', value: 1)],
            ),
        ],
        connected: () => true,
        play: (_, __) async {},
      );
      expect(await search(catalog), contains('items'));
      expect(await search(PluginCatalog<int>()), contains('error'));
      live = false;
      expect(await search(catalog), contains('error'));
    },
  );
}
