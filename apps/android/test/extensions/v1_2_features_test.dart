// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/theme_controller.dart';
import 'package:sonara/plugin/manifest.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    activeTheme = const ActiveThemeStyle();
    P = Palette.darkPalette;
  });

  tearDown(() {
    activeTheme = const ActiveThemeStyle();
    P = Palette.darkPalette;
  });

  test('ThemeEnginePrefs clamps and round-trips easy appearance fields', () {
    const raw = {
      'activeThemeId': 'minimal_glass',
      'preferUserSwatch': true,
      'userAccentColorValue': 0xFF67E8F9,
      'backgroundImagePath': '/tmp/bg.png',
      'backgroundBlur': 99.0,
      'backgroundDim': -1.0,
      'glassOpacityOverride': 0.1,
      'customUiFontFamily': 'Georgia',
      'customLyricsFontFamily': 'Roboto',
    };
    final prefs = ThemeEnginePrefs.fromJson(raw);
    expect(prefs.backgroundBlur, ExtConfig.backgroundBlur.max);
    expect(prefs.backgroundDim, ExtConfig.backgroundDim.min);
    expect(prefs.glassOpacityOverride, ExtConfig.glassOpacity.min);
    expect(prefs.preferUserSwatch, isTrue);
    expect(prefs.userAccentColorValue, 0xFF67E8F9);

    final out = prefs.toJson();
    expect(out['customUiFontFamily'], 'Georgia');
    expect(out['customLyricsFontFamily'], 'Roboto');
    expect(out['backgroundImagePath'], '/tmp/bg.png');
  });

  test('User swatch and custom accent override active .ypmtheme accent', () async {
    final app = AppState();
    addTearDown(app.dispose);

    // Simulate active .ypmtheme with custom accent 0xFF123456
    activeTheme = const ActiveThemeStyle(
      isDefault: false,
      themeId: 'custom_test',
      customAccent: Color(0xFF123456),
      preferUserSwatch: false,
    );
    app.applyTheme();
    expect(accent, const Color(0xFF123456));

    // User clicks swatch 1 -> overrides theme accent immediately
    app.setSwatch(1);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    app.applyTheme();
    expect(accent, P.dark ? swatchesDark[1] : swatchesLight[1]);

    // User selects custom accent preset -> overrides swatch & theme accent
    await app.themeEngine.setCustomAccent(0xFF67E8F9);
    app.applyTheme();
    expect(accent, const Color(0xFF67E8F9));

    // Follow theme default restores .ypmtheme accent
    await app.themeEngine.followThemeAccent();
    activeTheme = const ActiveThemeStyle(
      isDefault: false,
      themeId: 'custom_test',
      customAccent: Color(0xFF123456),
      preferUserSwatch: false,
    );
    app.applyTheme();
    expect(accent, const Color(0xFF123456));
  });

  test('PluginManifest supports additive player/ui/theme permissions and keeps v3.1 compat', () {
    final legacy = PluginManifest.parse(
      jsonEncode({
        'id': 'legacy-src',
        'name': 'Legacy',
        'version': '1.0.0',
        'main': 'index.js',
        'permissions': {
          'network': ['api.example.com'],
          'player': ['state', 'lyrics'],
        },
      }),
    );
    expect(legacy.ui, isEmpty);
    expect(legacy.theme, isEmpty);
    expect(legacy.securityAudit.level, PluginRiskLevel.low);

    final ext = PluginManifest.parse(
      jsonEncode({
        'id': 'ext-src',
        'name': 'Extended',
        'version': '1.2.0',
        'main': 'index.js',
        'permissions': {
          'network': ['*'],
          'player': ['state', 'control', 'queue'],
          'ui': ['homeWidget', 'contextMenu', 'nowPlayingBanner'],
          'theme': ['read', 'override'],
        },
      }),
    );
    expect(ext.player, containsAll(['state', 'control', 'queue']));
    expect(ext.ui, containsAll(['homeWidget', 'contextMenu', 'nowPlayingBanner']));
    expect(ext.theme, containsAll(['read', 'override']));
    expect(ext.securityAudit.level, PluginRiskLevel.high);
    expect(ext.securityAudit.hasWildcardNetwork, isTrue);
  });

  test('AppState persists pluginSafeMode and runtime permission policies', () async {
    final app = AppState();
    addTearDown(app.dispose);

    expect(app.pluginSafeMode, isFalse);
    await app.setPluginSafeMode(true);
    expect(app.pluginSafeMode, isTrue);
    expect(app.plugins, isEmpty);

    await app.setPluginPermissionPolicy(
      'demo-plugin',
      const PluginPermissionPolicy(
        allowNetwork: false,
        allowPlayerControl: false,
        allowUi: false,
      ),
    );
    final policy = app.policyForPlugin('demo-plugin');
    expect(policy.allowNetwork, isFalse);
    expect(policy.allowPlayerControl, isFalse);
    expect(policy.allowUi, isFalse);
  });
}
