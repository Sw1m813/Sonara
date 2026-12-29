import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'discover_layout.dart';

/// Loading skeleton for the home page (final "插件源 · 首页加载中（骨架）" and "首页与发现 · 骨架组件"):
/// draws only card and cover outlines, positioned and sized like the real components, so the layout doesn't jump when content arrives.
/// The page doesn't scroll; a faint band of light sweeps from left to right.
class HomeSkeleton extends StatelessWidget {
  const HomeSkeleton({super.key, required this.head, required this.layout});

  /// Page title, same as the loaded page.
  final List<Widget> head;

  /// Sections: "style:count", e.g. `shelf:18`. Unknown styles are skipped.
  final List<String> layout;

  @override
  Widget build(BuildContext context) {
    final discover = DiscoverLayout.of(context) != null;
    return ClipRect(
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: discover
            ? DiscoverLayout.padding
            : const EdgeInsets.fromLTRB(40, 20, 40, 140),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ...head,
            if (discover) const CategoryBones(),
            SkeletonSections(layout),
          ],
        ),
      ),
    );
  }
}

/// The skeleton's section part (no title or scrolling), used separately by the Discover page below its top categories.
class SkeletonSections extends StatefulWidget {
  const SkeletonSections(this.layout, {super.key});
  final List<String> layout;

  @override
  State<SkeletonSections> createState() => _SkeletonSectionsState();
}

class _SkeletonSectionsState extends State<SkeletonSections>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final discover = DiscoverLayout.of(context);
    final top = discover == null ? 32.0 : DiscoverLayout.sectionTop;
    final gap = discover == null ? 48.0 : DiscoverLayout.sectionGap;
    final secs = [for (final x in widget.layout) ?_section(x, discover)];
    return Shine(
      animation: _c,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, w) in secs.indexed)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? top : gap),
              child: w,
            ),
        ],
      ),
    );
  }
}

/// A faint band of light sweeping left to right across the skeleton.
class Shine extends StatelessWidget {
  const Shine({super.key, required this.animation, required this.child});
  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final shine = P.dark ? wa(0.035) : const Color(0x80FFFFFF);
    return AnimatedBuilder(
      animation: animation,
      builder: (_, child) => ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (r) => LinearGradient(
          colors: [
            shine.withValues(alpha: 0),
            shine,
            shine.withValues(alpha: 0),
          ],
          stops: const [0.4, 0.5, 0.6],
          transform: _Slide(
            Curves.easeInOut.transform(animation.value) * 1.4 - 0.7,
          ),
        ).createShader(r),
        child: child,
      ),
      child: child,
    );
  }
}

/// On first load, show outlines of the Discover category pills.
/// [chips] are the rows of sub-category pills below.
class CategoryBones extends StatelessWidget {
  const CategoryBones({super.key, this.cards = true, this.chips = 0});
  final bool cards;
  final int chips;

  static const _cardW = <double>[
    72.0,
    116,
    92,
    76,
    76,
    76,
    84,
    76,
    76,
    76,
    76,
    76,
  ];
  static const _chipW = <double>[56.0, 56, 56, 56, 56, 56, 56, 56, 68, 84];

