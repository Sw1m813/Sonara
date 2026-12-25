#include "desktop_lyrics_window.h"

#include <objidl.h>
#include <gdiplus.h>
#include <windowsx.h>

#include <algorithm>
#include <cmath>

namespace {

constexpr wchar_t kPrefsRegKey[] = L"Software\\Sw1m813\\Sonara";
constexpr wchar_t kRegPosX[] = L"DesktopLyricsX";
constexpr wchar_t kRegPosY[] = L"DesktopLyricsY";
constexpr wchar_t kRegLocked[] = L"DesktopLyricsLocked";

RECT ClampToWorkArea(int x, int y, int w, int h) {
  RECT probe{x, y, x + w, y + h};
  HMONITOR mon = MonitorFromRect(&probe, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi{};
  mi.cbSize = sizeof(mi);
  if (!GetMonitorInfoW(mon, &mi)) {
    return RECT{100, 100, 100 + w, 100 + h};
  }
  const RECT wa = mi.rcWork;
  const int max_x = std::max<int>(wa.left, wa.right - w);
  const int max_y = std::max<int>(wa.top, wa.bottom - h);
  const int cx = std::clamp(x, static_cast<int>(wa.left), max_x);
  const int cy = std::clamp(y, static_cast<int>(wa.top), max_y);
  return RECT{cx, cy, cx + w, cy + h};
}

Gdiplus::Color ToGdiColor(uint32_t argb) {
  return Gdiplus::Color(static_cast<BYTE>((argb >> 24) & 0xFF),
                        static_cast<BYTE>((argb >> 16) & 0xFF),
                        static_cast<BYTE>((argb >> 8) & 0xFF),
                        static_cast<BYTE>(argb & 0xFF));
}

void AddRoundedRect(Gdiplus::GraphicsPath& path, Gdiplus::RectF r, float rad) {
  const float d = std::min(rad * 2.0f, std::min(r.Width, r.Height));
  path.AddArc(r.X, r.Y, d, d, 180.0f, 90.0f);
  path.AddArc(r.X + r.Width - d, r.Y, d, d, 270.0f, 90.0f);
  path.AddArc(r.X + r.Width - d, r.Y + r.Height - d, d, d, 0.0f, 90.0f);
  path.AddArc(r.X, r.Y + r.Height - d, d, d, 90.0f, 90.0f);
  path.CloseFigure();
}

}  // namespace

DesktopLyricsWindow::DesktopLyricsWindow(StateCallback on_state_changed)
    : on_state_changed_(std::move(on_state_changed)) {}

DesktopLyricsWindow::~DesktopLyricsWindow() { Destroy(); }

bool DesktopLyricsWindow::Create() {
  if (hwnd_) return true;

  Gdiplus::GdiplusStartupInput input;
  if (Gdiplus::GdiplusStartup(&gdiplus_token_, &input, nullptr) == Gdiplus::Ok) {
    gdiplus_ready_ = true;
  } else {
    return false;
  }

  HINSTANCE hinst = GetModuleHandleW(nullptr);
  WNDCLASSEXW wc{};
  wc.cbSize = sizeof(wc);
  wc.style = CS_HREDRAW | CS_VREDRAW;
  wc.lpfnWndProc = WndProc;
  wc.hInstance = hinst;
  wc.hCursor = LoadCursorW(nullptr, IDC_SIZEALL);
  wc.lpszClassName = kClassName;
  if (RegisterClassExW(&wc) || GetLastError() == ERROR_CLASS_ALREADY_EXISTS) {
    class_registered_ = true;
  }

  LoadPosition();

  // Compute default bottom-center position on primary monitor if unset.
  if (!has_saved_pos_) {
    MONITORINFO mi{};
    mi.cbSize = sizeof(mi);
    HMONITOR mon = MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
    if (GetMonitorInfoW(mon, &mi)) {
      win_x_ = mi.rcWork.left + (mi.rcWork.right - mi.rcWork.left - win_w_) / 2;
      win_y_ = mi.rcWork.bottom - win_h_ - 48;
    } else {
      win_x_ = 160;
      win_y_ = 640;
    }
  }
  const RECT clamped = ClampToWorkArea(win_x_, win_y_, win_w_, win_h_);
  win_x_ = clamped.left;
  win_y_ = clamped.top;

  DWORD ex_style =
      WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE;
  if (locked_) ex_style |= WS_EX_TRANSPARENT;

  hwnd_ = CreateWindowExW(ex_style, kClassName, L"Sonara Desktop Lyrics",
                          WS_POPUP, win_x_, win_y_, win_w_, win_h_, nullptr,
                          nullptr, hinst, this);
  if (!hwnd_) {
    Destroy();
    return false;
  }
  Render();
  return true;
}

void DesktopLyricsWindow::Destroy() {
  destroying_ = true;
  if (hwnd_) {
    EndMenu();
    SavePosition();
    DestroyWindow(hwnd_);
    hwnd_ = nullptr;
  }
  if (class_registered_) {
    UnregisterClassW(kClassName, GetModuleHandleW(nullptr));
    class_registered_ = false;
  }
  if (gdiplus_ready_) {
    Gdiplus::GdiplusShutdown(gdiplus_token_);
    gdiplus_token_ = 0;
    gdiplus_ready_ = false;
  }
}

void DesktopLyricsWindow::ApplyExtendedStyles() {
  if (!hwnd_) return;
  LONG_PTR ex = GetWindowLongPtrW(hwnd_, GWL_EXSTYLE);
  ex |= WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE;
  if (locked_) {
    ex |= WS_EX_TRANSPARENT;
  } else {
    ex &= ~static_cast<LONG_PTR>(WS_EX_TRANSPARENT);
  }
  SetWindowLongPtrW(hwnd_, GWL_EXSTYLE, ex);
  SetWindowPos(hwnd_, HWND_TOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED);
}

void DesktopLyricsWindow::SetVisible(bool visible) {
  if (visible && !hwnd_) {
    if (!Create()) return;
  }
  visible_ = visible;
  if (!hwnd_) return;
  if (visible_) {
    ApplyExtendedStyles();
    Render();
    ShowWindow(hwnd_, SW_SHOWNOACTIVATE);
    SetWindowPos(hwnd_, HWND_TOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
  } else {
    SavePosition();
    ShowWindow(hwnd_, SW_HIDE);
  }
  NotifyState();
}

void DesktopLyricsWindow::SetLocked(bool locked) {
  if (locked_ == locked) return;
  locked_ = locked;
  if (locked_) hovered_ = false;
  ApplyExtendedStyles();
  SavePosition();
  Render();
  NotifyState();
}

void DesktopLyricsWindow::UpdateLyrics(const std::wstring& primary,
                                       const std::wstring& translation,
                                       bool playing) {
  if (primary_ == primary && translation_ == translation &&
      playing_ == playing) {
    return;
  }
  primary_ = primary.empty() ? L"Sonara" : primary;
  translation_ = translation;
  playing_ = playing;
  if (visible_) Render();
}

void DesktopLyricsWindow::Configure(double font_size, bool show_translation,
                                    uint32_t text_argb, uint32_t accent_argb) {
  font_size_ = std::clamp(font_size, 16.0, 56.0);
  show_translation_ = show_translation;
  text_argb_ = text_argb;
  accent_argb_ = accent_argb;
  if (visible_) Render();
}

void DesktopLyricsWindow::NotifyState() {
  if (on_state_changed_) on_state_changed_(visible_, locked_);
}

void DesktopLyricsWindow::LoadPosition() {
  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, kPrefsRegKey, 0, KEY_READ, &key) !=
      ERROR_SUCCESS) {
    return;
  }
  DWORD type = 0;
  DWORD size = sizeof(DWORD);
  DWORD x = 0, y = 0, locked = 0;
  if (RegQueryValueExW(key, kRegPosX, nullptr, &type,
                       reinterpret_cast<BYTE*>(&x), &size) == ERROR_SUCCESS &&
      type == REG_DWORD) {
    win_x_ = static_cast<int>(static_cast<LONG>(x));
    has_saved_pos_ = true;
  }
  size = sizeof(DWORD);
  if (RegQueryValueExW(key, kRegPosY, nullptr, &type,
                       reinterpret_cast<BYTE*>(&y), &size) == ERROR_SUCCESS &&
      type == REG_DWORD) {
    win_y_ = static_cast<int>(static_cast<LONG>(y));
  }
  size = sizeof(DWORD);
  if (RegQueryValueExW(key, kRegLocked, nullptr, &type,
                       reinterpret_cast<BYTE*>(&locked),
                       &size) == ERROR_SUCCESS &&
      type == REG_DWORD) {
    locked_ = locked != 0;
  }
  RegCloseKey(key);
}

