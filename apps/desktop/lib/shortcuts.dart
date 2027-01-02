import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'extensions/connect_ui.dart' show ConnectPanelAnchor;
import 'l10n/l10n.dart';
import 'pages/settings.dart' show lyricsSettingsSelected;
import 'shortcut_config.dart';
import 'state.dart';
import 'ui/modal_depth.dart';

export 'shortcut_config.dart';

/// In-app shortcuts and macOS menu bar integration.
/// Customizable high-frequency actions read dynamically from [AppState.shortcuts];
/// remaining built-in in-app shortcuts stay active as fallbacks.
/// While typing, only safe [whileTyping] shortcuts (search with modifier, Esc) work.

final bool _mac = Platform.isMacOS;

enum ShortcutGroup { playback, ui }

class AppShortcut {
  const AppShortcut({
    required this.id,
    required this.group,
    required this.label,
    required this.keys,
    required this.activators,
    required this.run,
    this.whileTyping = false,
    this.inMenu = true,
    this.repeatable = false,
  });

  final String id;
  final ShortcutGroup group;
  final String Function(AppLocalizations l) label;
  final List<String?> keys;
  final List<SingleActivator> activators;

  /// Returning false means it wasn't handled this time (e.g. Esc with Now Playing closed), so the key keeps propagating.
  final bool Function(AppState app) run;
  final bool whileTyping;
  final bool inMenu;
  final bool repeatable;
}

/// Primary modifier: ⌘ on mac, Ctrl on Windows/Linux.
SingleActivator _cmd(LogicalKeyboardKey k, {bool alt = false}) =>
    SingleActivator(k, meta: _mac, control: !_mac, alt: alt);

bool _do(void Function() f) {
  f();
  return true;
}

AppShortcut _builtin(
  String id,
  ShortcutGroup group,
  String Function(AppLocalizations l) label,
  List<String?> keys,
  List<SingleActivator> activators,
  bool Function(AppState app) run, {
  bool whileTyping = false,
  bool inMenu = true,
  bool repeatable = false,
}) => AppShortcut(
  id: id,
  group: group,
  label: label,
  keys: keys,
  activators: activators,
  run: run,
  whileTyping: whileTyping,
  inMenu: inMenu,
  repeatable: repeatable,
);

/// Built-in non-customizable shortcuts that remain active alongside
/// user-customizable [ShortcutAction] bindings.
final List<AppShortcut> builtInShortcuts = [
  _builtin(
    'seekForward',
    ShortcutGroup.playback,
    (l) => l.shortcutSeekForward,
    const ['⇧', '→'],
    const [SingleActivator(LogicalKeyboardKey.arrowRight, shift: true)],
    (a) => _do(() => a.seekBy(5)),
    inMenu: false,
    repeatable: true,
  ),
  _builtin(
    'seekBackward',
    ShortcutGroup.playback,
    (l) => l.shortcutSeekBackward,
    const ['⇧', '←'],
    const [SingleActivator(LogicalKeyboardKey.arrowLeft, shift: true)],
    (a) => _do(() => a.seekBy(-5)),
    inMenu: false,
    repeatable: true,
  ),
  _builtin(
    'shuffle',
    ShortcutGroup.playback,
    (l) => l.actionShuffle,
    const ['⌘', 'S'],
    [_cmd(LogicalKeyboardKey.keyS)],
    (a) => _do(a.toggleShuffle),
  ),
  _builtin(
    'repeat',
    ShortcutGroup.playback,
    (l) => l.shortcutRepeat,
    const ['⌘', 'R'],
    [_cmd(LogicalKeyboardKey.keyR)],
    (a) => _do(a.toggleRepeat),
  ),
  _builtin(
    'nowPlaying',
    ShortcutGroup.ui,
    (l) => l.miniOpenNowPlaying,
    const ['⌘', 'P'],
    [_cmd(LogicalKeyboardKey.keyP)],
    (a) => _do(() => a.npOpen ? a.closeNowPlaying() : a.openNowPlaying()),
  ),
  _builtin(
    'dismiss',
    ShortcutGroup.ui,
    (l) => l.shortcutDismissOverlay,
    const ['Esc'],
    const [SingleActivator(LogicalKeyboardKey.escape)],
    (a) {
      // HardwareKeyboard also sees the Escape handled by the Connect picker.
      if (!a.npOpen || ConnectPanelAnchor.hasPanelFocus) return false;
      a.closeNowPlaying();
      return true;
    },
    whileTyping: true,
    inMenu: false,
  ),
  _builtin(
    'back',
    ShortcutGroup.ui,
    (l) => l.shortcutBack,
    const ['⌘', '['],
    [_cmd(LogicalKeyboardKey.bracketLeft)],
    (a) => _do(a.back),
  ),
  _builtin(
    'forward',
    ShortcutGroup.ui,
    (l) => l.shortcutForward,
    const ['⌘', ']'],
    [_cmd(LogicalKeyboardKey.bracketRight)],
    (a) => _do(a.forward),
  ),
  _builtin(
    'settings',
    ShortcutGroup.ui,
    (l) => l.navSettings,
    const ['⌘', ','],
    [_cmd(LogicalKeyboardKey.comma)],
    (a) => _do(() {
      a.closeNowPlaying();
      a.go('/settings');
    }),
  ),
  _builtin(
    'switchTab',
    ShortcutGroup.ui,
    (l) => l.shortcutSwitchTab,
    const ['⌘', '1', null, '4'],
    [for (final k in _digits) _cmd(k)],
    (_) => true,
    inMenu: false,
  ),
];

