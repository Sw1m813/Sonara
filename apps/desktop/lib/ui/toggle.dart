// Common widgets: switch, segments.

import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'liquid_glass.dart';
import 'tap.dart';

// ───────────── Switch / segments ─────────────

/// A 44×26 switch whose knob moves with a spring and stretches when pressed.
class Toggle extends StatelessWidget {
  const Toggle({
    super.key,
    required this.value,
    required this.onChanged,
    this.compact = false,
  });
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final cb = onChanged;
    final glass = GlassSurface.enabled(context) && cb != null;
    final inset = compact ? 2.0 : 3.0;
    final height = 20 + 2 * inset;
    return Tap(
      onTap: cb == null ? null : () => cb(!value),
      toggled: value,
      builder: (_, h, p) => Opacity(
        opacity: cb == null ? 0.45 : 1,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: value ? 1 : 0),
          duration: const Duration(milliseconds: 320),
          curve: const SpringCurve(bounce: 0.2),
          builder: (_, k, _) {
            final kc = k.clamp(0.0, 1.0);
            final w = p && cb != null ? 24.0 : 20.0;
            final tint = Color.lerp(P.raised, accent, kc)!;
            final track = Container(
              width: 44,
              height: height,
              decoration: glass
                  ? null
                  : buttonDecoration(context, 8, color: tint),
              child: Stack(
                children: [
                  Positioned(
                    top: inset,
                    left: inset + (44 - 2 * inset - w) * k,
                    child: AnimatedContainer(
                      duration: fast,
                      width: w,
                      height: 20,
                      decoration: buttonDecoration(
                        context,
                        6,
                        color: glass
                            ? Color.lerp(
                                white,
                                accent.computeLuminance() > .32
                                    ? darkInk
                                    : white,
                                kc,
                              )
                            : Color.lerp(
                                P.dark ? P.muted : white,
                                P.dark ? P.ground : white,
                                kc,
                              ),
                        shadows: P.dark && !glass
                            ? null
                            : [
                                BoxShadow(
                                  color: ba(0.2),
                                  blurRadius: 4,
                                  offset: const Offset(0, 1),
                                ),
                              ],
                      ),
                    ),
                  ),
                ],
              ),
            );
            if (!glass) return track;
            return GlassSwitchTrack(
              tint: tint,
              amount: kc,
              radius: capsuleControlsOf(context) ? null : 8,
              height: height,
              child: track,
            );
          },
        ),
      ),
    );
  }
}

/// Segmented control with a white knob.
class Segmented extends StatelessWidget {
  const Segmented({
    super.key,
    required this.labels,
    required this.selected,
    required this.onChanged,
    required this.width,
    this.height = 36,
  });
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;
  final double width, height;

  @override
  Widget build(BuildContext context) {
    final cw = (width - 8) / labels.length;
    final radius = height * .32;
    final glass = GlassSurface.enabled(context);
    final track = Container(
      width: width,
      height: height,
      decoration: glass
          ? null
          : buttonDecoration(context, radius, color: P.raised),
      child: Stack(
        children: [
          AnimatedPositioned(
            duration: const Duration(milliseconds: 360),
            curve: const SpringCurve(bounce: 0.12),
            left: 4 + selected * cw,
            top: 4,
            width: cw,
            height: height - 8,
            child: Container(
              decoration: buttonDecoration(
                context,
                (height - 8) * .32,
                color: glass ? white.withValues(alpha: .78) : P.thumb,
                shadows: [
                  BoxShadow(
                    color: ba(0.25),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(4),
            child: Row(
              children: [
                for (var i = 0; i < labels.length; i++)
                  SizedBox(
                    width: cw,
                    child: Tap(
                      onTap: () => onChanged(i),
                      selected: i == selected,
                      builder: (_, h, _) => Center(
                        child: AnimatedDefaultTextStyle(
                          duration: fast,
                          style: ts(
                            13,
                            w: w700,
                            f: F.semi,
                            c: i == selected ? darkInk : (h ? P.ink : P.muted),
                          ),
                          child: CjkText(labels[i]),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (!glass) return track;
    return GlassSwitchTrack(
      tint: P.raised,
      amount: 0,
      radius: capsuleControlsOf(context) ? null : radius,
      height: height,
      child: track,
    );
  }
}
