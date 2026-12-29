import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import 'l10n/l10n.dart';
import 'ui/frame_clock.dart';

/// True while hidden/backgrounded to suppress expensive GPU blur passes.
final appRenderPause = RenderPause();
bool get appRenderPaused => appRenderPause.value;

class Palette {
  const Palette({
    required this.dark,
    required this.ground,
    required this.surface,
    required this.raised,
    required this.hover,
    required this.line,
    required this.ink,
    required this.muted,
    required this.faint,
    required this.thumb,
    required this.floating,
    required this.tip,
    this.accentSecondary,
    this.heart = const Color(0xFFFF5C7A),
    this.danger = const Color(0xFFE5484D),
    this.warning = const Color(0xFFF6C453),
    this.success = const Color(0xFF22C55E),
    this.buttonPrimaryBg,
    this.buttonPrimaryFg,
    this.border,
    this.shadow,
  });

  final bool dark;
  final Color ground; // page background
  final Color surface; // cards, list hover
  final Color raised; // buttons, inputs, tracks
  final Color hover; // button hover
  final Color line; // dividers
  final Color ink; // primary text, icons
  final Color muted; // secondary text
  final Color faint; // tertiary text
  final Color thumb; // segment selection / switch knob
  final Color floating; // mini player bar
  final Color tip; // tooltip pill
  final Color? accentSecondary;
  final Color heart;
  final Color danger;
  final Color warning;
  final Color success;
  final Color? buttonPrimaryBg;
  final Color? buttonPrimaryFg;
  final Color? border;
  final Color? shadow;

  static const darkPalette = Palette(
    dark: true,
    ground: Color(0xFF0B0B0D),
    surface: Color(0xFF18181B),
    raised: Color(0xFF242428),
    hover: Color(0xFF303036),
    line: Color(0x0FFFFFFF),
    ink: Color(0xFFF7F7F8),
    muted: Color(0xFFA1A1AA),
    faint: Color(0xFF85858F),
    thumb: Color(0xFFF7F7F8),
    floating: Color(0xFF18181B),
    tip: Color(0xFF2E2E33),
  );

  static const lightPalette = Palette(
    dark: false,
    ground: Color(0xFFFFFFFF),
    surface: Color(0xFFF4F4F5),
    raised: Color(0xFFE4E4E7),
    hover: Color(0xFFD9D9DE),
    line: Color(0x0A0B0B0D),
    ink: Color(0xFF0B0B0D),
    muted: Color(0xFF52525B),
    faint: Color(0xFF71717A),
    thumb: Color(0xFFFFFFFF),
    floating: Color(0xFFFFFFFF),
    tip: Color(0xFF2E2E33),
  );
}

