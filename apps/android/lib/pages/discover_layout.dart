import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../theme.dart';

/// Shared geometry for the Discover viewport, its lazy rows and placeholders.
/// Home and the rest of the app have no such ancestor.
class DiscoverLayout extends InheritedWidget {
  const DiscoverLayout({
    super.key,
    required this.width,
    required this.titleHeight,
    required this.subtitleHeight,
    required super.child,
  });

  static const padding = EdgeInsets.fromLTRB(16, 4, 16, 24);
  static const gap = 12.0, rowGap = 16.0;
  static const tabGap = 8.0, tabHeight = 40.0, tabTop = 18.0;
  static const titleSize = 13.0, subtitleSize = 11.5, lineHeight = 1.32;
  static const sectionTop = 20.0, sectionGap = 28.0;
  final double width, titleHeight, subtitleHeight;

  static DiscoverLayout? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DiscoverLayout>();

  static ShapeDecoration tabDecoration(Color color) {
    // Keep theme borders and tints while preserving semicircular ends.
    final base = squircle(tabHeight / 2, color: color);
    final shape = base.shape;
    return ShapeDecoration(
      color: base.color,
      shape: StadiumBorder(
        side: shape is OutlinedBorder ? shape.side : BorderSide.none,
      ),
    );
  }

  static Widget wrap(Widget child) => LayoutBuilder(
    builder: (context, box) {
      final scaler = MediaQuery.textScalerOf(context);
      double height(double size) =>
          (scaler.scale(ts(size).fontSize!) * lineHeight).ceilToDouble() + 1;
      return DiscoverLayout(
        width: math.max(0, box.maxWidth - padding.horizontal),
        titleHeight: height(titleSize),
        subtitleHeight: height(subtitleSize),
        child: child,
      );
    },
  );

  // Three whole covers on a typical phone. Let narrower screens and larger
  // fonts use fewer columns instead of shrinking captions to fit.
  int get columns {
    final minWidth = math.max(96.0, titleHeight * 5);
    return ((width + gap) / (minWidth + gap)).floor().clamp(1, 8);
  }

  double get cardWidth => (width + gap) / columns - gap;
  double get cardHeight => cardWidth + 7 + titleHeight + 2 + subtitleHeight;
  int shelfRows(int count) => count >= columns * 2 ? 2 : 1;

  @override
  bool updateShouldNotify(DiscoverLayout old) =>
      width != old.width ||
      titleHeight != old.titleHeight ||
      subtitleHeight != old.subtitleHeight;
}