void DesktopLyricsWindow::SavePosition() {
  if (hwnd_) {
    RECT rc{};
    if (GetWindowRect(hwnd_, &rc)) {
      win_x_ = rc.left;
      win_y_ = rc.top;
    }
  }
  HKEY key = nullptr;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kPrefsRegKey, 0, nullptr,
                      REG_OPTION_NON_VOLATILE, KEY_WRITE, nullptr, &key,
                      nullptr) != ERROR_SUCCESS) {
    return;
  }
  const DWORD x = static_cast<DWORD>(static_cast<LONG>(win_x_));
  const DWORD y = static_cast<DWORD>(static_cast<LONG>(win_y_));
  const DWORD lk = locked_ ? 1 : 0;
  RegSetValueExW(key, kRegPosX, 0, REG_DWORD,
                 reinterpret_cast<const BYTE*>(&x), sizeof(x));
  RegSetValueExW(key, kRegPosY, 0, REG_DWORD,
                 reinterpret_cast<const BYTE*>(&y), sizeof(y));
  RegSetValueExW(key, kRegLocked, 0, REG_DWORD,
                 reinterpret_cast<const BYTE*>(&lk), sizeof(lk));
  RegCloseKey(key);
}

void DesktopLyricsWindow::ShowContextMenu(POINT screen_pt) {
  if (!hwnd_) return;
  HMENU menu = CreatePopupMenu();
  if (!menu) return;
  AppendMenuW(menu, MF_STRING, kCmdToggleLock,
              locked_ ? L"Unlock Lyrics" : L"Lock Click-Through");
  AppendMenuW(menu, MF_STRING, kCmdHide, L"Hide Desktop Lyrics");
  SetForegroundWindow(hwnd_);
  const UINT cmd = TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, screen_pt.x,
      screen_pt.y, 0, hwnd_, nullptr);
  DestroyMenu(menu);
  if (destroying_ || !hwnd_ || !IsWindow(hwnd_)) return;
  if (cmd == kCmdToggleLock) {
    SetLocked(!locked_);
  } else if (cmd == kCmdHide) {
    SetVisible(false);
  }
}

