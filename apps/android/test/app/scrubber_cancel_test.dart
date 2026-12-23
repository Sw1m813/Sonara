import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/ui.dart';

void main() {
  testWidgets('a cancelled drag commits nothing and reports the cancel', (
    tester,
  ) async {
    final committed = <double>[];
    var cancelled = 0;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 200,
            height: 20,
            child: Scrubber(
              onChanged: (_) {},
              onCommit: committed.add,
              onCancel: () => cancelled++,
              builder: (_, _, _) => const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
    final g = await tester.startGesture(const Offset(100, 10));
    await g.moveTo(const Offset(150, 10));
    await g.cancel();
    expect(committed, isEmpty);
    expect(cancelled, 1);

    // A normal release afterwards still commits.
    await tester.tapAt(const Offset(50, 10));
    expect(committed, [closeTo(0.25, 1e-9)]);
    expect(cancelled, 1);
  });
}
