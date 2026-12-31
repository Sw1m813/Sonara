#include "flutter_window.h"

#include <commctrl.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <shellapi.h>
#include <windowsx.h>

#include <algorithm>
#include <cwchar>
#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"
#include "utils.h"
#include "window_frame.h"

namespace {

// Callback message and id of the tray icon.
constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kRoomCaptureDoneMessage = WM_APP + 2;
constexpr UINT kTrayId = 1;

// Moving or resizing sends a stream of messages; the frame is written to disk
// once they've stopped for this long (and when the window is destroyed).
constexpr UINT_PTR kSaveFrameTimer = 1;
constexpr UINT kSaveFrameDelayMs = 500;

// Sent to top-level windows when Explorer restarts; tray icons must be re-added.
const UINT kTaskbarCreated = RegisterWindowMessage(L"TaskbarCreated");

std::wstring Utf16FromUtf8(const std::string& s) {
  if (s.empty()) return std::wstring();
  const int n = MultiByteToWideChar(CP_UTF8, 0, s.data(),
                                    static_cast<int>(s.size()), nullptr, 0);
  std::wstring out(n, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                      out.data(), n);
  return out;
}

const flutter::EncodableValue* Lookup(const flutter::EncodableMap& map,
                                      const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  return it == map.end() ? nullptr : &it->second;
}

UINT VirtualKeyForId(const std::string& key) {
  if (key.size() == 1) {
    char c = key[0];
    if ((c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')) {
      return static_cast<UINT>(c);
    }
  }
  if (key == "Space") return VK_SPACE;
  if (key == "ArrowUp") return VK_UP;
  if (key == "ArrowDown") return VK_DOWN;
  if (key == "ArrowLeft") return VK_LEFT;
  if (key == "ArrowRight") return VK_RIGHT;
  if (key == "F1") return VK_F1;
  if (key == "F2") return VK_F2;
  if (key == "F3") return VK_F3;
  if (key == "F4") return VK_F4;
  if (key == "F5") return VK_F5;
  if (key == "F6") return VK_F6;
  if (key == "F7") return VK_F7;
  if (key == "F8") return VK_F8;
  if (key == "F9") return VK_F9;
  if (key == "F10") return VK_F10;
  if (key == "F11") return VK_F11;
  if (key == "F12") return VK_F12;
  if (key == "Minus") return VK_OEM_MINUS;
  if (key == "Equal") return VK_OEM_PLUS;
  if (key == "BracketLeft") return VK_OEM_4;
  if (key == "BracketRight") return VK_OEM_6;
  if (key == "Semicolon") return VK_OEM_1;
  if (key == "Quote") return VK_OEM_7;
  if (key == "Comma") return VK_OEM_COMMA;
  if (key == "Period") return VK_OEM_PERIOD;
  if (key == "Slash") return VK_OEM_2;
  return 0;
}

void AssignString(const flutter::EncodableMap& map, const char* key,
                  std::wstring& out) {
  if (const auto* v = Lookup(map, key)) {
    if (const auto* str = std::get_if<std::string>(v)) {
      out = Utf16FromUtf8(*str);
    }
  }
}

std::wstring TruncateUtf16(std::wstring text, size_t max_chars) {
  if (text.size() <= max_chars) return text;
  if (max_chars <= 3) {
    size_t len = max_chars;
    if (len > 0 && IS_HIGH_SURROGATE(text[len - 1])) len--;
    return text.substr(0, len);
  }
  size_t len = max_chars - 3;
  if (len > 0 && IS_HIGH_SURROGATE(text[len - 1])) len--;
  text.resize(len);
  text.append(L"...");
  return text;
}

// Windows Registry Run key for per-user launch at login (no admin required).
constexpr wchar_t kAutoStartSubkey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr wchar_t kAutoStartValueName[] = L"Sonara";

std::wstring GetCurrentExePath() {
  std::wstring path(MAX_PATH, L'\0');
  for (;;) {
    const DWORD len = ::GetModuleFileNameW(
        nullptr, path.data(), static_cast<DWORD>(path.size()));
    if (len == 0) return {};
    if (len < path.size()) {
      path.resize(len);
      return path;
    }
    if (path.size() >= 32768) return {};
    path.resize(path.size() * 2);
  }
}

void ReadAutoStart(bool* enabled, bool* minimized) {
  *enabled = false;
  *minimized = false;
  HKEY key = nullptr;
  if (::RegOpenKeyExW(HKEY_CURRENT_USER, kAutoStartSubkey, 0, KEY_QUERY_VALUE,
                      &key) != ERROR_SUCCESS) {
    return;
  }
  DWORD type = 0;
  DWORD bytes = 0;
  if (::RegQueryValueExW(key, kAutoStartValueName, nullptr, &type, nullptr,
                         &bytes) == ERROR_SUCCESS &&
      (type == REG_SZ || type == REG_EXPAND_SZ) && bytes >= sizeof(wchar_t)) {
    std::wstring val(bytes / sizeof(wchar_t), L'\0');
    if (::RegQueryValueExW(key, kAutoStartValueName, nullptr, &type,
                           reinterpret_cast<BYTE*>(val.data()),
                           &bytes) == ERROR_SUCCESS) {
      while (!val.empty() && val.back() == L'\0') val.pop_back();
      if (!val.empty()) {
        *enabled = true;
        *minimized = val.find(L"--minimized") != std::wstring::npos;
      }
    }
  }
  ::RegCloseKey(key);
}

bool WriteAutoStart(bool enabled, bool minimized) {
  HKEY key = nullptr;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, kAutoStartSubkey, 0, nullptr,
                        REG_OPTION_NON_VOLATILE, KEY_SET_VALUE, nullptr, &key,
                        nullptr) != ERROR_SUCCESS) {
    return false;
  }
  LONG status = ERROR_SUCCESS;
  if (enabled) {
    const std::wstring exe = GetCurrentExePath();
    if (exe.empty()) {
      ::RegCloseKey(key);
      return false;
    }
    std::wstring cmd = L"\"" + exe + L"\"";
    if (minimized) cmd += L" --minimized";
    const DWORD bytes = static_cast<DWORD>((cmd.size() + 1) * sizeof(wchar_t));
    status = ::RegSetValueExW(key, kAutoStartValueName, 0, REG_SZ,
                              reinterpret_cast<const BYTE*>(cmd.c_str()),
                              bytes);
  } else {
    status = ::RegDeleteValueW(key, kAutoStartValueName);
    if (status == ERROR_FILE_NOT_FOUND) status = ERROR_SUCCESS;
  }
  ::RegCloseKey(key);
  return status == ERROR_SUCCESS;
}

std::wstring FormatTrackText(const MediaPlaybackState& state,
                             size_t max_chars) {
  if (!state.active || state.title.empty()) return L"Sonara";
  std::wstring full = state.artist.empty()
                          ? state.title
                          : state.title + L" - " + state.artist;
  return TruncateUtf16(std::move(full), max_chars);
}

