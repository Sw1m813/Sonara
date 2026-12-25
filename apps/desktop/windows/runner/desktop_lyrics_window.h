#ifndef RUNNER_DESKTOP_LYRICS_WINDOW_H_
#define RUNNER_DESKTOP_LYRICS_WINDOW_H_

#include <windows.h>

#include <cstdint>
#include <functional>
#include <memory>
#include <string>

namespace Gdiplus {
class Bitmap;
class Font;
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

  struct Config {
    Style style = Style::kCard;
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
    bool glow = false;
    bool is_dark = true;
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
  bool IsVisible() const { return visible_; }

  void SetLocked(bool locked);
  bool IsLocked() const { return locked_; }

  void SetStyle(Style style);
  Style GetStyle() const { return cfg_.style; }

  void UpdateLyrics(const std::wstring& primary,
                    const std::wstring& translation,
                    const std::wstring& subtitle, bool playing,
                    double song_progress, double karaoke_progress);
  void Configure(const Config& cfg);
  void SetCoverBytes(const uint8_t* data, size_t len);

 private:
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
  void RenderClassic(Gdiplus::Graphics& g, float scale);
  void RenderCard(Gdiplus::Graphics& g, float scale);
  void DrawKaraokeText(Gdiplus::Graphics& g, const std::wstring& text,
                       const Gdiplus::Font& font, const Gdiplus::RectF& rect,
                       const Gdiplus::StringFormat& fmt, uint32_t active_argb,
                       uint32_t inactive_argb, double karaoke_progress,
                       bool glow, float scale);
  void LoadPosition();
  void SavePosition();
  void ShowContextMenu(POINT screen_pt);
  void NotifyState();
  void ApplyExtendedStyles();
  void ClearCoverBitmap();

  static constexpr wchar_t kClassName[] = L"SonaraDesktopLyricsWindow";
  static constexpr UINT kCmdToggleStyle = 1000;
  static constexpr UINT kCmdToggleLock = 1001;
  static constexpr UINT kCmdHide = 1002;

  HWND hwnd_ = nullptr;
  ULONG_PTR gdiplus_token_ = 0;
  bool gdiplus_ready_ = false;
  bool class_registered_ = false;

  bool visible_ = false;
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

  Config cfg_;
  Gdiplus::Bitmap* cover_bitmap_ = nullptr;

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
