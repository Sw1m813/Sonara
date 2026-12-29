// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import '../config/ext_config.dart';

/// Overall security risk tier computed from a plugin manifest's requested permissions.
enum PluginRiskLevel { low, medium, high }

/// Single auditable risk finding produced by [PluginPermissionAudit].
class PluginRiskFinding {
  const PluginRiskFinding({
    required this.code,
    required this.level,
    required this.detail,
  });

  final String code;
  final PluginRiskLevel level;
  final String detail;
}

/// Deterministic static permission audit for QuickJS plugins.
class PluginPermissionAudit {
  const PluginPermissionAudit({
    required this.level,
    required this.findings,
    required this.hasWildcardNetwork,
    required this.hasProcessAccess,
    required this.hasPlayerControl,
    required this.hasPlayerQueue,
    required this.hasUiSlots,
    required this.hasThemeOverride,
  });

  final PluginRiskLevel level;
  final List<PluginRiskFinding> findings;
  final bool hasWildcardNetwork;
  final bool hasProcessAccess;
  final bool hasPlayerControl;
  final bool hasPlayerQueue;
  final bool hasUiSlots;
  final bool hasThemeOverride;

  static PluginRiskLevel _max(PluginRiskLevel a, PluginRiskLevel b) =>
      a.index >= b.index ? a : b;

  static PluginPermissionAudit evaluate({
    required List<String> network,
    required List<String> process,
    required List<String> ipc,
    required List<String> player,
    List<String> ui = const [],
    List<String> theme = const [],
  }) {
    final findings = <PluginRiskFinding>[];
    var level = PluginRiskLevel.low;

    final hasWildcard = network.any((h) => h.trim() == '*');
    if (hasWildcard) {
      level = _max(level, PluginRiskLevel.high);
      findings.add(
        const PluginRiskFinding(
          code: 'wildcard_network',
          level: PluginRiskLevel.high,
          detail: 'network:*',
        ),
      );
    }

    final hasProc = process.isNotEmpty;
    if (hasProc) {
      level = _max(level, PluginRiskLevel.high);
      findings.add(
        PluginRiskFinding(
          code: 'process_exec',
          level: PluginRiskLevel.high,
          detail: process.join(', '),
        ),
      );
    }

    if (ipc.isNotEmpty) {
      level = _max(level, PluginRiskLevel.medium);
      findings.add(
        PluginRiskFinding(
          code: 'ipc_access',
          level: PluginRiskLevel.medium,
          detail: ipc.join(', '),
        ),
      );
    }

    final hasControl = player.contains('control');
    if (hasControl) {
      level = _max(level, PluginRiskLevel.medium);
      findings.add(
        const PluginRiskFinding(
          code: 'player_control',
          level: PluginRiskLevel.medium,
          detail: 'player:control',
        ),
      );
    }

    final hasQueue = player.contains('queue');
    if (hasQueue) {
      level = _max(level, PluginRiskLevel.medium);
      findings.add(
        const PluginRiskFinding(
          code: 'player_queue',
          level: PluginRiskLevel.medium,
          detail: 'player:queue',
        ),
      );
    }

    final hasThemeOv = theme.contains('override');
    if (hasThemeOv) {
      level = _max(level, PluginRiskLevel.medium);
      findings.add(
        const PluginRiskFinding(
          code: 'theme_override',
          level: PluginRiskLevel.medium,
          detail: 'theme:override',
        ),
      );
    }

    final hasUi = ui.isNotEmpty;
    if (hasUi) {
      findings.add(
        PluginRiskFinding(
          code: 'ui_slots',
          level: PluginRiskLevel.low,
          detail: ui.join(', '),
        ),
      );
    }

    return PluginPermissionAudit(
      level: level,
      findings: List.unmodifiable(findings),
      hasWildcardNetwork: hasWildcard,
      hasProcessAccess: hasProc,
      hasPlayerControl: hasControl,
      hasPlayerQueue: hasQueue,
      hasUiSlots: hasUi,
      hasThemeOverride: hasThemeOv,
    );
  }
}

/// Per-plugin user-controlled runtime permission toggles.
class PluginPermissionPolicy {
  const PluginPermissionPolicy({
    this.allowNetwork = true,
    this.allowProcess = false,
    this.allowPlayerState = true,
    this.allowPlayerLyrics = true,
    this.allowPlayerControl = false,
    this.allowPlayerQueue = true,
    this.allowUi = true,
    this.allowThemeRead = true,
    this.allowThemeOverride = true,
  });

