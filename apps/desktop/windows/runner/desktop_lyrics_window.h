#ifndef RUNNER_DESKTOP_LYRICS_WINDOW_H_
#define RUNNER_DESKTOP_LYRICS_WINDOW_H_

#include <windows.h>

#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "fullscreen_overlay.h"

namespace Gdiplus {
class Bitmap;
class Font;
class FontFamily;
class Graphics;
class RectF;
class StringFormat;
}

// Independent Win32 layered transparent topmost desktop lyrics window.
// Supports two styles:
//  - Classic: centered borderless dual-line lyrics with karaoke word sweep.
//  - Card: rounded cover art (left) + dual-line karaoke lyrics (right) +
//    clickable bottom progress bar + compact hover controls when unlocked.
class DesktopLyricsWindow {
 public:
  enum class Style { kClassic = 0, kCard = 1 };
  enum class TextAlign { kLeft = 0, kCenter = 1, kRight = 2 };

  struct Config {
    Style style = Style::kCard;
    TextAlign text_align = TextAlign::kCenter;
    double font_size = 28.0;
    bool show_translation = true;
    bool show_cover = true;
    bool show_progress = true;
    bool bold_font = true;
    bool text_stroke = true;
    double width_scale = 1.0;
    uint32_t bg_argb = 0xFF18181B;
    double bg_opacity = 0.88;
    uint32_t border_argb = 0x26FFFFFF;
    uint32_t text_argb = 0xFFF7F7F8;
    uint32_t inactive_argb = 0;
    uint32_t secondary_argb = 0xFFA1A1AA;
    uint32_t accent_argb = 0xFFD6B0FA;
    uint32_t progress_argb = 0xFFD6B0FA;
    double corner_radius = 18.0;
    double cover_radius = 12.0;
    std::wstring font_family;
    std::wstring font_path;
    std::wstring cjk_font_family;
    std::wstring cjk_font_path;
    bool glow = true;
    double glow_radius = 16.0;
    double glow_intensity = 0.70;
    bool word_float = true;
    bool is_dark = true;
  };

  struct WordSlice {
    std::wstring text;
    float frac = 0.0f;
    float lift = 0.0f;
    float glow = 0.0f;
  };

  using StateCallback =
      std::function<void(bool visible, bool locked, Style style,
                         bool has_saved_style)>;
  using ActionCallback = std::function<void(const std::string& action)>;
  using SeekCallback = std::function<void(double fraction)>;

  explicit DesktopLyricsWindow(StateCallback on_state_changed = nullptr,
                               ActionCallback on_action = nullptr,
                               SeekCallback on_seek = nullptr);
  ~DesktopLyricsWindow();

  DesktopLyricsWindow(const DesktopLyricsWindow&) = delete;
  DesktopLyricsWindow& operator=(const DesktopLyricsWindow&) = delete;

  bool Create();
  void Destroy();

  void SetVisible(bool visible);
  void SetHiddenForPause(bool hidden);
  bool IsVisible() const { return visible_; }

  void SetLocked(bool locked);
  bool IsLocked() const { return locked_; }

  void SetStyle(Style style);
  Style GetStyle() const { return cfg_.style; }

  void UpdateLyrics(const std::wstring& primary,
                    const std::wstring& translation,
                    const std::wstring& subtitle, bool playing,
                    double song_progress, double karaoke_progress,
                    std::vector<WordSlice> words = {});
  void Configure(const Config& cfg);
  void SetCoverBytes(const uint8_t* data, size_t len);

  // Probe fonts without creating or showing the overlay.
  static bool CanLoadFontFile(const std::wstring& path);
  static std::vector<std::wstring> AvailableFontFamilies(
      const std::vector<std::wstring>& candidates);
  static std::vector<std::wstring> InstalledFontFamilies();

 private:
  friend struct DesktopLyricsWindowTest;

