import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../l10n/l10n.dart';
import '../state.dart';
import '../theme.dart';
import '../ui.dart';
import 'common.dart' show InputBox;

const _spectrum = [
  Color(0xffff0000),
  Color(0xffffff00),
  Color(0xff00ff00),
  Color(0xff00ffff),
  Color(0xff0000ff),
  Color(0xffff00ff),
  Color(0xffff0000),
];

/// The saved accent is independent of the current cover's temporary palette.
class AccentSwatches extends StatelessWidget {
  const AccentSwatches({
    super.key,
    required this.app,
    this.followTheme = false,
  });
  final AppState app;
  final bool followTheme;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final names = swatchNamesOf(l);
    final colors = app.isDark ? swatchesDark : swatchesLight;
    final custom = app.themeEngine.prefs.userAccentColorValue;

    Widget swatch(
      String id,
      String name,
      bool selected,
      VoidCallback onTap,
      Widget child,
    ) => Tap(
      key: ValueKey('accent-$id'),
      tip: name,
      selected: selected,
      onTap: onTap,
      builder: (_, hover, _) => AnimatedContainer(
        duration: fast,
        alignment: Alignment.center,
        width: 32,
        height: 32,
        decoration: buttonDecoration(
          context,
          10,
          side: BorderSide(
            width: 2,
            color: selected ? P.ink : const Color(0x00000000),
          ),
        ),
        child: AnimatedScale(
          duration: const Duration(milliseconds: 260),
          curve: bouncy,
          scale: hover && !selected ? 1.12 : 1,
          child: child,
        ),
      ),
    );

    void edit() {
      showDialogCard(
        context,
        title: l.settingsCustomAccent,
        width: 416,
        body: (close) => _SpectrumEditor(
          initial: custom != null
              ? Color(custom)
              : followTheme
              ? accent
              : colors[app.swatch],
          dark: app.isDark,
          close: close,
          apply: (argb) {
            close();
            app.themeEngine.setCustomAccent(argb);
          },
        ),
      );
    }