void DesktopLyricsWindow::Render() {
  if (!hwnd_ || !gdiplus_ready_) return;

  const UINT dpi = GetDpiForWindow(hwnd_);
  const float scale = dpi > 0 ? static_cast<float>(dpi) / 96.0f : 1.0f;
  const int w = std::max(360, static_cast<int>(std::round(760 * scale)));
  const bool has_trans = show_translation_ && !translation_.empty();
  const int base_h = has_trans ? 114 : 76;
  const int h = std::max(
      64, static_cast<int>(
              std::round((base_h + (font_size_ - 28.0) * 1.45) * scale)));

  if (w != win_w_ || h != win_h_) {
    win_w_ = w;
    win_h_ = h;
    const RECT rc = ClampToWorkArea(win_x_, win_y_, win_w_, win_h_);
    win_x_ = rc.left;
    win_y_ = rc.top;
  }

  HDC screen_dc = GetDC(nullptr);
  HDC mem_dc = CreateCompatibleDC(screen_dc);
  BITMAPINFO bi{};
  bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bi.bmiHeader.biWidth = win_w_;
  bi.bmiHeader.biHeight = -win_h_;  // top-down
  bi.bmiHeader.biPlanes = 1;
  bi.bmiHeader.biBitCount = 32;
  bi.bmiHeader.biCompression = BI_RGB;

  void* bits = nullptr;
  HBITMAP dib = CreateDIBSection(mem_dc, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (!dib || !bits) {
    if (dib) DeleteObject(dib);
    DeleteDC(mem_dc);
    ReleaseDC(nullptr, screen_dc);
    return;
  }
  HGDIOBJ old_bmp = SelectObject(mem_dc, dib);

  {
    Gdiplus::Graphics g(mem_dc);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
    g.Clear(Gdiplus::Color(0, 0, 0, 0));

    // Show a subtle translucent pill when unlocked (stronger on hover) so the user
    // can grab and drag the lyrics window effortlessly.
    if (!locked_) {
      Gdiplus::GraphicsPath bg_path;
      const Gdiplus::RectF box(4.0f * scale, 4.0f * scale,
                               static_cast<float>(win_w_) - 8.0f * scale,
                               static_cast<float>(win_h_) - 8.0f * scale);
      AddRoundedRect(bg_path, box, 18.0f * scale);
      Gdiplus::SolidBrush pill(
          Gdiplus::Color(hovered_ ? 148 : 88, 18, 18, 22));
      g.FillPath(&pill, &bg_path);
      Gdiplus::Pen border(Gdiplus::Color(hovered_ ? 95 : 42, 255, 255, 255),
                          1.0f * scale);
      g.DrawPath(&border, &bg_path);
    }

    Gdiplus::FontFamily family(L"Microsoft YaHei UI");
    const Gdiplus::FontFamily* use_family =
        family.IsAvailable() ? &family : Gdiplus::FontFamily::GenericSansSerif();
    const float main_px = static_cast<float>(font_size_) * scale;
    const float sub_px = std::max(12.0f * scale, main_px * 0.56f);

    Gdiplus::Font main_font(use_family, main_px, Gdiplus::FontStyleBold,
                            Gdiplus::UnitPixel);
    Gdiplus::Font sub_font(use_family, sub_px, Gdiplus::FontStyleRegular,
                           Gdiplus::UnitPixel);

    Gdiplus::StringFormat fmt;
    fmt.SetAlignment(Gdiplus::StringAlignmentCenter);
    fmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    fmt.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
    fmt.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);

    const float pad_x = 20.0f * scale;
    const float main_y = has_trans ? 10.0f * scale : 6.0f * scale;
    const float main_h = has_trans ? (win_h_ * 0.52f) : (win_h_ - 12.0f * scale);
    Gdiplus::RectF main_rect(pad_x, main_y, win_w_ - pad_x * 2.0f, main_h);

    // Subtle dark shadow for contrast over bright wallpapers.
    Gdiplus::SolidBrush shadow_brush(Gdiplus::Color(185, 0, 0, 0));
    Gdiplus::RectF shadow_rect = main_rect;
    shadow_rect.X += 1.5f * scale;
    shadow_rect.Y += 2.0f * scale;
    g.DrawString(primary_.c_str(), -1, &main_font, shadow_rect, &fmt,
                 &shadow_brush);

    Gdiplus::SolidBrush text_brush(
        ToGdiColor(playing_ ? accent_argb_ : text_argb_));
    g.DrawString(primary_.c_str(), -1, &main_font, main_rect, &fmt,
                 &text_brush);

    if (has_trans) {
      Gdiplus::RectF sub_rect(pad_x, main_y + main_h - 4.0f * scale,
                              win_w_ - pad_x * 2.0f, win_h_ * 0.36f);
      Gdiplus::RectF sub_shadow = sub_rect;
      sub_shadow.X += 1.0f * scale;
      sub_shadow.Y += 1.5f * scale;
      g.DrawString(translation_.c_str(), -1, &sub_font, sub_shadow, &fmt,
                   &shadow_brush);
      Gdiplus::SolidBrush sub_brush(Gdiplus::Color(225, 240, 242, 245));
      g.DrawString(translation_.c_str(), -1, &sub_font, sub_rect, &fmt,
                   &sub_brush);
    }
  }

  POINT dst_pos{win_x_, win_y_};
  SIZE win_size{win_w_, win_h_};
  POINT src_pos{0, 0};
  BLENDFUNCTION blend{};
  blend.BlendOp = AC_SRC_OVER;
  blend.SourceConstantAlpha = 255;
  blend.AlphaFormat = AC_SRC_ALPHA;
  UpdateLayeredWindow(hwnd_, screen_dc, &dst_pos, &win_size, mem_dc, &src_pos,
                      0, &blend, ULW_ALPHA);

  SelectObject(mem_dc, old_bmp);
  DeleteObject(dib);
  DeleteDC(mem_dc);
  ReleaseDC(nullptr, screen_dc);
}

