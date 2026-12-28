// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../data.dart';
import '../l10n/l10n.dart';
import '../state.dart';
import '../theme.dart';
import '../ui.dart';

/// A top-level local folder group containing all audio tracks underneath it.
class LocalFolderGroup {
  const LocalFolderGroup({
    required this.name,
    required this.path,
    required this.tracks,
    required this.cover,
  });

  final String name;
  final String path;
  final List<Track> tracks;
  final String cover;
}

String _normPath(String raw) =>
    raw.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');

/// Groups local tracks (`ref.source == 'local'`) by their top-level subfolder
/// under the configured [roots] (or parent directory when directly inside a root).
List<LocalFolderGroup> groupTracksByTopLevelFolder(
  List<Track> tracks,
  List<String> roots,
) {
  final normRoots = [
    for (final r in roots)
      if (r.trim().isNotEmpty) _normPath(r.trim()),
  ]..sort((a, b) => b.length.compareTo(a.length));

  final buckets = <String, ({String name, List<Track> tracks})>{};

  for (final t in tracks) {
    final ref = t.ref;
    if (ref == null || ref.source != 'local' || ref.id.isEmpty) continue;
    final full = _normPath(ref.id);
    final dir = _normPath(p.posix.dirname(full));
    if (dir.isEmpty || dir == '.') continue;

    String key = dir;
    String name = p.posix.basename(dir);
    final dirLower = dir.toLowerCase();

    for (final root in normRoots) {
      final rootLower = root.toLowerCase();
      if (dirLower == rootLower) {
        key = root;
        name = p.posix.basename(root);
        break;
      }
      if (dirLower.startsWith('$rootLower/')) {
        final rel = dir.substring(root.length + 1);
        final firstSeg = rel.split('/').first;
        key = '$root/$firstSeg';
        name = firstSeg;
        break;
      }
    }
    if (name.isEmpty) name = key;
    buckets
        .putIfAbsent(key.toLowerCase(), () => (name: name, tracks: <Track>[]))
        .tracks
        .add(t);
  }

  final out = <LocalFolderGroup>[];
  for (final entry in buckets.entries) {
    final list = entry.value.tracks;
    final cover = list
        .map((t) => t.cover)
        .firstWhere((c) => c.isNotEmpty, orElse: () => '');
    out.add(
      LocalFolderGroup(
        name: entry.value.name,
        path: entry.key,
        tracks: list,
        cover: cover,
      ),
    );
  }
  out.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return out;
}

/// Top-level local folder browser tab for LibraryPage (pure `widgets.dart`).
class FolderLibraryBody extends StatefulWidget {
  const FolderLibraryBody({super.key});

  @override
  State<FolderLibraryBody> createState() => _FolderLibraryBodyState();
}

class _FolderLibraryBodyState extends State<FolderLibraryBody> {
  String? _selectedPath;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final tracks = app.library?.tracks ?? const <Track>[];
    final groups = groupTracksByTopLevelFolder(tracks, app.musicFolders);
    final padX = mobileLayout ? 16.0 : 40.0;

    if (groups.isEmpty) {
      final s = ExtStrings.of(context.l10n.localeName);
      return Center(
        child: tx(s.folderLibraryEmpty, 14, w: w500, c: P.muted),
      );
    }

    final selected = _selectedPath == null
        ? null
        : groups.where((g) => g.path == _selectedPath).firstOrNull;