// Win32 menu strings treat a single '&' as an accelerator prefix.
std::wstring EscapeMenuText(const std::wstring& text) {
  std::wstring out;
  out.reserve(text.size());
  for (wchar_t ch : text) {
    if (ch == L'&') out.push_back(L'&');
    out.push_back(ch);
  }
  return out;
}

// Thickness of the resize frame, in physical pixels. With the title bar
// removed the window keeps this frame on the left, right and bottom; along the
// top it's emulated in WM_NCHITTEST.
int FrameThickness(HWND hwnd) {
  const UINT dpi = GetDpiForWindow(hwnd);
  return GetSystemMetricsForDpi(SM_CYFRAME, dpi) +
         GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
}

// The Flutter view covers the whole client area, so it gets hit tests first.
// Along the top edge it passes them through to the top-level window, which
// answers HTTOP and friends so the edge resizes like a normal title bar.
LRESULT CALLBACK ViewProc(HWND hwnd, UINT message, WPARAM wparam,
                          LPARAM lparam, UINT_PTR, DWORD_PTR) {
  if (message == WM_NCHITTEST) {
    HWND top = GetAncestor(hwnd, GA_ROOT);
    if (!IsZoomed(top)) {
      POINT pt{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      ScreenToClient(top, &pt);
      if (pt.y < FrameThickness(top)) return HTTRANSPARENT;
    }
  }
  return DefSubclassProc(hwnd, message, wparam, lparam);
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool start_minimized)
    : project_(project),
      start_minimized_(start_minimized),
      hidden_(start_minimized) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  HWND view = flutter_controller_->view()->GetNativeWindow();
  SetChildContent(view);
  SetWindowSubclass(view, ViewProc, 1, 0);
  taskbar_controls_ = std::make_unique<TaskbarControls>(GetHandle());
  media_session_ = std::make_unique<WindowsMediaSession>(
      GetHandle(), flutter_controller_->engine()->messenger(),
      [this](const MediaPlaybackState& state) { OnPlaybackStateChanged(state); });
  notifications_ = std::make_unique<WindowsNotifications>(
      flutter_controller_->engine()->messenger());
  web_sign_in_ = std::make_unique<WebSignInHost>(
      flutter_controller_->engine()->messenger(), GetHandle());

  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "yesplaymusic/window",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HWND hwnd = GetHandle();
        const std::string& method = call.method_name();
        if (method == "setAppIcon") {
          const auto* id = std::get_if<int32_t>(call.arguments());
          if (!id || *id < 1 || *id > 12) {
            result->Error("invalid_icon");
            return;
          }
          const int resource = *id == 3 ? IDI_APP_ICON : 200 + *id;
          auto load = [resource](int size) {
            return static_cast<HICON>(LoadImage(GetModuleHandle(nullptr),
                MAKEINTRESOURCE(resource), IMAGE_ICON, size, size, LR_SHARED));
          };
          HICON small_icon = load(GetSystemMetrics(SM_CXSMICON));
          HICON large_icon = load(GetSystemMetrics(SM_CXICON));
          if (!small_icon || !large_icon) {
            result->Error("missing_icon");
            return;
          }
          selected_icon_ = small_icon;
          SendMessage(hwnd, WM_SETICON, ICON_BIG, reinterpret_cast<LPARAM>(large_icon));
          SendMessage(hwnd, WM_SETICON, ICON_SMALL, reinterpret_cast<LPARAM>(small_icon));
          if (tray_added_) {
            NOTIFYICONDATA nid = {sizeof(nid)};
            nid.hWnd = hwnd;
            nid.uID = kTrayId;
            nid.uFlags = NIF_ICON;
            nid.hIcon = small_icon;
            Shell_NotifyIcon(NIM_MODIFY, &nid);
          }
        } else if (method == "startDrag") {
          // Hands the drag to Windows, which also does Aero Snap.
          ReleaseCapture();
          SendMessage(hwnd, WM_SYSCOMMAND, SC_MOVE | HTCAPTION, 0);
        } else if (method == "zoom") {
          ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE);
        } else if (method == "minimize") {
          ShowWindow(hwnd, SW_MINIMIZE);
        } else if (method == "close") {
          // Same path as Alt+F4, so minimize-to-tray etc. still apply.
          PostMessage(hwnd, WM_CLOSE, 0, 0);
        } else if (method == "prefs") {
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            AssignString(*args, "show", tray_show_label_);
            AssignString(*args, "quit", tray_quit_label_);
            AssignString(*args, "play", tray_play_label_);
            AssignString(*args, "pause", tray_pause_label_);
            AssignString(*args, "prev", tray_prev_label_);
            AssignString(*args, "next", tray_next_label_);
            AssignString(*args, "like", tray_like_label_);
            AssignString(*args, "unlike", tray_unlike_label_);
            AssignString(*args, "shuffle", tray_shuffle_label_);
            AssignString(*args, "repeat", tray_repeat_label_);
            AssignString(*args, "repeatOne", tray_repeat_one_label_);
            if (taskbar_controls_) {
              taskbar_controls_->UpdateLabels(TaskbarLabels{
                  tray_prev_label_, tray_play_label_, tray_pause_label_,
                  tray_next_label_, tray_like_label_, tray_unlike_label_,
              });
            }
            const auto* keep = Lookup(*args, "keepRunning");
            const auto* on = keep ? std::get_if<bool>(keep) : nullptr;
            SetKeepRunning(on && *on);
          }
        } else if (method == "state") {
          result->Success(flutter::EncodableValue(flutter::EncodableMap{
              {flutter::EncodableValue("maximized"),
               flutter::EncodableValue(maximized_)},
              {flutter::EncodableValue("minimized"),
               flutter::EncodableValue(minimized_)},
              {flutter::EncodableValue("hidden"),
               flutter::EncodableValue(hidden_)},
              {flutter::EncodableValue("active"),
               flutter::EncodableValue(active_)},
          }));
          return;
        } else if (method == "getAutoStart") {
          bool enabled = false;
          bool minimized = false;
          ReadAutoStart(&enabled, &minimized);
          result->Success(flutter::EncodableValue(flutter::EncodableMap{
              {flutter::EncodableValue("enabled"),
               flutter::EncodableValue(enabled)},
              {flutter::EncodableValue("minimized"),
               flutter::EncodableValue(minimized)},
          }));
          return;
        } else if (method == "setAutoStart") {
          bool enabled = false;
          bool minimized = false;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            if (const auto* e = Lookup(*args, "enabled")) {
              if (const auto* b = std::get_if<bool>(e)) enabled = *b;
            }
            if (const auto* m = Lookup(*args, "minimized")) {
              if (const auto* b = std::get_if<bool>(m)) minimized = *b;
            }
          }
          const bool ok = WriteAutoStart(enabled, minimized);
          result->Success(flutter::EncodableValue(ok));
          return;
        } else if (method == "setMiniMode") {
          bool enabled = mini_mode_;
          bool always_on_top = mini_always_on_top_;
          int req_w = 380;
          int req_h = 104;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            if (const auto* e = Lookup(*args, "enabled")) {
              if (const auto* b = std::get_if<bool>(e)) enabled = *b;
            }
            if (const auto* p = Lookup(*args, "alwaysOnTop")) {
              if (const auto* b = std::get_if<bool>(p)) always_on_top = *b;
            }
            if (const auto* wv = Lookup(*args, "width")) {
              if (const auto* i = std::get_if<int32_t>(wv)) req_w = *i;
              else if (const auto* d = std::get_if<double>(wv)) req_w = static_cast<int>(*d);
            }
            if (const auto* hv = Lookup(*args, "height")) {
              if (const auto* i = std::get_if<int32_t>(hv)) req_h = *i;
              else if (const auto* d = std::get_if<double>(hv)) req_h = static_cast<int>(*d);
            }
          }
          const UINT dpi = FlutterDesktopGetDpiForMonitor(
              MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST));
          if (enabled) {
            if (!mini_mode_) {
              normal_maximized_ = IsZoomed(hwnd) != FALSE;
              if (normal_maximized_) ShowWindow(hwnd, SW_RESTORE);
              GetWindowRect(hwnd, &normal_rect_);
              has_normal_rect_ = true;
              mini_mode_ = true;
            }
            mini_always_on_top_ = always_on_top;
            const int tw = MulDiv(std::clamp(req_w, 320, 640), dpi, 96);
            const int th = MulDiv(std::clamp(req_h, 96, 220), dpi, 96);
            SetWindowPos(hwnd, mini_always_on_top_ ? HWND_TOPMOST : HWND_NOTOPMOST,
                         0, 0, tw, th, SWP_NOMOVE | SWP_FRAMECHANGED);
          } else {
            if (mini_mode_) {
              mini_mode_ = false;
              SetWindowPos(hwnd, HWND_NOTOPMOST, 0, 0, 0, 0,
                           SWP_NOMOVE | SWP_NOSIZE | SWP_FRAMECHANGED);
              if (has_normal_rect_) {
                const int nw = std::max<int>(MulDiv(1280, dpi, 96),
                                             normal_rect_.right - normal_rect_.left);
                const int nh = std::max<int>(MulDiv(800, dpi, 96),
                                             normal_rect_.bottom - normal_rect_.top);
                SetWindowPos(hwnd, HWND_NOTOPMOST, normal_rect_.left,
                             normal_rect_.top, nw, nh, SWP_FRAMECHANGED);
              }
              if (normal_maximized_) ShowWindow(hwnd, SW_MAXIMIZE);
            }
          }
          result->Success(flutter::EncodableValue(true));
          return;
        } else {
          result->NotImplemented();
          return;
        }
        result->Success();
      });

  lyrics_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "sonara/desktop_lyrics",
          &flutter::StandardMethodCodec::GetInstance());
  track_banner_ = std::make_unique<TrackBannerWindow>();
  desktop_lyrics_ = std::make_unique<DesktopLyricsWindow>(
      [this](bool visible, bool locked, DesktopLyricsWindow::Style style,
             bool has_saved_style) {
        if (!lyrics_channel_ || !flutter_controller_) return;
        lyrics_channel_->InvokeMethod(
            "onStateChanged",
            std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
                {flutter::EncodableValue("visible"),
                 flutter::EncodableValue(visible)},
                {flutter::EncodableValue("locked"),
                 flutter::EncodableValue(locked)},
                {flutter::EncodableValue("style"),
                 flutter::EncodableValue(
                     style == DesktopLyricsWindow::Style::kClassic ? "classic"
                                                                   : "card")},
                {flutter::EncodableValue("hasSavedStyle"),
                 flutter::EncodableValue(has_saved_style)},
            }));
      },
      [this](const std::string& action) {
        if (!lyrics_channel_ || !flutter_controller_) return;
        lyrics_channel_->InvokeMethod(
            "onAction",
            std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
                {flutter::EncodableValue("action"),
                 flutter::EncodableValue(action)},
            }));
      },
      [this](double fraction) {
        if (!lyrics_channel_ || !flutter_controller_) return;
        lyrics_channel_->InvokeMethod(
            "onSeek",
            std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
                {flutter::EncodableValue("fraction"),
                 flutter::EncodableValue(fraction)},
            }));
      });
  lyrics_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "canLoadFontFile") {
          const auto* path = std::get_if<std::string>(call.arguments());
          result->Success(flutter::EncodableValue(
              path && DesktopLyricsWindow::CanLoadFontFile(Utf16FromUtf8(*path))));
          return;
        }
        if (call.method_name() == "availableFontFamilies") {
          std::vector<std::wstring> candidates;
          if (const auto* list =
                  std::get_if<flutter::EncodableList>(call.arguments())) {
            for (const auto& item : *list) {
              if (const auto* name = std::get_if<std::string>(&item)) {
                candidates.push_back(Utf16FromUtf8(*name));
              }
            }
          }
          flutter::EncodableList available;
          for (const auto& name :
               DesktopLyricsWindow::AvailableFontFamilies(candidates)) {
            available.emplace_back(Utf8FromUtf16(name.c_str()));
          }
          result->Success(flutter::EncodableValue(std::move(available)));
          return;
        }
        if (call.method_name() == "installedFontFamilies") {
          flutter::EncodableList installed;
          for (const auto& name :
               DesktopLyricsWindow::InstalledFontFamilies()) {
            installed.emplace_back(Utf8FromUtf16(name.c_str()));
          }
          result->Success(flutter::EncodableValue(std::move(installed)));
          return;
        }
        if (!desktop_lyrics_) {
          result->Success();
          return;
        }
        auto read_u32 = [](const flutter::EncodableMap& m, const char* k,
                           uint32_t fallback) -> uint32_t {
          if (const auto* v = Lookup(m, k)) {
            if (const auto* i64 = std::get_if<int64_t>(v)) {
              return static_cast<uint32_t>(*i64);
            }
            if (const auto* i32 = std::get_if<int32_t>(v)) {
              return static_cast<uint32_t>(*i32);
            }
          }
          return fallback;
        };
        auto read_double = [](const flutter::EncodableMap& m, const char* k,
                              double fallback) -> double {
          if (const auto* v = Lookup(m, k)) {
            if (const auto* d = std::get_if<double>(v)) return *d;
            if (const auto* i32 = std::get_if<int32_t>(v)) return *i32;
            if (const auto* i64 = std::get_if<int64_t>(v)) {
              return static_cast<double>(*i64);
            }
          }
          return fallback;
        };

        const std::string& method = call.method_name();
        if (method == "show") {
          desktop_lyrics_->SetVisible(true);
        } else if (method == "hide") {
          desktop_lyrics_->SetVisible(false);
        } else if (method == "setHiddenForPause") {
          if (const auto* hidden = std::get_if<bool>(call.arguments())) {
            desktop_lyrics_->SetHiddenForPause(*hidden);
          }
        } else if (method == "setLocked") {
          bool locked = false;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            if (const auto* v = Lookup(*args, "locked")) {
              if (const auto* b = std::get_if<bool>(v)) locked = *b;
            }
          }
          desktop_lyrics_->SetLocked(locked);
        } else if (method == "setCover") {
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            if (const auto* v = Lookup(*args, "bytes")) {
              if (const auto* bytes = std::get_if<std::vector<uint8_t>>(v)) {
                desktop_lyrics_->SetCoverBytes(
                    bytes->empty() ? nullptr : bytes->data(), bytes->size());
              }
            }
          }
        } else if (method == "update") {
          std::wstring primary;
          std::wstring translation;
          std::wstring subtitle;
          bool playing = false;
          double song_prog = 0.0;
          double karaoke_prog = -1.0;
          std::vector<DesktopLyricsWindow::WordSlice> words;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            if (const auto* p = Lookup(*args, "primary")) {
              if (const auto* s = std::get_if<std::string>(p)) {
                primary = Utf16FromUtf8(*s);
              }
            }
            if (const auto* t = Lookup(*args, "translation")) {
              if (const auto* s = std::get_if<std::string>(t)) {
                translation = Utf16FromUtf8(*s);
              }
            }
            if (const auto* st = Lookup(*args, "subtitle")) {
              if (const auto* s = std::get_if<std::string>(st)) {
                subtitle = Utf16FromUtf8(*s);
              }
            }
            if (const auto* pl = Lookup(*args, "playing")) {
              if (const auto* b = std::get_if<bool>(pl)) playing = *b;
            }
            song_prog = read_double(*args, "songProgress", 0.0);
            karaoke_prog = read_double(*args, "karaokeProgress", -1.0);
            auto read_double_vec = [](const flutter::EncodableMap& map,
                                      const char* key) {
              std::vector<double> out;
              if (const auto* v = Lookup(map, key)) {
                if (const auto* list = std::get_if<flutter::EncodableList>(v)) {
                  out.reserve(list->size());
                  for (const auto& item : *list) {
                    if (const auto* d = std::get_if<double>(&item)) {
                      out.push_back(*d);
                    } else if (const auto* i = std::get_if<int32_t>(&item)) {
                      out.push_back(static_cast<double>(*i));
                    } else if (const auto* l = std::get_if<int64_t>(&item)) {
                      out.push_back(static_cast<double>(*l));
                    } else {
                      out.push_back(0.0);
                    }
                  }
                }
              }
              return out;
            };
            if (const auto* wt = Lookup(*args, "wordTexts")) {
              if (const auto* list = std::get_if<flutter::EncodableList>(wt)) {
                const auto fracs = read_double_vec(*args, "wordFracs");
                const auto lifts = read_double_vec(*args, "wordLifts");
                const auto glows = read_double_vec(*args, "wordGlows");
                words.reserve(list->size());
                for (size_t i = 0; i < list->size(); ++i) {
                  DesktopLyricsWindow::WordSlice ws;
                  if (const auto* s = std::get_if<std::string>(&(*list)[i])) {
                    ws.text = Utf16FromUtf8(*s);
                  }
                  if (i < fracs.size()) ws.frac = static_cast<float>(fracs[i]);
                  if (i < lifts.size()) ws.lift = static_cast<float>(lifts[i]);
                  if (i < glows.size()) ws.glow = static_cast<float>(glows[i]);
                  words.push_back(std::move(ws));
                }
              }
            }
          }
          desktop_lyrics_->UpdateLyrics(primary, translation, subtitle, playing,
                                        song_prog, karaoke_prog,
                                        std::move(words));
        } else if (method == "configure") {
          DesktopLyricsWindow::Config cfg;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            if (const auto* st = Lookup(*args, "style")) {
              if (const auto* s = std::get_if<std::string>(st)) {
                cfg.style = (*s == "classic")
                                ? DesktopLyricsWindow::Style::kClassic
                                : DesktopLyricsWindow::Style::kCard;
              }
            }
            if (const auto* al = Lookup(*args, "textAlign")) {
              if (const auto* s = std::get_if<std::string>(al)) {
                if (*s == "left") {
                  cfg.text_align = DesktopLyricsWindow::TextAlign::kLeft;
                } else if (*s == "right") {
                  cfg.text_align = DesktopLyricsWindow::TextAlign::kRight;
                } else {
                  cfg.text_align = DesktopLyricsWindow::TextAlign::kCenter;
                }
              }
            }
            cfg.font_size = read_double(*args, "fontSize", 28.0);
            if (const auto* tr = Lookup(*args, "showTranslation")) {
              if (const auto* b = std::get_if<bool>(tr)) {
                cfg.show_translation = *b;
              }
            }
            if (const auto* cv = Lookup(*args, "showCover")) {
              if (const auto* b = std::get_if<bool>(cv)) cfg.show_cover = *b;
            }
            if (const auto* pg = Lookup(*args, "showProgress")) {
              if (const auto* b = std::get_if<bool>(pg)) cfg.show_progress = *b;
            }
            if (const auto* bf = Lookup(*args, "boldFont")) {
              if (const auto* b = std::get_if<bool>(bf)) cfg.bold_font = *b;
            }
            if (const auto* ts = Lookup(*args, "textStroke")) {
              if (const auto* b = std::get_if<bool>(ts)) cfg.text_stroke = *b;
            }
            cfg.width_scale = read_double(*args, "widthScale", 1.0);
            cfg.bg_argb = read_u32(*args, "bgArgb", 0xFF18181B);
            cfg.bg_opacity = read_double(*args, "bgOpacity", 0.88);
            cfg.border_argb = read_u32(*args, "borderArgb", 0x26FFFFFF);
            cfg.text_argb = read_u32(*args, "textArgb", 0xFFF7F7F8);
            cfg.inactive_argb = read_u32(*args, "inactiveArgb", 0);
            cfg.secondary_argb = read_u32(*args, "secondaryArgb", 0xFFA1A1AA);
            cfg.accent_argb = read_u32(*args, "accentArgb", 0xFFD6B0FA);
            cfg.progress_argb = read_u32(*args, "progressArgb", cfg.accent_argb);
            cfg.corner_radius = read_double(*args, "cornerRadius", 18.0);
            cfg.cover_radius = read_double(*args, "coverRadius", 12.0);
            auto read_font = [&](const char* key) -> std::wstring {
              if (const auto* v = Lookup(*args, key)) {
                if (const auto* s = std::get_if<std::string>(v)) {
                  return Utf16FromUtf8(*s);
                }
              }
              return {};
            };
            cfg.font_family = read_font("fontFamily");
            cfg.font_path = read_font("fontPath");
            cfg.cjk_font_family = read_font("cjkFontFamily");
            cfg.cjk_font_path = read_font("cjkFontPath");
            if (const auto* gl = Lookup(*args, "glow")) {
              if (const auto* b = std::get_if<bool>(gl)) cfg.glow = *b;
            }
            cfg.glow_radius = read_double(*args, "glowRadius", 16.0);
            cfg.glow_intensity = read_double(*args, "glowIntensity", 0.70);
            if (const auto* wf = Lookup(*args, "wordFloat")) {
              if (const auto* b = std::get_if<bool>(wf)) cfg.word_float = *b;
            }
            if (const auto* dk = Lookup(*args, "isDark")) {
              if (const auto* b = std::get_if<bool>(dk)) cfg.is_dark = *b;
            }
          }
          desktop_lyrics_->Configure(cfg);
        } else if (method == "configureBanner") {
          if (track_banner_) {
            TrackBannerWindow::Config bcfg;
            if (const auto* args =
                    std::get_if<flutter::EncodableMap>(call.arguments())) {
              if (const auto* v = Lookup(*args, "enabled")) {
                if (const auto* b = std::get_if<bool>(v)) bcfg.enabled = *b;
              }
              if (const auto* v = Lookup(*args, "alwaysShow")) {
                if (const auto* b = std::get_if<bool>(v)) bcfg.always_show = *b;
              }
              if (const auto* v = Lookup(*args, "showTitle")) {
                if (const auto* b = std::get_if<bool>(v)) bcfg.show_title = *b;
              }
              if (const auto* v = Lookup(*args, "showArtist")) {
                if (const auto* b = std::get_if<bool>(v)) bcfg.show_artist = *b;
              }
              if (const auto* v = Lookup(*args, "positionLocked")) {
                if (const auto* b = std::get_if<bool>(v)) bcfg.position_locked = *b;
              }
              if (const auto* v = Lookup(*args, "animation")) {
                if (const auto* s = std::get_if<std::string>(v); s && *s == "fade") {
                  bcfg.animation = TrackBannerWindow::Animation::kFade;
                }
              }
              if (const auto* v = Lookup(*args, "direction")) {
                if (const auto* s = std::get_if<std::string>(v)) {
                  using Direction = TrackBannerWindow::Direction;
                  if (*s == "top") bcfg.direction = Direction::kTop;
                  if (*s == "bottom") bcfg.direction = Direction::kBottom;
                  if (*s == "left") bcfg.direction = Direction::kLeft;
                  if (*s == "right") bcfg.direction = Direction::kRight;
                }
              }
              bcfg.duration_sec = read_double(*args, "durationSec", 4.5);
              bcfg.cover_radius =
                  read_double(*args, "coverRadius", bcfg.cover_radius);
              bcfg.panel_radius =
                  read_double(*args, "panelRadius", bcfg.panel_radius);
              bcfg.panel_opacity =
                  read_double(*args, "panelOpacity", bcfg.panel_opacity);
              bcfg.shadow_opacity =
                  read_double(*args, "shadowOpacity", bcfg.shadow_opacity);
              bcfg.bg_argb = read_u32(*args, "bgArgb", 0xFF18181B);
              bcfg.accent_argb = read_u32(*args, "accentArgb", 0xFFD6B0FA);
              if (const auto* v = Lookup(*args, "isDark")) {
                if (const auto* b = std::get_if<bool>(v)) bcfg.is_dark = *b;
              }
              auto read_font = [&](const char* key) -> std::wstring {
                if (const auto* v = Lookup(*args, key)) {
                  if (const auto* s = std::get_if<std::string>(v)) {
                    return Utf16FromUtf8(*s);
                  }
                }
                return {};
              };
              bcfg.font_family = read_font("fontFamily");
              bcfg.font_path = read_font("fontPath");
              bcfg.cjk_font_family = read_font("cjkFontFamily");
              bcfg.cjk_font_path = read_font("cjkFontPath");
            }
            track_banner_->Configure(bcfg);
          }
        } else if (method == "triggerBanner") {
          if (track_banner_) {
            std::wstring title;
            std::wstring artist;
            bool preview = false;
            bool clear_cover = false;
            if (const auto* args =
                    std::get_if<flutter::EncodableMap>(call.arguments())) {
              if (const auto* v = Lookup(*args, "title")) {
                if (const auto* s = std::get_if<std::string>(v)) {
                  title = Utf16FromUtf8(*s);
                }
              }
              if (const auto* v = Lookup(*args, "artist")) {
                if (const auto* s = std::get_if<std::string>(v)) {
                  artist = Utf16FromUtf8(*s);
                }
              }
              if (const auto* v = Lookup(*args, "preview")) {
                if (const auto* b = std::get_if<bool>(v)) preview = *b;
              }
              if (const auto* v = Lookup(*args, "clearCover")) {
                if (const auto* b = std::get_if<bool>(v)) clear_cover = *b;
              }
            }
            track_banner_->Trigger(title, artist, preview, clear_cover);
          }
        } else if (method == "setBannerCover") {
          if (track_banner_) {
            if (const auto* args =
                    std::get_if<flutter::EncodableMap>(call.arguments())) {
              if (const auto* v = Lookup(*args, "bytes")) {
                if (const auto* bytes =
                        std::get_if<std::vector<uint8_t>>(v)) {
                  track_banner_->SetCoverBytes(
                      bytes->empty() ? nullptr : bytes->data(), bytes->size());
                }
              }
            }
          }
        } else if (method == "resetBannerPosition") {
          if (track_banner_) track_banner_->ResetPosition();
        } else if (method == "hideBanner") {
          if (track_banner_) track_banner_->Hide();
        } else {
          result->NotImplemented();
          return;
        }
        result->Success();
      });

  hotkey_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "yesplaymusic/hotkeys",
          &flutter::StandardMethodCodec::GetInstance());
  hotkey_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        if (method == "register") {
          bool enabled = false;
          flutter::EncodableList bindings;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            if (const auto* e = Lookup(*args, "enabled")) {
              if (const auto* b = std::get_if<bool>(e)) enabled = *b;
            }
            if (const auto* list = Lookup(*args, "bindings")) {
              if (const auto* items =
                      std::get_if<flutter::EncodableList>(list)) {
                bindings = *items;
              }
            }
          }
          auto failed = RegisterGlobalHotkeys(enabled, bindings);
          result->Success(flutter::EncodableValue(failed));
        } else if (method == "unregisterAll") {
          UnregisterAllHotkeys();
          result->Success();
        } else {
          result->NotImplemented();
        }
      });

  raw_capture_ = std::make_unique<RawAudioCapture>();
  room_capture_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "sonara/room_capture",
          &flutter::StandardMethodCodec::GetInstance());
  room_capture_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        if (method == "probe") {
          const auto info = raw_capture_->Probe();
          flutter::EncodableMap map;
          map[flutter::EncodableValue("available")] =
              flutter::EncodableValue(info.available);
          map[flutter::EncodableValue("isLosslessRaw")] =
              flutter::EncodableValue(info.is_lossless_raw);
          map[flutter::EncodableValue("sampleRateHz")] =
              flutter::EncodableValue(info.sample_rate_hz);
          map[flutter::EncodableValue("bitDepth")] =
              flutter::EncodableValue(info.bit_depth);
          map[flutter::EncodableValue("deviceName")] =
              flutter::EncodableValue(info.device_name);
          if (!info.error.empty()) {
            map[flutter::EncodableValue("error")] =
                flutter::EncodableValue(info.error);
          }
          result->Success(flutter::EncodableValue(map));
        } else if (method == "hasPermission" ||
                   method == "requestPermission") {
          result->Success(flutter::EncodableValue(true));
        } else if (method == "isHeadphoneConnected") {
          result->Success(flutter::EncodableValue(false));
        } else if (method == "cancel") {
          raw_capture_->Cancel();
          result->Success();
        } else if (method == "recordRawPcm" || method == "recordDualMusicPcm") {
          const bool dual = (method == "recordDualMusicPcm");
          int duration_ms = dual ? 5500 : 6800;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            if (const auto* d = Lookup(*args, "durationMs")) {
              if (const auto* iv = std::get_if<int32_t>(d)) {
                duration_ms = *iv;
              } else if (const auto* i64 = std::get_if<int64_t>(d)) {
                duration_ms = static_cast<int>(*i64);
              }
            }
          }
          {
            std::lock_guard<std::mutex> lock(room_capture_mutex_);
            if (pending_room_capture_) {
              flutter::EncodableMap err;
              err[flutter::EncodableValue("ok")] =
                  flutter::EncodableValue(false);
              err[flutter::EncodableValue("error")] =
                  flutter::EncodableValue("capture_in_progress");
              result->Success(flutter::EncodableValue(err));
              return;
            }
            pending_room_capture_ = std::move(result);
            completed_room_capture_.reset();
          }
          HWND hwnd = GetHandle();
          auto cb = [this, hwnd](RawCaptureResult cap) {
            {
              std::lock_guard<std::mutex> lock(room_capture_mutex_);
              completed_room_capture_ = std::move(cap);
            }
            if (hwnd) {
              PostMessage(hwnd, kRoomCaptureDoneMessage, 0, 0);
            }
          };
          const bool started =
              dual ? raw_capture_->StartDualCapture(duration_ms, std::move(cb))
                   : raw_capture_->StartCapture(duration_ms, std::move(cb));
          if (!started) {
            std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                pending;
            {
              std::lock_guard<std::mutex> lock(room_capture_mutex_);
              pending = std::move(pending_room_capture_);
            }
            if (pending) {
              flutter::EncodableMap err;
              err[flutter::EncodableValue("ok")] =
                  flutter::EncodableValue(false);
              err[flutter::EncodableValue("error")] =
                  flutter::EncodableValue("capture_in_progress");
              pending->Success(flutter::EncodableValue(err));
            }
          }
        } else {
          result->NotImplemented();
        }
      });

  // Recalculate the frame now that WM_NCCALCSIZE drops the title bar.
  SetWindowPos(GetHandle(), nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED);

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    if (start_minimized_) {
      SetKeepRunning(true);
      AddTrayIcon();
    } else {
      this->Show();
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::SendWindowState(bool active,
                                    std::optional<bool> force_minimized,
                                    std::optional<bool> force_hidden) {
  HWND hwnd = GetHandle();
  if (!window_channel_ || !hwnd) return;
  const bool maximized = IsZoomed(hwnd) != 0;
  const bool minimized =
      force_minimized.has_value() ? *force_minimized : (IsIconic(hwnd) != 0);
  const bool hidden =
      force_hidden.has_value() ? *force_hidden : (!IsWindowVisible(hwnd));
  if (maximized == maximized_ && minimized == minimized_ &&
      hidden == hidden_ && active == active_) {
    return;
  }
  maximized_ = maximized;
  minimized_ = minimized;
  hidden_ = hidden;
  active_ = active;
  window_channel_->InvokeMethod(
      "state", std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
                   {flutter::EncodableValue("maximized"),
                    flutter::EncodableValue(maximized_)},
                   {flutter::EncodableValue("minimized"),
                    flutter::EncodableValue(minimized_)},
                   {flutter::EncodableValue("hidden"),
                    flutter::EncodableValue(hidden_)},
                   {flutter::EncodableValue("active"),
                    flutter::EncodableValue(active_)},
               }));
}

