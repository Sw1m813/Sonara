// Windows release benchmark. Run in an isolated build with the app closed.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show FrameTiming, FramePhase;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/liquid_glass.dart' show LiquidGlassSiblings;
import 'package:sonara/extensions/theme_controller.dart' show GlassMode;
import 'package:sonara/theme.dart';
import 'package:sonara/ui/liquid_glass.dart';

void main() => runApp(
  const Directionality(
    textDirection: TextDirection.ltr,
    child: MediaQueryFromView(),
  ),
);

class MediaQueryFromView extends StatelessWidget {
  const MediaQueryFromView({super.key});
  @override
  Widget build(BuildContext context) =>
      MediaQuery.fromView(view: View.of(context), child: const _Bench());
}

class _Bench extends StatefulWidget {
  const _Bench();
  @override
  State<_Bench> createState() => _BenchState();
}

class _BenchState extends State<_Bench> with SingleTickerProviderStateMixin {
  late final AnimationController motion;
  final frames = <FrameTiming>[];
  @override
  void initState() {
    super.initState();
    motion = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat();
    WidgetsBinding.instance.addTimingsCallback(record);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeTimingsCallback(record);
    motion.dispose();
    super.dispose();
  }

  void record(List<FrameTiming> batch) {
    frames.addAll(batch);
    if (frames.length < 420) return;
    final samples = frames.sublist(60, 420);
    int start(FrameTiming f) =>
        f.timestampInMicroseconds(FramePhase.buildStart);
    final elapsed = start(samples.last) - start(samples.first);
    String stats(int Function(FrameTiming) get) {
      final v = samples.map(get).toList()..sort();
      return 'p50=${v[180]} p95=${v[342]} over8333=${v.where((n) => n > 8333).length}';
    }

    final view = View.of(context);
    final result =
        '${mode.name} grouped=$grouped ${view.physicalSize.width}x${view.physicalSize.height} DPR=${view.devicePixelRatio} fps=${(359e6 / elapsed).toStringAsFixed(1)} build_us ${stats((f) => f.buildDuration.inMicroseconds)} raster_us ${stats((f) => f.rasterDuration.inMicroseconds)}';
    File('glass-bench.txt')
        .writeAsStringSync('$result\n', mode: FileMode.append, flush: true);
    exit(0);
  }

  // The library grid identifies its non-overlapping panes. Keep the original
  // ungrouped workload available for side-by-side runs.
  final grouped = Platform.environment['SONARA_BENCH_GROUPED'] == '1';
  final mode = GlassMode.values.firstWhere(
    (m) => m.name == Platform.environment['SONARA_BENCH_MODE'],
    orElse: () => GlassMode.ultra,
  );

  @override
  Widget build(BuildContext context) => GlassHost(
    mode: mode,
    child: Stack(
      children: [
        const Positioned.fill(
          child: RepaintBoundary(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Color(0xff164a61),
                    Color(0xff933775),
                    Color(0xff472c51),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned.fill(
          left: 90,
          top: 80,
          child: Builder(
            builder: (_) {
              final grid = ClipRect(
                child: AnimatedBuilder(
                  animation: motion,
                  builder: (_, child) => Transform.translate(
                    offset: Offset(
                      0,
                      -180 + 170 * math.cos(motion.value * math.pi * 2),
                    ),
                    child: child,
                  ),
                  child: OverflowBox(
                    alignment: Alignment.topLeft,
                    maxHeight: 1800,
                    child: Wrap(
                      spacing: 16,
                      runSpacing: 16,
                      children: [
                        for (int i = 0; i < 45; i++)
                          GlassCard(
                            width: 210,
                            height: 233,
                            decoration: squircle(
                              22,
                              color: const Color(0xff292633),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Column(
                                children: [
                                  ColoredBox(
                                    color: Color(0xff356688 + i * 52643),
                                    child: const SizedBox(
                                      width: 190,
                                      height: 180,
                                    ),
                                  ),
                                  Text('Album $i'),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );
              return grouped ? LiquidGlassSiblings(child: grid) : grid;
            },
          ),
        ),
        const Positioned(left: 6, top: 8, bottom: 8, width: 70, child: _Pane()),
        Positioned(
          left: 95,
          top: 15,
          child: Row(
            spacing: 10,
            children: [
              for (int i = 0; i < 12; i++)
                const SizedBox(width: 88, height: 48, child: _Pane()),
            ],
          ),
        ),
        Positioned(
          left: 150,
          right: 150,
          bottom: 20,
          child: Row(
            spacing: 10,
            children: [
              const Expanded(child: SizedBox(height: 65, child: _Pane())),
              for (int i = 0; i < 6; i++)
                const SizedBox(width: 54, height: 65, child: _Pane()),
            ],
          ),
        ),
      ],
    ),
  );
}

class _Pane extends StatelessWidget {
  const _Pane();
  @override
  Widget build(BuildContext context) => const GlassSurface(
    tint: Color(0xff181823),
    dark: true,
    cornerRadius: 20,
    child: SizedBox.expand(),
  );
}
