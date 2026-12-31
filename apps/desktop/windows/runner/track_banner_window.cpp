#include "track_banner_window.h"

#include "overlay_blur.h"

#include <d2d1.h>
#include <dwrite_3.h>
#include <gdiplus.h>
#include <objidl.h>
#include <windowsx.h>
#include <wrl/client.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <cwchar>
#include <vector>

namespace {

constexpr wchar_t kPrefsRegKey[] = L"Software\\Sw1m813\\Sonara";
constexpr wchar_t kRegBannerX[] = L"TrackBannerX";
constexpr wchar_t kRegBannerY[] = L"TrackBannerY";

constexpr double kFadeInMs = 260.0;
constexpr double kFadeOutMs = 340.0;

RECT ClampBannerToWorkArea(int x, int y, int w, int h) {
  RECT probe{x, y, x + w, y + h};
  HMONITOR mon = MonitorFromRect(&probe, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi{};
  mi.cbSize = sizeof(mi);
  if (!GetMonitorInfoW(mon, &mi)) {
    return RECT{32, 32, 32 + w, 32 + h};
  }
  const RECT wa = mi.rcWork;
  const int max_x = std::max<int>(wa.left, wa.right - w);
  const int max_y = std::max<int>(wa.top, wa.bottom - h);
  const int cx = std::clamp(x, static_cast<int>(wa.left), max_x);
  const int cy = std::clamp(y, static_cast<int>(wa.top), max_y);
  return RECT{cx, cy, cx + w, cy + h};
}

Gdiplus::Color BannerGdiColor(uint32_t argb, BYTE override_alpha) {
  return Gdiplus::Color(override_alpha,
                        static_cast<BYTE>((argb >> 16) & 0xFF),
                        static_cast<BYTE>((argb >> 8) & 0xFF),
                        static_cast<BYTE>(argb & 0xFF));
}

D2D1_COLOR_F BannerD2DColor(uint32_t argb, float override_alpha = -1.0f) {
  const float a = override_alpha >= 0.0f
                      ? std::clamp(override_alpha, 0.0f, 1.0f)
                      : static_cast<float>((argb >> 24) & 0xFF) / 255.0f;
  return D2D1::ColorF(static_cast<float>((argb >> 16) & 0xFF) / 255.0f,
                      static_cast<float>((argb >> 8) & 0xFF) / 255.0f,
                      static_cast<float>(argb & 0xFF) / 255.0f, a);
}

void AddBannerRoundedRect(Gdiplus::GraphicsPath& path, Gdiplus::RectF r,
                          float rad) {
  if (rad <= 0.5f) {
    path.AddRectangle(r);
    return;
  }
  const float d = std::min(rad * 2.0f, std::min(r.Width, r.Height));
  path.AddArc(r.X, r.Y, d, d, 180.0f, 90.0f);
  path.AddArc(r.X + r.Width - d, r.Y, d, d, 270.0f, 90.0f);
  path.AddArc(r.X + r.Width - d, r.Y + r.Height - d, d, d, 0.0f, 90.0f);
  path.AddArc(r.X, r.Y + r.Height - d, d, d, 90.0f, 90.0f);
  path.CloseFigure();
}

// Apply opacity once to the entire layer, including any artwork tint.
void SetBannerOpacity(Gdiplus::ImageAttributes& attrs, float opacity) {
  const Gdiplus::ColorMatrix colors = {{
      {1, 0, 0, 0, 0}, {0, 1, 0, 0, 0}, {0, 0, 1, 0, 0},
      {0, 0, 0, opacity, 0}, {0, 0, 0, 0, 1}}};
  attrs.SetColorMatrix(&colors);
  attrs.SetWrapMode(Gdiplus::WrapModeTileFlipXY);
}

bool BannerContainsCjk(const std::wstring& text) {
  return std::any_of(text.begin(), text.end(), [](wchar_t c) {
    return (c >= 0x2E80 && c <= 0x9FFF) || (c >= 0xAC00 && c <= 0xD7AF) ||
           (c >= 0xD840 && c <= 0xD8BF) || (c >= 0xF900 && c <= 0xFAFF) ||
           (c >= 0xFE30 && c <= 0xFE4F) || (c >= 0xFF00 && c <= 0xFFEF);
  });
}

std::wstring ReadBannerLocalizedName(IDWriteLocalizedStrings* names) {
  if (!names || names->GetCount() == 0) return {};
  UINT32 idx = 0;
  BOOL exists = FALSE;
  if (FAILED(names->FindLocaleName(L"en-us", &idx, &exists)) || !exists) {
    idx = 0;
  }
  UINT32 len = 0;
  if (FAILED(names->GetStringLength(idx, &len)) || len == 0) return {};
  std::wstring out(len + 1, L'\0');
  if (FAILED(names->GetString(idx, out.data(), len + 1))) return {};
  out.resize(len);
  return out;
}

std::wstring ResolveBannerInCollection(IDWriteFontCollection* coll,
                                       const std::wstring& requested) {
  if (!coll || requested.empty()) return {};
  UINT32 idx = 0;
  BOOL exists = FALSE;
  if (SUCCEEDED(coll->FindFamilyName(requested.c_str(), &idx, &exists)) &&
      exists) {
    Microsoft::WRL::ComPtr<IDWriteFontFamily> fam;
    if (SUCCEEDED(coll->GetFontFamily(idx, &fam)) && fam) {
      Microsoft::WRL::ComPtr<IDWriteLocalizedStrings> names;
      if (SUCCEEDED(fam->GetFamilyNames(&names)) && names) {
        auto canonical = ReadBannerLocalizedName(names.Get());
        if (!canonical.empty()) return canonical;
      }
    }
    return requested;
  }
  const UINT32 count = coll->GetFontFamilyCount();
  for (UINT32 i = 0; i < count; ++i) {
    Microsoft::WRL::ComPtr<IDWriteFontFamily> fam;
    if (FAILED(coll->GetFontFamily(i, &fam)) || !fam) continue;
    Microsoft::WRL::ComPtr<IDWriteLocalizedStrings> names;
    if (FAILED(fam->GetFamilyNames(&names)) || !names) continue;
    const UINT32 nc = names->GetCount();
    for (UINT32 k = 0; k < nc; ++k) {
      UINT32 len = 0;
      if (FAILED(names->GetStringLength(k, &len)) || len == 0) continue;
      std::wstring buf(len + 1, L'\0');
      if (SUCCEEDED(names->GetString(k, buf.data(), len + 1))) {
        buf.resize(len);
        if (_wcsicmp(buf.c_str(), requested.c_str()) == 0) {
          auto canonical = ReadBannerLocalizedName(names.Get());
          return canonical.empty() ? buf : canonical;
        }
      }
    }
  }
  return {};
}

}  // namespace

struct TrackBannerWindow::TextEngine {
  Microsoft::WRL::ComPtr<ID2D1Factory> d2d_factory;
  Microsoft::WRL::ComPtr<ID2D1DCRenderTarget> dc_target;
  Microsoft::WRL::ComPtr<IDWriteFactory> dwrite_factory;
  Microsoft::WRL::ComPtr<IDWriteFactory5> dwrite_factory5;

