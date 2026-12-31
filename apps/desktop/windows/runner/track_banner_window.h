#ifndef RUNNER_TRACK_BANNER_WINDOW_H_
#define RUNNER_TRACK_BANNER_WINDOW_H_

#include <windows.h>

#include <cstdint>
#include <memory>
#include <string>

#include "fullscreen_overlay.h"

namespace Gdiplus {
class Bitmap;
}

// Floating album artwork with centered track details. The layered window
// fades and slides on track changes, then hides unless pinned. Dragging
// outside fullscreen playback saves the position in HKCU.
class TrackBannerWindow {
 public:
  enum class Animation { kPop, kFade };
  enum class Direction { kTop, kBottom, kLeft, kRight };

  struct Config {
    bool enabled = false;
    bool always_show = false;
    bool show_title = true;
    bool show_artist = true;
    bool position_locked = true;
    Animation animation = Animation::kPop;
    Direction direction = Direction::kRight;
    double duration_sec = 4.5;
    double cover_radius = 0.0;
    double panel_radius = 7.0;
    double panel_opacity = 0.20;
    double shadow_opacity = 1.0;
    uint32_t bg_argb = 0xFF18181B;
    uint32_t accent_argb = 0xFFD6B0FA;
    bool is_dark = true;
    std::wstring font_family;
    std::wstring font_path;
    std::wstring cjk_font_family;
    std::wstring cjk_font_path;
  };

  TrackBannerWindow();
  ~TrackBannerWindow();

  TrackBannerWindow(const TrackBannerWindow&) = delete;
  TrackBannerWindow& operator=(const TrackBannerWindow&) = delete;

  void Destroy();
  void Configure(const Config& cfg);
  void Trigger(const std::wstring& title, const std::wstring& artist,
               bool preview, bool clear_cover = false);
  void SetCoverBytes(const uint8_t* data, size_t len);
  void Hide();
  void ResetPosition();

 private:
  friend struct TrackBannerWindowTest;
  enum class Phase { kHidden = 0, kFadeIn, kHold, kFadeOut };

  static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wp,
                                  LPARAM lp) noexcept;
  LRESULT HandleMessage(UINT msg, WPARAM wp, LPARAM lp) noexcept;

  bool Create();
  bool EnsureTextEngine();
  void LoadPosition();
  void SavePosition();
  void PlaceInWorkArea(float scale);
  void ClearCoverBitmap();
  void ClearFontCache();
  void ReleaseSurface();
  void StartTimer(UINT interval_ms);
  void StopTimer();
  UINT HoldDurationMs() const;
  void BeginHold();
  void TickAnimation();
  bool RebuildSurface();
  POINT AnimationOffset(int distance) const;
  void CommitFrame(BYTE alpha, int distance, bool upload_surface);

  static constexpr wchar_t kClassName[] = L"SonaraTrackBannerWindow";
  static constexpr UINT_PTR kAnimTimerId = 1;
  static constexpr UINT kAnimIntervalMs = USER_TIMER_MINIMUM;
  static constexpr UINT kCmdResetPos = 2001;
  static constexpr UINT kCmdHide = 2002;

  HWND hwnd_ = nullptr;
  FullscreenOverlay overlay_{FullscreenOverlay::Kind::kBanner};
  ULONG_PTR gdiplus_token_ = 0;
  bool gdiplus_ready_ = false;
  bool class_registered_ = false;
  bool destroying_ = false;
  bool timer_active_ = false;
  UINT timer_interval_ms_ = 0;
  bool dragging_ = false;
  POINT drag_origin_{};

  Config cfg_;
  std::wstring title_;
  std::wstring artist_;
  bool preview_run_ = false;

  Phase phase_ = Phase::kHidden;
  ULONGLONG phase_start_ms_ = 0;

  int base_x_ = -1;
  int base_y_ = -1;
  bool has_saved_pos_ = false;
  POINT saved_position_{};
  int win_w_ = 208;
  int win_h_ = 204;

  // Cached 32bpp premultiplied DIB built ONCE per track/style change.
  // Fade frames reuse these pixels without rerunning GDI+ or DirectWrite.
  HDC surface_dc_ = nullptr;
  HBITMAP surface_dib_ = nullptr;
  HGDIOBJ surface_old_bmp_ = nullptr;
  bool surface_uploaded_ = false;
  BYTE last_alpha_ = 0;
  int last_distance_ = 0;

  struct TextEngine;
  struct FontFace;
  std::unique_ptr<TextEngine> text_engine_;
  std::unique_ptr<FontFace> primary_font_;
  std::unique_ptr<FontFace> cjk_font_;
  Gdiplus::Bitmap* cover_bitmap_ = nullptr;
  std::unique_ptr<Gdiplus::Bitmap> scaled_cover_;

  const FontFace* FontFaceFor(bool cjk);
};

#endif  // RUNNER_TRACK_BANNER_WINDOW_H_
