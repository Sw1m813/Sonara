#ifndef RUNNER_DESKTOP_LYRICS_WINDOW_H_
#define RUNNER_DESKTOP_LYRICS_WINDOW_H_

#include <windows.h>

#include <functional>
#include <string>

// Independent Win32 layered transparent topmost desktop lyrics window.
// Stays visible when the main Flutter window is minimized or hidden to tray.
// Uses GDI+ with per-pixel alpha UpdateLayeredWindow for crisp antialiased text
// over any light/dark wallpaper, and supports click-through locking.
class DesktopLyricsWindow {
 public:
  using StateCallback = std::function<void(bool visible, bool locked)>;

  explicit DesktopLyricsWindow(StateCallback on_state_changed = nullptr);
  ~DesktopLyricsWindow();

  DesktopLyricsWindow(const DesktopLyricsWindow&) = delete;
  DesktopLyricsWindow& operator=(const DesktopLyricsWindow&) = delete;

  bool Create();
  void Destroy();

  void SetVisible(bool visible);
  bool IsVisible() const { return visible_; }

  void SetLocked(bool locked);
  bool IsLocked() const { return locked_; }

  void UpdateLyrics(const std::wstring& primary,
                    const std::wstring& translation,
                    bool playing);
  void Configure(double font_size, bool show_translation,
                 uint32_t text_argb, uint32_t accent_argb);

 private:
  static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wp,
                                  LPARAM lp) noexcept;
  LRESULT HandleMessage(UINT msg, WPARAM wp, LPARAM lp) noexcept;

  void Render();
  void LoadPosition();
  void SavePosition();
  void ShowContextMenu(POINT screen_pt);
  void NotifyState();
  void ApplyExtendedStyles();

  static constexpr wchar_t kClassName[] = L"SonaraDesktopLyricsWindow";
  static constexpr UINT kCmdToggleLock = 1001;
  static constexpr UINT kCmdHide = 1002;

  HWND hwnd_ = nullptr;
  ULONG_PTR gdiplus_token_ = 0;
  bool gdiplus_ready_ = false;
  bool class_registered_ = false;

  bool visible_ = false;
  bool locked_ = false;
  bool hovered_ = false;
  bool tracking_mouse_ = false;
  bool playing_ = false;
  bool show_translation_ = true;
  bool has_saved_pos_ = false;
  bool destroying_ = false;

  std::wstring primary_ = L"Sonara";
  std::wstring translation_;
  double font_size_ = 28.0;
  uint32_t text_argb_ = 0xFFFFFFFF;
  uint32_t accent_argb_ = 0xFFFF7A59;

  int win_x_ = -1;
  int win_y_ = -1;
  int win_w_ = 760;
  int win_h_ = 110;

  StateCallback on_state_changed_;
};

#endif  // RUNNER_DESKTOP_LYRICS_WINDOW_H_