const _digits = [
  LogicalKeyboardKey.digit1,
  LogicalKeyboardKey.digit2,
  LogicalKeyboardKey.digit3,
  LogicalKeyboardKey.digit4,
];

/// Focus is in a text field (the user is typing).
bool get _typing {
  final c = FocusManager.instance.primaryFocus?.context;
  if (c == null) return false;
  return c.widget is EditableText ||
      c.findAncestorWidgetOfExactType<EditableText>() != null;
}

/// Installs a global handler on [HardwareKeyboard]: it gets keys before focus handling in pages,
/// so space in the shelf or Coverflow isn't handled twice.
class ShortcutHandler {
  ShortcutHandler(this.app);
  final AppState app;

  void attach() {
    HardwareKeyboard.instance.addHandler(_onKey);
    if (_mac) FocusManager.instance.addLateKeyEventHandler(_dismissLyrics);
  }

  void detach() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    if (_mac) FocusManager.instance.removeLateKeyEventHandler(_dismissLyrics);
  }

  // Let focused menus and dialogs dismiss themselves before returning to
  // the previous page. HardwareKeyboard handlers also see consumed events.
  KeyEventResult _dismissLyrics(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        app.editingShortcut ||
        appModalDepth.value > 0 ||
        _typing ||
        ConnectPanelAnchor.hasPanelFocus ||
        !const SingleActivator(LogicalKeyboardKey.escape)
            .accepts(event, HardwareKeyboard.instance)) {
      return KeyEventResult.ignored;
    }
    if (app.npOpen) {
      app.closeNowPlaying();
    } else if (app.path == '/settings' &&
        lyricsSettingsSelected &&
        app.canBack) {
      app.back();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  bool _onKey(KeyEvent e) {
    if (e is KeyUpEvent) return false;
    // Never fire app shortcuts while the user is editing a binding in the popover.
    if (app.editingShortcut) return false;
    final typing = _typing;

    // 1. User-customizable in-app bindings take priority.
    for (final action in ShortcutAction.values) {
      final binding = app.shortcuts.appBindings[action];
      if (binding == null) continue;
      if (typing && !(action.whileTyping && binding.hasCommandModifier)) {
        continue;
      }
      final activator = binding.toActivator();
      if (activator == null ||
          !activator.accepts(e, HardwareKeyboard.instance)) {
        continue;
      }
      if (e is KeyRepeatEvent && !action.repeatable) {
        return true;
      }
      app.runShortcutAction(action);
      return true;
    }

    // 2. Remaining built-in in-app shortcuts.
    for (final s in builtInShortcuts) {
      if (_mac && s.id == 'dismiss') continue;
      if (typing && !s.whileTyping) continue;
      for (final a in s.activators) {
        if (!a.accepts(e, HardwareKeyboard.instance)) continue;
        if (e is KeyRepeatEvent && !s.repeatable) {
          return true;
        }
        if (_digits.contains(a.trigger)) {
          final tabs = app.visibleTabs;
          final i = _digits.indexOf(a.trigger);
          if (i < tabs.length) {
            app.closeNowPlaying();
            app.goTab(tabs[i]);
          }
          return true;
        }
        return s.run(app);
      }
    }
    return false;
  }
}

