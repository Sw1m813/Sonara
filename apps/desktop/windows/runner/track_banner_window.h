#ifndef RUNNER_TRACK_BANNER_WINDOW_H_
#define RUNNER_TRACK_BANNER_WINDOW_H_

#include <windows.h>

#include <cstdint>
#include <memory>
#include <string>

namespace Gdiplus {
class Bitmap;
}

// Forza Horizon Radio-style floating track change banner (Win32 layered topmost
// window). Fades & slides in on track change, holds for a configurable duration
// with a sleek countdown sweep, then fades out — or stays pinned when
// always_show is enabled. Supports DirectWrite custom/system fonts and drag-to-
// reposition (persisted in HKCU).
class TrackBannerWindow {
 public:
  struct Config {
    bool enabled = false;
    bool always_show = false;
    bool show_title = true;
    bool show_artist = true;
    bool locked = false;
    double duration_sec = 4.5;
    uint32_t bg_argb = 0xFF18181B;
    uint32_t border_argb = 0x2EFFFFFF;
    uint32_t text_argb = 0xFFF7F7F8;
    uint32_t secondary_argb = 0xFFA1A1AA;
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
               bool preview);
  void SetCoverBytes(const uint8_t* data, size_t len);
  void Hide();

 private:
  enum class Phase { kHidden = 0, kFadeIn, kHold, kFadeOut };

  static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wp,
                                  LPARAM lp) noexcept;
  LRESULT HandleMessage(UINT msg, WPARAM wp, LPARAM lp) noexcept;

  bool Create();
  bool EnsureTextEngine();
  void ApplyExtendedStyles();
  void LoadPosition();
  void SavePosition();
  void ResetPosition();
  void ClearCoverBitmap();
  void ClearFontCache();
  void ReleaseSurface();
  void StartTimer(UINT interval_ms);
  void StopTimer();
  void TickAnimation();
  bool RebuildSurface();
  void CommitFrame(BYTE alpha, int offset_x, bool upload_surface);

  static constexpr wchar_t kClassName[] = L"SonaraTrackBannerWindow";
  static constexpr UINT_PTR kAnimTimerId = 1;
  static constexpr UINT kAnimIntervalMs = 24;
  static constexpr UINT kCmdResetPos = 2001;
  static constexpr UINT kCmdHide = 2002;

  HWND hwnd_ = nullptr;
  ULONG_PTR gdiplus_token_ = 0;
  bool gdiplus_ready_ = false;
  bool class_registered_ = false;
  bool destroying_ = false;
  bool timer_active_ = false;
  UINT timer_interval_ms_ = 0;
  bool dragging_ = false;

  Config cfg_;
  std::wstring title_;
  std::wstring artist_;
  bool preview_run_ = false;

  Phase phase_ = Phase::kHidden;
  ULONGLONG phase_start_ms_ = 0;

  int base_x_ = -1;
  int base_y_ = -1;
  bool has_saved_pos_ = false;
  int win_w_ = 340;
  int win_h_ = 82;

  // Cached 32bpp premultiplied DIB built ONCE per track/style change.
  // Fade-in/out only updates DWM alpha + position with hdcSrc=nullptr (zero
  // GDI+/DirectWrite/bitmap upload work under heavy foreground load).
  HDC surface_dc_ = nullptr;
  HBITMAP surface_dib_ = nullptr;
  HGDIOBJ surface_old_bmp_ = nullptr;
  bool surface_uploaded_ = false;
  BYTE last_alpha_ = 0;
  int last_offset_x_ = 0;

  struct TextEngine;
  struct FontFace;
  std::unique_ptr<TextEngine> text_engine_;
  std::unique_ptr<FontFace> primary_font_;
  std::unique_ptr<FontFace> cjk_font_;
  Gdiplus::Bitmap* cover_bitmap_ = nullptr;

  const FontFace* FontFaceFor(bool cjk);
};

#endif  // RUNNER_TRACK_BANNER_WINDOW_H_