    if (selected != null) {
      return ListView(
        padding: EdgeInsets.fromLTRB(padX, 12, padX, app.hasQueue ? 112 : 40),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _FolderActionBtn(
                label:
                    '← ${ExtStrings.of(context.l10n.localeName).folderLibraryTitle}',
                onTap: () => setState(() => _selectedPath = null),
              ),
              tx(
                '${selected.name} · ${ExtStrings.of(context.l10n.localeName).folderLibraryTrackCount(selected.tracks.length)}',
                15,
                w: w700,
                c: P.ink,
              ),
              _FolderActionBtn(
                label: ExtStrings.of(context.l10n.localeName)
                    .folderLibraryPlayAll,
                accented: true,
                onTap: () => app.playList(
                  selected.tracks,
                  start: 0,
                  name: selected.name,
                  shuffled: false,
                ),
              ),
              _FolderActionBtn(
                label: context.l10n.actionShuffle,
                onTap: () => app.playList(
                  selected.tracks,
                  start: 0,
                  name: selected.name,
                  shuffled: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          for (var i = 0; i < selected.tracks.length; i++)
            _FolderTrackRow(
              index: i,
              track: selected.tracks[i],
              active: app.track.key == selected.tracks[i].key,
              onTap: () => app.playList(
                selected.tracks,
                start: i,
                name: selected.name,
                shuffled: false,
              ),
            ),
        ],
      );
    }

    return ListView.separated(
      padding: EdgeInsets.fromLTRB(padX, 12, padX, app.hasQueue ? 112 : 40),
      itemCount: groups.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, i) {
        final g = groups[i];
        return Tap(
          onTap: () => setState(() => _selectedPath = g.path),
          builder: (_, h, p) => GlassCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: squircle(
              14,
              color: p ? P.hover : (h ? P.raised : P.surface),
              side: BorderSide(color: P.line),
            ),
            child: Row(
              children: [
                if (g.cover.isNotEmpty)
                  Cover(g.cover, w: 44, h: 44, r: 8)
                else
                  Container(
                    width: 44,
                    height: 44,
                    decoration: squircle(8, color: P.raised),
                    alignment: Alignment.center,
                    child: tx('DIR', 11, w: w700, c: accent),
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      tx(g.name, 14, w: w700, c: P.ink),
                      const SizedBox(height: 2),
                      tx(
                        ExtStrings.of(context.l10n.localeName)
                            .folderLibraryTrackCount(g.tracks.length),
                        12,
                        w: w500,
                        c: P.muted,
                      ),
                    ],
                  ),
                ),
                _FolderActionBtn(
                  label: ExtStrings.of(context.l10n.localeName)
                      .folderActionPlay,
                  accented: true,
                  onTap: () => app.playList(
                    g.tracks,
                    start: 0,
                    name: g.name,
                    shuffled: false,
                  ),
                ),
                const SizedBox(width: 6),
                _FolderActionBtn(
                  label: ExtStrings.of(context.l10n.localeName)
                      .folderActionShuffle,
                  onTap: () => app.playList(
                    g.tracks,
                    start: 0,
                    name: g.name,
                    shuffled: true,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _FolderTrackRow extends StatelessWidget {
  const _FolderTrackRow({
    required this.index,
    required this.track,
    required this.active,
    required this.onTap,
  });

  final int index;
  final Track track;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final compact = activeTheme.compactTrackList;
    return Tap(
      onTap: onTap,
      builder: (_, h, p) => Container(
        height: compact ? 46 : 56,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: squircle(
          10,
          color: active
              ? accent.withValues(alpha: 0.12)
              : (p ? P.hover : (h ? P.surface : const Color(0x00000000))),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 28,
              child: tx(
                '${index + 1}',
                12,
                w: w600,
                c: active ? accent : P.faint,
                tnum: true,
              ),
            ),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  tx(track.title, 13, w: w600, c: active ? accent : P.ink),
                  tx(
                    '${track.artist}${track.album.isNotEmpty ? ' · ${track.album}' : ''}',
                    11,
                    w: w500,
                    c: P.muted,
                  ),
                ],
              ),
            ),
            tx(
              fmtTime(track.seconds.toDouble()),
              12,
              w: w500,
              c: P.faint,
              tnum: true,
            ),
          ],
        ),
      ),
    );
  }
}

class _FolderActionBtn extends StatelessWidget {
  const _FolderActionBtn({
    required this.label,
    required this.onTap,
    this.accented = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool accented;

  @override
  Widget build(BuildContext context) {
    return Tap(
      onTap: onTap,
      builder: (_, h, p) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: squircle(
          8,
          color: accented
              ? accent.withValues(
                  alpha: (accent.a * (p ? 0.78 : (h ? 0.9 : 1.0))).clamp(
                    0.0,
                    1.0,
                  ),
                )
              : (p ? P.hover : P.raised),
        ),
        child: tx(
          label,
          12,
          w: w600,
          c: accented
              ? (accent.computeLuminance() > 0.45 ? darkInk : white)
              : P.ink,
        ),
      ),
    );
  }
}