/// Active Theme Engine overrides resolved from the selected `.ypmtheme` package.
/// Defaults match upstream behavior identically when [isDefault] is true.
class ActiveThemeStyle {
  const ActiveThemeStyle({
    this.isDefault = true,
    this.hasPackage = false,
    this.hasUiPackage = false,
    this.hasLyricsPackage = false,
    this.hasBothThemeModes = false,
    this.isLight = false,
    this.themeId = '',
    this.uiThemeId = '',
    this.lyricsThemeId = '',
    this.customPalette,
    this.customDarkPalette,
    this.customLightPalette,
    this.customAccent,
    this.customDarkAccent,
    this.customLightAccent,
    this.userAccentColor,
    this.preferUserSwatch = false,
    this.backgroundImagePath,
    this.backgroundBlur = 0.0,
    this.backgroundDim = 0.55,
    this.uiFontFamily,
    this.lyricsFontFamily,
    this.radiusMd = 12.0,
    this.glassBlur = 0.0,
    this.glassOpacity = 1.0,
    this.lyricsAlign = TextAlign.left,
    this.lyricsFontSize = 40.0,
    this.lyricsLineHeight = 1.1,
    this.translationScale = 0.45,
    this.inactiveLyricsBlur = 0.0,
    this.coverRadius = 24.0,
    this.paletteMixStrength = 0.55,
    this.compactTrackList = false,
    this.showSidebar = true,
    this.reducedBlurMode = false,
    this.dynamicPaletteEnabled = false,
    this.hasLyricsAlignOverride = false,
    this.hasLyricsFontSizeOverride = false,
    this.hasLyricsLineHeightOverride = false,
    this.hasInactiveLyricsBlurOverride = false,
    this.hasCoverRadiusOverride = false,
    this.hasShapeStyleOverride = false,
    this.hasRadiusScaleOverride = false,
    // v3 full-app theme fields
    this.surfaceOpacity = 1.0,
    this.borderWidth = 0.0,
    this.shadowStrength = 1.0,
    this.shapeStyle = ThemeShapeStyle.squircle,
    this.radiusScale = 1.0,
    this.cardRadius,
    this.buttonRadius,
    this.darkBackgroundImageBytes,
    this.lightBackgroundImageBytes,
    this.backgroundGradient,
    this.lightBackgroundGradient,
    this.gradientAngleDeg = 135.0,
    this.noiseOpacity = 0.0,
    this.fontScale = 1.0,
    this.letterSpacingOffset = 0.0,
    this.weightOffset = 0,
    this.iconTintMode = ThemeIconTintMode.tint,
    this.iconScale = 1.0,
    this.iconOverrides = const {},
    this.iconOverrideIsSvg = const {},
    this.sidebarStyle = ThemeSidebarStyle.rail,
    this.sidebarWidth = 72.0,
    this.miniPlayerStyle = ThemeMiniPlayerStyle.floating,
    this.mobileNavStyle = ThemeMobileNavStyle.docked,
    this.contentPaddingScale = 1.0,
    this.nowPlayingLayout = ThemeNowPlayingLayout.classic,
    this.scrubberStyle = ThemeScrubberStyle.bar,
    this.lyricHighlightStyle = ThemeLyricHighlight.standard,
    this.spectrumColor,
    this.motionSpeed = 1.0,
    this.motionCurve = ThemeMotionCurve.spring,
    this.uiCjkFontFamily,
    this.uiFontFallback = const [],
    this.lyricsCjkFontFamily,
    this.lyricsFontFallback = const [],
    this.lyricsBackgroundColor,
    this.lyricsBackgroundImageBytes,
    this.lyricsBackgroundImagePath,
    this.lyricsBackgroundGradient,
    this.lyricsBackgroundGradientAngleDeg = 135.0,
    this.lyricsBackgroundBlur = 0.0,
    this.lyricsBackgroundDim = 0.45,
    this.lyricsBackgroundNoiseOpacity = 0.0,
    this.lyricsTextColor,
    this.lyricsSecondaryTextColor,
    this.lyricsAccentColor,
    this.desktopLyricsTheme,
  });

  final bool isDefault;
  final bool hasPackage;
  final bool hasUiPackage;
  final bool hasLyricsPackage;
  final bool hasBothThemeModes;
  final bool isLight;
  final String themeId;
  final String uiThemeId;
  final String lyricsThemeId;
  final Palette? customPalette;
  final Palette? customDarkPalette;
  final Palette? customLightPalette;
  final Color? customAccent;
  final Color? customDarkAccent;
  final Color? customLightAccent;
  final Color? userAccentColor;
  final bool preferUserSwatch;
  final String? backgroundImagePath;
  final double backgroundBlur;
  final double backgroundDim;
  final String? uiFontFamily;
  final String? lyricsFontFamily;
  final double radiusMd;
  final double glassBlur;
  final double glassOpacity;
  final TextAlign lyricsAlign;
  final double lyricsFontSize;
  final double lyricsLineHeight;
  final double translationScale;
  final double inactiveLyricsBlur;
  final double coverRadius;
  final double paletteMixStrength;
  final bool compactTrackList;
  final bool showSidebar;
  final bool reducedBlurMode;
  final bool dynamicPaletteEnabled;
  final bool hasLyricsAlignOverride;
  final bool hasLyricsFontSizeOverride;
  final bool hasLyricsLineHeightOverride;
  final bool hasInactiveLyricsBlurOverride;
  final bool hasCoverRadiusOverride;
  final bool hasShapeStyleOverride;
  final bool hasRadiusScaleOverride;