/// macOS menu bar: app, playback, view, window. Items with shortcuts fire only once when pressed —
/// if keyboard handling gets the key first the menu doesn't run; menu items also don't run while typing (except search).
class AppMenuBar extends StatelessWidget {
  const AppMenuBar({super.key, required this.app, required this.child});
  final AppState app;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!_mac) return child;
    final l = context.l10n;
    AppShortcut by(String id) => builtInShortcuts.firstWhere((s) => s.id == id);

    PlatformMenuItem builtInItem(String id, {String? title}) {
      final s = by(id);
      return PlatformMenuItem(
        label: title ?? s.label(l),
        shortcut: s.inMenu ? s.activators.first : null,
        onSelected: () {
          if (_typing && !s.whileTyping) return;
          s.run(app);
        },
      );
    }

    PlatformMenuItem actionItem(ShortcutAction action, {String? title}) {
      final binding = app.shortcuts.appBindings[action];
      final activator = binding != null && binding.safeInMenu
          ? binding.toActivator()
          : null;
      return PlatformMenuItem(
        label: title ?? action.label(l),
        shortcut: activator,
        onSelected: () {
          if (_typing &&
              !(action.whileTyping && (binding?.hasCommandModifier ?? false))) {
            return;
          }
          app.runShortcutAction(action);
        },
      );
    }

    PlatformMenuItem tab(int i, String label) => PlatformMenuItem(
      label: label,
      onSelected: () {
        if (_typing) return;
        app.closeNowPlaying();
        app.goTab(i);
      },
    );

    return PlatformMenuBar(
      menus: [
        PlatformMenu(
          label: l.appName,
          menus: [
            const PlatformMenuItemGroup(
              members: [
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.about,
                ),
              ],
            ),
            PlatformMenuItemGroup(
              members: [builtInItem('settings', title: l.menuBarSettings)],
            ),
            const PlatformMenuItemGroup(
              members: [
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.hide,
                ),
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.hideOtherApplications,
                ),
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.showAllApplications,
                ),
              ],
            ),
            const PlatformMenuItemGroup(
              members: [
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.quit,
                ),
              ],
            ),
          ],
        ),
        PlatformMenu(
          label: l.shortcutGroupPlayback,
          menus: [
            PlatformMenuItemGroup(
              members: [
                actionItem(ShortcutAction.playPause),
                actionItem(ShortcutAction.next),
                actionItem(ShortcutAction.prev),
              ],
            ),
            PlatformMenuItemGroup(
              members: [
                builtInItem('seekForward'),
                builtInItem('seekBackward'),
              ],
            ),
            PlatformMenuItemGroup(
              members: [
                actionItem(ShortcutAction.volumeUp),
                actionItem(ShortcutAction.volumeDown),
                actionItem(ShortcutAction.mute),
              ],
            ),
            PlatformMenuItemGroup(
              members: [
                builtInItem('shuffle'),
                builtInItem('repeat'),
                actionItem(ShortcutAction.likeCurrent),
              ],
            ),
          ],
        ),
        PlatformMenu(
          label: l.menuBarView,
          menus: [
            PlatformMenuItemGroup(
              members: [
                builtInItem('nowPlaying', title: l.npTitle),
                actionItem(ShortcutAction.search, title: l.navSearch),
              ],
            ),
            PlatformMenuItemGroup(
              members: [builtInItem('back'), builtInItem('forward')],
            ),
            PlatformMenuItemGroup(
              members: [
                if (app.hasHome) tab(0, l.navHome),
                if (app.hasDiscover) tab(1, l.navDiscover),
                tab(2, l.navLibrary),
                tab(3, l.navSearchPage),
              ],
            ),
          ],
        ),
        PlatformMenu(
          label: l.menuBarWindow,
          menus: const [
            PlatformProvidedMenuItem(
              type: PlatformProvidedMenuItemType.minimizeWindow,
            ),
            PlatformProvidedMenuItem(
              type: PlatformProvidedMenuItemType.zoomWindow,
            ),
            PlatformProvidedMenuItem(
              type: PlatformProvidedMenuItemType.toggleFullScreen,
            ),
          ],
        ),
      ],
      child: child,
    );
  }
}