  static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wp,
                                  LPARAM lp) noexcept;
  LRESULT HandleMessage(UINT msg, WPARAM wp, LPARAM lp) noexcept;

  enum class HitZone {
    kNone,
    kPrev,
    kPlayPause,
    kNext,
    kToggleStyle,
    kToggleLock,
    kProgress,
  };

  HitZone HitTestControls(int cx, int cy, double* out_seek_frac) const;
  void Render();
  void ApplyVisibility();
  void RenderClassicChrome(Gdiplus::Graphics& g, float scale);
  bool RenderClassicText(HDC mem_dc, uint32_t* canvas_bits, float scale);
  void RenderCardChrome(Gdiplus::Graphics& g, float scale);
  bool RenderCardText(HDC mem_dc, uint32_t* canvas_bits, float scale);
  bool EnsureTextEngine();
  void ClearFontCache();
  void ReleaseSurfaces();
  struct FontFace;
  struct TextEngine;
  struct Surface;
  const FontFace* FontFaceFor(bool cjk);
  void DrawKaraokeText(HDC mem_dc, uint32_t* canvas_bits,
                       const std::wstring& text, const FontFace& face,
                       float font_px, bool bold, float left, float top,
                       float width, float height, uint32_t active_argb,
                       uint32_t inactive_argb, double karaoke_progress,
                       int blur_radius, float scale, TextAlign align,
                       float lift_scale);
  void DrawSingleLineText(HDC mem_dc, const std::wstring& text,
                          const FontFace& face, float font_px, bool bold,
                          float left, float top, float width, float height,
                          uint32_t argb, bool drop_shadow, float scale,
                          TextAlign align);
  void LoadPosition();
  void SavePosition();
  void ShowContextMenu(POINT screen_pt);
  void NotifyState();
  void ClearCoverBitmap();

  static constexpr wchar_t kClassName[] = L"SonaraDesktopLyricsWindow";
  static constexpr UINT kCmdToggleStyle = 1000;
  static constexpr UINT kCmdToggleLock = 1001;
  static constexpr UINT kCmdHide = 1002;

  HWND hwnd_ = nullptr;
  FullscreenOverlay overlay_{FullscreenOverlay::Kind::kLyrics};
  ULONG_PTR gdiplus_token_ = 0;
  bool gdiplus_ready_ = false;
  bool class_registered_ = false;

  bool visible_ = false;
  bool hidden_for_pause_ = false;
  bool locked_ = false;
  bool hovered_ = false;
  HitZone hover_zone_ = HitZone::kNone;
  bool tracking_nc_mouse_ = false;
  bool tracking_client_mouse_ = false;
  bool playing_ = false;
  bool has_saved_pos_ = false;
  bool has_saved_style_ = false;
  bool destroying_ = false;

  std::wstring primary_ = L"Sonara";
  std::wstring translation_;
  std::wstring subtitle_;
  double song_progress_ = 0.0;
  double karaoke_progress_ = -1.0;
  std::vector<WordSlice> words_;
  std::vector<float> word_widths_;
  float word_ink_left_ = 0.0f;
  float word_ink_right_ = 0.0f;
  float word_scale_ = 0;
  std::vector<uint32_t> blur_scratch_;
  std::unique_ptr<Surface> canvas_;
  std::unique_ptr<Surface> glow_canvas_;
  std::vector<uint32_t> chrome_pixels_;

  std::unique_ptr<TextEngine> text_engine_;
  std::unique_ptr<FontFace> primary_font_;
  std::unique_ptr<FontFace> cjk_font_;
  Config cfg_;
  Gdiplus::Bitmap* cover_bitmap_ = nullptr;
  uint64_t cover_gen_ = 0;

  // Cached last rendered snapshot to skip redundant GDI+ layout & UpdateLayeredWindow.
  struct RenderSnapshot {
    bool valid = false;
    UINT dpi = 0;
    int win_w = 0;
    int win_h = 0;
    bool locked = false;
    bool hovered = false;
    HitZone hover_zone = HitZone::kNone;
    bool playing = false;
    int song_prog_q = -1;
    int karaoke_prog_q = -2;
    uint64_t cover_gen = 0;
    std::wstring primary;
    std::wstring translation;
    std::wstring subtitle;
    std::vector<WordSlice> words;
    Config cfg;
  };
  RenderSnapshot last_render_;

  // Cached hit rectangles (client pixels) updated during RenderCard.
  RECT rc_prev_{};
  RECT rc_play_{};
  RECT rc_next_{};
  RECT rc_style_{};
  RECT rc_lock_{};
  RECT rc_progress_{};

  int win_x_ = -1;
  int win_y_ = -1;
  int win_w_ = 540;
  int win_h_ = 108;

  StateCallback on_state_changed_;
  ActionCallback on_action_;
  SeekCallback on_seek_;
};

#endif  // RUNNER_DESKTOP_LYRICS_WINDOW_H_
