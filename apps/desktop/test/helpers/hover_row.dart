import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The whole rounded hover target should be visible and respond at both ends.
Rect expectHoverRow(WidgetTester tester, Finder title) {
  final row = find
      .ancestor(of: title, matching: find.byType(AnimatedContainer))
      .first;
  final bounds = tester.getRect(row);
  final scrollable = Scrollable.of(tester.element(row));
  final viewport = tester.getRect(find.byWidget(scrollable.widget));
  expect(
    bounds.left,
    greaterThanOrEqualTo(viewport.left - .01),
    reason: 'Left edge clipped for $title',
  );
  expect(
    bounds.right,
    lessThanOrEqualTo(viewport.right + .01),
    reason: 'Right edge clipped for $title',
  );
  for (final x in [-.995, .995]) {
    expect(
      row.hitTestable(at: Alignment(x, 0)),
      findsOneWidget,
      reason: 'Unreachable hover edge at $x for $title',
    );
  }
  return bounds;
}
