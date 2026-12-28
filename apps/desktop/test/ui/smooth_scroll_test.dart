import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/ui.dart';

Widget _view({
  ScrollController? controller,
  bool reduced = false,
  Axis axis = Axis.vertical,
  bool usePrimary = false,
}) {
  final list = SingleChildScrollView(
    scrollDirection: axis,
    controller: controller,
    child: const SizedBox(width: 2800, height: 2600),
  );
  return MediaQuery(
    data: MediaQueryData(disableAnimations: reduced),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: ScrollConfiguration(
        behavior: const NoBars(),
        child: usePrimary ? SmoothPageScroll(child: list) : list,
      ),
    ),
  );
}

Future<void> _wheel(WidgetTester t, double delta) async {
  await t.sendEventToBinding(
    PointerScrollEvent(
      position: t.getCenter(find.byType(Scrollable)),
      scrollDelta: Offset(0, delta),
    ),
  );
  await t.pump();
}

void main() {
  testWidgets(
    'wheel moves in steps, accumulates targets and runs out at the edge',
    (t) async {
      final c = SmoothScrollController();
      addTearDown(c.dispose);
      await t.pumpWidget(_view(controller: c));
      await _wheel(t, 120);
      expect(c.offset, lessThan(120));
      await t.pump(const Duration(milliseconds: 40));
      expect(c.offset, inExclusiveRange(0, 120));
      await _wheel(t, 120);
      await _wheel(t, 120);
      await t.pumpAndSettle();
      expect(c.offset, 360);
      expect(c.position.isScrollingNotifier.value, isFalse);
      await _wheel(t, 5000);
      await t.pump(const Duration(milliseconds: 40));
      expect(c.offset, inExclusiveRange(360, c.position.maxScrollExtent));
      await t.pumpAndSettle();
      expect(c.offset, c.position.maxScrollExtent);
      await _wheel(t, 120);
      expect(t.binding.hasScheduledFrame, isFalse);
    },
  );

  testWidgets(
    'wheel bursts keep moving between notches without resetting a ticker',
    (t) async {
      final c = SmoothScrollController();
      addTearDown(c.dispose);
      await t.pumpWidget(_view(controller: c));
      await _wheel(t, 60);
      await t.pump(const Duration(milliseconds: 8));
      for (var i = 0; i < 16; i++) {
        final old = c.offset;
        c.position.pointerScroll(60);
        await t.pump(const Duration(milliseconds: 8));
        expect(c.offset, greaterThan(old));
        expect(c.offset, lessThanOrEqualTo((i + 2) * 60));
      }
      await t.pumpAndSettle();
      expect(c.offset, 17 * 60);
      expect(c.position.isScrollingNotifier.value, isFalse);
    },
  );

  testWidgets(
    'reversing, cancelling or jumping interrupts outstanding wheel travel',
    (t) async {
      final c = SmoothScrollController();
      addTearDown(c.dispose);
      await t.pumpWidget(_view(controller: c));
      c.jumpTo(420);
      await _wheel(t, 300);
      await t.pump(const Duration(milliseconds: 40));
      final before = c.offset;
      await _wheel(t, -120);
      await t.pump(const Duration(milliseconds: 20));
      expect(c.offset, lessThan(before));
      await t.pumpAndSettle();
      expect(c.offset, closeTo(before - 120, .01));
      await _wheel(t, 200);
      await t.pump(const Duration(milliseconds: 32));
      final stopped = c.offset;
      c.position.pointerScroll(0);
      await t.pumpAndSettle();
      expect(c.offset, stopped);
      await _wheel(t, 240);
      c.jumpTo(50);
      await _wheel(t, 120);
      await t.pumpAndSettle();
      expect(c.offset, 170);
    },
  );

  testWidgets(
    'direct input, horizontal lists and reduced motion stay immediate',
    (t) async {
      final c = SmoothScrollController();
      addTearDown(c.dispose);
      await t.pumpWidget(_view(controller: c));
      await _wheel(t, 6);
      expect(c.offset, 6);
      final touch = await t.startGesture(t.getCenter(find.byType(Scrollable)));
      await touch.moveBy(const Offset(0, -32));
      await t.pump();
      final dragStart = c.offset;
      await touch.moveBy(const Offset(0, -50));
      await t.pump();
      expect(c.offset, dragStart + 50);
      await touch.up();
      await t.pumpAndSettle();
      await t.pumpWidget(_view(controller: c, reduced: true));
      c.jumpTo(0);
      await _wheel(t, 120);
      expect(c.offset, 120);
      expect(c.position.isScrollingNotifier.value, isFalse);
      await t.pumpWidget(_view(controller: c, axis: Axis.horizontal));
      c.jumpTo(0);
      c.position.pointerScroll(80);
      expect(c.offset, 80);
      expect(c.position.isScrollingNotifier.value, isFalse);
    },
  );

  testWidgets(
    'scroll restoration saves the settled target and discards old motion on retune',
    (t) async {
      final memory = ScrollRestorationStore();
      final c = RestoredScrollController(store: memory, restorationKey: 'one');
      addTearDown(c.dispose);
      await t.pumpWidget(_view(controller: c));
      await _wheel(t, 160);
      await t.pumpAndSettle();
      expect(memory.offset('one'), 160);
      await _wheel(t, 120);
      memory.writeOffset('two', 33);
      c.retune('two');
      await t.pump();
      await t.pumpAndSettle();
      expect(c.offset, 33);
      expect(memory.offset('two'), 33);
      expect(memory.offset('one'), 160);
      await _wheel(t, 120);
      memory.writeOffset('three', 33);
      c.retune('three');
      await t.pump();
      await t.pumpAndSettle();
      expect(c.offset, 33);
      expect(memory.offset('three'), 33);
    },
  );

  testWidgets(
    'desktop page scope smooths views without an explicit controller',
    (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await t.pumpWidget(_view(usePrimary: true));
        final position = t
            .state<ScrollableState>(find.byType(Scrollable))
            .position;
        await _wheel(t, 100);
        await t.pump(const Duration(milliseconds: 32));
        expect(position.pixels, inExclusiveRange(0, 100));
        await t.pumpAndSettle();
        expect(position.pixels, 100);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'phone list inertia decelerates without changing paging or clamped edges',
    (t) async {
      final c = SmoothScrollController();
      addTearDown(c.dispose);
      await t.pumpWidget(_view(controller: c));
      final p = c.position;
      const defaults = ClampingScrollPhysics();
      final regular = defaults.createBallisticSimulation(p, 1300)!;
      final motion = p.physics.createBallisticSimulation(p, 1300)!;
      expect(motion.dx(0), 1300);
      expect(motion.x(1), equals(regular.x(1)));
      expect(p.physics.createBallisticSimulation(p, -900), isNull);
      await t.pumpWidget(_view(controller: c, reduced: true));
      expect(
        c.position.physics.createBallisticSimulation(c.position, 1300)!.x(1),
        regular.x(1),
      );
      await t.pumpWidget(_view(controller: c, axis: Axis.horizontal));
      expect(
        c.position.physics.createBallisticSimulation(c.position, 1300)!.x(1),
        regular.x(1),
      );
    },
  );

  test(
    'WheelGlide preserves velocity across fast retargets without overshoot',
    () {
      final glide = WheelGlide(0, 120, delta: 120);
      final p1 = glide.x(0.04);
      final vBefore = glide.dx(0.04);
      expect(vBefore, greaterThan(0));
      glide.retarget(p1, p1 + 90, delta: 90);
      final vAfter = glide.dx(0.04);
      expect(vAfter, closeTo(vBefore, 1e-3));
      var prev = p1;
      for (var ms = 48; ms <= 900; ms += 8) {
        final pos = glide.x(ms / 1000.0);
        expect(pos, greaterThanOrEqualTo(prev - 1e-6));
        expect(pos, lessThanOrEqualTo(p1 + 90 + 1e-6));
        prev = pos;
      }
      expect(prev, closeTo(p1 + 90, 1e-6));
    },
  );

  test('WheelGlide scales speed with wheel cadence, caps at maxSpeed, and coasts with damping', () {
    // Slow wheel cadence: 2 notches 220ms apart
    final slow = WheelGlide(0, 120, delta: 120);
    final s1 = slow.x(0.22);
    slow.retarget(s1, 240, delta: 120);
    final slowPeak = slow.dx(0.27);

    // Fast wheel burst: 12 notches 16ms apart
    final fast = WheelGlide(0, 120, delta: 120);
    var t = 0.0;
    var fastPeak = 0.0;
    for (var i = 1; i <= 12; i++) {
      t += 0.016;
      final pos = fast.x(t);
      fast.retarget(pos, (i + 1) * 120.0, delta: 120);
      fastPeak = fastPeak > fast.dx(t) ? fastPeak : fast.dx(t);
    }
    // Sample during cruise & damping coast after the wheel stops.
    final speedAtStop = fast.dx(t);
    for (var ms = 1; ms <= 120; ms++) {
      final sampleT = t + ms * 0.01;
      final v = fast.dx(sampleT);
      expect(v, lessThanOrEqualTo(WheelGlide.maxSpeed + 1e-3));
      if (v > fastPeak) fastPeak = v;
    }
    expect(fastPeak, greaterThan(slowPeak * 2.0));
    expect(fastPeak, lessThanOrEqualTo(WheelGlide.maxSpeed + 1e-3));
    // Still coasting smoothly 150ms after the wheel stops (damped inertia).
    expect(fast.dx(t + 0.15), greaterThan(100));
    expect(fast.dx(t + 0.15), lessThan(speedAtStop * 1.6));
    expect(fast.isDone(t + 1.5), isTrue);
    expect(fast.x(t + 1.5), closeTo(13 * 120.0, 1e-6));
  });
}