  final bool allowNetwork;
  final bool allowProcess;
  final bool allowPlayerState;
  final bool allowPlayerLyrics;
  final bool allowPlayerControl;
  final bool allowPlayerQueue;
  final bool allowUi;
  final bool allowThemeRead;
  final bool allowThemeOverride;

  PluginPermissionPolicy copyWith({
    bool? allowNetwork,
    bool? allowProcess,
    bool? allowPlayerState,
    bool? allowPlayerLyrics,
    bool? allowPlayerControl,
    bool? allowPlayerQueue,
    bool? allowUi,
    bool? allowThemeRead,
    bool? allowThemeOverride,
  }) => PluginPermissionPolicy(
    allowNetwork: allowNetwork ?? this.allowNetwork,
    allowProcess: allowProcess ?? this.allowProcess,
    allowPlayerState: allowPlayerState ?? this.allowPlayerState,
    allowPlayerLyrics: allowPlayerLyrics ?? this.allowPlayerLyrics,
    allowPlayerControl: allowPlayerControl ?? this.allowPlayerControl,
    allowPlayerQueue: allowPlayerQueue ?? this.allowPlayerQueue,
    allowUi: allowUi ?? this.allowUi,
    allowThemeRead: allowThemeRead ?? this.allowThemeRead,
    allowThemeOverride: allowThemeOverride ?? this.allowThemeOverride,
  );

  Map<String, Object?> toJson() => {
    'allowNetwork': allowNetwork,
    'allowProcess': allowProcess,
    'allowPlayerState': allowPlayerState,
    'allowPlayerLyrics': allowPlayerLyrics,
    'allowPlayerControl': allowPlayerControl,
    'allowPlayerQueue': allowPlayerQueue,
    'allowUi': allowUi,
    'allowThemeRead': allowThemeRead,
    'allowThemeOverride': allowThemeOverride,
  };

  static PluginPermissionPolicy fromJson(
    Map<String, Object?> json, {
    bool defaultAllowProcess = false,
  }) => PluginPermissionPolicy(
    allowNetwork: json['allowNetwork'] is bool
        ? json['allowNetwork']! as bool
        : true,
    allowProcess: json['allowProcess'] is bool
        ? json['allowProcess']! as bool
        : defaultAllowProcess,
    allowPlayerState: json['allowPlayerState'] is bool
        ? json['allowPlayerState']! as bool
        : true,
    allowPlayerLyrics: json['allowPlayerLyrics'] is bool
        ? json['allowPlayerLyrics']! as bool
        : true,
    allowPlayerControl: json['allowPlayerControl'] is bool
        ? json['allowPlayerControl']! as bool
        : false,
    allowPlayerQueue: json['allowPlayerQueue'] is bool
        ? json['allowPlayerQueue']! as bool
        : true,
    allowUi: json['allowUi'] is bool ? json['allowUi']! as bool : true,
    allowThemeRead: json['allowThemeRead'] is bool
        ? json['allowThemeRead']! as bool
        : true,
    allowThemeOverride: json['allowThemeOverride'] is bool
        ? json['allowThemeOverride']! as bool
        : true,
  );
}

String _clip(Object? raw, int maxChars) {
  if (raw is! String) return '';
  final trimmed = raw.trim();
  if (trimmed.length <= maxChars) return trimmed;
  return trimmed.substring(0, maxChars);
}

/// Safe declarative JSON card contributed by a plugin to the home/library page.
class PluginHomeCard {
  const PluginHomeCard({
    required this.pluginId,
    required this.id,
    required this.title,
    this.subtitle = '',
    this.badge = '',
    this.actionId = '',
  });

  final String pluginId;
  final String id;
  final String title;
  final String subtitle;
  final String badge;
  final String actionId;

  static PluginHomeCard? fromJson(String pluginId, Map<String, Object?> json) {
    final id = _clip(json['id'], ExtConfig.maxActionIdChars);
    final title = _clip(json['title'], ExtConfig.maxTitleChars);
    if (id.isEmpty || title.isEmpty) return null;
    return PluginHomeCard(
      pluginId: pluginId,
      id: id,
      title: title,
      subtitle: _clip(json['subtitle'], ExtConfig.maxSubtitleChars),
      badge: _clip(json['badge'], ExtConfig.maxBadgeChars),
      actionId: _clip(json['actionId'], ExtConfig.maxActionIdChars),
    );
  }
}

/// Safe declarative JSON item appended to track context menus by a plugin.
class PluginMenuAction {
  const PluginMenuAction({
    required this.pluginId,
    required this.id,
    required this.label,
    this.icon = 'sparkles',
    required this.actionId,
  });

