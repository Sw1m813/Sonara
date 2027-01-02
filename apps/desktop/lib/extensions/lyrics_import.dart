import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:sonara_flutter/music/imported_lyrics.dart';

import '../l10n/l10n.dart';
import '../state.dart';
import '../ui/misc.dart' show showToast;

String? macLyricImportKey(AppState app) =>
    Platform.isMacOS && !app.connect.shouldShowRemotePlayer
    ? app.lyricImportKey
    : null;

/// Keep the song shown when the menu opened, even if playback advances
/// before the user clicks the action or dismisses the system file picker.
Future<void> changeCurrentLrc(
  AppState app,
  String expectedKey, {
  bool remove = false,
}) async {
  try {
    if (macLyricImportKey(app) != expectedKey) {
      showToast(L.lyricLrcChanged);
      return;
    }
    if (remove) {
      await app.removeCurrentLrc(expectedKey);
      showToast(L.lyricLrcRestored);
      return;
    }

    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'LRC', extensions: ['lrc']),
      ],
      confirmButtonText: L.actionSelect,
    );
    if (file == null) return;
    if (macLyricImportKey(app) != expectedKey) {
      showToast(L.lyricLrcChanged);
      return;
    }
    if (!file.name.toLowerCase().endsWith('.lrc')) {
      throw const FormatException();
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in file.openRead()) {
      if (bytes.length + chunk.length > ImportedLyrics.maxBytes) {
        throw const FormatException();
      }
      bytes.add(chunk);
    }
    await app.importCurrentLrc(expectedKey, bytes.takeBytes());
    if (app.npOpen && macLyricImportKey(app) == expectedKey) {
      app.setNpTab(NpTab.lyrics);
    }
    showToast(L.lyricLrcImported);
  } on StateError {
    showToast(L.lyricLrcChanged);
  } on FormatException {
    showToast(L.lyricLrcInvalid);
  } catch (_) {
    showToast(
      L.toastActionFailed(remove ? L.lyricLrcRestore : L.lyricLrcImport),
    );
  }
}
