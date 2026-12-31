// Build this file alone. The private desktop and in-memory coordinates keep
// the tests independent of the user's foreground window and Sonara settings.
#include <windows.h>

#include <cassert>
#include <cstdio>
#include <cstring>
#include <map>
#include <string>

namespace {
std::map<std::wstring, DWORD> settings;
UINT test_dpi = 96;
HWND test_foreground = nullptr;

LSTATUS OpenSettings() { return ERROR_SUCCESS; }

LSTATUS ReadSetting(const wchar_t* name, DWORD* type, BYTE* data, DWORD* size) {
  auto entry = settings.find(name);
  if (entry == settings.end()) return ERROR_FILE_NOT_FOUND;
  assert(*size == sizeof(DWORD));
  *type = REG_DWORD;
  std::memcpy(data, &entry->second, sizeof(DWORD));
  return ERROR_SUCCESS;
}

void WriteSetting(const wchar_t* name, const BYTE* data) {
  std::memcpy(&settings[name], data, sizeof(DWORD));
}
}  // namespace

#define RegOpenKeyExW(...) OpenSettings()
#define RegCreateKeyExW(...) OpenSettings()
#define RegCloseKey(key) (void)(key)
#define RegDeleteValueW(key, name) settings.erase(name)
#define RegQueryValueExW(key, name, zero, type, data, size) \
  ReadSetting(name, type, data, size)
#define RegSetValueExW(key, name, zero, type, data, size) WriteSetting(name, data)
#define GetDpiForWindow(hwnd) test_dpi
#define GetForegroundWindow() test_foreground
#include "../runner/track_banner_window.cpp"

struct TrackBannerWindowTest {
  using Window = TrackBannerWindow;
  using Direction = Window::Direction;
  using Animation = Window::Animation;
  using Phase = Window::Phase;