  final String pluginId;
  final String id;
  final String label;
  final String icon;
  final String actionId;

  static PluginMenuAction? fromJson(
    String pluginId,
    Map<String, Object?> json,
  ) {
    final id = _clip(json['id'], ExtConfig.maxActionIdChars);
    final label = _clip(json['label'], ExtConfig.maxTitleChars);
    final actionId = _clip(json['actionId'], ExtConfig.maxActionIdChars);
    if (id.isEmpty || label.isEmpty || actionId.isEmpty) return null;
    final iconRaw = _clip(json['icon'], ExtConfig.maxIconNameChars);
    return PluginMenuAction(
      pluginId: pluginId,
      id: id,
      label: label,
      icon: iconRaw.isEmpty ? 'sparkles' : iconRaw,
      actionId: actionId,
    );
  }
}

/// Safe declarative JSON status strip shown on the Now Playing page.
class PluginNowPlayingBanner {
  const PluginNowPlayingBanner({
    required this.pluginId,
    required this.text,
    this.badge = '',
    this.actionId = '',
  });

  final String pluginId;
  final String text;
  final String badge;
  final String actionId;

  static PluginNowPlayingBanner? fromJson(
    String pluginId,
    Map<String, Object?> json,
  ) {
    final text = _clip(json['text'], ExtConfig.maxBannerTextChars);
    if (text.isEmpty) return null;
    return PluginNowPlayingBanner(
      pluginId: pluginId,
      text: text,
      badge: _clip(json['badge'], ExtConfig.maxBadgeChars),
      actionId: _clip(json['actionId'], ExtConfig.maxActionIdChars),
    );
  }
}

Set<String> _normalizePerms(Iterable<String> raw) =>
    raw.map((e) => e.trim().toLowerCase()).where((e) => e.isNotEmpty).toSet();

/// Checks whether an updated plugin manifest requests any new permission
/// across network, process, ipc, player, ui, or theme scopes.
///
/// Entries are normalized (trimmed and lowercased) so casing/whitespace
/// differences cannot mask privilege escalation.
bool permissionsGrowCheck({
  required Iterable<String> currentNetwork,
  required Iterable<String> nextNetwork,
  required Iterable<String> currentProcess,
  required Iterable<String> nextProcess,
  required Iterable<String> currentIpc,
  required Iterable<String> nextIpc,
  required Iterable<String> currentPlayer,
  required Iterable<String> nextPlayer,
  Iterable<String> currentUi = const [],
  Iterable<String> nextUi = const [],
  Iterable<String> currentTheme = const [],
  Iterable<String> nextTheme = const [],
}) {
  final cNet = _normalizePerms(currentNetwork);
  final nNet = _normalizePerms(nextNetwork);
  final cProc = _normalizePerms(currentProcess);
  final nProc = _normalizePerms(nextProcess);
  final cIpc = _normalizePerms(currentIpc);
  final nIpc = _normalizePerms(nextIpc);
  final cPlayer = _normalizePerms(currentPlayer);
  final nPlayer = _normalizePerms(nextPlayer);
  final cUi = _normalizePerms(currentUi);
  final nUi = _normalizePerms(nextUi);
  final cTheme = _normalizePerms(currentTheme);
  final nTheme = _normalizePerms(nextTheme);

  final netGrew = !cNet.contains('*') && nNet.any((h) => !cNet.contains(h));
  final procGrew = !cProc.contains('*') && nProc.any((p) => !cProc.contains(p));
  final ipcGrew = !cIpc.contains('*') && nIpc.any((x) => !cIpc.contains(x));
  final playerGrew =
      !cPlayer.contains('*') && nPlayer.any((x) => !cPlayer.contains(x));
  final uiGrew = !cUi.contains('*') && nUi.any((x) => !cUi.contains(x));
  final themeGrew =
      !cTheme.contains('*') && nTheme.any((x) => !cTheme.contains(x));

  return netGrew || procGrew || ipcGrew || playerGrew || uiGrew || themeGrew;
}

/// Validates whether a plugin may open or authenticate against [url] under its
/// runtime network policy and manifest host allowlist.
bool isUrlAllowedForPlugin(
  Uri? url, {
  required bool allowNetwork,
  required bool hostAllowed,
}) {
  if (!allowNetwork) return false;
  if (url == null) return false;
  if (url.scheme != 'http' && url.scheme != 'https') return false;
  if (url.host.isEmpty) return false;
  return hostAllowed;
}
