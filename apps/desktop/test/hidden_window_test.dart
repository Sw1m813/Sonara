import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/ui/hidden_window.dart';

void main() {
  testWidgets('a hidden display change gets a sized frame before eviction', (
    tester,
  ) async {
    final hidden = ValueNotifier(true);
    addTearDown(hidden.dispose);
    await tester.pumpWidget(
      HiddenWindow(hidden: hidden, child: const Placeholder()),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(Placeholder), findsNothing);
    tester.view.physicalSize = const Size(1024, 640);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pump();
    expect(find.byType(Placeholder), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(Placeholder), findsNothing);
    hidden.value = false;
    await tester.pump();
    expect(find.byType(Placeholder), findsOneWidget);
  });

  testWidgets('hiding briefly keeps the existing frame and cancels eviction', (
    tester,
  ) async {
    final hidden = ValueNotifier(false);
    addTearDown(hidden.dispose);
    await tester.pumpWidget(
      HiddenWindow(hidden: hidden, child: const Placeholder()),
    );
    hidden.value = true;
    await tester.pump(const Duration(milliseconds: 100));
    hidden.value = false;
    await tester.pump(const Duration(seconds: 4));
    expect(find.byType(Placeholder), findsOneWidget);
    hidden.value = true;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'long hide keeps state, mutes tickers and resumes with new data',
    (tester) async {
      final hidden = ValueNotifier(false);
      final track = ValueNotifier(1);
      addTearDown(hidden.dispose);
      addTearDown(track.dispose);
      await tester.pumpWidget(
        HiddenWindow(
          hidden: hidden,
          child: ValueListenableBuilder(
            valueListenable: track,
            builder: (context, value, _) => Text(
              '$value ${TickerMode.valuesOf(context).enabled}',
              textDirection: TextDirection.ltr,
            ),
          ),
        ),
      );
      final initial = tester.element(find.text('1 true'));
      for (final next in [2, 3]) {
        hidden.value = true;
        await tester.pump(const Duration(seconds: 3));
        expect(find.byType(Text), findsNothing);
        track.value = next;
        await tester.pump();
        expect(find.text('$next false', skipOffstage: false), findsOneWidget);
        hidden.value = false;
        await tester.pump();
        expect(tester.element(find.text('$next true')), same(initial));
      }
    },
  );
}
