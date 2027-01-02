import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart';
import 'package:sonara/l10n/l10n.dart';
import 'package:sonara/menus.dart';
import 'package:sonara/pages/now_playing.dart';
import 'package:sonara/state.dart';
import 'package:sonara/ui.dart' show MenuItem, toast;
import 'package:sonara_flutter/music/imported_lyrics.dart';

import '../helpers/fakes.dart';
import 'pages_smoke_test.dart' show appFor, prepareEnv;

class _Picker extends FileSelectorPlatform {
  Future<XFile?> selection = Future.value();
  List<String>? extensions;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) {
    extensions = acceptedTypeGroups?.single.extensions;
    return selection;
  }
}

class _LyricsApp extends AppState {
  String currentKey = 'song-a';
  List<int>? imported;
  String? importedKey;
  String? removedKey;

  @override
  String get lyricImportKey => currentKey;

  @override
  bool get hasImportedLyrics => imported != null;

  @override
  Future<void> importCurrentLrc(String expectedKey, List<int> bytes) async {
    importedKey = expectedKey;
    imported = bytes;
  }

  @override
  Future<void> removeCurrentLrc(String expectedKey) async {
    removedKey = expectedKey;
    imported = null;
  }
}

void main() {
  setUpAll(prepareEnv);

  testWidgets(
    'macOS can import from an empty lyric view and restore from More',
    (t) async {
      final original = FileSelectorPlatform.instance;
      final picker = _Picker();
      FileSelectorPlatform.instance = picker;
      addTearDown(() => FileSelectorPlatform.instance = original);

      final app = _LyricsApp()..clearQueue();
      addTearDown(app.dispose);
      app.playList(const [
        Track(title: 'Example', artist: 'Artist', cover: '', seconds: 100),
      ]);
      app.openNowPlaying(NpTab.lyrics);
      setTestViewport(t, 1280, 800);
      await t.pumpWidget(appFor(app, child: const NowPlayingPage()));
      await pumpFrames(t);
      final button = find.text(L.lyricLrcImport).hitTestable();
      Iterable<MenuItem> actions() =>
          npMoreMenu(t.element(find.byType(NowPlayingPage)))
              .groups
              .first
              .first
              .subGroups!
              .expand((group) => group);
      expect(button, findsOneWidget);
      expect(actions().any((e) => e.label == L.lyricLrcImport), isTrue);
      expect(actions().any((e) => e.label == L.lyricLrcRestore), isFalse);

      // Cancel and reject oversized input without replacing any lyrics.
      await t.tap(button);
      await t.pump();
      expect(picker.extensions, ['lrc']);
      expect(app.imported, isNull);
      picker.selection = Future.value(
        XFile.fromData(
          Uint8List(ImportedLyrics.maxBytes + 1),
          path: 'too-big.lrc',
        ),
      );
      await t.tap(button);
      await t.pump();
      expect(toast.value, L.lyricLrcInvalid);
      expect(app.imported, isNull);

      final bytes = utf8.encode('[00:01.00]Example');
      final file = XFile.fromData(bytes, path: 'another-name.LRC');
      final waiting = Completer<XFile?>();
      picker.selection = waiting.future;
      await t.tap(button);
      app.currentKey = 'song-b';
      waiting.complete(file);
      await t.pump();
      expect(toast.value, L.lyricLrcChanged);
      expect(app.imported, isNull);

      picker.selection = Future.value(file);
      actions().singleWhere((e) => e.label == L.lyricLrcImport).onTap!();
      await t.pump();
      expect(app.importedKey, 'song-b');
      expect(app.imported, bytes);
      expect(toast.value, L.lyricLrcImported);
      actions().singleWhere((e) => e.label == L.lyricLrcRestore).onTap!();
      await t.pump();
      expect(app.imported, isNull);
      expect(app.removedKey, 'song-b');
      expect(toast.value, L.lyricLrcRestored);
      await t.pump(const Duration(seconds: 2));
    },
    skip: !Platform.isMacOS,
  );
}