  // v3 full-app theme fields
  final double surfaceOpacity;
  final double borderWidth;
  final double shadowStrength;
  final ThemeShapeStyle shapeStyle;
  final double radiusScale;
  final double? cardRadius;
  final double? buttonRadius;
  final Uint8List? darkBackgroundImageBytes;
  final Uint8List? lightBackgroundImageBytes;
  final List<Color>? backgroundGradient;
  final List<Color>? lightBackgroundGradient;
  final double gradientAngleDeg;
  final double noiseOpacity;
  final double fontScale;
  final double letterSpacingOffset;
  final int weightOffset;
  final ThemeIconTintMode iconTintMode;
  final double iconScale;
  final Map<String, Uint8List> iconOverrides;
  final Map<String, bool> iconOverrideIsSvg;
  final ThemeSidebarStyle sidebarStyle;
  final double sidebarWidth;
  final ThemeMiniPlayerStyle miniPlayerStyle;
  final ThemeMobileNavStyle mobileNavStyle;
  final double contentPaddingScale;
  final ThemeNowPlayingLayout nowPlayingLayout;
  final ThemeScrubberStyle scrubberStyle;
  final ThemeLyricHighlight lyricHighlightStyle;
  final Color? spectrumColor;
  final double motionSpeed;
  final ThemeMotionCurve motionCurve;
  final String? uiCjkFontFamily;
  final List<String> uiFontFallback;
  final String? lyricsCjkFontFamily;
  final List<String> lyricsFontFallback;
  final Color? lyricsBackgroundColor;
  final Uint8List? lyricsBackgroundImageBytes;
  final String? lyricsBackgroundImagePath;
  final List<Color>? lyricsBackgroundGradient;
  final double lyricsBackgroundGradientAngleDeg;
  final double lyricsBackgroundBlur;
  final double lyricsBackgroundDim;
  final double lyricsBackgroundNoiseOpacity;
  final Color? lyricsTextColor;
  final Color? lyricsSecondaryTextColor;
  final Color? lyricsAccentColor;
  final DesktopLyricsThemeConfig? desktopLyricsTheme;

  List<String> _mergeFallback(
    String? cjkFamily,
    List<String> custom,
    List<String> base,
  ) {
    final hasCjk = cjkFamily != null && cjkFamily.isNotEmpty;
    if (!hasCjk && custom.isEmpty) return base;
    final seen = <String>{};
    final out = <String>[];
    void add(String s) {
      if (s.isNotEmpty && seen.add(s)) out.add(s);
    }

    if (hasCjk) add(cjkFamily);
    for (final s in custom) {
      add(s);
    }
    for (final s in base) {
      add(s);
    }
    return out;
  }

  List<String> get resolvedUiFontFallback =>
      _mergeFallback(uiCjkFontFamily, uiFontFallback, _fallback);

  List<String> get resolvedLyricsFontFallback => _mergeFallback(
    lyricsCjkFontFamily ?? uiCjkFontFamily,
    lyricsFontFallback.isNotEmpty ? lyricsFontFallback : uiFontFallback,
    _fallback,
  );

  bool get hasLyricsBackdrop =>
      (lyricsBackgroundImagePath != null &&
          lyricsBackgroundImagePath!.isNotEmpty) ||
      (lyricsBackgroundImageBytes != null &&
          lyricsBackgroundImageBytes!.isNotEmpty) ||
      (lyricsBackgroundGradient != null &&
          lyricsBackgroundGradient!.length >= 2) ||
      lyricsBackgroundNoiseOpacity > 0.005;

  bool get hasBackgroundImage =>
      backgroundImagePath != null && backgroundImagePath!.isNotEmpty;

  bool get hasPackageBackgroundImage =>
      (darkBackgroundImageBytes != null &&
          darkBackgroundImageBytes!.isNotEmpty) ||
      (lightBackgroundImageBytes != null &&
          lightBackgroundImageBytes!.isNotEmpty);

  bool get hasBackgroundGradient =>
      (backgroundGradient != null && backgroundGradient!.length >= 2) ||
      (lightBackgroundGradient != null && lightBackgroundGradient!.length >= 2);

  bool get hasBackdrop =>
      hasBackgroundImage ||
      hasPackageBackgroundImage ||
      hasBackgroundGradient ||
      noiseOpacity > 0.005;
}