  Microsoft::WRL::ComPtr<IDWriteTextFormat> CreateFormat(
      const std::wstring& family_name, IDWriteFontCollection* collection,
      float px, DWRITE_FONT_WEIGHT weight) const {
    if (!dwrite_factory) return nullptr;
    Microsoft::WRL::ComPtr<IDWriteTextFormat> fmt;
    const wchar_t* fam =
        family_name.empty() ? L"Microsoft YaHei UI" : family_name.c_str();
    if (FAILED(dwrite_factory->CreateTextFormat(
            fam, collection, weight, DWRITE_FONT_STYLE_NORMAL,
            DWRITE_FONT_STRETCH_NORMAL, px, L"", &fmt)) ||
        !fmt) {
      return nullptr;
    }
    fmt->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER);
    fmt->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
    fmt->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
    Microsoft::WRL::ComPtr<IDWriteInlineObject> ellipsis;
    if (SUCCEEDED(
            dwrite_factory->CreateEllipsisTrimmingSign(fmt.Get(), &ellipsis)) &&
        ellipsis) {
      DWRITE_TRIMMING trimming{};
      trimming.granularity = DWRITE_TRIMMING_GRANULARITY_CHARACTER;
      fmt->SetTrimming(&trimming, ellipsis.Get());
    }
    return fmt;
  }
};

struct TrackBannerWindow::FontFace {
  Microsoft::WRL::ComPtr<IDWriteFontCollection> collection;
  std::wstring family_name;
  bool valid = false;

  FontFace(IDWriteFactory* dw, IDWriteFactory5* dw5, const std::wstring& name,
           const std::wstring& path) {
    if (!dw) return;
    if (!path.empty() && dw5) {
      Microsoft::WRL::ComPtr<IDWriteFontFile> file;
      if (SUCCEEDED(dw5->CreateFontFileReference(path.c_str(), nullptr,
                                                 &file)) &&
          file) {
        Microsoft::WRL::ComPtr<IDWriteFontSetBuilder1> builder;
        if (SUCCEEDED(dw5->CreateFontSetBuilder(&builder)) && builder &&
            SUCCEEDED(builder->AddFontFile(file.Get()))) {
          Microsoft::WRL::ComPtr<IDWriteFontSet> set;
          Microsoft::WRL::ComPtr<IDWriteFontCollection1> custom;
          if (SUCCEEDED(builder->CreateFontSet(&set)) && set &&
              set->GetFontCount() > 0 &&
              SUCCEEDED(dw5->CreateFontCollectionFromFontSet(set.Get(),
                                                             &custom)) &&
              custom && custom->GetFontFamilyCount() > 0) {
            std::wstring resolved;
            if (custom->GetFontFamilyCount() > 1 && !name.empty()) {
              resolved = ResolveBannerInCollection(custom.Get(), name);
            }
            if (resolved.empty()) {
              Microsoft::WRL::ComPtr<IDWriteFontFamily> f0;
              if (SUCCEEDED(custom->GetFontFamily(0, &f0)) && f0) {
                Microsoft::WRL::ComPtr<IDWriteLocalizedStrings> names;
                if (SUCCEEDED(f0->GetFamilyNames(&names)) && names) {
                  resolved = ReadBannerLocalizedName(names.Get());
                }
              }
            }
            if (!resolved.empty()) {
              collection = custom;
              family_name = std::move(resolved);
              valid = true;
              return;
            }
          }
        }
      }
    }
    if (!name.empty()) {
      Microsoft::WRL::ComPtr<IDWriteFontCollection> sys;
      if (SUCCEEDED(dw->GetSystemFontCollection(&sys, TRUE)) && sys) {
        auto resolved = ResolveBannerInCollection(sys.Get(), name);
        if (!resolved.empty()) {
          family_name = std::move(resolved);
          valid = true;
        }
      }
    }
  }
};

TrackBannerWindow::TrackBannerWindow() = default;

TrackBannerWindow::~TrackBannerWindow() { Destroy(); }

bool TrackBannerWindow::EnsureTextEngine() {
  if (text_engine_ && text_engine_->dc_target && text_engine_->dwrite_factory) {
    return true;
  }
  auto engine = std::make_unique<TextEngine>();
  if (FAILED(D2D1CreateFactory(
          D2D1_FACTORY_TYPE_SINGLE_THREADED,
          engine->d2d_factory.GetAddressOf())) ||
      !engine->d2d_factory) {
    return false;
  }
  const D2D1_RENDER_TARGET_PROPERTIES props = D2D1::RenderTargetProperties(
      D2D1_RENDER_TARGET_TYPE_DEFAULT,
      D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM,
                        D2D1_ALPHA_MODE_PREMULTIPLIED),
      96.0f, 96.0f, D2D1_RENDER_TARGET_USAGE_NONE, D2D1_FEATURE_LEVEL_DEFAULT);
  if (FAILED(engine->d2d_factory->CreateDCRenderTarget(
          &props, engine->dc_target.GetAddressOf())) ||
      !engine->dc_target) {
    return false;
  }
  engine->dc_target->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
  if (FAILED(DWriteCreateFactory(
          DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
          reinterpret_cast<IUnknown**>(
              engine->dwrite_factory.GetAddressOf()))) ||
      !engine->dwrite_factory) {
    return false;
  }
  engine->dwrite_factory.As(&engine->dwrite_factory5);
  text_engine_ = std::move(engine);
  return true;
}

