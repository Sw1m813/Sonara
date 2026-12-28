#include "track_banner_window.h"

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
    fmt->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_LEADING);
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
  DWORD type = 0;
  DWORD size = sizeof(DWORD);
  DWORD x = 0, y = 0;
  if (RegQueryValueExW(key, kRegBannerX, nullptr, &type,
                       reinterpret_cast<BYTE*>(&x), &size) == ERROR_SUCCESS &&
      type == REG_DWORD) {
    base_x_ = static_cast<int>(static_cast<LONG>(x));
    has_saved_pos_ = true;
  }
  size = sizeof(DWORD);
  if (RegQueryValueExW(key, kRegBannerY, nullptr, &type,
                       reinterpret_cast<BYTE*>(&y), &size) == ERROR_SUCCESS &&
      type == REG_DWORD) {
    base_y_ = static_cast<int>(static_cast<LONG>(y));
  }
  RegCloseKey(key);
}

void TrackBannerWindow::SavePosition() {
  if (hwnd_) {
    RECT rc{};
    if (GetWindowRect(hwnd_, &rc)) {
      base_x_ = rc.left;
      base_y_ = rc.top;
      has_saved_pos_ = true;
    }
  }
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

void TrackBannerWindow::ResetPosition() {
  has_saved_pos_ = false;
  MONITORINFO mi{};
  mi.cbSize = sizeof(mi);
  HMONITOR mon = MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
  if (GetMonitorInfoW(mon, &mi)) {
    base_x_ = mi.rcWork.right - win_w_ - 32;
    base_y_ = mi.rcWork.top + 32;
  } else {
    base_x_ = 900;
    base_y_ = 32;
  }
  const RECT clamped = ClampBannerToWorkArea(base_x_, base_y_, win_w_, win_h_);
  base_x_ = clamped.left;
  base_y_ = clamped.top;
  SavePosition();
  if (phase_ != Phase::kHidden) {
    CommitFrame(255, 0, !surface_uploaded_);
  }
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
  if (!has_saved_pos_) {
    MONITORINFO mi{};
    mi.cbSize = sizeof(mi);
    HMONITOR mon = MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
    if (GetMonitorInfoW(mon, &mi)) {
      base_x_ = mi.rcWork.right - win_w_ - 32;
      base_y_ = mi.rcWork.top + 32;
    } else {
      base_x_ = 900;
      base_y_ = 32;
    }
  }
  const RECT clamped = ClampBannerToWorkArea(base_x_, base_y_, win_w_, win_h_);
  base_x_ = clamped.left;
  base_y_ = clamped.top;

  DWORD ex =
      WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE;
  if (cfg_.locked) ex |= WS_EX_TRANSPARENT;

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
  StopTimer();
  if (hwnd_) {
    if (has_saved_pos_) SavePosition();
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

void TrackBannerWindow::ApplyExtendedStyles() {
  if (!hwnd_) return;
  LONG_PTR ex = GetWindowLongPtrW(hwnd_, GWL_EXSTYLE);
  ex |= WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE;
  if (cfg_.locked) {
    ex |= WS_EX_TRANSPARENT;
  } else {
    ex &= ~static_cast<LONG_PTR>(WS_EX_TRANSPARENT);
  }
  SetWindowLongPtrW(hwnd_, GWL_EXSTYLE, ex);
  SetWindowPos(hwnd_, HWND_TOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED);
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
  next.duration_sec = std::clamp(next.duration_sec, 1.5, 15.0);
  const bool font_changed =
      cfg_.font_family != next.font_family ||
      cfg_.font_path != next.font_path ||
      cfg_.cjk_font_family != next.cjk_font_family ||
      cfg_.cjk_font_path != next.cjk_font_path;
  const bool lock_changed = cfg_.locked != next.locked;
  const bool visual_changed =
      font_changed || cfg_.show_title != next.show_title ||
      cfg_.show_artist != next.show_artist || cfg_.bg_argb != next.bg_argb ||
      cfg_.border_argb != next.border_argb || cfg_.text_argb != next.text_argb ||
      cfg_.secondary_argb != next.secondary_argb ||
      cfg_.accent_argb != next.accent_argb || cfg_.is_dark != next.is_dark;
  cfg_ = std::move(next);
  if (font_changed) ClearFontCache();
  if (lock_changed && hwnd_) ApplyExtendedStyles();

  if (!cfg_.enabled && !preview_run_) {
    Hide();
    return;
  }
  if (phase_ != Phase::kHidden && hwnd_) {
    if (visual_changed && RebuildSurface()) {
      CommitFrame(last_alpha_ > 0 ? last_alpha_ : 255, last_offset_x_, true);
    }
    if (cfg_.always_show && !preview_run_ && phase_ == Phase::kHold) {
      StopTimer();
      CommitFrame(255, 0, !surface_uploaded_);
    } else if (!cfg_.always_show && !preview_run_ && phase_ == Phase::kHold) {
      phase_start_ms_ = GetTickCount64();
      const UINT hold_ms =
          static_cast<UINT>(std::lround(cfg_.duration_sec * 1000.0));
      StartTimer(std::max<UINT>(200, hold_ms));
      CommitFrame(255, 0, !surface_uploaded_);
    }
  }
}

void TrackBannerWindow::Trigger(const std::wstring& title,
                                const std::wstring& artist, bool preview) {
  if (!preview && !cfg_.enabled) return;
  title_ = title;
  artist_ = artist;
  preview_run_ = preview;
  if (!hwnd_ && !Create()) return;
  ApplyExtendedStyles();

  // Render the complete banner surface ONCE before fading in.
  if (!RebuildSurface()) return;

  phase_ = Phase::kFadeIn;
  phase_start_ms_ = GetTickCount64();
  last_alpha_ = 0;
  last_offset_x_ = 0;

  // Initial upload with alpha=1 so DWM caches the bitmap once; subsequent
  // fade-in/out frames only update DWM alpha + position (hdcSrc=nullptr).
  CommitFrame(1, 0, true);
  ShowWindow(hwnd_, SW_SHOWNOACTIVATE);
  SetWindowPos(hwnd_, HWND_TOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
  StartTimer(kAnimIntervalMs);
  TickAnimation();
}

void TrackBannerWindow::Hide() {
  StopTimer();
  phase_ = Phase::kHidden;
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
      CommitFrame(last_alpha_ > 0 ? last_alpha_ : 255, last_offset_x_, true);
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
      auto* cached = new Gdiplus::Bitmap(128, 128, PixelFormat32bppARGB);
      Gdiplus::Graphics cg(cached);
      cg.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
      cg.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
      cg.DrawImage(decoded, Gdiplus::Rect(0, 0, 128, 128));
      cover_bitmap_ = cached;
    }
    delete decoded;
    stream->Release();
  } else {
    GlobalFree(hmem);
  }
  if (phase_ != Phase::kHidden && RebuildSurface()) {
    CommitFrame(last_alpha_ > 0 ? last_alpha_ : 255, last_offset_x_, true);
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

  // Slide from right if banner sits on right half of its monitor, else left.
  MONITORINFO mi{};
  mi.cbSize = sizeof(mi);
  RECT probe{base_x_, base_y_, base_x_ + win_w_, base_y_ + win_h_};
  HMONITOR mon = MonitorFromRect(&probe, MONITOR_DEFAULTTONEAREST);
  float slide_dir = 1.0f;
  if (GetMonitorInfoW(mon, &mi)) {
    const int center_x = (mi.rcWork.left + mi.rcWork.right) / 2;
    if (base_x_ + win_w_ / 2 < center_x) slide_dir = -1.0f;
  }

  const ULONGLONG now = GetTickCount64();
  const double elapsed = static_cast<double>(now - phase_start_ms_);
  const double hold_ms = std::clamp(cfg_.duration_sec, 1.5, 15.0) * 1000.0;
  const bool pinned = cfg_.always_show && !preview_run_;

  if (phase_ == Phase::kFadeIn) {
    const double t = std::clamp(elapsed / kFadeInMs, 0.0, 1.0);
    const double ease = 1.0 - std::pow(1.0 - t, 3.0);
    const BYTE alpha =
        static_cast<BYTE>(std::clamp(std::lround(ease * 255.0), 1L, 255L));
    const int ox =
        static_cast<int>(std::lround((1.0 - ease) * 24.0 * scale * slide_dir));
    CommitFrame(alpha, ox, !surface_uploaded_);
    if (t >= 1.0) {
      phase_ = Phase::kHold;
      phase_start_ms_ = now;
      CommitFrame(255, 0, !surface_uploaded_);
      if (pinned) {
        StopTimer();
      } else {
        // Zero wakeups during the entire hold duration (0% CPU under load).
        StartTimer(static_cast<UINT>(std::lround(hold_ms)));
      }
    }
    return;
  }

  if (phase_ == Phase::kHold) {
    if (pinned) {
      StopTimer();
      return;
    }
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
    const int ox =
        static_cast<int>(std::lround(ease * 16.0 * scale * slide_dir));
    CommitFrame(alpha, ox, false);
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

void TrackBannerWindow::CommitFrame(BYTE alpha, int offset_x,
                                    bool upload_surface) {
  if (!hwnd_) return;
  if (!upload_surface && surface_uploaded_ && alpha == last_alpha_ &&
      offset_x == last_offset_x_) {
    return;
  }
  POINT dst_pos{base_x_ + offset_x, base_y_};
  BLENDFUNCTION blend{};
  blend.BlendOp = AC_SRC_OVER;
  blend.SourceConstantAlpha = alpha;
  blend.AlphaFormat = AC_SRC_ALPHA;

  if (upload_surface && surface_dc_) {
    HDC screen_dc = GetDC(nullptr);
    SIZE win_size{win_w_, win_h_};
    POINT src_pos{0, 0};
    UpdateLayeredWindow(hwnd_, screen_dc, &dst_pos, &win_size, surface_dc_,
                        &src_pos, 0, &blend, ULW_ALPHA);
    ReleaseDC(nullptr, screen_dc);
    surface_uploaded_ = true;
  } else {
    // Fast DWM-only opacity & transform update: zero pixel upload or redraw.
    UpdateLayeredWindow(hwnd_, nullptr, &dst_pos, nullptr, nullptr, nullptr, 0,
                        &blend, ULW_ALPHA);
  }
  last_alpha_ = alpha;
  last_offset_x_ = offset_x;
}

bool TrackBannerWindow::RebuildSurface() {
  if (!hwnd_ || !gdiplus_ready_) return false;
  const UINT dpi = GetDpiForWindow(hwnd_);
  const float scale = dpi > 0 ? static_cast<float>(dpi) / 96.0f : 1.0f;

  const int w = std::max(280, static_cast<int>(std::round(344.0f * scale)));
  const int h = std::max(68, static_cast<int>(std::round(84.0f * scale)));
  if (w != win_w_ || h != win_h_) {
    win_w_ = w;
    win_h_ = h;
    if (!has_saved_pos_) {
      MONITORINFO mi{};
      mi.cbSize = sizeof(mi);
      HMONITOR mon = MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
      if (GetMonitorInfoW(mon, &mi)) {
        base_x_ = mi.rcWork.right - win_w_ -
                  static_cast<int>(std::round(32.0f * scale));
        base_y_ = mi.rcWork.top + static_cast<int>(std::round(32.0f * scale));
      }
    }
    const RECT rc = ClampBannerToWorkArea(base_x_, base_y_, win_w_, win_h_);
    base_x_ = rc.left;
    base_y_ = rc.top;
  }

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

  const float pad = 4.0f * scale;
  const float card_x = pad;
  const float card_y = pad;
  const float card_w = static_cast<float>(win_w_) - pad * 2.0f;
  const float card_h = static_cast<float>(win_h_) - pad * 2.0f;
  const float radius = 14.0f * scale;
  const float cov_size = 54.0f * scale;
  const float cov_x = card_x + 15.0f * scale;
  const float cov_y = card_y + (card_h - cov_size) * 0.5f;

  {
    Gdiplus::Graphics g(surface_dc_);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
    g.Clear(Gdiplus::Color(0, 0, 0, 0));

    // Soft outer drop shadow.
    Gdiplus::GraphicsPath shadow_path;
    AddBannerRoundedRect(
        shadow_path,
        Gdiplus::RectF(card_x, card_y + 2.5f * scale, card_w, card_h), radius);
    Gdiplus::SolidBrush drop(Gdiplus::Color(cfg_.is_dark ? 88 : 38, 0, 0, 0));
    g.FillPath(&drop, &shadow_path);

    // Main Forza Horizon Radio HUD body.
    Gdiplus::GraphicsPath card_path;
    AddBannerRoundedRect(card_path,
                         Gdiplus::RectF(card_x, card_y, card_w, card_h),
                         radius);
    Gdiplus::SolidBrush bg_brush(
        BannerGdiColor(cfg_.bg_argb, cfg_.is_dark ? 228 : 238));
    g.FillPath(&bg_brush, &card_path);

    // Clipped signature left accent bar, soft ambient sheen & bottom underline.
    {
      Gdiplus::GraphicsState saved = g.Save();
      g.SetClip(&card_path);

      Gdiplus::SolidBrush stripe(BannerGdiColor(cfg_.accent_argb, 240));
      g.FillRectangle(&stripe, card_x, card_y, 4.0f * scale, card_h);

      Gdiplus::LinearGradientBrush ambient(
          Gdiplus::PointF(card_x, card_y),
          Gdiplus::PointF(card_x + card_w * 0.42f, card_y),
          BannerGdiColor(cfg_.accent_argb, cfg_.is_dark ? 42 : 28),
          BannerGdiColor(cfg_.accent_argb, 0));
      g.FillRectangle(&ambient, card_x, card_y, card_w * 0.42f, card_h);

      // Subtle horizon accent bottom hairline (static -> zero per-frame redraw).
      const float bar_h = 2.0f * scale;
      Gdiplus::LinearGradientBrush underline(
          Gdiplus::PointF(card_x + 4.0f * scale, card_y + card_h - bar_h),
          Gdiplus::PointF(card_x + card_w, card_y + card_h - bar_h),
          BannerGdiColor(cfg_.accent_argb, 190),
          BannerGdiColor(cfg_.accent_argb, 25));
      g.FillRectangle(&underline, card_x + 4.0f * scale,
                      card_y + card_h - bar_h, card_w - 4.0f * scale, bar_h);

      g.Restore(saved);
    }

    Gdiplus::Pen border(
        BannerGdiColor(cfg_.border_argb, cfg_.is_dark ? 62 : 42), 1.0f * scale);
    g.DrawPath(&border, &card_path);

    // Rounded album artwork on left.
    const Gdiplus::RectF cov_rect(cov_x, cov_y, cov_size, cov_size);
    Gdiplus::GraphicsPath cov_path;
    AddBannerRoundedRect(cov_path, cov_rect, 10.0f * scale);
    {
      Gdiplus::GraphicsState saved = g.Save();
      g.SetClip(&cov_path);
      if (cover_bitmap_) {
        g.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
        g.DrawImage(cover_bitmap_, cov_rect);
      } else {
        Gdiplus::SolidBrush ph(
            BannerGdiColor(cfg_.accent_argb, cfg_.is_dark ? 58 : 42));
        g.FillRectangle(&ph, cov_rect);
        Gdiplus::FontFamily sym(L"Segoe UI Symbol");
        const Gdiplus::FontFamily* sf =
            sym.IsAvailable() ? &sym : Gdiplus::FontFamily::GenericSansSerif();
        Gdiplus::Font nf(sf, 22.0f * scale, Gdiplus::FontStyleRegular,
                         Gdiplus::UnitPixel);
        Gdiplus::StringFormat cf;
        cf.SetAlignment(Gdiplus::StringAlignmentCenter);
        cf.SetLineAlignment(Gdiplus::StringAlignmentCenter);
        Gdiplus::SolidBrush nb(BannerGdiColor(cfg_.accent_argb, 235));
        g.DrawString(L"\u266B", -1, &nf, cov_rect, &cf, &nb);
      }
      g.Restore(saved);
    }
    Gdiplus::Pen cov_border(
        Gdiplus::Color(cfg_.is_dark ? 45 : 30, 255, 255, 255), 0.75f * scale);
    g.DrawPath(&cov_border, &cov_path);

    // Glowing live radio indicator dot next to eyebrow.
    const float dot_sz = 5.5f * scale;
    const float dot_x = cov_x + cov_size + 13.0f * scale;
    const float dot_y = card_y + 13.0f * scale;
    Gdiplus::SolidBrush dot_brush(BannerGdiColor(cfg_.accent_argb, 245));
    g.FillEllipse(&dot_brush, dot_x, dot_y, dot_sz, dot_sz);
  }

  // Draw crisp DirectWrite text ONCE into surface_dc_.
  if (EnsureTextEngine()) {
    const float text_x = cov_x + cov_size + 13.0f * scale;
    const float text_w =
        std::max(80.0f * scale, (card_x + card_w) - text_x - 14.0f * scale);
    const bool show_title = cfg_.show_title && !title_.empty();
    const bool show_artist = cfg_.show_artist && !artist_.empty();

    auto* dw = text_engine_->dwrite_factory.Get();
    auto* rt = text_engine_->dc_target.Get();
    const RECT win_rc{0, 0, win_w_, win_h_};
    if (SUCCEEDED(rt->BindDC(surface_dc_, &win_rc))) {
      rt->BeginDraw();

      auto draw_line = [&](const std::wstring& s, const FontFace* face,
                           float px, DWRITE_FONT_WEIGHT weight, float x,
                           float y, float w_lim, float h_lim, uint32_t argb,
                           float a_override) {
        if (s.empty() || !face) return;
        auto fmt = text_engine_->CreateFormat(
            face->family_name, face->collection.Get(), px, weight);
        if (!fmt) return;
        Microsoft::WRL::ComPtr<IDWriteTextLayout> layout;
        if (FAILED(dw->CreateTextLayout(s.c_str(),
                                        static_cast<UINT32>(s.size()),
                                        fmt.Get(), w_lim, h_lim, &layout)) ||
            !layout) {
          return;
        }
        Microsoft::WRL::ComPtr<ID2D1SolidColorBrush> brush;
        if (SUCCEEDED(rt->CreateSolidColorBrush(
                BannerD2DColor(argb, a_override), &brush)) &&
            brush) {
          rt->DrawTextLayout(D2D1::Point2F(x, y), layout.Get(), brush.Get(),
                             D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
        }
      };

      const FontFace* eyebrow_face = FontFaceFor(false);
      draw_line(L"NOW PLAYING", eyebrow_face, 9.8f * scale,
                DWRITE_FONT_WEIGHT_SEMI_BOLD, text_x + 10.0f * scale,
                card_y + 9.0f * scale, text_w - 10.0f * scale, 14.0f * scale,
                cfg_.accent_argb, 0.92f);

      if (show_title && show_artist) {
        draw_line(title_, FontFaceFor(BannerContainsCjk(title_)),
                  16.0f * scale, DWRITE_FONT_WEIGHT_BOLD, text_x,
                  card_y + 25.0f * scale, text_w, 24.0f * scale, cfg_.text_argb,
                  0.98f);
        draw_line(artist_, FontFaceFor(BannerContainsCjk(artist_)),
                  12.5f * scale, DWRITE_FONT_WEIGHT_NORMAL, text_x,
                  card_y + 49.0f * scale, text_w, 20.0f * scale,
                  cfg_.secondary_argb, 0.90f);
      } else if (show_title) {
        draw_line(title_, FontFaceFor(BannerContainsCjk(title_)),
                  17.5f * scale, DWRITE_FONT_WEIGHT_BOLD, text_x,
                  card_y + 30.0f * scale, text_w, 32.0f * scale, cfg_.text_argb,
                  0.98f);
      } else if (show_artist) {
        draw_line(artist_, FontFaceFor(BannerContainsCjk(artist_)),
                  16.0f * scale, DWRITE_FONT_WEIGHT_SEMI_BOLD, text_x,
                  card_y + 30.0f * scale, text_w, 32.0f * scale, cfg_.text_argb,
                  0.94f);
      } else {
        draw_line(L"SONARA RADIO", eyebrow_face, 15.0f * scale,
                  DWRITE_FONT_WEIGHT_BOLD, text_x, card_y + 30.0f * scale,
                  text_w, 30.0f * scale, cfg_.text_argb, 0.90f);
      }

      if (rt->EndDraw() == D2DERR_RECREATE_TARGET) {
        text_engine_.reset();
      }
    }
  }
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
        CommitFrame(last_alpha_ > 0 ? last_alpha_ : 255, last_offset_x_, true);
      }
      return 0;
    case WM_NCHITTEST:
      return cfg_.locked ? HTTRANSPARENT : HTCAPTION;
    case WM_ENTERSIZEMOVE:
      dragging_ = true;
      return 0;
    case WM_EXITSIZEMOVE:
      dragging_ = false;
      SavePosition();
      if (phase_ != Phase::kHidden) {
        phase_start_ms_ = GetTickCount64();
        if (!(cfg_.always_show && !preview_run_)) {
          const UINT hold_ms = static_cast<UINT>(
              std::lround(std::clamp(cfg_.duration_sec, 1.5, 15.0) * 1000.0));
          StartTimer(std::max<UINT>(200, hold_ms));
        }
      }
      return 0;
    case WM_NCRBUTTONUP:
    case WM_RBUTTONUP: {
      if (cfg_.locked) break;
      POINT pt{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
      if (msg == WM_RBUTTONUP) ClientToScreen(hwnd_, &pt);
      HMENU menu = CreatePopupMenu();
      if (menu) {
        AppendMenuW(menu, MF_STRING, kCmdResetPos, L"Reset Banner Position");
        AppendMenuW(menu, MF_STRING, kCmdHide, L"Hide Banner");
        SetForegroundWindow(hwnd_);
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
    case WM_DPICHANGED:
      if (lp) {
        const auto* suggested = reinterpret_cast<const RECT*>(lp);
        base_x_ = suggested->left;
        base_y_ = suggested->top;
      }
      if (phase_ != Phase::kHidden && RebuildSurface()) {
        CommitFrame(last_alpha_ > 0 ? last_alpha_ : 255, last_offset_x_, true);
      }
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