/// Global resolved theme extension style (rebuilt in place when changed).
ActiveThemeStyle activeTheme = const ActiveThemeStyle();

/// The global current palette. The whole tree rebuilds when the theme changes.
Palette P = Palette.darkPalette;

/// Theme colors (changeable in Settings), dark and light sets.
Color accent = const Color(0xFFD6B0FA);

const swatchesDark = [
  Color(0xFFD6B0FA),
  Color(0xFF8EC5FF),
  Color(0xFF8FE3C0),
  Color(0xFFF6C453),
  Color(0xFFFF9EB5),
  Color(0xFFFF9A5C),
];
const swatchesLight = [
  Color(0xFF7C4FD6),
  Color(0xFF2F7DE1),
  Color(0xFF1F9E6E),
  Color(0xFFC88A0A),
  Color(0xFFD6406A),
  Color(0xFFD9601E),
];
const swatchKeys = ['lilac', 'sky', 'mint', 'sun', 'rose', 'flame'];

List<String> swatchNamesOf(AppLocalizations l) => [
  l.swatchLilac,
  l.swatchSky,
  l.swatchMint,
  l.swatchSun,
  l.swatchRose,
  l.swatchFlame,
];

const heart = Color(0xFFFF5C7A);
const wine = Color(0xFF7B1D2E); // Moon River cover color
const white = Color(0xFFFFFFFF);
const black = Color(0xFF000000);
const darkInk = Color(0xFF0B0B0D);

/// A translucent version of a solid color: over the page background P.ground it looks exactly like [solid];
/// over a cover-color background the color underneath shows through instead of an abrupt gray block.
/// Uses the smallest achievable opacity, with the color solved back from the background.
Color glass(Color solid) {
  final g = P.ground;
  final gs = [g.r, g.g, g.b], ts = [solid.r, solid.g, solid.b];
  // Dark theme layers toward lighter
  final up = ts[0] + ts[1] + ts[2] >= gs[0] + gs[1] + gs[2];
  var a = 0.0;
  for (var i = 0; i < 3; i++) {
    final room = up ? 1 - gs[i] : gs[i];
    final need = (ts[i] - gs[i]).abs();
    if (room > 0 && need / room > a) a = need / room;
  }
  if (a == 0) return solid.withValues(alpha: 0);
  final effectiveAlpha = activeTheme.isDefault
      ? a
      : (a * activeTheme.glassOpacity).clamp(0.12, 1.0);
  double ch(int i) => (gs[i] + (ts[i] - gs[i]) / a).clamp(0.0, 1.0);
  return Color.from(
    alpha: effectiveAlpha,
    red: ch(0),
    green: ch(1),
    blue: ch(2),
  );
}

Color wa(double a) => Color.fromRGBO(255, 255, 255, a);
Color ba(double a) => Color.fromRGBO(0, 0, 0, a);

/// Resolves a component radius under the active v3 shape & scale tokens.
double resolveRadius(
  double base, {
  bool isButton = false,
  bool isCard = false,
}) {
  if (activeTheme.isDefault || base <= 0) return base;
  final explicit = isButton
      ? activeTheme.buttonRadius
      : (isCard ? activeTheme.cardRadius : null);
  var r = explicit ?? base;
  if (explicit == null ||
      activeTheme.hasShapeStyleOverride ||
      activeTheme.hasRadiusScaleOverride) {
    r = switch (activeTheme.shapeStyle) {
      ThemeShapeStyle.pill => r * 1.35,
      _ => r,
    };
    r = (r * activeTheme.radiusScale).clamp(0.0, 64.0);
  }
  return r;
}

Duration themeDuration(Duration base) {
  if (activeTheme.isDefault) return base;
  final speed = activeTheme.motionSpeed;
  if (speed <= 0.01) return Duration.zero;
  return Duration(
    milliseconds: (base.inMilliseconds * speed).round().clamp(16, 1500),
  );
}

/// Resolves an animation [Curve] under [ActiveThemeStyle.motionCurve].
Curve themeCurve(Curve fallback) {
  if (activeTheme.isDefault) return fallback;
  return switch (activeTheme.motionCurve) {
    ThemeMotionCurve.linear => Curves.linear,
    ThemeMotionCurve.snappy => Curves.easeOutCubic,
    ThemeMotionCurve.smooth => Curves.easeOutQuart,
    ThemeMotionCurve.spring => fallback,
  };
}