void TrackBannerWindow::ClearFontCache() {
  cjk_font_.reset();
  primary_font_.reset();
}

const TrackBannerWindow::FontFace* TrackBannerWindow::FontFaceFor(bool cjk) {
  if (!EnsureTextEngine()) return nullptr;
  auto* dw = text_engine_->dwrite_factory.Get();
  auto* dw5 = text_engine_->dwrite_factory5.Get();
  if (cjk && (!cfg_.cjk_font_family.empty() || !cfg_.cjk_font_path.empty()) &&
      (cfg_.cjk_font_family != cfg_.font_family ||
       cfg_.cjk_font_path != cfg_.font_path)) {
    if (!cjk_font_) {
      cjk_font_ = std::make_unique<FontFace>(dw, dw5, cfg_.cjk_font_family,
                                             cfg_.cjk_font_path);
    }
    if (cjk_font_->valid) return cjk_font_.get();
  }
  if (!primary_font_) {
    primary_font_ = std::make_unique<FontFace>(dw, dw5, cfg_.font_family,
                                               cfg_.font_path);
    if (!primary_font_->valid) {
      primary_font_ =
          std::make_unique<FontFace>(dw, dw5, L"Microsoft YaHei UI", L"");
    }
    if (!primary_font_->valid) {
      primary_font_ = std::make_unique<FontFace>(dw, dw5, L"Segoe UI", L"");
    }
  }
  return primary_font_.get();
}

void TrackBannerWindow::ClearCoverBitmap() {
  scaled_cover_.reset();
  if (cover_bitmap_) {
    delete cover_bitmap_;
    cover_bitmap_ = nullptr;
  }
}

void TrackBannerWindow::LoadPosition() {
  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, kPrefsRegKey, 0, KEY_READ, &key) !=
      ERROR_SUCCESS) {
    return;
  }
  // Use both coordinates or neither. A second monitor can have negative X/Y.
  auto read = [key](const wchar_t* name, LONG& out) {
    DWORD type = 0;
    DWORD size = sizeof(out);
    return RegQueryValueExW(key, name, nullptr, &type,
                            reinterpret_cast<BYTE*>(&out), &size) == ERROR_SUCCESS &&
           type == REG_DWORD && size == sizeof(out);
  };
  has_saved_pos_ = read(kRegBannerX, saved_position_.x) &&
                   read(kRegBannerY, saved_position_.y);
  RegCloseKey(key);
}

void TrackBannerWindow::SavePosition() {
  RECT rc{};
  if (!hwnd_ || !GetWindowRect(hwnd_, &rc)) return;
  if (rc.left == drag_origin_.x && rc.top == drag_origin_.y) {
    // Clicking without moving must not turn an animated frame into an anchor.
    const UINT dpi = GetDpiForWindow(hwnd_);
    PlaceInWorkArea(dpi ? dpi / 96.0f : 1.0f);
    return;
  }
  const RECT clamped = ClampBannerToWorkArea(rc.left, rc.top, win_w_, win_h_);
  base_x_ = clamped.left;
  base_y_ = clamped.top;
  saved_position_ = {base_x_, base_y_};
  has_saved_pos_ = true;
  HKEY key = nullptr;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kPrefsRegKey, 0, nullptr,
                      REG_OPTION_NON_VOLATILE, KEY_WRITE, nullptr, &key,
                      nullptr) != ERROR_SUCCESS) {
    return;
  }
  const DWORD x = static_cast<DWORD>(static_cast<LONG>(base_x_));
  const DWORD y = static_cast<DWORD>(static_cast<LONG>(base_y_));
  RegSetValueExW(key, kRegBannerX, 0, REG_DWORD,
                 reinterpret_cast<const BYTE*>(&x), sizeof(x));
  RegSetValueExW(key, kRegBannerY, 0, REG_DWORD,
                 reinterpret_cast<const BYTE*>(&y), sizeof(y));
  RegCloseKey(key);
}

void TrackBannerWindow::PlaceInWorkArea(float scale) {
  if (dragging_) return;
  if (has_saved_pos_) {
    // Preserve the preferred position even if the current text needs more
    // space, or the user's other monitor is temporarily disconnected.
    base_x_ = saved_position_.x;
    base_y_ = saved_position_.y;
  } else {
    MONITORINFO mi{};
    mi.cbSize = sizeof(mi);
    HMONITOR mon = MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
    const int inset = static_cast<int>(std::lround(32.0f * scale));
    if (GetMonitorInfoW(mon, &mi)) {
      base_x_ = mi.rcWork.right - win_w_ - inset;
      base_y_ = mi.rcWork.top + inset;
    } else {
      base_x_ = base_y_ = inset;
    }
  }
  const RECT rc = ClampBannerToWorkArea(base_x_, base_y_, win_w_, win_h_);
  base_x_ = rc.left;
  base_y_ = rc.top;
}

void TrackBannerWindow::ResetPosition() {
  // A reset restores the DPI-aware default, not today's absolute coordinates.
  has_saved_pos_ = false;
  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, kPrefsRegKey, 0, KEY_SET_VALUE, &key) ==
      ERROR_SUCCESS) {
    RegDeleteValueW(key, kRegBannerX);
    RegDeleteValueW(key, kRegBannerY);
    RegCloseKey(key);
  }
  if (!hwnd_) return;
  const UINT dpi = GetDpiForWindow(hwnd_);
  PlaceInWorkArea(dpi ? dpi / 96.0f : 1.0f);
  SetWindowPos(hwnd_, nullptr, base_x_, base_y_, 0, 0,
               SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOZORDER);
  overlay_.Refresh(cfg_.position_locked);
}