  static void Run() {
    Window window;
    Window::Config cfg;
    assert(cfg.position_locked && cfg.animation == Animation::kPop &&
           cfg.direction == Direction::kRight);
    settings[kRegBannerX] = 40;
    settings[kRegBannerY] = 50;
    window.ResetPosition();
    assert(settings.empty() && !window.hwnd_);

    window.Trigger(L"Preview", L"Artist", true);
    const HWND hwnd = window.hwnd_;
    assert(hwnd && window.surface_uploaded_ && IsWindowVisible(hwnd));
    auto check_lock = [&](bool locked) {
      const auto style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
      assert((style & WS_EX_NOACTIVATE) && (style & WS_EX_TOPMOST));
      assert(((style & WS_EX_TRANSPARENT) != 0) == locked);
      assert(SendMessageW(hwnd, WM_NCHITTEST, 0, 0) ==
             (locked ? HTTRANSPARENT : HTCAPTION));
      assert(SendMessageW(hwnd, WM_MOUSEACTIVATE, 0, 0) == MA_NOACTIVATE);
      RECT rect{};
      assert(GetWindowRect(hwnd, &rect));
      const POINT art{(rect.left + rect.right) / 2,
                      rect.top + (rect.bottom - rect.top) / 4};
      assert((WindowFromPoint(art) == hwnd) == !locked);
    };
    auto finish_phase = [&]() {
      window.phase_start_ms_ -= 20000;
      window.TickAnimation();
    };
    auto check_position = [&](int x, int y) {
      RECT rect{};
      assert(GetWindowRect(hwnd, &rect));
      assert(rect.left == x && rect.top == y);
    };
    check_lock(true);
    finish_phase();
    assert(window.phase_ == Phase::kHold && window.timer_interval_ms_ == 4500);
    cfg.position_locked = false;
    window.Configure(cfg);
    check_lock(false);
    assert(window.timer_interval_ms_ == 10000);
    cfg.position_locked = true;
    window.Configure(cfg);
    assert(window.timer_interval_ms_ == 4500);
    cfg.position_locked = false;
    window.Configure(cfg);

    // A click midway through the entrance must neither jump on mouse-down
    // nor overwrite the default anchor on mouse-up.
    const int anchor_x = window.base_x_;
    const int anchor_y = window.base_y_;
    window.Trigger(L"Preview", L"Artist", true);
    window.CommitFrame(140, 18, true);
    check_position(anchor_x + 18, anchor_y);
    SendMessageW(hwnd, WM_ENTERSIZEMOVE, 0, 0);
    check_position(anchor_x + 18, anchor_y);
    SendMessageW(hwnd, WM_EXITSIZEMOVE, 0, 0);
    check_position(anchor_x, anchor_y);
    assert(!window.has_saved_pos_ && settings.empty());

    // Grab even a fading preview. Artwork and DPI updates during a native
    // move loop must not return it to the old saved or default position.
    finish_phase();
    assert(window.phase_ == Phase::kFadeOut);
    SendMessageW(hwnd, WM_ENTERSIZEMOVE, 0, 0);
    finish_phase();
    assert(window.dragging_ && !window.timer_active_ && window.last_alpha_ == 255);
    assert(SetWindowPos(hwnd, nullptr, 100, 120, 0, 0,
                        SWP_NOACTIVATE | SWP_NOSIZE | SWP_NOZORDER));
    window.SetCoverBytes(nullptr, 0);
    check_position(100, 120);
    test_dpi = 144;
    RECT suggested{120, 140, 432, 446};
    SendMessageW(hwnd, WM_DPICHANGED, MAKELONG(144, 144),
                 reinterpret_cast<LPARAM>(&suggested));
    check_position(120, 140);
    assert(window.win_w_ == 312 && window.win_h_ == 306);
    SendMessageW(hwnd, WM_EXITSIZEMOVE, 0, 0);
    assert(window.timer_interval_ms_ == 10000 && window.phase_ == Phase::kHold);
    assert(settings.at(kRegBannerX) == 120 && settings.at(kRegBannerY) == 140);
    window.Hide();
    {
      Window restored;
      restored.LoadPosition();
      assert(restored.has_saved_pos_ && restored.saved_position_.x == 120 &&
             restored.saved_position_.y == 140);
    }

    cfg.enabled = true;
    window.Configure(cfg);
    window.Trigger(L"Track", L"Artist", false);
    finish_phase();
    assert(window.timer_interval_ms_ == 4500);
    check_position(120, 140);
    cfg.always_show = true;
    window.Configure(cfg);
    assert(!window.timer_active_);
    SendMessageW(hwnd, WM_ENTERSIZEMOVE, 0, 0);
    assert(SetWindowPos(hwnd, nullptr, 140, 160, 0, 0,
                        SWP_NOACTIVATE | SWP_NOSIZE | SWP_NOZORDER));
    window.Trigger(L"Next", L"Artist", false);
    SendMessageW(hwnd, WM_EXITSIZEMOVE, 0, 0);
    assert(!window.timer_active_);
    check_position(140, 160);

    // Both fades and directional entrances share the same anchor.
    auto check_motion = [&](Direction direction, int dx, int dy) {
      cfg.direction = direction;
      window.Configure(cfg);
      window.CommitFrame(128, 24, true);
      check_position(140 + dx, 160 + dy);
      window.CommitFrame(255, 0, false);
      check_position(140, 160);
    };
    check_motion(Direction::kTop, 0, -24);
    check_motion(Direction::kBottom, 0, 24);
    check_motion(Direction::kLeft, -24, 0);
    check_motion(Direction::kRight, 24, 0);
    cfg.animation = Animation::kFade;
    check_motion(Direction::kTop, 0, 0);
    check_motion(Direction::kRight, 0, 0);

    MONITORINFO monitor{};
    monitor.cbSize = sizeof(monitor);
    assert(GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTOPRIMARY),
                           &monitor));
    const RECT screen = monitor.rcMonitor;
    test_foreground = CreateWindowExW(
        WS_EX_NOACTIVATE, L"STATIC", L"", WS_POPUP, screen.left, screen.top,
        screen.right - screen.left, screen.bottom - screen.top, nullptr,
        nullptr, GetModuleHandleW(nullptr), nullptr);
    assert(test_foreground);
    ShowWindow(test_foreground, SW_SHOWNOACTIVATE);
    window.overlay_.Refresh(false);
    check_lock(true);
    DestroyWindow(test_foreground);
    test_foreground = nullptr;
    window.overlay_.Refresh(false);
    check_lock(false);

    // Dropping over the taskbar or a screen edge clamps the persisted point.
    const RECT work = monitor.rcWork;
    SendMessageW(hwnd, WM_ENTERSIZEMOVE, 0, 0);
    assert(SetWindowPos(hwnd, nullptr, work.right - window.win_w_ + 10,
                        work.bottom - window.win_h_ + 10, 0, 0,
                        SWP_NOACTIVATE | SWP_NOSIZE | SWP_NOZORDER));
    SendMessageW(hwnd, WM_EXITSIZEMOVE, 0, 0);
    check_position(work.right - window.win_w_, work.bottom - window.win_h_);
    assert(settings.at(kRegBannerX) == static_cast<DWORD>(window.base_x_));
    assert(settings.at(kRegBannerY) == static_cast<DWORD>(window.base_y_));

    window.ResetPosition();
    assert(settings.empty());
    check_position(monitor.rcWork.right - window.win_w_ - 48,
                   monitor.rcWork.top + 48);
    window.Hide();
    assert(!window.timer_active_ && !IsWindowVisible(hwnd));
  }
};

int main() {
  const HDESK original = GetThreadDesktop(GetCurrentThreadId());
  const auto name = L"SonaraBannerTest" + std::to_wstring(GetCurrentProcessId());
  HDESK isolated = CreateDesktopW(name.c_str(), nullptr, nullptr, 0, GENERIC_ALL, nullptr);
  if (!isolated || !SetThreadDesktop(isolated)) return 4;
  TrackBannerWindowTest::Run();
  if (!SetThreadDesktop(original) || !CloseDesktop(isolated)) return 5;
  std::puts("track_banner_window_test: ok");
}