LRESULT CALLBACK DesktopLyricsWindow::WndProc(HWND hwnd, UINT msg, WPARAM wp,
                                              LPARAM lp) noexcept {
  DesktopLyricsWindow* self = nullptr;
  if (msg == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lp);
    self = reinterpret_cast<DesktopLyricsWindow*>(cs->lpCreateParams);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    self->hwnd_ = hwnd;
  } else {
    self = reinterpret_cast<DesktopLyricsWindow*>(
        GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  }
  if (self) return self->HandleMessage(msg, wp, lp);
  return DefWindowProcW(hwnd, msg, wp, lp);
}

LRESULT DesktopLyricsWindow::HandleMessage(UINT msg, WPARAM wp,
                                           LPARAM lp) noexcept {
  switch (msg) {
    case WM_NCHITTEST:
      return locked_ ? HTTRANSPARENT : HTCAPTION;
    case WM_NCRBUTTONUP:
    case WM_RBUTTONUP: {
      POINT pt{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
      if (msg == WM_RBUTTONUP) ClientToScreen(hwnd_, &pt);
      ShowContextMenu(pt);
      return 0;
    }
    case WM_NCMOUSEMOVE:
    case WM_MOUSEMOVE:
      if (!locked_ && !hovered_) {
        hovered_ = true;
        Render();
      }
      if (!locked_ && !tracking_mouse_) {
        TRACKMOUSEEVENT tme{};
        tme.cbSize = sizeof(tme);
        tme.dwFlags = TME_LEAVE | (msg == WM_NCMOUSEMOVE ? TME_NONCLIENT : 0);
        tme.hwndTrack = hwnd_;
        TrackMouseEvent(&tme);
        tracking_mouse_ = true;
      }
      break;
    case WM_NCMOUSELEAVE:
    case WM_MOUSELEAVE:
      tracking_mouse_ = false;
      if (hovered_) {
        hovered_ = false;
        Render();
      }
      break;
    case WM_EXITSIZEMOVE:
      SavePosition();
      break;
    case WM_DPICHANGED:
      Render();
      return 0;
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_NCDESTROY:
      SetWindowLongPtrW(hwnd_, GWLP_USERDATA, 0);
      hwnd_ = nullptr;
      return 0;
  }
  return DefWindowProcW(hwnd_, msg, wp, lp);
}
