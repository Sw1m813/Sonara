import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/extensions/ext_settings_widgets.dart';

void main() {
  testWidgets(
    'destructive actions keep readable contrast in every mouse state',
    (tester) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: ExtActionChip(label: 'Reset', danger: true, onTap: () {}),
          ),
        ),
      );
      final backgrounds = <Color>{};
      Future<void> checkContrast() async {
        await tester.pumpAndSettle();
        final box = tester.widget<Container>(find.byType(Container));
        final fill = (box.decoration! as ShapeDecoration).color!;
        final label = tester.widget<RichText>(find.byType(RichText));
        final ink = label.text.style!.color!;
        expect(fill.a, 1);
        expect(ink.a, 1);
        expect(
          (ink.computeLuminance() + .05) / (fill.computeLuminance() + .05),
          greaterThanOrEqualTo(4.5),
        );
        backgrounds.add(fill);
      }

      await checkContrast();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      final center = tester.getCenter(find.byType(ExtActionChip));
      await mouse.moveTo(center);
      await checkContrast();
      await mouse.down(center);
      await tester.pump(const Duration(milliseconds: 150));
      await checkContrast();
      await mouse.up();
      expect(backgrounds, hasLength(3));
    },
  );
}