FontWeight _shiftFontWeight(FontWeight w, int offset) {
  if (offset == 0) return w;
  const order = [
    FontWeight.w100,
    FontWeight.w200,
    FontWeight.w300,
    FontWeight.w400,
    FontWeight.w500,
    FontWeight.w600,
    FontWeight.w700,
    FontWeight.w800,
    FontWeight.w900,
  ];
  final idx = order.indexOf(w);
  if (idx < 0) return w;
  return order[(idx + offset).clamp(0, order.length - 1)];
}

/// Continuous-corner (superellipse) or theme-resolved decoration used across the app.
ShapeDecoration squircle(
  double radius, {
  Color? color,
  Gradient? gradient,
  DecorationImage? image,
  BorderSide? side,
  List<BoxShadow>? shadows,
}) {
  final effR = resolveRadius(radius, isCard: radius >= 14);
  Color? effColor = color;
  if (!activeTheme.isDefault &&
      effColor != null &&
      activeTheme.surfaceOpacity < 0.999) {
    final argb = effColor.toARGB32();
    final isSurfaceTone =
        argb == P.surface.toARGB32() ||
        argb == P.raised.toARGB32() ||
        argb == P.floating.toARGB32() ||
        argb == P.hover.toARGB32();
    if (isSurfaceTone) {
      effColor = effColor.withValues(
        alpha: (effColor.a * activeTheme.surfaceOpacity).clamp(0.2, 1.0),
      );
    }
  }
  final effSide =
      side ??
      (!activeTheme.isDefault &&
              activeTheme.borderWidth > 0.05 &&
              effColor != null &&
              effColor.a > 0.05 &&
              radius >= 8
          ? BorderSide(
              color: P.border ?? (P.dark ? wa(0.18) : ba(0.16)),
              width: activeTheme.borderWidth,
            )
          : BorderSide.none);
  List<BoxShadow>? effShadows = shadows;
  if (!activeTheme.isDefault &&
      effShadows != null &&
      (activeTheme.shadowStrength - 1.0).abs() > 0.01) {
    final s = activeTheme.shadowStrength.clamp(0.0, 2.0);
    if (s <= 0.01) {
      effShadows = null;
    } else {
      effShadows = [
        for (final sh in effShadows)
          BoxShadow(
            color: (P.shadow ?? sh.color).withValues(
              alpha: (sh.color.a * s).clamp(0.0, 1.0),
            ),
            blurRadius: sh.blurRadius * s,
            spreadRadius: sh.spreadRadius * s,
            offset: sh.offset,
          ),
      ];
    }
  }
  final useRect =
      !activeTheme.isDefault &&
      activeTheme.shapeStyle == ThemeShapeStyle.rounded;
  return ShapeDecoration(
    color: effColor,
    gradient: gradient,
    image: image,
    shadows: effShadows,
    shape: useRect
        ? RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(effR),
            side: effSide,
          )
        : RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(effR),
            side: effSide,
          ),
  );
}

/// Fonts: Archivo's three widths split into three families.
enum F { body, semi, wide }

const _families = {
  F.body: 'Archivo',
  F.semi: 'ArchivoSemi',
  F.wide: 'ArchivoWide',
};
const _fallback = [
  'PingFang SC',
  'PingFang TC',
  'Hiragino Sans GB',
  'Hiragino Sans',
  'Apple SD Gothic Neo',
  'Heiti SC',
  'Noto Sans SC',
  'Microsoft YaHei',
  'Noto Sans CJK SC',
];

