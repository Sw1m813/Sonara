// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../theme.dart';
import '../ui/tap.dart';
import '../ui/toggle.dart';
import 'theme_controller.dart';

/// Crisp vector Theme/Palette icon drawn without external PNG asset dependencies.
class ThemeGlyph extends StatelessWidget {
  const ThemeGlyph({super.key, this.size = 18, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _ThemeGlyphPainter(color ?? P.ink),
    );
  }
}

class _ThemeGlyphPainter extends CustomPainter {
  const _ThemeGlyphPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0 * s;
    canvas.drawCircle(Offset(12 * s, 12 * s), 8.5 * s, stroke);
    final fill = Paint()..color = color;
    canvas.drawCircle(Offset(9 * s, 9.5 * s), 1.4 * s, fill);
    canvas.drawCircle(Offset(14.5 * s, 9 * s), 1.4 * s, fill);
    canvas.drawCircle(Offset(15.5 * s, 14 * s), 1.4 * s, fill);
  }

  @override
  bool shouldRepaint(_ThemeGlyphPainter old) => old.color != color;
}

/// Theme Engine P0-P2 settings panel rendered inside Settings.
class ThemeSettingsSection extends StatelessWidget {
  const ThemeSettingsSection({super.key, required this.controller});
  final ThemeController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([controller, controller.app]),
      builder: (context, _) {
        final prefs = controller.prefs;
        final activeId = prefs.activeThemeId;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            tx('外观与主题引擎（.ypmtheme）', 22, w: w700, c: P.ink),
            const SizedBox(height: 6),
            tx(
              '支持声明式配色 Token、UI/歌词多字重字体分离、播放页深度微调、封面动态取色及安全模式回退。',
              13,
              w: w500,
              c: P.muted,
              lines: 3,
            ),
            if (controller.safeModeTriggered) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: squircle(
                  12,
                  color: const Color(0x28F6C453),
                  side: const BorderSide(color: Color(0x66F6C453)),
                ),
                child: tx(
                  '安全模式已激活：已回退至默认主题，确认安全后可重新选择主题。',
                  12,
                  w: w600,
                  c: P.ink,
                  lines: 2,
                ),
              ),
            ],
            if (controller.activeWarnings.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: squircle(
                  12,
                  color: const Color(0x28FF9A5C),
                  side: const BorderSide(color: Color(0x66FF9A5C)),
                ),
                child: tx(
                  '对比度警告：${controller.activeWarnings.join("；")}',
                  12,
                  w: w500,
                  c: P.ink,
                  lines: 3,
                ),
              ),
            ],
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: squircle(14, color: P.surface, side: BorderSide(color: P.line)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  tx('内置主题预设（SIL OFL Archivo 字体）', 14, w: w700, c: P.ink),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _Btn(
                        label: '默认外观',
                        accented: activeId.isEmpty,
                        onTap: () => controller.resetToDefault(),
                      ),
                      _Btn(
                        label: 'Minimal Glass（暗色毛玻璃）',
                        accented: activeId == BuiltinThemes.minimalGlassId,
                        onTap: () => controller.applyThemeById(BuiltinThemes.minimalGlassId),
                      ),
                      _Btn(
                        label: 'Warm Paper（暖色浅主题）',
                        accented: activeId == BuiltinThemes.warmPaperId,
                        onTap: () => controller.applyThemeById(BuiltinThemes.warmPaperId),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _Btn(
                        label: '导入 .ypmtheme 主题包',
                        accented: true,
                        onTap: () => controller.importFromPicker(),
                      ),
                      _Btn(
                        label: '一键恢复默认主题',
                        onTap: () => controller.resetToDefault(),
                      ),
                    ],
                  ),
                  if (controller.statusMessage.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    tx(controller.statusMessage, 12, w: w500, c: accent, lines: 2),
                  ],
                  if (controller.installedIds.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    tx('已导入主题', 12, w: w600, c: P.muted),
                    const SizedBox(height: 6),
                    for (final id in controller.installedIds)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          children: [
                            Expanded(child: tx(id, 13, w: w500, c: P.ink)),
                            _Btn(
                              label: activeId == id ? '使用中' : '应用',
                              accented: activeId == id,
                              onTap: () => controller.applyThemeById(id),
                            ),
                            const SizedBox(width: 6),
                            _Btn(
                              label: '删除',
                              onTap: () => controller.removeInstalledTheme(id),
                            ),
                          ],
                        ),
                      ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: squircle(14, color: P.surface, side: BorderSide(color: P.line)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  tx('P1 / P2 实时微调与性能选项', 14, w: w700, c: P.ink),
                  const SizedBox(height: 12),
                  _SwitchRow(
                    title: '低配 / 省电简化模糊',
                    subtitle: '关闭非当前行歌词模糊与毛玻璃实时模糊以提升帧率',
                    value: prefs.reducedBlurMode,
                    onChanged: (v) => controller.updatePrefs(
                      prefs.copyWith(reducedBlurMode: v),
                    ),
                  ),
                  const SizedBox(height: 10),
                  _SwitchRow(
                    title: '封面动态取色（P2）',
                    subtitle: '随封面主色推导满足对比度的强调色',
                    value: activeTheme.dynamicPaletteEnabled,
                    onChanged: (v) => controller.updatePrefs(
                      prefs.copyWith(dynamicPaletteOverride: v),
                    ),
                  ),
                  const SizedBox(height: 10),
                  _SwitchRow(
                    title: '紧凑歌曲列表密度',
                    subtitle: '收紧歌单/专辑行高以展示更多曲目',
                    value: activeTheme.compactTrackList,
                    onChanged: (v) => controller.updatePrefs(
                      prefs.copyWith(compactTrackListOverride: v),
                    ),
                  ),
                  const SizedBox(height: 10),
                  _SwitchRow(
                    title: '显示侧边导航栏（桌面端）',
                    subtitle: '隐藏后左上角保留一键恢复按钮',
                    value: activeTheme.showSidebar,
                    onChanged: (v) => controller.updatePrefs(
                      prefs.copyWith(showSidebarOverride: v),
                    ),
                  ),
                  const SizedBox(height: 14),
                  tx('歌词对齐方式', 12, w: w600, c: P.muted),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final opt in [
                        (ThemeLyricsAlign.left, TextAlign.left, '左对齐'),
                        (ThemeLyricsAlign.center, TextAlign.center, '居中'),
                        (ThemeLyricsAlign.right, TextAlign.right, '右对齐'),
                      ])
                        _Btn(
                          label: opt.$3,
                          accented: activeTheme.lyricsAlign == opt.$2,
                          onTap: () => controller.updatePrefs(
                            prefs.copyWith(lyricsAlignOverride: opt.$1),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _StepRow(
                    label: '歌词字号',
                    valueText: '${activeTheme.lyricsFontSize.round()} px',
                    onMinus: () => controller.updatePrefs(
                      prefs.copyWith(
                        lyricsFontSizeOverride:
                            (activeTheme.lyricsFontSize - 2).clamp(18.0, 56.0),
                      ),
                    ),
                    onPlus: () => controller.updatePrefs(
                      prefs.copyWith(
                        lyricsFontSizeOverride:
                            (activeTheme.lyricsFontSize + 2).clamp(18.0, 56.0),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  _StepRow(
                    label: '歌词行距',
                    valueText: activeTheme.lyricsLineHeight.toStringAsFixed(2),
                    onMinus: () => controller.updatePrefs(
                      prefs.copyWith(
                        lyricsLineHeightOverride:
                            (activeTheme.lyricsLineHeight - 0.08).clamp(1.1, 2.4),
                      ),
                    ),
                    onPlus: () => controller.updatePrefs(
                      prefs.copyWith(
                        lyricsLineHeightOverride:
                            (activeTheme.lyricsLineHeight + 0.08).clamp(1.1, 2.4),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  _StepRow(
                    label: '非当前行模糊',
                    valueText: activeTheme.inactiveLyricsBlur.toStringAsFixed(1),
                    onMinus: () => controller.updatePrefs(
                      prefs.copyWith(
                        inactiveLyricsBlurOverride:
                            (activeTheme.inactiveLyricsBlur - 0.5).clamp(0.0, 4.0),
                      ),
                    ),
                    onPlus: () => controller.updatePrefs(
                      prefs.copyWith(
                        inactiveLyricsBlurOverride:
                            (activeTheme.inactiveLyricsBlur + 0.5).clamp(0.0, 4.0),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  _StepRow(
                    label: '封面圆角',
                    valueText: '${activeTheme.coverRadius.round()} px',
                    onMinus: () => controller.updatePrefs(
                      prefs.copyWith(
                        coverRadiusOverride:
                            (activeTheme.coverRadius - 4).clamp(0.0, 48.0),
                      ),
                    ),
                    onPlus: () => controller.updatePrefs(
                      prefs.copyWith(
                        coverRadiusOverride:
                            (activeTheme.coverRadius + 4).clamp(0.0, 48.0),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  tx('独立歌词插件来源', 12, w: w600, c: P.muted),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _Btn(
                        label: '跟随当前音源',
                        accented: controller.app.lyricsSourceId.isEmpty,
                        onTap: () => controller.app.setLyricsSourceId(''),
                      ),
                      for (final src in controller.app.lyricsCapablePlugins)
                        _Btn(
                          label: src.info.name,
                          accented: controller.app.lyricsSourceId == src.id,
                          onTap: () => controller.app.setLyricsSourceId(src.id),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              tx(title, 13, w: w600, c: P.ink),
              tx(subtitle, 11, w: w500, c: P.faint, lines: 2),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Toggle(value: value, onChanged: onChanged),
      ],
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.label,
    required this.valueText,
    required this.onMinus,
    required this.onPlus,
  });

  final String label;
  final String valueText;
  final VoidCallback onMinus;
  final VoidCallback onPlus;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: tx(label, 13, w: w600, c: P.ink)),
        _Btn(label: '-', onTap: onMinus),
        const SizedBox(width: 8),
        SizedBox(
          width: 64,
          child: tx(valueText, 12, w: w600, c: P.muted, align: TextAlign.center, tnum: true),
        ),
        const SizedBox(width: 8),
        _Btn(label: '+', onTap: onPlus),
      ],
    );
  }
}

class _Btn extends StatelessWidget {
  const _Btn({
    required this.label,
    required this.onTap,
    this.accented = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool accented;

  @override
  Widget build(BuildContext context) {
    return Tap(
      onTap: onTap,
      builder: (_, h, p) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: squircle(
          10,
          color: accented
              ? accent.withValues(alpha: p ? 0.78 : (h ? 0.9 : 1.0))
              : (p ? P.hover : P.raised),
        ),
        child: tx(
          label,
          12,
          w: w600,
          c: accented ? (P.dark ? darkInk : white) : P.ink,
          align: TextAlign.center,
        ),
      ),
    );
  }
}