    return TipScope(
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final (i, color) in colors.indexed)
            swatch(
              'swatch-$i',
              names[i],
              !followTheme && custom == null && app.swatch == i,
              () => app.setSwatch(i),
              Container(
                width: 24,
                height: 24,
                decoration: buttonDecoration(context, 8, color: color),
              ),
            ),
          swatch(
            'custom',
            l.settingsCustomAccent,
            custom != null,
            edit,
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: SweepGradient(colors: _spectrum),
              ),
              child: Container(
                width: 17,
                height: 17,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: custom == null ? P.surface : Color(custom),
                  border: Border.all(color: white.withValues(alpha: .55)),
                ),
                child: custom != null
                    ? null
                    : Stack(
                        alignment: Alignment.center,
                        children: [
                          Container(width: 9, height: 1.5, color: P.ink),
                          Container(width: 1.5, height: 9, color: P.ink),
                        ],
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _hex(Color color) {
  final rgb = (color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0');
  return '#${rgb.toUpperCase()}';
}

class _SpectrumEditor extends StatefulWidget {
  const _SpectrumEditor({
    required this.initial,
    required this.dark,
    required this.close,
    required this.apply,
  });
  final Color initial;
  final bool dark;
  final VoidCallback close;
  final ValueChanged<int> apply;

  @override
  State<_SpectrumEditor> createState() => _SpectrumEditorState();
}

class _SpectrumEditorState extends State<_SpectrumEditor> {
  late HSVColor _hsv = HSVColor.fromColor(widget.initial);
  late final _text = TextEditingController(text: _hex(widget.initial));
  final _focus = FocusNode();
  bool _valid = true;

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  // Dragging updates only the draft, never the entire theme or preferences.
  void _select(HSVColor next) {
    setState(() {
      _hsv = next;
      _valid = true;
      _text.text = _hex(next.toColor());
    });
  }

  void _edit(String input) {
    final match = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(input.trim());
    setState(() {
      _valid = match != null;
      if (match == null) return;
      final color = Color(0xff000000 | int.parse(match[1]!, radix: 16));
      final next = HSVColor.fromColor(color);
      _hsv = next.saturation == 0 ? next.withHue(_hsv.hue) : next;
    });
  }

  void _apply() {
    if (_valid) widget.apply(_hsv.toColor().toARGB32());
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final color = _hsv.toColor();
    final pure = HSVColor.fromAHSV(1, _hsv.hue, 1, 1).toColor();
    Widget preset(AccentPreset item) {
      final argb = item.argbFor(widget.dark);
      final selected = color.toARGB32() == argb;
      return Tap(
        tip: item.label(l.localeName),
        selected: selected,
        onTap: () => _select(HSVColor.fromColor(Color(argb))),
        builder: (_, hover, _) => Container(
          width: 28,
          height: 28,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              width: 1.5,
              color: selected
                  ? P.ink
                  : hover
                  ? P.muted
                  : const Color(0x00000000),
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Color(argb),
            ),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _SpectrumTrack(
            label: l.settingsAccentPlane,
            value: Offset(_hsv.saturation, 1 - _hsv.value),
            color: color,
            onChanged: (v) =>
                _select(_hsv.withSaturation(v.dx).withValue(1 - v.dy)),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [white, pure]),
              ),
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x00000000), black],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _SpectrumTrack(
            hue: true,
            label: l.settingsAccentHue,
            value: Offset(_hsv.hue / 360, .5),
            color: pure,
            onChanged: (v) => _select(_hsv.withHue(v.dx * 360)),
            child: const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: _spectrum),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Container(
                width: 42,
                height: 36,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: color,
                  border: Border.all(color: P.line),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: P.raised,
                    border: Border.all(color: _valid ? P.line : P.danger),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    child: Semantics(
                      label: l.settingsAccentHex,
                      child: InputBox(
                        key: const ValueKey('accent-hex'),
                        controller: _text,
                        focusNode: _focus,
                        placeholder: '#RRGGBB',
                        onChanged: _edit,
                        onSubmitted: (_) => _apply(),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          TipScope(
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              children: ExtConfig.accentPresets.map(preset).toList(),
            ),
          ),
          const SizedBox(height: 20),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 10,
            runSpacing: 8,
            children: [
              Btn(
                key: const ValueKey('accent-cancel'),
                label: l.actionCancel,
                onTap: widget.close,
              ),
              Btn(
                key: const ValueKey('accent-apply'),
                label: l.actionApply,
                kind: BtnKind.primary,
                enabled: _valid,
                onTap: _valid ? _apply : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SpectrumTrack extends StatelessWidget {
  const _SpectrumTrack({
    required this.label,
    required this.value,
    required this.color,
    required this.onChanged,
    required this.child,
    this.hue = false,
  });

  final bool hue;
  final String label;
  final Offset value;
  final Color color;
  final ValueChanged<Offset> onChanged;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final step = hue ? 1 / 360 : .01;
    Offset constrain(Offset p) =>
        Offset(p.dx.clamp(0.0, 1.0), hue ? .5 : p.dy.clamp(0.0, 1.0));
    String describe(Offset p) => hue
        ? '${(p.dx * 360).round()}°'
        : '${(p.dx * 100).round()}%, ${((1 - p.dy) * 100).round()}%';
    final higher = constrain(value + Offset(step, 0));
    final lower = constrain(value - Offset(step, 0));
    return Semantics(
      label: label,
      value: describe(value),
      increasedValue: describe(higher),
      decreasedValue: describe(lower),
      onIncrease: () => onChanged(higher),
      onDecrease: () => onChanged(lower),
      child: Focus(
        onKeyEvent: (_, event) {
          if (event is KeyUpEvent) return KeyEventResult.ignored;
          final d = switch (event.logicalKey) {
            LogicalKeyboardKey.arrowLeft => Offset(-step, 0),
            LogicalKeyboardKey.arrowRight => Offset(step, 0),
            LogicalKeyboardKey.arrowUp =>
              hue ? Offset(step, 0) : Offset(0, -step),
            LogicalKeyboardKey.arrowDown =>
              hue ? Offset(-step, 0) : Offset(0, step),
            _ => null,
          };
          if (d == null) return KeyEventResult.ignored;
          onChanged(constrain(value + d));
          return KeyEventResult.handled;
        },
        child: LayoutBuilder(
          builder: (context, box) {
            final width = box.maxWidth;
            final height = hue ? 26.0 : 172.0;
            void pick(Offset local) => onChanged(
              constrain(Offset(local.dx / width, local.dy / height)),
            );
            return MouseRegion(
              cursor: SystemMouseCursors.precise,
              child: GestureDetector(
                key: ValueKey(hue ? 'accent-hue' : 'accent-plane'),
                behavior: HitTestBehavior.opaque,
                onPanDown: (d) {
                  Focus.of(context).requestFocus();
                  pick(d.localPosition);
                },
                onPanUpdate: (d) => pick(d.localPosition),
                child: SizedBox(
                  height: height,
                  child: Stack(
                    fit: StackFit.expand,
                    clipBehavior: Clip.none,
                    children: [
                      Padding(
                        padding: EdgeInsets.symmetric(vertical: hue ? 6 : 0),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: child,
                        ),
                      ),
                      Positioned(
                        left: (width * value.dx).clamp(7.0, width - 7) - 9,
                        top: (height * value.dy).clamp(7.0, height - 7) - 9,
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: color,
                            border: Border.all(color: white, width: 2.5),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x66000000),
                                blurRadius: 4,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
