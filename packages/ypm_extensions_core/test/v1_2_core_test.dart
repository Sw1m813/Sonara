// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:test/test.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  group('ExtConfig & ExtStrings', () {
    test('RangeSpec clamps values safely', () {
      expect(ExtConfig.backgroundBlur.clamp(-5), 0.0);
      expect(ExtConfig.backgroundBlur.clamp(99), 24.0);
      expect(ExtConfig.backgroundDim.clamp(0.55), 0.55);
      expect(ExtConfig.lyricsFontSize.clamp(10), 22.0);
      expect(ExtConfig.lyricsFontSize.clamp(80), 60.0);
    });

    test('ExtStrings selects zh vs en dynamically', () {
      final zh = ExtStrings.of('zh_CN');
      final en = ExtStrings.of('en_US');
      expect(zh.autoStartTitle, '开机自启动');
      expect(en.autoStartTitle, 'Launch at Login');
      expect(zh.pluginSafeModeTitle, isNot(en.pluginSafeModeTitle));
      expect(zh.folderLibraryTrackCount(5), contains('5'));
      expect(en.folderLibraryTrackCount(5), contains('5'));
    });

    test('curated presets provide valid bilingual labels', () {
      expect(ExtConfig.systemFonts, isNotEmpty);
      expect(ExtConfig.accentPresets, isNotEmpty);
      for (final f in ExtConfig.systemFonts) {
        expect(f.label('zh'), isNotEmpty);
        expect(f.label('en'), isNotEmpty);
      }
      for (final a in ExtConfig.accentPresets) {
        expect(a.argbFor(true), isNonZero);
        expect(a.argbFor(false), isNonZero);
      }
    });
  });

  group('PluginPermissionAudit & Policy', () {
    test('classifies wildcard network and process as high risk', () {
      final wildcard = PluginPermissionAudit.evaluate(
        network: const ['*'],
        process: const [],
        ipc: const [],
        player: const ['state'],
      );
      expect(wildcard.level, PluginRiskLevel.high);
      expect(wildcard.hasWildcardNetwork, isTrue);

      final proc = PluginPermissionAudit.evaluate(
        network: const ['api.example.com'],
        process: const ['ffmpeg'],
        ipc: const [],
        player: const [],
      );
      expect(proc.level, PluginRiskLevel.high);
      expect(proc.hasProcessAccess, isTrue);
    });

    test('classifies player:control, player:queue, theme:override as medium', () {
      final audit = PluginPermissionAudit.evaluate(
        network: const ['api.example.com'],
        process: const [],
        ipc: const [],
        player: const ['control', 'queue'],
        ui: const ['homeWidget'],
        theme: const ['override'],
      );
      expect(audit.level, PluginRiskLevel.medium);
      expect(audit.hasPlayerControl, isTrue);
      expect(audit.hasPlayerQueue, isTrue);
      expect(audit.hasUiSlots, isTrue);
      expect(audit.hasThemeOverride, isTrue);
    });

    test('classifies minimal read-only plugin as low risk', () {
      final audit = PluginPermissionAudit.evaluate(
        network: const ['api.example.com'],
        process: const [],
        ipc: const [],
        player: const ['state', 'lyrics'],
      );
      expect(audit.level, PluginRiskLevel.low);
      expect(audit.findings, isEmpty);
    });

    test('PluginPermissionPolicy serializes and defaults allowProcess false', () {
      const def = PluginPermissionPolicy();
      expect(def.allowProcess, isFalse);
      expect(def.allowNetwork, isTrue);
      final custom = def.copyWith(allowNetwork: false, allowPlayerControl: false);
      final decoded = PluginPermissionPolicy.fromJson(custom.toJson());
      expect(decoded.allowNetwork, isFalse);
      expect(decoded.allowPlayerControl, isFalse);
      expect(decoded.allowUi, isTrue);
    });
  });

  group('Declarative plugin UI models', () {
    test('sanitizes and truncates oversized fields', () {
      final longTitle = 'A' * 120;
      final card = PluginHomeCard.fromJson('demo', {
        'id': 'c1',
        'title': longTitle,
        'subtitle': 'B' * 200,
        'badge': 'C' * 50,
        'actionId': 'open',
      });
      expect(card, isNotNull);
      expect(card!.title.length, ExtConfig.maxTitleChars);
      expect(card.subtitle.length, ExtConfig.maxSubtitleChars);
      expect(card.badge.length, ExtConfig.maxBadgeChars);

      expect(PluginHomeCard.fromJson('demo', {'id': '', 'title': 'x'}), isNull);
      expect(
        PluginMenuAction.fromJson('demo', {'id': 'm1', 'label': 'Go'}),
        isNull,
      );
      final banner = PluginNowPlayingBanner.fromJson('demo', {
        'text': 'Now streaming lossless',
        'badge': 'FLAC',
      });
      expect(banner?.text, 'Now streaming lossless');
      expect(banner?.badge, 'FLAC');
    });
  });

  group('YpmThemePackageBuilder export round-trip', () {
    test('builds valid archive readable by YpmThemePackageLoader', () {
      final manifest = YpmThemeManifest(
        id: 'exported_demo',
        name: 'Exported Demo',
        author: 'Sw1m813',
        version: '1.0.0',
        description: 'Round-trip test',
        darkTokens: const ThemePaletteTokens(
          dark: true,
          accent: 0xFFD6B0FA,
          background: 0xFF0B0B0D,
          surface: 0xFF18181B,
          raised: 0xFF242428,
          hover: 0xFF303036,
          line: 0x0FFFFFFF,
          textPrimary: 0xFFF7F7F8,
          textSecondary: 0xFFA1A1AA,
          textFaint: 0xFF85858F,
        ),
      );
      final bytes = YpmThemePackageBuilder.build(manifest: manifest);
      final loaded = YpmThemePackageLoader.loadFromBytes(bytes);
      expect(loaded.manifest.id, 'exported_demo');
      expect(loaded.manifest.darkTokens?.accent, 0xFFD6B0FA);
    });
  });
}
