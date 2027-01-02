import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'analytics.dart';
import 'binding.dart';
import 'cover_color.dart';
import 'extensions/connect_ui.dart' show ConnectPinPromptOverlay;
import 'global_shortcuts.dart';
import 'ios/host.dart';
import 'l10n/l10n.dart';
import 'log.dart';
import 'music/player.dart';
import 'media_session.dart';
import 'net/proxy.dart';
import 'pages/now_playing.dart' show closeQueueSheet;
import 'ui/dialog.dart' show closeDialogCard;
import 'ui/menu.dart' show closeOpenMenu;
import 'ui/modal_depth.dart' show BackDismissRegistry;
import 'shell.dart';
import 'shortcuts.dart';
import 'state.dart';
import 'storage_permission.dart';
import 'track_notification.dart';
import 'ui/frame_clock.dart';
import 'updater.dart';
import 'theme.dart';
import 'ui/liquid_glass.dart';

const _bgImageCacheMaxSize = 24;
const _bgImageCacheMaxBytes = 16 << 20;
const _fgImageCacheMaxSize = 80;
const _fgImageCacheMaxBytes = 80 << 20;

Future<void> main() async {
  AppBinding.init();
  // iOS uses a headless Flutter engine. SwiftUI owns the entire view tree.
  if (Platform.isIOS) return startIOS();
  // Cap decoded image memory on mobile devices to keep background RAM footprint low.
  PaintingBinding.instance.imageCache
    ..maximumSize = _fgImageCacheMaxSize
    ..maximumSizeBytes = _fgImageCacheMaxBytes;
  // Android has no HOME/APPDATA, so resolve the app directories before AppLog or AppState touch them.
  if (Platform.isAndroid) {
    AppState.androidSupportDir = (await getApplicationSupportDirectory()).path;
    AppState.androidCacheDir = (await getApplicationCacheDirectory()).path;
  }
  // Open the log first so errors during later initialization are recorded too
  AppLog.start(p.join(AppState.supportDir(), 'logs'));
  // Network covers etc. also use the system proxy (HttpClient doesn't read macOS proxy settings itself).
  HttpOverrides.global = _AppHttpOverrides(systemProxy());
  AudioEngine.init();
  // The home page date line is formatted with DateFormat for the UI language, so load date data for all locales first
  await initializeDateFormatting();
  // Hydrate previously extracted cover colors from disk so cached covers hit synchronously on launch.
  CoverColors.instance.initDiskCache(
    p.join(AppState.resolvedCacheRoot(), 'cover_colors.json'),
  );
  // Precompute the dominant color of every cover (48×48 thumbnails, tens of ms) so pages get colors synchronously without flicker
  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  await CoverColors.instance.preload(
    manifest
        .listAssets()
        .where((a) => a.startsWith('assets/covers/') && a.endsWith('.jpg'))
        .map((a) => a.substring('assets/covers/'.length, a.length - 4)),
  );
  runApp(const Sonara());
}

/// Keeps the process alive when the back gesture reaches the root page.
const _window = MethodChannel('yesplaymusic/window');

/// Android sends the back gesture here because the app has no Navigator routes.
const _back = MethodChannel('yesplaymusic/back');

class _AppHttpOverrides extends HttpOverrides {
  _AppHttpOverrides(this.proxy);
  final HttpProxy? proxy;

  // Some image hosts reject requests with "Dart" in the UA and return 403. Adding
  // User-Agent in the headers only appends to the default value, so replace the client's userAgent instead.
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final c = super.createHttpClient(context)..userAgent = 'Sonara';
    if (proxy != null) c.findProxy = proxy!.findProxy;
    return c;
  }
}

class Sonara extends StatefulWidget {
  const Sonara({super.key});

  @override
  State<Sonara> createState() => _SonaraState();
}

