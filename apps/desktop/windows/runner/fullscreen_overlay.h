#ifndef RUNNER_FULLSCREEN_OVERLAY_H_
#define RUNNER_FULLSCREEN_OVERLAY_H_

#include <windows.h>

// The two independent layered windows live on the runner's UI thread.
// A foreground change can put a borderless game above even WS_EX_TOPMOST
// windows. Restore the affected window without activating it or its owner.
class FullscreenOverlay {
 public:
  enum class Kind { kLyrics, kBanner };
  explicit FullscreenOverlay(Kind kind)
      : window_(windows_[static_cast<int>(kind)]) {}

  void Show(HWND hwnd, bool locked) {
    if (!window_) {
      window_ = hwnd;
      if (!hook_) {
        hook_ = SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND,
                                nullptr, ForegroundChanged, 0, 0,
                                WINEVENT_OUTOFCONTEXT);
      }
      // Games can enter fullscreen or change Z order without changing focus.
      // This also covers systems where foreground notifications are unavailable.
      SetTimer(hwnd, kCheckTimer, 700, nullptr);
    }
    Refresh(locked, true);
  }

  void Stop() {
    if (!window_) return;
    KillTimer(window_, kCheckTimer);
    window_ = nullptr;
    fullscreen_ = false;
    if (hook_ && !windows_[0] && !windows_[1]) {
      UnhookWinEvent(hook_);
      hook_ = nullptr;
    }
  }

  bool fullscreen() const { return fullscreen_; }

  bool HandleMessage(UINT msg, WPARAM wp, bool locked) {
    if (msg != kRefresh && !(msg == WM_TIMER && wp == kCheckTimer)) {
      return false;
    }
    Refresh(locked);
    return true;
  }

  void Refresh(bool locked, bool show = false) {
    if (!window_) return;
    const HWND foreground = GetForegroundWindow();
    fullscreen_ = CoversMonitor(foreground);
    const LONG_PTR style = GetWindowLongPtrW(window_, GWL_EXSTYLE);
    const bool pass_through = locked || fullscreen_;
    const bool change_style = pass_through != ((style & WS_EX_TRANSPARENT) != 0);
    if (change_style) {
      SetWindowLongPtrW(window_, GWL_EXSTYLE,
                        style ^ static_cast<LONG_PTR>(WS_EX_TRANSPARENT));
    }

    // Never alternate the two overlays at the front of the Z order.
    const bool raise = show || !(style & WS_EX_TOPMOST) ||
                       (fullscreen_ && IsAbove(foreground));
    if (!raise && !change_style) return;
    UINT flags = SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER;
    if (show) flags |= SWP_SHOWWINDOW;
    if (!raise) flags |= SWP_NOZORDER;
    if (change_style) flags |= SWP_FRAMECHANGED;
    SetWindowPos(window_, HWND_TOPMOST, 0, 0, 0, 0, flags);
  }

 private:
  static constexpr UINT_PTR kCheckTimer = 2;
  static constexpr UINT kRefresh = WM_APP + 18;
  static inline thread_local HWND windows_[2] = {};
  static inline thread_local HWINEVENTHOOK hook_ = nullptr;
  HWND& window_;
  bool fullscreen_ = false;

  static void CALLBACK ForegroundChanged(HWINEVENTHOOK, DWORD, HWND, LONG, LONG,
                                         DWORD, DWORD) {
    for (HWND hwnd : windows_) {
      if (hwnd) PostMessageW(hwnd, kRefresh, 0, 0);
    }
  }

  bool CoversMonitor(HWND foreground) const {
    if (!foreground || foreground == window_ ||
        foreground == GetDesktopWindow() || foreground == GetShellWindow() ||
        !IsWindowVisible(foreground) || IsIconic(foreground)) {
      return false;
    }
    MONITORINFO info{};
    info.cbSize = sizeof(info);
    RECT client{};
    if (!GetMonitorInfoW(MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST),
                         &info) ||
        !GetClientRect(foreground, &client)) {
      return false;
    }
    // A maximized window with a title bar should still allow dragging.
    MapWindowPoints(foreground, nullptr, reinterpret_cast<POINT*>(&client), 2);
    const RECT& screen = info.rcMonitor;
    return client.left <= screen.left && client.top <= screen.top &&
           client.right >= screen.right && client.bottom >= screen.bottom;
  }

  bool IsAbove(HWND foreground) const {
    // Bound traversal in case other processes reorder windows while we check.
    HWND above = window_;
    for (int i = 0; i < 128; ++i) {
      above = GetWindow(above, GW_HWNDPREV);
      if (!above) break;
      if (above == foreground) return true;
    }
    return false;
  }
};

#endif  // RUNNER_FULLSCREEN_OVERLAY_H_