  @override
  Widget build(BuildContext context) {
    final discover = DiscoverLayout.of(context) != null;
    final height = discover ? DiscoverLayout.tabHeight : 48.0;
    final gap = discover ? DiscoverLayout.tabGap : 12.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (cards) ...[
          SizedBox(height: discover ? DiscoverLayout.tabTop : 32),
          SizedBox(
            height: height,
            child: Row(
              children: [
                Expanded(
                  child: ClipRect(
                    child: OverflowBox(
                      alignment: Alignment.centerLeft,
                      maxWidth: double.infinity,
                      child: Row(
                        children: [
                          for (final (i, w) in _cardW.indexed) ...[
                            if (i > 0) SizedBox(width: gap),
                            Container(
                              width: w,
                              height: height,
                              decoration: DiscoverLayout.tabDecoration(_card),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(width: gap),
                _dot(40),
              ],
            ),
          ),
        ],
        for (var r = 0; r < chips; r++) ...[
          SizedBox(height: r == 0 ? 16 : 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [for (final w in _chipW) _box(w: w, h: 36, r: 18)],
          ),
        ],
      ],
    );
  }
}

class _Slide extends GradientTransform {
  const _Slide(this.dx);
  final double dx;

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(bounds.width * dx, 0, 0);
}

Widget? _section(String spec, DiscoverLayout? discover) {
  final i = spec.indexOf(':');
  final style = i < 0 ? spec : spec.substring(0, i);
  final n = i < 0 ? 0 : int.tryParse(spec.substring(i + 1)) ?? 0;
  if (n <= 0) return null;
  if (discover != null &&
      (style == 'shelf' || style == 'grid' || style == 'grid+')) {
    return _discoverCards(
      discover,
      n,
      shelf: style == 'shelf',
      head: style != 'grid',
    );
  }
  return switch (style) {
    'modes' => _Modes(n),
    'shelf' => _Shelf(n),
    'songs' => _Songs(n),
    'charts' => _Charts(n),
    'grid' => _Grid(n),
    'grid+' => _Grid(n, head: true),
    _ => null,
  };
}

// Cards and covers white 5%, title bars white 7% (black in light mode).
Color get _card => P.dark ? wa(0.05) : ba(0.04);
Color get _bone => P.dark ? wa(0.07) : ba(0.06);

Widget _box({double? w, double? h, double r = 0, Color? c}) => Container(
  width: w,
  height: h,
  decoration: squircle(r, color: c ?? _card),
);

Widget _dot(double d) => _box(w: d, h: d, r: d / 2);

/// Section header: a title bar, with room for buttons on the right.
Widget _head(double title, [List<Widget> trailing = const []]) => SizedBox(
  height: 32,
  child: Row(
    children: [
      Expanded(
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: _box(w: title, h: 20, r: 6, c: _bone),
        ),
      ),
      ...trailing,
    ],
  ),
);

List<Widget> get _pager => [_dot(32), const SizedBox(width: 8), _dot(32)];

/// Draw only visible shelf columns or the first two rows of a lazy grid.
Widget _discoverCards(
  DiscoverLayout layout,
  int count, {
  required bool shelf,
  required bool head,
}) {
  final cols = layout.columns;
  final rows = shelf
      ? layout.shelfRows(count)
      : (count / cols).ceil().clamp(1, 2);
  final scrolls = shelf && count > cols * rows;
  final w = layout.cardWidth;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (head) ...[
        _head(96, scrolls ? _pager : const []),
        const SizedBox(height: 10),
      ],
      for (var row = 0; row < rows; row++) ...[
        if (row > 0) const SizedBox(height: DiscoverLayout.rowGap),
        Row(
          spacing: DiscoverLayout.gap,
          children: [
            for (var col = 0; col < cols && row * cols + col < count; col++)
              SizedBox(
                width: w,
                height: layout.cardHeight,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: _box(w: w, h: w, r: 14),
                ),
              ),
          ],
        ),
      ],
    ],
  );
}

class _Modes extends StatelessWidget {
  const _Modes(this.n);
  final int n;