void FlutterWindow::OnPlaybackStateChanged(const MediaPlaybackState& state) {
  playback_state_ = state;
  UpdateTrayTooltip();
  if (taskbar_controls_) {
    taskbar_controls_->UpdateState(state);
  }
}

void FlutterWindow::SetKeepRunning(bool keep_running) {
  const bool was = keep_running_;
  keep_running_ = keep_running;
  if (keep_running_) {
    AddTrayIcon();
  } else if (was) {
    RemoveTrayIcon();
    // The tray icon was the only way back to a hidden window.
    HWND hwnd = GetHandle();
    if (hwnd && !IsWindowVisible(hwnd)) RestoreWindow();
  }
}

void FlutterWindow::AddTrayIcon() {
  HWND hwnd = GetHandle();
  if (tray_added_ || !hwnd) return;
  tray_tip_ = FormatTrackText(playback_state_, 127);
  NOTIFYICONDATA nid = {sizeof(nid)};
  nid.hWnd = hwnd;
  nid.uID = kTrayId;
  nid.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
  nid.uCallbackMessage = kTrayMessage;
  nid.hIcon = selected_icon_ ? selected_icon_ : static_cast<HICON>(
      LoadImage(GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON),
                IMAGE_ICON, GetSystemMetrics(SM_CXSMICON),
                GetSystemMetrics(SM_CYSMICON), LR_SHARED));
  wcsncpy_s(nid.szTip, tray_tip_.c_str(), _TRUNCATE);
  if (!Shell_NotifyIcon(NIM_ADD, &nid)) return;
  nid.uVersion = NOTIFYICON_VERSION_4;
  Shell_NotifyIcon(NIM_SETVERSION, &nid);
  tray_added_ = true;
}

