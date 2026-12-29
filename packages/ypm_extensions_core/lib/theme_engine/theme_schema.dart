// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

/// Lyrics horizontal alignment supported by Quick Appearance.
enum ThemeLyricsAlign {
  left,
  center,
  right;

  static ThemeLyricsAlign fromWire(String? raw) => switch (raw) {
    'center' => ThemeLyricsAlign.center,
    'right' => ThemeLyricsAlign.right,
    _ => ThemeLyricsAlign.left,
  };
}

/// Desktop navigation sidebar presentation style.
/// Legacy `floating`, `compact`, and `hidden` values normalize to [rail].
enum ThemeSidebarStyle {
  rail;

  static ThemeSidebarStyle fromWire(String? raw) => ThemeSidebarStyle.rail;
}

/// Mini player bar presentation style on desktop and mobile.
/// Legacy `docked` and `compact` values normalize to [floating].
enum ThemeMiniPlayerStyle {
  floating;

  static ThemeMiniPlayerStyle fromWire(String? raw) =>
      ThemeMiniPlayerStyle.floating;
}

/// Android bottom navigation bar presentation style.
enum ThemeMobileNavStyle {
  docked,
  floating;

  static ThemeMobileNavStyle fromWire(String? raw) => raw == 'floating'
      ? ThemeMobileNavStyle.floating
      : ThemeMobileNavStyle.docked;
}

/// Now Playing page visual layout preset.
enum ThemeNowPlayingLayout {
  classic,
  centered,
  vinyl,
  immersive;

  static ThemeNowPlayingLayout fromWire(String? raw) => switch (raw) {
    'centered' => ThemeNowPlayingLayout.centered,
    'vinyl' => ThemeNowPlayingLayout.vinyl,
    'immersive' => ThemeNowPlayingLayout.immersive,
    _ => ThemeNowPlayingLayout.classic,
  };
}

/// Progress scrubber visual style in Now Playing.
enum ThemeScrubberStyle {
  bar,
  pill,
  thin;

  static ThemeScrubberStyle fromWire(String? raw) => switch (raw) {
    'pill' => ThemeScrubberStyle.pill,
    'thin' => ThemeScrubberStyle.thin,
    _ => ThemeScrubberStyle.bar,
  };
}

/// Active lyric line emphasis style.
enum ThemeLyricHighlight {
  standard,
  glow,
  accent;

  static ThemeLyricHighlight fromWire(String? raw) => switch (raw) {
    'glow' => ThemeLyricHighlight.glow,
    'accent' => ThemeLyricHighlight.accent,
    _ => ThemeLyricHighlight.standard,
  };
}

/// Global animation easing curve preset.
enum ThemeMotionCurve {
  spring,
  snappy,
  smooth,
  linear;

  static ThemeMotionCurve fromWire(String? raw) => switch (raw) {
    'snappy' => ThemeMotionCurve.snappy,
    'smooth' => ThemeMotionCurve.smooth,
    'linear' => ThemeMotionCurve.linear,
    _ => ThemeMotionCurve.spring,
  };
}

/// Desktop floating lyrics overlay layout style.
enum ThemeDesktopLyricsStyle {
  classic,
  card;

  static ThemeDesktopLyricsStyle fromWire(String? raw) => raw == 'classic'
      ? ThemeDesktopLyricsStyle.classic
      : ThemeDesktopLyricsStyle.card;
}