  @override
  Widget build(BuildContext context) {
    if (DiscoverLayout.of(context) != null) {
      return Column(
        spacing: 12,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (var i = 0; i < n; i++) _box(h: 80, r: 16)],
      );
    }
    final heroes = n.clamp(1, 2);
    final rows = n - heroes;
    return Column(
      children: [
        SizedBox(
          height: 200,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < 2; i++) ...[
                if (i > 0) const SizedBox(width: 24),
                Expanded(child: i < heroes ? _box(r: 20) : const SizedBox()),
              ],
            ],
          ),
        ),
        for (var r = 0; r < rows; r += 3) ...[
          const SizedBox(height: 24),
          SizedBox(
            height: 80,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = r; i < r + 3; i++) ...[
                  if (i > r) const SizedBox(width: 16),
                  Expanded(child: i < rows ? _box(r: 16) : const SizedBox()),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Computes card width and rows like Shelf; text areas are left empty.
class _Shelf extends StatelessWidget {
  const _Shelf(this.count);
  final int count;
  static const gap = 24.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final n = ((c.maxWidth + gap) / (180 + gap)).floor().clamp(3, 10);
      final w = ((c.maxWidth - gap * n) / (n + 0.5)).floorToDouble();
      final rows = count >= 2 * (n + 1) ? 2 : 1;
      final cols = (count / rows).ceil();
      final scrolls = cols * (w + gap) - gap > c.maxWidth;
      final shown = cols.clamp(0, n + 1);
      // Below the cover: 12 spacing, one or two title lines, 4 spacing, one description line
      final text = 12.0 + (rows == 2 ? 40 : 20) + 4 + 18;
      final fade = w / 2 + gap;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _head(96, scrolls ? _pager : const []),
          const SizedBox(height: 10),
          ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (r) => LinearGradient(
              colors: [
                const Color(0xFFFFFFFF),
                const Color(0xFFFFFFFF),
                scrolls ? const Color(0x00FFFFFF) : const Color(0xFFFFFFFF),
              ],
              stops: [0, 1 - fade / r.width, 1],
            ).createShader(r),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var col = 0; col < shown; col++) ...[
                    if (col > 0) const SizedBox(width: gap),
                    Column(
                      children: [
                        for (var r = 0; r < rows; r++)
                          if (col * rows + r < count) ...[
                            if (r > 0) const SizedBox(height: 28),
                            _box(w: w, h: w, r: 14),
                            SizedBox(height: text),
                          ],
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _Songs extends StatelessWidget {
  const _Songs(this.count);
  final int count;

  @override
  Widget build(BuildContext context) {
    final discover = DiscoverLayout.of(context) != null;
    final per = discover ? 5 : 12, cols = discover ? 1 : 3;
    final shown = count.clamp(0, per);
    final perCol = (shown / cols).ceil();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _head(discover ? 96 : 200, [
          _box(w: 98, h: 32, r: 16),
          if (count > per) ...[const SizedBox(width: 16), ..._pager],
        ]),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var c = 0; c < cols; c++) ...[
              if (c > 0) const SizedBox(width: 32),
              Expanded(
                child: Column(
                  children: [
                    for (
                      var i = c * perCol;
                      i < (c + 1) * perCol && i < shown;
                      i++
                    )
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: _box(h: 40, r: 10),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _Charts extends StatelessWidget {
  const _Charts(this.count);
  final int count;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _head(96),
      const SizedBox(height: 16),
      SizedBox(
        height: 268,
        child: DiscoverLayout.of(context) != null
            ? SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const NeverScrollableScrollPhysics(),
                child: Row(
                  spacing: 16,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < count && i < 4; i++)
                      _box(w: 280, r: 20),
                  ],
                ),
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < 4; i++) ...[
                    if (i > 0) const SizedBox(width: 16),
                    Expanded(child: i < count ? _box(r: 20) : const SizedBox()),
                  ],
                ],
              ),
      ),
    ],
  );
}

/// Fills each row like CardGrid; draws at most two rows, since anything below isn't visible anyway.
/// [head]: the section has a title.
class _Grid extends StatelessWidget {
  const _Grid(this.count, {this.head = false});
  final int count;
  final bool head;
  static const gap = 24.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final n = ((c.maxWidth + gap) / (180 + gap)).floor().clamp(3, 10);
      final w = ((c.maxWidth - gap * (n - 1)) / n).floorToDouble();
      final shown = count.clamp(0, n * 2);
      final grid = Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Wrap(
          spacing: gap,
          runSpacing: 32,
          children: [
            for (var i = 0; i < shown; i++)
              SizedBox(
                width: w,
                height: w + 12 + 20 + 4 + 18,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: _box(w: w, h: w, r: 14),
                ),
              ),
          ],
        ),
      );
      if (!head) return grid;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [_head(96), const SizedBox(height: 10), grid],
      );
    },
  );
}