void FlutterWindow::RemoveTrayIcon() {
  HWND hwnd = GetHandle();
  if (!tray_added_ || !hwnd) return;
  NOTIFYICONDATA nid = {sizeof(nid)};
  nid.hWnd = hwnd;
  nid.uID = kTrayId;
  Shell_NotifyIcon(NIM_DELETE, &nid);
  tray_added_ = false;
}

void FlutterWindow::UpdateTrayTooltip() {
  const std::wstring next = FormatTrackText(playback_state_, 127);
  if (next == tray_tip_) return;
  tray_tip_ = next;
  HWND hwnd = GetHandle();
  if (!tray_added_ || !hwnd) return;
  NOTIFYICONDATA nid = {sizeof(nid)};
  nid.hWnd = hwnd;
  nid.uID = kTrayId;
  nid.uFlags = NIF_TIP | NIF_SHOWTIP;
  wcsncpy_s(nid.szTip, tray_tip_.c_str(), _TRUNCATE);
  Shell_NotifyIcon(NIM_MODIFY, &nid);
}

void FlutterWindow::RestoreWindow() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  if (!IsWindowVisible(hwnd)) ShowWindow(hwnd, SW_SHOW);
  if (IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
  SetForegroundWindow(hwnd);
  SendWindowState(true);
}

