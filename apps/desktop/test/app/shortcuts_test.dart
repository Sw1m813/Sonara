import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:sonara/pages/settings.dart' show SettingsTab, openSettings;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/global_shortcuts.dart';
import 'package:sonara/shortcuts.dart';
import 'package:sonara/state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('KeyBinding & ShortcutConfig', () {
    test('defaults match macOS and Windows/Linux conventions', () {
      final mac = ShortcutConfig.defaults(mac: true);
      expect(mac.globalEnabled, isTrue);
      expect(
        mac.appBindings[ShortcutAction.playPause],
        const KeyBinding(key: 'Space'),
      );
      expect(
        mac.appBindings[ShortcutAction.next],
        const KeyBinding(key: 'ArrowRight', meta: true),
      );
      expect(
        mac.globalBindings[ShortcutAction.playPause],
        const KeyBinding(key: 'P', alt: true, meta: true),
      );
      expect(mac.globalBindings[ShortcutAction.mute], isNull);
      expect(mac.globalBindings[ShortcutAction.likeCurrent], isNull);
      expect(mac.globalBindings[ShortcutAction.search], isNull);

      final win = ShortcutConfig.defaults(mac: false);
      expect(
        win.appBindings[ShortcutAction.next],
        const KeyBinding(key: 'ArrowRight', ctrl: true),
      );
      expect(
        win.globalBindings[ShortcutAction.playPause],
        const KeyBinding(key: 'P', ctrl: true, alt: true),
      );
    });

    for (final mac in [false, true]) {
      final platform = mac ? 'macOS' : 'Windows/Linux';
      final defaults = ShortcutConfig.defaults(mac: mac);
      final down = KeyBinding(
        key: 'ArrowDown',
        ctrl: !mac,
        meta: mac,
        alt: true,
      );
      final mute = KeyBinding(key: 'M', ctrl: !mac, meta: mac, shift: true);
      final legacy = defaults.withBinding(
        ShortcutScope.app,
        ShortcutAction.mute,
        down,
      );

      test('$platform mute is independent of global volume down', () {
        expect(defaults.appBindings[ShortcutAction.mute], mute);
        expect(defaults.globalBindings[ShortcutAction.volumeDown], down);
        expect(defaults.globalBindings.containsValue(mute), isFalse);
        expect(defaults.appBindings.containsValue(down), isFalse);
      });

      test('$platform upgrades only the conflicting legacy mute binding', () {
        final customized = legacy.withBinding(
          ShortcutScope.app,
          ShortcutAction.search,
          const KeyBinding(key: 'F8'),
        );
        final expected = customized.withBinding(
          ShortcutScope.app,
          ShortcutAction.mute,
          mute,
        );
        final raw = customized.toJson()..['version'] = 1;
        expect(ShortcutConfig.fromJson(raw, mac: mac), expected);
        raw.remove('version');
        expect(ShortcutConfig.fromJson(raw, mac: mac), expected);
        // A new explicit choice must survive a later restart.
        expect(ShortcutConfig.fromJson(legacy.toJson(), mac: mac), legacy);
      });

      test('$platform keeps working or customized legacy shortcuts', () {
        const custom = KeyBinding(key: 'F9', ctrl: true);
        for (final cfg in [
          legacy.withGlobalEnabled(false),
          legacy.withBinding(ShortcutScope.app, ShortcutAction.mute, null),
          legacy.withBinding(ShortcutScope.app, ShortcutAction.mute, custom),
          legacy.withBinding(
            ShortcutScope.global,
            ShortcutAction.volumeDown,
            null,
          ),
          legacy.withBinding(
            ShortcutScope.global,
            ShortcutAction.volumeDown,
            custom,
          ),
          legacy.withBinding(ShortcutScope.app, ShortcutAction.search, mute),
          legacy.withBinding(ShortcutScope.global, ShortcutAction.search, mute),
        ]) {
          final raw = cfg.toJson()..['version'] = 1;
          expect(ShortcutConfig.fromJson(raw, mac: mac), cfg, reason: '$raw');
        }
      });
    }

    test('KeyBinding serialization round-trips across all key categories', () {
      const cases = [
        KeyBinding(key: 'Space'),
        KeyBinding(key: 'P', alt: true, meta: true),
        KeyBinding(key: 'F8', ctrl: true, shift: true),
        KeyBinding(key: 'BracketLeft', meta: true),
        KeyBinding(
          key: 'Slash',
          ctrl: true,
          alt: true,
          shift: true,
          meta: true,
        ),
        KeyBinding(key: 'ArrowUp', alt: true),
      ];
      for (final b in cases) {
        final spec = b.toSpec();
        expect(KeyBinding.tryParse(spec), b, reason: spec);
      }
      expect(KeyBinding.tryParse(''), isNull);
      expect(KeyBinding.tryParse('unknownMod+A'), isNull);
      expect(KeyBinding.tryParse('ctrl+NonExistentKey'), isNull);
    });

    test('ShortcutConfig JSON round-trip and backward-compatible upgrade', () {
      final initial = ShortcutConfig.defaults(mac: true)
          .withGlobalEnabled(false)
          .withBinding(
            ShortcutScope.app,
            ShortcutAction.mute,
            const KeyBinding(key: 'M', meta: true),
          )
          .withBinding(ShortcutScope.global, ShortcutAction.playPause, null);

      final restored = ShortcutConfig.fromJson(initial.toJson(), mac: true);
      expect(restored, initial);
      expect(restored.globalEnabled, isFalse);
      expect(restored.globalBindings[ShortcutAction.playPause], isNull);

      // Missing/corrupt prefs fall back cleanly to defaults.
      expect(
        ShortcutConfig.fromJson(null, mac: true),
        ShortcutConfig.defaults(mac: true),
      );
      expect(
        ShortcutConfig.fromJson('corrupt', mac: true),
        ShortcutConfig.defaults(mac: true),
      );

      // Partial prefs keep defaults for missing keys while honoring explicit null.
      final partial = ShortcutConfig.fromJson({
        'globalEnabled': true,
        'app': {'playPause': null},
        'global': {
          // Global binding without modifier is ignored and falls back to default.
          'playPause': 'P',
        },
      }, mac: true);
      expect(partial.appBindings[ShortcutAction.playPause], isNull);
      expect(
        partial.appBindings[ShortcutAction.next],
        ShortcutConfig.defaults(mac: true).appBindings[ShortcutAction.next],
      );
      expect(
        partial.globalBindings[ShortcutAction.playPause],
        const KeyBinding(key: 'P', alt: true, meta: true),
      );
    });

    test('conflict detection and replacement are scoped per-scope', () {
      final cfg = ShortcutConfig.defaults(mac: true);
      const nextGlobal = KeyBinding(key: 'ArrowRight', alt: true, meta: true);

      // Same scope conflict detected.
      expect(
        cfg.findConflict(
          ShortcutScope.global,
          nextGlobal,
          excluding: ShortcutAction.prev,
        ),
        ShortcutAction.next,
      );
      // Same action excluded does not self-conflict.
      expect(
        cfg.findConflict(
          ShortcutScope.global,
          nextGlobal,
          excluding: ShortcutAction.next,
        ),
        isNull,
      );
      // Different scope does not conflict.
      expect(
        cfg.findConflict(
          ShortcutScope.app,
          nextGlobal,
          excluding: ShortcutAction.prev,
        ),
        isNull,
      );

      // Replace clears the previously bound action in that scope.
      final replaced = cfg.withBinding(
        ShortcutScope.global,
        ShortcutAction.prev,
        nextGlobal,
        replaceConflict: true,
      );
      expect(replaced.globalBindings[ShortcutAction.prev], nextGlobal);
      expect(replaced.globalBindings[ShortcutAction.next], isNull);
      // In-app binding for next is untouched.
      expect(
        replaced.appBindings[ShortcutAction.next],
        cfg.appBindings[ShortcutAction.next],
      );
    });
  });

  group('AppState persistence & GlobalShortcutService', () {
    late AppState app;

    setUp(() {
      app = AppState();
      app.resetShortcuts();
    });

    tearDown(() {
      app.resetShortcuts();
      app.dispose();
    });

    test(
      'persists shortcut changes and global toggle across AppState restart',
      () {
        app.setGlobalShortcutsEnabled(false);
        app.setShortcutBinding(
          ShortcutScope.global,
          ShortcutAction.mute,
          const KeyBinding(key: 'M', ctrl: true, shift: true),
        );
        app.setShortcutBinding(
          ShortcutScope.app,
          ShortcutAction.mute,
          const KeyBinding(key: 'K', meta: true),
        );
        app.dispose();

        app = AppState();
        expect(app.shortcuts.globalEnabled, isFalse);
        expect(
          app.shortcuts.globalBindings[ShortcutAction.mute],
          const KeyBinding(key: 'M', ctrl: true, shift: true),
        );
        expect(
          app.shortcuts.appBindings[ShortcutAction.mute],
          const KeyBinding(key: 'K', meta: true),
        );

        app.resetShortcuts();
        expect(app.shortcuts, ShortcutConfig.defaults());
      },
    );

    test(
      'GlobalShortcutService syncs registrations and handles native triggers',
      () async {
        const channel = MethodChannel('yesplaymusic/hotkeys_test');
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              if (call.method == 'register') return <String>[];
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        final service = GlobalShortcutService(
          app,
          channel: channel,
          supported: true,
        );
        service.attach();

        // Initial sync registers default global bindings.
        expect(calls.length, 1);
        expect(calls.last.method, 'register');
        final initArgs = calls.last.arguments as Map;
        expect(initArgs['enabled'], isTrue);
        expect((initArgs['bindings'] as List).length, 5);

        // In-app binding change does NOT re-register global hotkeys.
        app.setShortcutBinding(
          ShortcutScope.app,
          ShortcutAction.mute,
          const KeyBinding(key: 'M', meta: true),
        );
        expect(calls.length, 1);

        // Global binding change DOES re-register.
        app.setShortcutBinding(
          ShortcutScope.global,
          ShortcutAction.mute,
          const KeyBinding(key: 'M', alt: true, meta: true),
        );
        expect(calls.length, 2);
        expect(((calls.last.arguments as Map)['bindings'] as List).length, 6);

        // Incoming native trigger executes the action.
        final wasMuted = app.muted;
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              channel.name,
              const StandardMethodCodec().encodeMethodCall(
                const MethodCall('trigger', 'mute'),
              ),
              (_) {},
            );
        expect(app.muted, !wasMuted);

        // While editingShortcut is true, native trigger is ignored.
        app.editingShortcut = true;
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              channel.name,
              const StandardMethodCodec().encodeMethodCall(
                const MethodCall('trigger', 'mute'),
              ),
              (_) {},
            );
        expect(app.muted, !wasMuted);
        app.editingShortcut = false;
        if (app.muted != wasMuted) app.toggleMute();

        // Disabling global shortcuts sends enabled: false with empty bindings.
        app.setGlobalShortcutsEnabled(false);
        expect(calls.length, 3);
        expect((calls.last.arguments as Map)['enabled'], isFalse);
        expect((calls.last.arguments as Map)['bindings'], isEmpty);

        // Detach unregisters all hotkeys cleanly.
        await service.detach();
        expect(calls.last.method, 'unregisterAll');
      },
    );
  });

  group('ShortcutHandler dynamic in-app dispatch', () {
    testWidgets(
      'Mac Escape returns one level from lyrics and respects focused controls',
      (t) async {
        final app = AppState();
        final handler = ShortcutHandler(app)..attach();
        addTearDown(() {
          handler.detach();
          app.dispose();
        });
        app.go('/library');
        openSettings(app, SettingsTab.lyrics);
        app.openNowPlaying(NpTab.lyrics);
        var popup = true;
        await t.pumpWidget(
          Focus(
            autofocus: true,
            onKeyEvent: (_, event) {
              if (popup &&
                  event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.escape) {
                popup = false;
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: const SizedBox(),
          ),
        );
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        expect(popup, isFalse);
        expect(app.npOpen, isTrue);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        expect(app.npOpen, isFalse);
        expect(app.path, '/settings');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        expect(app.path, '/library');
        openSettings(app);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        expect(app.path, '/settings');
      },
      skip: !Platform.isMacOS,
    );

    testWidgets('Windows mute fires once and volume keys repeat by one step', (
      t,
    ) async {
      final app = AppState()
        ..shortcuts = ShortcutConfig.defaults(mac: false)
        ..volume = .8
        ..muted = false;
      final handler = ShortcutHandler(app)..attach();
      addTearDown(() {
        handler.detach();
        app.dispose();
      });
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyDownEvent(LogicalKeyboardKey.keyM);
      expect(app.muted, isTrue);
      await t.sendKeyRepeatEvent(LogicalKeyboardKey.keyM);
      await t.sendKeyUpEvent(LogicalKeyboardKey.keyM);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(app.muted, isTrue);
      expect(app.volume, .8);

      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      expect(app.effectiveVolume, 0);
      await t.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
      expect(app.effectiveVolume, closeTo(.1, .0001));
      await t.sendKeyRepeatEvent(LogicalKeyboardKey.arrowUp);
      await t.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
      expect(app.effectiveVolume, closeTo(.2, .0001));

      // Ctrl+Alt+Down belongs to the registered global shortcut only.
      await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(app.effectiveVolume, closeTo(.2, .0001));
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('uses customized in-app binding and respects editingShortcut', (
      t,
    ) async {
      final app = AppState();
      app.resetShortcuts();
      final handler = ShortcutHandler(app)..attach();
      addTearDown(() {
        handler.detach();
        app.resetShortcuts();
        app.dispose();
      });

      // Rebind mute to plain M.
      app.setShortcutBinding(
        ShortcutScope.app,
        ShortcutAction.mute,
        const KeyBinding(key: 'M'),
      );
      final initialMuted = app.muted;

      await t.sendKeyDownEvent(LogicalKeyboardKey.keyM);
      await t.sendKeyUpEvent(LogicalKeyboardKey.keyM);
      expect(app.muted, !initialMuted);

      // While editing a shortcut, pressing M does not toggle mute.
      app.editingShortcut = true;
      await t.sendKeyDownEvent(LogicalKeyboardKey.keyM);
      await t.sendKeyUpEvent(LogicalKeyboardKey.keyM);
      expect(app.muted, !initialMuted);
      app.editingShortcut = false;
      if (app.muted != initialMuted) app.toggleMute();
      // Flush AppState's debounced player-state save timer before test ends.
      await t.pump(const Duration(seconds: 3));
    });
  });
}