TextStyle ts(
  double size, {
  FontWeight w = FontWeight.w600,
  Color? c,
  F f = F.body,
  double? h,
  bool tnum = false,
  double? ls,
}) {
  return TextStyle(
    fontFamily: activeTheme.uiFontFamily?.isNotEmpty == true
        ? activeTheme.uiFontFamily
        : _families[f],
    fontFamilyFallback: activeTheme.resolvedUiFontFallback,
    fontSize: activeTheme.isDefault ? size : size * activeTheme.fontScale,
    fontWeight: activeTheme.isDefault
        ? w
        : _shiftFontWeight(w, activeTheme.weightOffset),
    color: c ?? P.ink,
    height: h,
    letterSpacing:
        (!activeTheme.isDefault && activeTheme.letterSpacingOffset != 0.0)
        ? (ls ?? 0.0) + activeTheme.letterSpacingOffset
        : ls,
    fontFeatures: tnum ? const [FontFeature.tabularFigures()] : null,
    decoration: TextDecoration.none,
  );
}

/// Typography helper dedicated to lyrics (uses separate [activeTheme.lyricsFontFamily] if configured).
TextStyle tsLyrics(
  double size, {
  FontWeight w = FontWeight.w600,
  Color? c,
  F f = F.wide,
  double? h,
  double? ls,
}) {
  return TextStyle(
    fontFamily: activeTheme.lyricsFontFamily?.isNotEmpty == true
        ? activeTheme.lyricsFontFamily
        : (activeTheme.uiFontFamily?.isNotEmpty == true
              ? activeTheme.uiFontFamily
              : _families[f]),
    fontFamilyFallback: activeTheme.resolvedLyricsFontFallback,
    fontSize: activeTheme.isDefault ? size : size * activeTheme.fontScale,
    fontWeight: activeTheme.isDefault
        ? w
        : _shiftFontWeight(w, activeTheme.weightOffset),
    color: c ?? P.ink,
    height: h,
    letterSpacing:
        (!activeTheme.isDefault && activeTheme.letterSpacingOffset != 0.0)
        ? (ls ?? 0.0) + activeTheme.letterSpacingOffset
        : ls,
    decoration: TextDecoration.none,
  );
}

/// Single-line ellipsized text.
Widget tx(
  String s,
  double size, {
  FontWeight w = FontWeight.w600,
  Color? c,
  F f = F.body,
  bool tnum = false,
  int? lines = 1,
  double? h,
  TextAlign? align,
  Key? key,
}) {
  return CjkText(
    s,
    key: key,
    maxLines: lines,
    overflow: lines == null ? null : TextOverflow.ellipsis,
    softWrap: lines != 1,
    textAlign: align,
    style: ts(size, w: w, c: c, f: f, tnum: tnum, h: h),
  );
}

/// Weight for CJK glyphs drawn at [size] when the surrounding text asks for [w].
///
/// macOS falls back to PingFang for CJK, whose heaviest face is Semibold (600).
/// Asking for w800/w900 makes Flutter fake-bold that face, and at 13–16pt even
/// real Semibold fills in the gaps of dense characters (粤, 霄). So on macOS
/// CJK runs are capped at Semibold, and small text drops one step.
FontWeight cjkWeight(FontWeight w, double size) {
  if (defaultTargetPlatform != TargetPlatform.macOS) return w;
  if (size <= 16) {
    if (w.value >= 600) return FontWeight.w500;
    if (w.value == 500) return FontWeight.w400;
    return w;
  }
  return w.value > 600 ? FontWeight.w600 : w;
}

bool _isCjk(int r) =>
    (r >= 0x2E80 &&
        r <= 0x9FFF) || // radicals, CJK punctuation, kana, ideographs
    (r >= 0xF900 && r <= 0xFAFF) || // compatibility ideographs
    (r >= 0xFE30 && r <= 0xFE4F) || // compatibility forms
    (r >= 0xFF00 && r <= 0xFFEF) || // fullwidth forms
    (r >= 0x20000 && r <= 0x3FFFF); // extension ideographs