void FlutterWindow::ShowTrayMenu(POINT at) {
  HWND hwnd = GetHandle();
  HMENU menu = CreatePopupMenu();
  if (!menu) return;
  enum : UINT {
    kPlayPause = 1,
    kPrev = 2,
    kNext = 3,
    kLike = 4,
    kShuffle = 5,
    kRepeat = 6,
    kShow = 7,
    kQuit = 8,
  };
  if (playback_state_.active) {
    if (!playback_state_.title.empty()) {
      const std::wstring header =
          EscapeMenuText(FormatTrackText(playback_state_, 64));
      AppendMenu(menu, MF_STRING | MF_DISABLED | MF_GRAYED, 0, header.c_str());
      AppendMenu(menu, MF_SEPARATOR, 0, nullptr);
    }
    AppendMenu(menu, MF_STRING, kPlayPause,
               (playback_state_.playing ? tray_pause_label_ : tray_play_label_)
                   .c_str());
    AppendMenu(menu, MF_STRING, kPrev, tray_prev_label_.c_str());
    AppendMenu(menu, MF_STRING, kNext, tray_next_label_.c_str());
    AppendMenu(menu, MF_STRING, kLike,
               (playback_state_.liked ? tray_unlike_label_ : tray_like_label_)
                   .c_str());
    AppendMenu(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenu(menu,
               MF_STRING | (playback_state_.shuffle ? MF_CHECKED : MF_UNCHECKED),
               kShuffle, tray_shuffle_label_.c_str());
    const std::wstring& repeat_label =
        playback_state_.repeat_mode == MediaRepeatMode::kOne &&
                !tray_repeat_one_label_.empty()
            ? tray_repeat_one_label_
            : tray_repeat_label_;
    AppendMenu(menu,
               MF_STRING | (playback_state_.repeat_mode != MediaRepeatMode::kOff
                                ? MF_CHECKED
                                : MF_UNCHECKED),
               kRepeat, repeat_label.c_str());
    AppendMenu(menu, MF_SEPARATOR, 0, nullptr);
  }
  AppendMenu(menu, MF_STRING, kShow, tray_show_label_.c_str());
  AppendMenu(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenu(menu, MF_STRING, kQuit, tray_quit_label_.c_str());
  SetMenuDefaultItem(menu, kShow, FALSE);
  // Without this the menu doesn't close when clicking elsewhere.
  SetForegroundWindow(hwnd);
  const UINT cmd = TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, at.x, at.y, 0,
      hwnd, nullptr);
  DestroyMenu(menu);
  PostMessage(hwnd, WM_NULL, 0, 0);
  switch (cmd) {
    case kPlayPause:
      if (media_session_) media_session_->SendCommand("toggle");
      break;
    case kPrev:
      if (media_session_) media_session_->SendCommand("previous");
      break;
    case kNext:
      if (media_session_) media_session_->SendCommand("next");
      break;
    case kLike:
      if (media_session_) media_session_->SendCommand("like");
      break;
    case kShuffle:
      if (media_session_) media_session_->SendCommand("shuffle");
      break;
    case kRepeat:
      if (media_session_) media_session_->SendCommand("repeat");
      break;
    case kShow:
      RestoreWindow();
      break;
    case kQuit:
      DestroyWindow(hwnd);
      break;
  }
}

void FlutterWindow::UnregisterAllHotkeys() {
  HWND hwnd = GetHandle();
  if (hwnd) {
    for (const auto& entry : hotkeys_) {
      UnregisterHotKey(hwnd, entry.first);
    }
  }
  hotkeys_.clear();
}

flutter::EncodableList FlutterWindow::RegisterGlobalHotkeys(
    bool enabled, const flutter::EncodableList& bindings) {
  UnregisterAllHotkeys();
  flutter::EncodableList failed;
  if (!enabled) return failed;
  HWND hwnd = GetHandle();
  if (!hwnd) return failed;

  for (const auto& item : bindings) {
    const auto* map = std::get_if<flutter::EncodableMap>(&item);
    if (!map) continue;
    const auto* id_val = Lookup(*map, "id");
    const auto* key_val = Lookup(*map, "key");
    const auto* action_id =
        id_val ? std::get_if<std::string>(id_val) : nullptr;
    const auto* key_name =
        key_val ? std::get_if<std::string>(key_val) : nullptr;
    if (!action_id || !key_name) continue;

    const UINT vk = VirtualKeyForId(*key_name);
    UINT mods = 0;
    auto flag = [&](const char* k) {
      const auto* v = Lookup(*map, k);
      const auto* b = v ? std::get_if<bool>(v) : nullptr;
      return b && *b;
    };
    if (flag("ctrl")) mods |= MOD_CONTROL;
    if (flag("alt")) mods |= MOD_ALT;
    if (flag("shift")) mods |= MOD_SHIFT;
    if (flag("meta")) mods |= MOD_WIN;

    if (vk == 0 || mods == 0) {
      failed.emplace_back(*action_id);
      continue;
    }
    if (*action_id != "volumeUp" && *action_id != "volumeDown") {
      mods |= MOD_NOREPEAT;
    }

    const int id = next_hotkey_id_++;
    if (next_hotkey_id_ > 0xBFFF) next_hotkey_id_ = 1;
    if (RegisterHotKey(hwnd, id, mods, vk)) {
      hotkeys_[id] = *action_id;
    } else {
      failed.emplace_back(*action_id);
    }
  }
  return failed;
}

void FlutterWindow::OnDestroy() {
  UnregisterAllHotkeys();
  if (hotkey_channel_) {
    hotkey_channel_->SetMethodCallHandler(nullptr);
    hotkey_channel_ = nullptr;
  }
  if (lyrics_channel_) {
    lyrics_channel_->SetMethodCallHandler(nullptr);
    lyrics_channel_ = nullptr;
  }
  if (raw_capture_) {
    raw_capture_->Cancel();
    raw_capture_ = nullptr;
  }
  {
    std::lock_guard<std::mutex> lock(room_capture_mutex_);
    pending_room_capture_ = nullptr;
    completed_room_capture_.reset();
  }
  if (room_capture_channel_) {
    room_capture_channel_->SetMethodCallHandler(nullptr);
    room_capture_channel_ = nullptr;
  }
  track_banner_.reset();
  desktop_lyrics_.reset();
  taskbar_controls_.reset();
  notifications_.reset();
  web_sign_in_.reset();
  media_session_.reset();
  if (window_channel_) {
    window_channel_->SetMethodCallHandler(nullptr);
    window_channel_ = nullptr;
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WindowsMediaSession::kCommandMessage) {
    if (media_session_) media_session_->DispatchCommand();
    return 0;
  }

  if (taskbar_controls_ &&
      message == taskbar_controls_->TaskbarButtonCreatedMessage()) {
    taskbar_controls_->OnTaskbarButtonCreated();
    return 0;
  }

  if (message == WM_COMMAND && taskbar_controls_) {
    if (const char* cmd = taskbar_controls_->HandleCommand(wparam)) {
      if (media_session_) media_session_->SendCommand(cmd);
      return 0;
    }
  }

  if (taskbar_controls_) {
    if (message == WM_DPICHANGED) {
      taskbar_controls_->OnThemeOrDpiChanged(HIWORD(wparam));
    } else if (message == WM_THEMECHANGED ||
               (message == WM_SETTINGCHANGE && lparam &&
                std::wcscmp(reinterpret_cast<const wchar_t*>(lparam),
                            L"ImmersiveColorSet") == 0)) {
      taskbar_controls_->OnThemeOrDpiChanged();
    }
  }

  // Flutter may request an application exit when its last window receives
  // WM_CLOSE. Intercept it first when the tray owns the window lifetime.
  if (message == WM_CLOSE && keep_running_ && tray_added_) {
    ShowWindow(hwnd, SW_HIDE);
    SendWindowState(false, std::nullopt, true);
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  if (message == kTaskbarCreated && tray_added_) {
    tray_added_ = false;
    AddTrayIcon();
    return 0;
  }

  switch (message) {
    case kRoomCaptureDoneMessage: {
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> pending;
      std::optional<RawCaptureResult> cap;
      {
        std::lock_guard<std::mutex> lock(room_capture_mutex_);
        pending = std::move(pending_room_capture_);
        cap = std::move(completed_room_capture_);
        completed_room_capture_.reset();
      }
      if (pending && cap.has_value()) {
        flutter::EncodableMap map;
        map[flutter::EncodableValue("ok")] = flutter::EncodableValue(cap->ok);
        map[flutter::EncodableValue("isLosslessRaw")] =
            flutter::EncodableValue(cap->is_lossless_raw);
        map[flutter::EncodableValue("sampleRateHz")] =
            flutter::EncodableValue(cap->sample_rate_hz);
        map[flutter::EncodableValue("bitDepth")] =
            flutter::EncodableValue(cap->bit_depth);
        map[flutter::EncodableValue("deviceName")] =
            flutter::EncodableValue(cap->device_name);
        if (!cap->error.empty()) {
          map[flutter::EncodableValue("error")] =
              flutter::EncodableValue(cap->error);
        }
        if (!cap->pcm_float_bytes.empty()) {
          map[flutter::EncodableValue("samples")] =
              flutter::EncodableValue(cap->pcm_float_bytes);
        }
        if (!cap->ref_float_bytes.empty()) {
          map[flutter::EncodableValue("refSamples")] =
              flutter::EncodableValue(cap->ref_float_bytes);
        }
        pending->Success(flutter::EncodableValue(map));
      }
      return 0;
    }
    case kTrayMessage:
      switch (LOWORD(lparam)) {
        case NIN_SELECT:
        case NIN_KEYSELECT:
          RestoreWindow();
          break;
        case WM_CONTEXTMENU:
          ShowTrayMenu({GET_X_LPARAM(wparam), GET_Y_LPARAM(wparam)});
          break;
      }
      return 0;
    case WM_HOTKEY: {
      auto it = hotkeys_.find(static_cast<int>(wparam));
      if (it != hotkeys_.end() && hotkey_channel_) {
        if (it->second == "search") {
          RestoreWindow();
        }
        hotkey_channel_->InvokeMethod(
            "trigger", std::make_unique<flutter::EncodableValue>(it->second));
        return 0;
      }
      break;
    }
    case WM_DESTROY:
      // Quitting, from the tray or with the window closed: still the frame it
      // had when visible, unless it was minimized or maximized.
      KillTimer(hwnd, kSaveFrameTimer);
      SaveWindowFrame(hwnd);
      UnregisterAllHotkeys();
      RemoveTrayIcon();
      break;
    case WM_MOVE:
    case WM_EXITSIZEMOVE:
      // Restarts the timer; SaveWindowFrame skips minimized and maximized.
      SetTimer(hwnd, kSaveFrameTimer, kSaveFrameDelayMs, nullptr);
      break;
    case WM_TIMER:
      if (wparam == kSaveFrameTimer) {
        KillTimer(hwnd, kSaveFrameTimer);
        SaveWindowFrame(hwnd);
        return 0;
      }
      break;
    case WM_NCCALCSIZE: {
      // Drop the title bar but keep the frame on the other three sides, so the
      // window keeps its resize edges, shadow and rounded corners.
      if (!wparam) break;
      auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
      const LONG top = params->rgrc[0].top;
      DefWindowProc(hwnd, message, wparam, lparam);
      params->rgrc[0].top = top;
      // A maximized window hangs over the screen edge by its frame.
      if (IsZoomed(hwnd)) params->rgrc[0].top += FrameThickness(hwnd);
      return 0;
    }
    case WM_NCHITTEST: {
      LRESULT hit = DefWindowProc(hwnd, message, wparam, lparam);
      if (hit != HTCLIENT || IsZoomed(hwnd)) return hit;
      POINT pt{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      ScreenToClient(hwnd, &pt);
      const int frame = FrameThickness(hwnd);
      if (pt.y >= frame) return hit;
      RECT rc;
      GetClientRect(hwnd, &rc);
      if (pt.x < frame) return HTTOPLEFT;
      if (pt.x >= rc.right - frame) return HTTOPRIGHT;
      return HTTOP;
    }
    case WM_SHOWWINDOW:
      // WM_SHOWWINDOW fires before Win32 flips WS_VISIBLE on SW_HIDE.
      SendWindowState(wparam != FALSE ? active_ : false, std::nullopt,
                      wparam == FALSE);
      break;
    case WM_SIZE:
      SendWindowState(active_, wparam == SIZE_MINIMIZED);
      SetTimer(hwnd, kSaveFrameTimer, kSaveFrameDelayMs, nullptr);
      break;
    case WM_ACTIVATE:
      SendWindowState(LOWORD(wparam) != WA_INACTIVE);
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_GETMINMAXINFO: {
      // Compact Mini-Player relaxes minimum dimensions to 320 x 96 logical pixels.
      const UINT dpi = FlutterDesktopGetDpiForMonitor(
          MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST));
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      if (mini_mode_) {
        info->ptMinTrackSize.x = MulDiv(320, dpi, 96);
        info->ptMinTrackSize.y = MulDiv(96, dpi, 96);
      } else {
        info->ptMinTrackSize.x = MulDiv(1280, dpi, 96);
        info->ptMinTrackSize.y = MulDiv(800, dpi, 96);
      }
      return 0;
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
