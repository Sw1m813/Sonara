// Run in an isolated Windows release build with Sonara closed.
import 'dart:io';
import 'dart:ui' show FrameTiming, FramePhase;

import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:sonara/data.dart';
import 'package:sonara/extensions/theme_controller.dart';
import 'package:sonara/l10n/l10n.dart';
import 'package:sonara/shell.dart';
import 'package:sonara/state.dart';
import 'package:sonara/theme.dart';

class _Player extends AppState {
  @override
  final lyricLines = List.generate(
    100,
    (i) => LyricLine('Playback sample $i', '', i * 3000),
  );
}

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (details) {
    FlutterError.dumpErrorToConsole(details);
    exit(1);
  };
  await initializeDateFormatting();
  final mode = GlassMode.values.firstWhere(
    (m) => m.name == Platform.environment['SONARA_BENCH_MODE'],
    orElse: () => GlassMode.ultra,
  );
  final app = _Player();
  app.index = 0;
  app.themeEngine.prefs = ThemeEnginePrefs(glassMode: mode);
  app.queue = [
    Track(
      title: 'Sonara',
      artist: 'Sample',
      album: 'Album',
      cover: File('assets/app_icon.png').absolute.path,
      seconds: 300,
    ),
  ];
  app.open('/library/albums');
  final timings = <FrameTiming>[];
  binding.addTimingsCallback(timings.addAll);
  runApp(
    WidgetsApp(
      color: const Color(0xff151520),
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      builder: (context, _) {
        syncGlobalL10n(context);
        return ListenableBuilder(
          listenable: app,
          builder: (_, _) {
            app.applyTheme();
            return AppScope(
              state: app,
              child: DefaultTextStyle(
                style: ts(14),
                child: const AppGlassOverlay(child: Shell()),
              ),
            );
          },
        );
      },
    ),
  );
  await Future<void>.delayed(const Duration(seconds: 2));
  final starts = <int>[];
  for (var i = 0; i < 6; i++) {
    starts.add(DateTime.now().microsecondsSinceEpoch);
    app.openNowPlaying(NpTab.lyrics);
    await Future<void>.delayed(const Duration(milliseconds: 850));
    app.closeNowPlaying();
    await Future<void>.delayed(const Duration(milliseconds: 650));
  }
  await Future<void>.delayed(const Duration(seconds: 2));
  int finish(FrameTiming f) =>
      f.timestampInMicroseconds(FramePhase.rasterFinishWallTime);
  final view = binding.platformDispatcher.views.first;
  final file = File('np-results.txt');
  file.writeAsStringSync(
    '${mode.name} ${view.physicalSize.width}x${view.physicalSize.height} '
    '@${view.display.refreshRate}Hz\n',
    mode: FileMode.append,
  );
  for (final start in starts) {
    // Count the actual slide only, excluding the idle tail of the page.
    final frames = timings
        .where((f) => finish(f) >= start && finish(f) < start + 380000)
        .toList();
    final timestamps = frames.map(finish).toList();
    final gaps = [
      for (int i = 1; i < timestamps.length; i++)
        timestamps[i] - timestamps[i - 1],
    ]..sort();
    if (gaps.isEmpty) throw StateError('No frame timings');
    int p95(Duration Function(FrameTiming) select) {
      final samples = frames.map((f) => select(f).inMicroseconds).toList()
        ..sort();
      return samples[(samples.length * .95).floor()];
    }

    final overBudget = frames
        .where(
          (f) =>
              f.buildDuration.inMicroseconds > 8333 ||
              f.rasterDuration.inMicroseconds > 8333,
        )
        .length;
    file.writeAsStringSync(
      '${mode.name} frames=${timestamps.length} first_us=${timestamps.first - start} '
      'p95_us=${gaps[(gaps.length * .95).floor()]} max_us=${gaps.last} '
      'build_p95_us=${p95((f) => f.buildDuration)} '
      'raster_p95_us=${p95((f) => f.rasterDuration)} over8333=$overBudget\n',
      mode: FileMode.append,
    );
  }
  exit(0);
}