bool TrackBannerWindow::Create() {
  if (hwnd_) return true;
  Gdiplus::GdiplusStartupInput input;
  if (Gdiplus::GdiplusStartup(&gdiplus_token_, &input, nullptr) ==
      Gdiplus::Ok) {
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
  PlaceInWorkArea(1.0f);

  DWORD ex =
      WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE;
  if (cfg_.position_locked) ex |= WS_EX_TRANSPARENT;

  hwnd_ = CreateWindowExW(ex, kClassName, L"Sonara Track Banner", WS_POPUP,
                          base_x_, base_y_, win_w_, win_h_, nullptr, nullptr,
                          hinst, this);
  if (!hwnd_) {
    Destroy();
    return false;
  }
  return true;
}

void TrackBannerWindow::Destroy() {
  destroying_ = true;
  overlay_.Stop();
  StopTimer();
  if (hwnd_) {
    // Normal drags are already persisted on WM_EXITSIZEMOVE. Do not save
    // the slide animation's temporary offset when closing or hidden.
    if (dragging_) SavePosition();
    DestroyWindow(hwnd_);
    hwnd_ = nullptr;
  }
  ReleaseSurface();
  ClearCoverBitmap();
  ClearFontCache();
  text_engine_.reset();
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

void TrackBannerWindow::ReleaseSurface() {
  if (surface_dc_) {
    if (surface_old_bmp_) {
      SelectObject(surface_dc_, surface_old_bmp_);
      surface_old_bmp_ = nullptr;
    }
    if (surface_dib_) {
      DeleteObject(surface_dib_);
      surface_dib_ = nullptr;
    }
    DeleteDC(surface_dc_);
    surface_dc_ = nullptr;
  } else if (surface_dib_) {
    DeleteObject(surface_dib_);
    surface_dib_ = nullptr;
  }
  surface_uploaded_ = false;
}

void TrackBannerWindow::StartTimer(UINT interval_ms) {
  if (!hwnd_) return;
  if (timer_active_ && timer_interval_ms_ == interval_ms) return;
  if (SetTimer(hwnd_, kAnimTimerId, interval_ms, nullptr) != 0) {
    timer_active_ = true;
    timer_interval_ms_ = interval_ms;
  }
}

void TrackBannerWindow::StopTimer() {
  if (hwnd_ && timer_active_) {
    KillTimer(hwnd_, kAnimTimerId);
  }
  timer_active_ = false;
  timer_interval_ms_ = 0;
}

void TrackBannerWindow::Configure(const Config& cfg) {
  Config next = cfg;
  const auto clamp = [](double v, double min, double max, double fallback) {
    return std::isfinite(v) ? std::clamp(v, min, max) : fallback;
  };
  const Config defaults;
  next.duration_sec = clamp(cfg.duration_sec, 1.5, 15.0, defaults.duration_sec);
  next.cover_radius = clamp(cfg.cover_radius, 0, 47, defaults.cover_radius);
  next.panel_radius = clamp(cfg.panel_radius, 0, 42, defaults.panel_radius);
  next.panel_opacity = clamp(cfg.panel_opacity, 0, 1, defaults.panel_opacity);
  next.shadow_opacity = clamp(cfg.shadow_opacity, 0, 1, defaults.shadow_opacity);
  const bool font_changed =
      cfg_.font_family != next.font_family ||
      cfg_.font_path != next.font_path ||
      cfg_.cjk_font_family != next.cjk_font_family ||
      cfg_.cjk_font_path != next.cjk_font_path;
  const bool lock_changed = cfg_.position_locked != next.position_locked;
  const bool motion_changed = cfg_.animation != next.animation ||
                              cfg_.direction != next.direction;
  const bool timing_changed = cfg_.always_show != next.always_show ||
                              cfg_.duration_sec != next.duration_sec;
  const bool appearance_changed =
      cfg_.cover_radius != next.cover_radius ||
      cfg_.panel_radius != next.panel_radius ||
      cfg_.panel_opacity != next.panel_opacity ||
      cfg_.shadow_opacity != next.shadow_opacity;
  const bool visual_changed =
      appearance_changed || font_changed || cfg_.show_title != next.show_title ||
      cfg_.show_artist != next.show_artist || cfg_.bg_argb != next.bg_argb ||
      cfg_.accent_argb != next.accent_argb || cfg_.is_dark != next.is_dark;
  cfg_ = std::move(next);
  if (font_changed) ClearFontCache();
  if (lock_changed) overlay_.Refresh(cfg_.position_locked);

  if (!cfg_.enabled && !preview_run_) {
    Hide();
    return;
  }
  if (phase_ == Phase::kHidden || !hwnd_) return;
  if (visual_changed && RebuildSurface()) {
    CommitFrame(last_alpha_, last_distance_, true);
  }
  if (dragging_) return;
  // Changing the lock while previewing must also update the adjustment time.
  // Do not prolong ordinary track notifications on a theme or lock change.
  if ((preview_run_ && (appearance_changed || lock_changed) &&
       phase_ != Phase::kFadeIn) ||
      (timing_changed && phase_ == Phase::kHold) ||
      (phase_ == Phase::kFadeOut && cfg_.always_show && !preview_run_)) {
    BeginHold();
  } else if (motion_changed && phase_ != Phase::kHold) {
    CommitFrame(last_alpha_, last_distance_, true);
  }
}

void TrackBannerWindow::Trigger(const std::wstring& title,
                                const std::wstring& artist, bool preview,
                                bool clear_cover) {
  if (!preview && !cfg_.enabled) return;
  if (clear_cover) ClearCoverBitmap();
  title_ = title;
  artist_ = artist;
  preview_run_ = preview;
  if (!hwnd_ && !Create()) return;

  // Render the complete banner surface ONCE before fading in.
  if (!RebuildSurface()) return;

  if (dragging_) {
    // A new track or artwork can arrive inside Win32's move loop. Keep the
    // updated card under the cursor and defer the timeout until mouse-up.
    CommitFrame(255, 0, true);
    return;
  }
  phase_ = Phase::kFadeIn;
  phase_start_ms_ = GetTickCount64();
  StartTimer(kAnimIntervalMs);
  TickAnimation();
  overlay_.Show(hwnd_, cfg_.position_locked);
}

void TrackBannerWindow::Hide() {
  overlay_.Stop();
  StopTimer();
  phase_ = Phase::kHidden;
  dragging_ = false;
  preview_run_ = false;
  if (hwnd_) ShowWindow(hwnd_, SW_HIDE);
  ReleaseSurface();
}

void TrackBannerWindow::SetCoverBytes(const uint8_t* data, size_t len) {
  if (!hwnd_ && !gdiplus_ready_) {
    if (!cfg_.enabled && !preview_run_) return;
    if (!Create()) return;
  }
  if (!gdiplus_ready_) return;
  ClearCoverBitmap();
  if (!data || len == 0 || len > 4 * 1024 * 1024) {
    if (phase_ != Phase::kHidden && RebuildSurface()) {
      CommitFrame(last_alpha_, last_distance_, true);
    }
    return;
  }
  HGLOBAL hmem = GlobalAlloc(GMEM_MOVEABLE, len);
  if (!hmem) return;
  void* ptr = GlobalLock(hmem);
  if (!ptr) {
    GlobalFree(hmem);
    return;
  }
  std::memcpy(ptr, data, len);
  GlobalUnlock(hmem);

  IStream* stream = nullptr;
  if (SUCCEEDED(CreateStreamOnHGlobal(hmem, TRUE, &stream)) && stream) {
    Gdiplus::Bitmap* decoded = Gdiplus::Bitmap::FromStream(stream);
    if (decoded && decoded->GetLastStatus() == Gdiplus::Ok) {
      const int width = static_cast<int>(decoded->GetWidth());
      const int height = static_cast<int>(decoded->GetHeight());
      const int side = std::min(width, height);
      if (side > 0) {
        const int edge = std::min(256, side);
        auto cached = std::make_unique<Gdiplus::Bitmap>(
            edge, edge, PixelFormat32bppPARGB);
        Gdiplus::Graphics cg(cached.get());
        cg.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
        Gdiplus::ImageAttributes attrs;
        attrs.SetWrapMode(Gdiplus::WrapModeTileFlipXY);
        if (cg.DrawImage(decoded, Gdiplus::Rect(0, 0, edge, edge),
                         (width - side) / 2, (height - side) / 2, side, side,
                         Gdiplus::UnitPixel, &attrs) == Gdiplus::Ok) {
          cover_bitmap_ = cached.release();
        }
      }
    }
    delete decoded;
    stream->Release();
  } else {
    GlobalFree(hmem);
  }
  if (phase_ != Phase::kHidden && RebuildSurface()) {
    CommitFrame(last_alpha_, last_distance_, true);
  }
}

UINT TrackBannerWindow::HoldDurationMs() const {
  const UINT normal = static_cast<UINT>(std::lround(cfg_.duration_sec * 1000.0));
  return preview_run_ && !cfg_.position_locked ? std::max(10000u, normal)
                                              : normal;
}

void TrackBannerWindow::BeginHold() {
  phase_ = Phase::kHold;
  phase_start_ms_ = GetTickCount64();
  CommitFrame(255, 0, !surface_uploaded_);
  if (cfg_.always_show && !preview_run_) {
    StopTimer();
  } else {
    // No animation ticks or bitmap uploads during the hold.
    StartTimer(HoldDurationMs());
  }
}

void TrackBannerWindow::TickAnimation() {
  if (!hwnd_ || phase_ == Phase::kHidden) {
    StopTimer();
    return;
  }
  if (dragging_) return;

  const UINT dpi = GetDpiForWindow(hwnd_);
  const float scale = dpi > 0 ? static_cast<float>(dpi) / 96.0f : 1.0f;
  const ULONGLONG now = GetTickCount64();
  const double elapsed = static_cast<double>(now - phase_start_ms_);

  if (phase_ == Phase::kFadeIn) {
    const double t = std::clamp(elapsed / kFadeInMs, 0.0, 1.0);
    const double ease = 1.0 - std::pow(1.0 - t, 3.0);
    const BYTE alpha =
        static_cast<BYTE>(std::clamp(std::lround(ease * 255.0), 1L, 255L));
    const int distance = static_cast<int>(
        std::lround((1.0 - ease) * 24.0 * scale));
    CommitFrame(alpha, distance, !surface_uploaded_);
    if (t >= 1.0) BeginHold();
    return;
  }

  if (phase_ == Phase::kHold) {
    if (cfg_.always_show && !preview_run_) {
      StopTimer();
      return;
    }
    const double hold_ms = HoldDurationMs();
    if (elapsed + 16.0 >= hold_ms) {
      phase_ = Phase::kFadeOut;
      phase_start_ms_ = now;
      StartTimer(kAnimIntervalMs);
    } else {
      const UINT remaining =
          static_cast<UINT>(std::max(16.0, hold_ms - elapsed));
      StartTimer(remaining);
    }
    return;
  }

  if (phase_ == Phase::kFadeOut) {
    const double t = std::clamp(elapsed / kFadeOutMs, 0.0, 1.0);
    const double ease = t * t * t;
    const BYTE alpha = static_cast<BYTE>(
        std::clamp(std::lround((1.0 - ease) * 255.0), 0L, 255L));
    const int distance = static_cast<int>(std::lround(ease * 16.0 * scale));
    CommitFrame(alpha, distance, false);
    if (t >= 1.0) {
      // If user clicked Preview while Always Show is enabled, restore pinned HUD.
      if (preview_run_ && cfg_.enabled && cfg_.always_show) {
        preview_run_ = false;
        phase_ = Phase::kFadeIn;
        phase_start_ms_ = now;
        StartTimer(kAnimIntervalMs);
        return;
      }
      Hide();
    }
  }
}

POINT TrackBannerWindow::AnimationOffset(int distance) const {
  if (cfg_.animation == Animation::kFade) return {};
  switch (cfg_.direction) {
    case Direction::kTop: return {0, -distance};
    case Direction::kBottom: return {0, distance};
    case Direction::kLeft: return {-distance, 0};
    case Direction::kRight: return {distance, 0};
  }
  return {};
}

void TrackBannerWindow::CommitFrame(BYTE alpha, int distance,
                                    bool upload_surface) {
  if (!hwnd_) return;
  if (!upload_surface && surface_uploaded_ && alpha == last_alpha_ &&
      (distance == last_distance_ || cfg_.animation == Animation::kFade)) {
    return;
  }
  const POINT offset = AnimationOffset(distance);
  POINT dst_pos{base_x_ + offset.x, base_y_ + offset.y};
  BLENDFUNCTION blend{};
  blend.BlendOp = AC_SRC_OVER;
  blend.SourceConstantAlpha = alpha;
  blend.AlphaFormat = AC_SRC_ALPHA;

  // ULW_ALPHA requires a source DC even for a change in constant alpha.
  // Reuse the rendered DIB and cache only successfully committed frames.
  if (!surface_dc_) return;
  SIZE win_size{win_w_, win_h_};
  POINT src_pos{0, 0};
  surface_uploaded_ = UpdateLayeredWindow(hwnd_, nullptr, &dst_pos, &win_size,
                                          surface_dc_, &src_pos, 0, &blend,
                                          ULW_ALPHA) != FALSE;
  if (!surface_uploaded_) return;
  last_alpha_ = alpha;
  last_distance_ = distance;
}

bool TrackBannerWindow::RebuildSurface() {
  if (!hwnd_ || !gdiplus_ready_) return false;
  const UINT dpi = GetDpiForWindow(hwnd_);
  const float scale = dpi > 0 ? static_cast<float>(dpi) / 96.0f : 1.0f;

  const bool show_title = cfg_.show_title && !title_.empty();
  const bool show_artist = cfg_.show_artist && !artist_.empty();
  const bool two_lines = show_title && show_artist;
  const bool has_text = show_title || show_artist;
  const float panel_y = 112.0f * scale;
  const float panel_h = (two_lines ? 84.0f : 56.0f) * scale;
  const int w = static_cast<int>(std::round(208.0f * scale));
  const int h = static_cast<int>(std::round(
      has_text ? panel_y + panel_h + 8.0f * scale : 110.0f * scale));
  win_w_ = w;
  win_h_ = h;
  PlaceInWorkArea(scale);

  ReleaseSurface();

  HDC screen_dc = GetDC(nullptr);
  surface_dc_ = CreateCompatibleDC(screen_dc);
  ReleaseDC(nullptr, screen_dc);
  if (!surface_dc_) return false;

  BITMAPINFO bi{};
  bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bi.bmiHeader.biWidth = win_w_;
  bi.bmiHeader.biHeight = -win_h_;
  bi.bmiHeader.biPlanes = 1;
  bi.bmiHeader.biBitCount = 32;
  bi.bmiHeader.biCompression = BI_RGB;

  void* bits = nullptr;
  surface_dib_ =
      CreateDIBSection(surface_dc_, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (!surface_dib_ || !bits) {
    ReleaseSurface();
    return false;
  }
  std::memset(bits, 0, static_cast<size_t>(win_w_) * win_h_ * 4);
  surface_old_bmp_ = SelectObject(surface_dc_, surface_dib_);

  const float width = static_cast<float>(win_w_);
  const float side = std::round(94.0f * scale);
  const Gdiplus::RectF art(std::round((width - side) / 2.0f),
                           std::round(7.0f * scale), side, side);
  const Gdiplus::RectF panel(8.0f * scale, panel_y, width - 16.0f * scale,
                             panel_h);
  const float cover_radius = static_cast<float>(cfg_.cover_radius) * scale;
  const float panel_radius = static_cast<float>(cfg_.panel_radius) * scale;
  const float shadow_opacity = static_cast<float>(cfg_.shadow_opacity);
  // Reuse each DirectWrite layout for the soft shadow and sharp foreground.
  struct Label {
    Microsoft::WRL::ComPtr<IDWriteTextLayout> layout;
    D2D1_POINT_2F origin;
    float opacity;
  };
  std::vector<Label> labels;
  if (has_text && EnsureTextEngine()) {
    auto add_label = [&](std::wstring line, float center_y, float px,
                         DWRITE_FONT_WEIGHT weight, float opacity) {
      std::replace_if(line.begin(), line.end(), [](wchar_t c) {
        return c == L'\r' || c == L'\n' || c == L'\t';
      }, L' ');
      const auto* face = FontFaceFor(BannerContainsCjk(line));
      if (!face) return;
      auto fmt = text_engine_->CreateFormat(
          face->family_name, face->collection.Get(), px * scale, weight);
      if (!fmt) return;
      const float inset = std::max(10.0f * scale, panel_radius * 0.36f);
      const float line_h = 32.0f * scale;
      Label label{};
      if (FAILED(text_engine_->dwrite_factory->CreateTextLayout(
              line.c_str(), static_cast<UINT32>(line.size()), fmt.Get(),
              panel.Width - 2 * inset, line_h, &label.layout))) {
        return;
      }
      label.origin = D2D1::Point2F(panel.X + inset,
                                   panel.Y + center_y - line_h / 2);
      label.opacity = opacity;
      labels.push_back(std::move(label));
    };
    if (show_title) {
      add_label(title_, two_lines ? 26.0f * scale : panel_h / 2, 18.5f,
                DWRITE_FONT_WEIGHT_BOLD, 1.0f);
    }
    if (show_artist) {
      add_label(artist_, two_lines ? 57.0f * scale : panel_h / 2,
                two_lines ? 14.0f : 16.0f, DWRITE_FONT_WEIGHT_SEMI_BOLD,
                two_lines ? 0.80f : 1.0f);
    }
  }

  auto draw_labels = [&](bool shadow) {
    if (labels.empty() || !text_engine_) return false;
    auto* rt = text_engine_->dc_target.Get();
    const RECT win_rc{0, 0, win_w_, win_h_};
    if (FAILED(rt->BindDC(surface_dc_, &win_rc))) return false;
    Microsoft::WRL::ComPtr<ID2D1SolidColorBrush> brush;
    if (FAILED(rt->CreateSolidColorBrush(BannerD2DColor(0xFF06102A), &brush))) {
      return false;
    }
    rt->BeginDraw();
    for (const auto& label : labels) {
      const auto origin = label.origin;
      if (shadow) {
        // Widen the mask slightly before blurring so thin fonts stay legible.
        for (float dx : {-1.0f, 0.0f, 1.0f}) {
          rt->DrawTextLayout(
              D2D1::Point2F(origin.x + dx * scale, origin.y + scale),
              label.layout.Get(), brush.Get(), D2D1_DRAW_TEXT_OPTIONS_NO_SNAP);
        }
      } else {
        if (shadow_opacity > 0) {
          brush->SetColor(BannerD2DColor(0xFF06102A, 0.35f * shadow_opacity));
          rt->DrawTextLayout(D2D1::Point2F(origin.x, origin.y + scale),
                             label.layout.Get(), brush.Get());
        }
        brush->SetColor(BannerD2DColor(0xFFFFFFFF, label.opacity));
        rt->DrawTextLayout(origin, label.layout.Get(), brush.Get(),
                           D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
      }
    }
    const HRESULT result = rt->EndDraw();
    if (result == D2DERR_RECREATE_TARGET) text_engine_.reset();
    return SUCCEEDED(result);
  };

  const int shadow_top = static_cast<int>(panel_y);
  const int shadow_height = win_h_ - shadow_top;
  std::vector<uint32_t> shadow_pixels;
  if (shadow_opacity > 0 && draw_labels(true)) {
    auto* pixels = static_cast<uint32_t*>(bits) + shadow_top * win_w_;
    ApplySeparableBoxBlurRaw(pixels, win_w_, shadow_height,
                             static_cast<int>(std::round(4.0f * scale)),
                             shadow_pixels);
    // Reuse the blur scratch space for the shadow. Composite it above the
    // plate so changing the plate's opacity does not erase the shadow.
    std::copy_n(pixels, shadow_pixels.size(), shadow_pixels.data());
    std::fill_n(pixels, shadow_pixels.size(), 0u);
  }

  {
    // Keep the gap around the artwork completely transparent. Draw into the
    // DIB directly so GDI+ preserves premultiplied alpha on light desktops.
    Gdiplus::Bitmap surface(win_w_, win_h_, win_w_ * 4, PixelFormat32bppPARGB,
                            static_cast<BYTE*>(bits));
    Gdiplus::Graphics g(&surface);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
    for (int i = 6; i >= 1; --i) {
      const float spread = static_cast<float>(i) * scale;
      Gdiplus::SolidBrush shadow(
          Gdiplus::Color(static_cast<BYTE>(4 * (7 - i)), 6, 11, 27));
      Gdiplus::GraphicsPath path;
      AddBannerRoundedRect(
          path, Gdiplus::RectF(art.X - spread, art.Y + 2.0f * scale - spread,
                               side + 2 * spread, side + 2 * spread),
          cover_radius + spread);
      g.FillPath(&shadow, &path);
    }

    Gdiplus::GraphicsPath art_path;
    AddBannerRoundedRect(art_path, art, cover_radius);
    if (cover_bitmap_) {
      // TextureBrush alone aliases fine details when shrinking album art.
      // Filter once per cover and DPI, then reuse it as the radius changes.
      const int size = static_cast<int>(side);
      if (!scaled_cover_ ||
          scaled_cover_->GetWidth() != static_cast<UINT>(size)) {
        auto scaled = std::make_unique<Gdiplus::Bitmap>(
            size, size, PixelFormat32bppPARGB);
        Gdiplus::Graphics resize(scaled.get());
        resize.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
        Gdiplus::ImageAttributes attrs;
        attrs.SetWrapMode(Gdiplus::WrapModeTileFlipXY);
        const int edge = static_cast<int>(cover_bitmap_->GetWidth());
        if (resize.DrawImage(cover_bitmap_, Gdiplus::Rect(0, 0, size, size),
                             0, 0, edge, edge, Gdiplus::UnitPixel, &attrs) ==
            Gdiplus::Ok) {
          scaled_cover_ = std::move(scaled);
        }
      }
      auto* source = scaled_cover_ ? scaled_cover_.get() : cover_bitmap_;
      Gdiplus::TextureBrush image(source, Gdiplus::WrapModeTileFlipXY);
      image.TranslateTransform(art.X, art.Y);
      const float ratio = side / static_cast<float>(source->GetWidth());
      image.ScaleTransform(ratio, ratio);
      g.FillPath(&image, &art_path);
    } else {
      Gdiplus::LinearGradientBrush bg(
          art, BannerGdiColor(cfg_.accent_argb, 255),
          Gdiplus::Color(255, 30, 40, 71), 65.0f);
      g.FillPath(&bg, &art_path);
      Gdiplus::Font font(L"Segoe UI Symbol", 36.0f * scale,
                         Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
      Gdiplus::StringFormat center;
      center.SetAlignment(Gdiplus::StringAlignmentCenter);
      center.SetLineAlignment(Gdiplus::StringAlignmentCenter);
      Gdiplus::SolidBrush ink(Gdiplus::Color(225, 255, 255, 255));
      g.DrawString(L"\u266B", -1, &font, art, &center, &ink);
    }

    if (has_text && cfg_.panel_opacity > 0) {
      Gdiplus::GraphicsPath plate;
      AddBannerRoundedRect(plate, panel, panel_radius);
      // Diffuse a small sample of the cover over an opaque, dark base.
      const uint32_t shade_color = cfg_.is_dark ? cfg_.bg_argb : 0xFF18213D;
      Gdiplus::Bitmap tint(4, 3, PixelFormat32bppPARGB);
      {
        Gdiplus::Graphics mini(&tint);
        mini.Clear(BannerGdiColor(shade_color, 255));
        if (cover_bitmap_) {
          Gdiplus::ImageAttributes wash;
          SetBannerOpacity(wash, 0.45f);
          const int edge = static_cast<int>(cover_bitmap_->GetWidth());
          mini.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
          mini.DrawImage(cover_bitmap_, Gdiplus::Rect(0, 0, 4, 3), 0, 0, edge,
                         edge, Gdiplus::UnitPixel, &wash);
        }
      }
      Gdiplus::ImageAttributes attrs;
      SetBannerOpacity(attrs, static_cast<float>(cfg_.panel_opacity));
      Gdiplus::TextureBrush shade(&tint, Gdiplus::Rect(0, 0, 4, 3), &attrs);
      shade.TranslateTransform(panel.X, panel.Y);
      shade.ScaleTransform(panel.Width / 4, panel.Height / 3);
      g.FillPath(&shade, &plate);
    }
    if (!shadow_pixels.empty()) {
      Gdiplus::Bitmap shadow(win_w_, shadow_height, win_w_ * 4,
                             PixelFormat32bppPARGB,
                             reinterpret_cast<BYTE*>(shadow_pixels.data()));
      Gdiplus::ImageAttributes attrs;
      SetBannerOpacity(attrs, shadow_opacity);
      g.DrawImage(&shadow, Gdiplus::Rect(0, shadow_top, win_w_, shadow_height),
                  0, 0, win_w_, shadow_height, Gdiplus::UnitPixel, &attrs);
    }
  }

  draw_labels(false);
  surface_uploaded_ = false;
  return true;
}

LRESULT CALLBACK TrackBannerWindow::WndProc(HWND hwnd, UINT msg, WPARAM wp,
                                            LPARAM lp) noexcept {
  TrackBannerWindow* self = nullptr;
  if (msg == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lp);
    self = reinterpret_cast<TrackBannerWindow*>(cs->lpCreateParams);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    self->hwnd_ = hwnd;
  } else {
    self = reinterpret_cast<TrackBannerWindow*>(
        GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  }
  if (self) return self->HandleMessage(msg, wp, lp);
  return DefWindowProcW(hwnd, msg, wp, lp);
}

LRESULT TrackBannerWindow::HandleMessage(UINT msg, WPARAM wp,
                                         LPARAM lp) noexcept {
  if (overlay_.HandleMessage(msg, wp, cfg_.position_locked)) return 0;
  switch (msg) {
    case WM_TIMER:
      if (wp == kAnimTimerId) {
        TickAnimation();
        return 0;
      }
      break;
    case WM_FONTCHANGE:
      ClearFontCache();
      if (phase_ != Phase::kHidden && RebuildSurface()) {
        CommitFrame(last_alpha_, last_distance_, true);
      }
      return 0;
    case WM_NCHITTEST:
      return (cfg_.position_locked || overlay_.fullscreen()) ? HTTRANSPARENT
                                                            : HTCAPTION;
    case WM_ENTERSIZEMOVE:
      if (!cfg_.position_locked && !overlay_.fullscreen() &&
          phase_ != Phase::kHidden) {
        // Freeze either transition at the actual on-screen position. The
        // saved anchor remains unchanged until the user moves the window.
        RECT rc{};
        if (!GetWindowRect(hwnd_, &rc)) return 0;
        StopTimer();
        drag_origin_ = {rc.left, rc.top};
        base_x_ = rc.left;
        base_y_ = rc.top;
        dragging_ = true;
        phase_ = Phase::kHold;
        CommitFrame(255, 0, true);
      }
      return 0;
    case WM_MOVE:
      if (dragging_) {
        RECT rc{};
        if (GetWindowRect(hwnd_, &rc)) {
          base_x_ = rc.left;
          base_y_ = rc.top;
        }
      }
      break;
    case WM_EXITSIZEMOVE:
      if (!dragging_) return 0;
      dragging_ = false;
      SavePosition();
      // Re-apply the clamped coordinates even when alpha did not change.
      surface_uploaded_ = false;
      BeginHold();
      overlay_.Refresh(cfg_.position_locked);
      return 0;
    case WM_NCRBUTTONUP:
    case WM_RBUTTONUP: {
      if (cfg_.position_locked || overlay_.fullscreen()) break;
      POINT pt{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
      if (msg == WM_RBUTTONUP) ClientToScreen(hwnd_, &pt);
      HMENU menu = CreatePopupMenu();
      if (menu) {
        AppendMenuW(menu, MF_STRING, kCmdResetPos, L"Reset Banner Position");
        AppendMenuW(menu, MF_STRING, kCmdHide, L"Hide Banner");
        const UINT cmd = TrackPopupMenu(
            menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, pt.x, pt.y, 0,
            hwnd_, nullptr);
        DestroyMenu(menu);
        if (!destroying_ && hwnd_) {
          if (cmd == kCmdResetPos) ResetPosition();
          if (cmd == kCmdHide) Hide();
        }
      }
      return 0;
    }
    case WM_SETTINGCHANGE:
      if (wp != SPI_SETWORKAREA) break;
      [[fallthrough]];
    case WM_DISPLAYCHANGE: {
      const UINT dpi = GetDpiForWindow(hwnd_);
      PlaceInWorkArea(dpi ? dpi / 96.0f : 1.0f);
      if (phase_ == Phase::kHidden) {
        SetWindowPos(hwnd_, nullptr, base_x_, base_y_, 0, 0,
                     SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOZORDER);
      } else {
        CommitFrame(last_alpha_, last_distance_, true);
      }
      overlay_.Refresh(cfg_.position_locked);
      return 0;
    }
    case WM_DPICHANGED:
      if (lp && dragging_) {
        const auto* suggested = reinterpret_cast<const RECT*>(lp);
        base_x_ = suggested->left;
        base_y_ = suggested->top;
      }
      if (phase_ != Phase::kHidden && RebuildSurface()) {
        CommitFrame(last_alpha_, last_distance_, true);
      }
      return 0;
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_NCDESTROY:
      overlay_.Stop();
      SetWindowLongPtrW(hwnd_, GWLP_USERDATA, 0);
      hwnd_ = nullptr;
      return 0;
  }
  return DefWindowProcW(hwnd_, msg, wp, lp);
}