class _SonaraState extends State<Sonara> with WidgetsBindingObserver {
  final state = AppState();
  late int _swatch = state.swatch;
  late int _themeRev;
  late String _lang = state.lang;
  late bool _isDark = state.isDark;
  late String _themeMode = state.themeMode;
  late int _accentArgb = accent.toARGB32();
  late String _coverKey = state.track.cover;
  late final _keys = ShortcutHandler(state);
  late final _globalKeys = GlobalShortcutService(state);
  late final _media = MediaSession(state);
  late final _notifications = TrackNotificationService(state);
  late final AppLifecycleListener _lifecycle;
  bool _markScheduled = false;

  void _markTreeNeedsBuild() {
    if (!mounted) return;
    final phase = WidgetsBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      if (_markScheduled) return;
      _markScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _markScheduled = false;
        _markTreeNow();
      });
      return;
    }
    _markTreeNow();
  }

  void _markTreeNow() {
    // A single rebuild on resume will include all intervening theme changes.
    if (!mounted || appRenderPaused) return;
    void mark(Element e) {
      if (!e.mounted) return;
      e.markNeedsBuild();
      e.visitChildren(mark);
    }

    (context as Element).visitChildren(mark);
  }

  void _syncRenderPaused() {
    final effective = appRenderPaused;
    CoverColors.instance.setPreloadPaused(effective);
    FrameClock.instance.setPaused(effective);
    state.connect.setAppBackgrounded(effective);
    final cache = PaintingBinding.instance.imageCache;
    if (effective) {
      cache
        ..clear()
        ..maximumSize = _bgImageCacheMaxSize
        ..maximumSizeBytes = _bgImageCacheMaxBytes;
      state.hintPluginsIdleGc();
    } else {
      cache
        ..maximumSize = _fgImageCacheMaxSize
        ..maximumSizeBytes = _fgImageCacheMaxBytes;
      _markTreeNeedsBuild();
    }
  }

  @override
  void initState() {
    super.initState();
    // Capture the baseline before async restoration can issue its first bump.
    _themeRev = state.themeRevision;
    WidgetsBinding.instance.addObserver(this);
    state.addListener(_onState);
    state.themeEngine.addListener(_onThemeChanged);
    CoverColors.instance.addListener(_onCoverColorsChanged);
    appRenderPause.addListener(_syncRenderPaused);
    appRenderPause.lifecycle(WidgetsBinding.instance.lifecycleState);
    CoverColors.instance.setPreloadPaused(appRenderPaused);
    _keys.attach();
    _globalKeys.attach();
    _media.attach();
    _notifications.attach();
    // The back gesture arrives from MainActivity and is answered by handleBack()
    _back.setMethodCallHandler((call) async {
      if (call.method != 'back') return null;
      return handleBack();
    });
    // Android 13+ hides the playback notification until notifications are allowed
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => ensureNotificationPermission(),
    );
    // Refetch the library when the window comes back to the front (a song may have just been liked in the official client)
    _lifecycle = AppLifecycleListener(
      onStateChange: appRenderPause.lifecycle,
      onResume: state.onAppResume,
      onExitRequested: () async {
        await _globalKeys.detach();
        await state.flushPlayerState().timeout(
          const Duration(seconds: 2),
          onTimeout: () {},
        );
        await Analytics.instance.flush(timeout: const Duration(seconds: 2));
        return AppExitResponse.exit;
      },
    );
    state.initLocalLibrary();
    state.loadPlugins();
    state.startMcpIfEnabled();
    state.initExtensions();
    Updater.instance.start();
    Analytics.instance.start(snapshot: state.analyticsSnapshot);
  }

  /// Theme colors are globals; const widgets don't rebuild on their own.
  /// We used to remount the whole tree with a key, which replayed the pages' entrance animations;
  /// now every element is marked for rebuild in place, keeping state and animations.
  void _onThemeChanged() {
    if (!mounted) return;
    if (state.themeRevision == _themeRev) return;
    _themeRev = state.themeRevision;
    _isDark = state.isDark;
    _themeMode = state.themeMode;
    state.applyTheme();
    _accentArgb = accent.toARGB32();
    _markTreeNeedsBuild();
  }

  void _onCoverColorsChanged() {
    if (!mounted || !activeTheme.dynamicPaletteEnabled) return;
    state.applyTheme();
    final nextAccent = accent.toARGB32();
    if (nextAccent != _accentArgb) {
      _accentArgb = nextAccent;
      _markTreeNeedsBuild();
    }
  }

  void _onState() {
    final swatchChanged = state.swatch != _swatch;
    final themeChanged = state.themeRevision != _themeRev;
    final darkChanged =
        state.isDark != _isDark || state.themeMode != _themeMode;
    final langChanged = state.lang != _lang;
    final coverChanged = state.track.cover != _coverKey;
    var accentChanged = false;
    if (coverChanged && activeTheme.dynamicPaletteEnabled) {
      _coverKey = state.track.cover;
      state.applyTheme();
      final nextAccent = accent.toARGB32();
      if (nextAccent != _accentArgb) {
        _accentArgb = nextAccent;
        accentChanged = true;
      }
    } else if (coverChanged) {
      _coverKey = state.track.cover;
    }
    if (!swatchChanged &&
        !themeChanged &&
        !darkChanged &&
        !langChanged &&
        !accentChanged) {
      return;
    }
    _swatch = state.swatch;
    _themeRev = state.themeRevision;
    _isDark = state.isDark;
    _themeMode = state.themeMode;
    _lang = state.lang;
    if (swatchChanged || themeChanged || darkChanged) {
      state.applyTheme();
      _accentArgb = accent.toARGB32();
    }
    if (langChanged) setState(() {});
    _markTreeNeedsBuild();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    state.removeListener(_onState);
    state.themeEngine.removeListener(_onThemeChanged);
    CoverColors.instance.removeListener(_onCoverColorsChanged);
    appRenderPause.removeListener(_syncRenderPaused);
    _keys.detach();
    _globalKeys.detach();
    _media.detach();
    _notifications.detach();
    _lifecycle.dispose();
    state.dispose();
    super.dispose();
  }

  /// The app keeps its own page stack instead of Navigator routes: close Now
  /// Playing, then walk the stack. Returns false when already at the root, which
  /// lets Android send the task to the background instead of finishing it.
  Future<bool> handleBack() async {
    if (state.connect.activePairPrompt != null) {
      state.connect.dismissPairPrompt(reject: true);
      return true;
    }
    if (closeOpenMenu()) return true;
    if (closeDialogCard()) return true;
    if (BackDismissRegistry.dismissTop()) return true;
    if (closeQueueSheet()) return true;
    if (state.npOpen) {
      state.closeNowPlaying();
      return true;
    }
    if (state.canBack) {
      state.back();
      return true;
    }
    return false;
  }

  @override
  Future<bool> didPopRoute() async {
    if (await handleBack()) return true;
    if (mobileLayout) {
      await _window.invokeMethod<void>('moveToBack');
      return true;
    }
    return false;
  }

  @override
  void didChangePlatformBrightness() {
    state.setSystemDark(
      WidgetsBinding.instance.platformDispatcher.platformBrightness ==
          Brightness.dark,
    );
  }

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      onGenerateTitle: (context) => context.l10n.appName,
      color: const Color(0xFF0B0B0D),
      debugShowCheckedModeBanner: false,
      locale: state.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localeListResolutionCallback: resolveAppLocale,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        // SDK selection toolbar labels.
        // ignore: deprecated_member_use
        GlobalMaterialLocalizations.delegate,
      ],
      builder: (context, _) {
        syncGlobalL10n(context);
        return ListenableBuilder(
          listenable: Listenable.merge([state, state.themeEngine]),
          builder: (context, _) {
            state.applyTheme();
            return KeyedSubtree(
              child: AppScope(
                state: state,
                child: DefaultTextStyle(
                  style: ts(14),
                  child: AppMenuBar(
                    app: state,
                    child: GlassHost(
                      mode: state.themeEngine.prefs.effectiveGlassMode,
                      intensity: state.themeEngine.prefs.glassIntensity,
                      child: Stack(
                        children: [
                          Overlay(
                            initialEntries: [
                              OverlayEntry(builder: (_) => const Shell()),
                            ],
                          ),
                          Positioned.fill(
                            child: ConnectPinPromptOverlay(
                              connect: state.connect,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