/// Rebuilds [span] so CJK runs carry [cjkWeight] of the weight they inherit.
/// [inherited] is the style the span is laid out under (DefaultTextStyle merged
/// with the widget's style). Returns [span] itself when nothing changes.
InlineSpan cjkify(InlineSpan span, TextStyle inherited) {
  if (span is! TextSpan) return span;
  final eff = inherited.merge(span.style);
  final w = eff.fontWeight ?? FontWeight.w400;
  final cw = cjkWeight(w, eff.fontSize ?? 14);
  // ts and tsLyrics put the selected CJK face first in their own fallback
  // list. Prefer it for CJK runs even when the Latin face also has Han glyphs.
  final fallback = eff.fontFamilyFallback;
  final first = fallback?.firstOrNull;
  final useCjkFont =
      first != null &&
      first != eff.fontFamily &&
      (first == activeTheme.uiCjkFontFamily ||
          first == activeTheme.lyricsCjkFontFamily);
  final kids = span.children;
  final newKids = kids?.map((k) => cjkify(k, eff)).toList();
  final kidsChanged =
      newKids != null &&
      Iterable.generate(kids!.length)
          .any((i) => !identical(kids[i], newKids[i]));
  final text = span.text;
  final runs = <InlineSpan>[];
  if (text != null && (cw != w || useCjkFont) && text.runes.any(_isCjk)) {
    final cjkStyle = TextStyle(
      fontWeight: cw,
      fontFamily: useCjkFont ? first : null,
      fontFamilyFallback: useCjkFont
          ? [?eff.fontFamily, ...fallback!.skip(1)]
          : null,
    );
    final buf = StringBuffer();
    bool? cur;
    void flush() {
      if (buf.isEmpty) return;
      runs.add(
        TextSpan(
          text: buf.toString(),
          style: cur! ? cjkStyle : null,
          recognizer: span.recognizer,
          mouseCursor: span.mouseCursor,
          onEnter: span.onEnter,
          onExit: span.onExit,
        ),
      );
      buf.clear();
    }

    for (final r in text.runes) {
      final c = _isCjk(r);
      if (cur != null && c != cur) flush();
      cur = c;
      buf.writeCharCode(r);
    }
    flush();
  }
  if (runs.isEmpty && !kidsChanged) return span;
  return TextSpan(
    style: span.style,
    text: runs.isEmpty ? text : null,
    children: [...runs, ...?(newKids ?? kids)],
    recognizer: span.recognizer,
    mouseCursor: span.mouseCursor,
    onEnter: span.onEnter,
    onExit: span.onExit,
    semanticsLabel: span.semanticsLabel,
    locale: span.locale,
    spellOut: span.spellOut,
  );
}

/// [text] in [style] as a span with CJK weights applied, for TextPainter measuring.
InlineSpan cjkSpan(String text, TextStyle style) =>
    cjkify(TextSpan(text: text, style: style), const TextStyle());

/// [Text] that draws CJK runs at [cjkWeight]. Use it instead of Text for UI copy.
class CjkText extends StatelessWidget {
  const CjkText(
    String this.data, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.strutStyle,
  }) : span = null;

  const CjkText.rich(
    InlineSpan this.span, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.strutStyle,
  }) : data = null;

  final String? data;
  final InlineSpan? span;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;
  final StrutStyle? strutStyle;

  @override
  Widget build(BuildContext context) {
    final eff = DefaultTextStyle.of(context).style.merge(style);
    return Text.rich(
      cjkify(span ?? TextSpan(text: data), eff),
      style: style,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
      softWrap: softWrap,
      strutStyle: strutStyle,
    );
  }
}

const w500 = FontWeight.w500;
const w600 = FontWeight.w600;
const w700 = FontWeight.w700;
const w800 = FontWeight.w800;
const w900 = FontWeight.w900;

/// Common animation durations and curves.
const fast = Duration(milliseconds: 120);
const medium = Duration(milliseconds: 200);

/// A spring curve with a little bounce (approximating the spring in the Sketch prototype).
class SpringCurve extends Curve {
  const SpringCurve({this.bounce = 0.15});
  final double bounce;

  @override
  double transformInternal(double t) {
    // Damped oscillation: the larger the bounce, the more overshoot.
    final zeta = 1 - bounce.clamp(0.0, 0.9);
    const omega = 12.0;
    if (zeta >= 1) {
      return 1 - (1 + omega * t) * math.exp(-omega * t);
    }
    final wd = omega * math.sqrt(1 - zeta * zeta);
    return 1 -
        math.exp(-zeta * omega * t) *
            (math.cos(wd * t) + (zeta * omega / wd) * math.sin(wd * t));
  }
}

const bouncy = SpringCurve(bounce: 0.3);
const snappy = Curves.easeOutCubic;
const smooth = Curves.easeOutQuart;
