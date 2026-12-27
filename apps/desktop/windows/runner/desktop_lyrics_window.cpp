#include "desktop_lyrics_window.h"

#include <objidl.h>
#include <gdiplus.h>
#include <windowsx.h>

#include <algorithm>
#include <cmath>
#include <cstring>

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

Gdiplus::Color ToGdiColor(uint32_t argb, BYTE override_alpha) {
  return Gdiplus::Color(override_alpha,
                        static_cast<BYTE>((argb >> 16) & 0xFF),
                        static_cast<BYTE>((argb >> 8) & 0xFF),
                        static_cast<BYTE>(argb & 0xFF));
}

Gdiplus::Color ToGdiColor(uint32_t argb) {
  return Gdiplus::Color(static_cast<BYTE>((argb >> 24) & 0xFF),
                        static_cast<BYTE>((argb >> 16) & 0xFF),
                        static_cast<BYTE>((argb >> 8) & 0xFF),
                        static_cast<BYTE>(argb & 0xFF));
}

void AddRoundedRect(Gdiplus::GraphicsPath& path, Gdiplus::RectF r, float rad) {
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

bool PtInRectPx(const RECT& r, int x, int y) {
  return x >= r.left && x < r.right && y >= r.top && y < r.bottom;
}

RECT ToRectPx(float x, float y, float w, float h) {
  return RECT{static_cast<LONG>(std::floor(x)),
              static_cast<LONG>(std::floor(y)),
              static_cast<LONG>(std::ceil(x + w)),
              static_cast<LONG>(std::ceil(y + h))};
}

// Fast 2-pass separable box blur on premultiplied 32-bit ARGB pixels (O(W*H))
// producing a smooth Gaussian-like diffuse glow with zero hard edges.
void ApplySeparableBoxBlurPARGB(Gdiplus::Bitmap& bmp, int radius,
                               std::vector<uint32_t>& tmp) {
  const int w = static_cast<int>(bmp.GetWidth());
  const int h = static_cast<int>(bmp.GetHeight());
  if (w <= 1 || h <= 1 || radius <= 0) return;
  const int r = std::clamp(radius, 1, 28);
  const int win = r * 2 + 1;

  Gdiplus::Rect lock_rect(0, 0, w, h);
  Gdiplus::BitmapData bd{};
  if (bmp.LockBits(&lock_rect,
                   Gdiplus::ImageLockModeRead | Gdiplus::ImageLockModeWrite,
                   PixelFormat32bppPARGB, &bd) != Gdiplus::Ok) {
    return;
  }

  auto* base = static_cast<uint8_t*>(bd.Scan0);
  const int stride = bd.Stride;
  const size_t pixels = static_cast<size_t>(w) * h;
  if (tmp.size() < pixels) tmp.resize(pixels);

  for (int pass = 0; pass < 2; ++pass) {
    // Horizontal pass: base -> tmp
    for (int y = 0; y < h; ++y) {
      const auto* src = reinterpret_cast<const uint32_t*>(base + y * stride);
      uint32_t* dst = tmp.data() + static_cast<size_t>(y) * w;
      uint32_t sa = 0, sr = 0, sg = 0, sb = 0;
      for (int k = 0; k <= r; ++k) {
        if (k < w) {
          const uint32_t p = src[k];
          sa += (p >> 24) & 0xFF;
          sr += (p >> 16) & 0xFF;
          sg += (p >> 8) & 0xFF;
          sb += p & 0xFF;
        }
      }
      for (int x = 0; x < w; ++x) {
        dst[x] = ((sa / win) << 24) | ((sr / win) << 16) | ((sg / win) << 8) |
                 (sb / win);
        const int remove_x = x - r;
        const int add_x = x + r + 1;
        if (remove_x >= 0) {
          const uint32_t p = src[remove_x];
          sa -= (p >> 24) & 0xFF;
          sr -= (p >> 16) & 0xFF;
          sg -= (p >> 8) & 0xFF;
          sb -= p & 0xFF;
        }
        if (add_x < w) {
          const uint32_t p = src[add_x];
          sa += (p >> 24) & 0xFF;
          sr += (p >> 16) & 0xFF;
          sg += (p >> 8) & 0xFF;
          sb += p & 0xFF;
        }
      }
    }

    // Vertical pass: tmp -> base
    for (int x = 0; x < w; ++x) {
      uint32_t sa = 0, sr = 0, sg = 0, sb = 0;
      for (int k = 0; k <= r; ++k) {
        if (k < h) {
          const uint32_t p = tmp[static_cast<size_t>(k) * w + x];
          sa += (p >> 24) & 0xFF;
          sr += (p >> 16) & 0xFF;
          sg += (p >> 8) & 0xFF;
          sb += p & 0xFF;
        }
      }
      for (int y = 0; y < h; ++y) {
        auto* dst = reinterpret_cast<uint32_t*>(base + y * stride);
        dst[x] = ((sa / win) << 24) | ((sr / win) << 16) | ((sg / win) << 8) |
                 (sb / win);
        const int remove_y = y - r;
        const int add_y = y + r + 1;
        if (remove_y >= 0) {
          const uint32_t p = tmp[static_cast<size_t>(remove_y) * w + x];
          sa -= (p >> 24) & 0xFF;
          sr -= (p >> 16) & 0xFF;
          sg -= (p >> 8) & 0xFF;
          sb -= p & 0xFF;
        }
        if (add_y < h) {
          const uint32_t p = tmp[static_cast<size_t>(add_y) * w + x];
          sa += (p >> 24) & 0xFF;
          sr += (p >> 16) & 0xFF;
          sg += (p >> 8) & 0xFF;
          sb += p & 0xFF;
        }
      }
    }
  }

  bmp.UnlockBits(&bd);
}

bool WordSlicesEqual(const std::vector<DesktopLyricsWindow::WordSlice>& a,
                     const std::vector<DesktopLyricsWindow::WordSlice>& b) {
  if (a.size() != b.size()) return false;
  for (size_t i = 0; i < a.size(); ++i) {
    if (a[i].text != b[i].text || std::fabs(a[i].frac - b[i].frac) > 0.005f ||
        std::fabs(a[i].lift - b[i].lift) > 0.04f ||
        std::fabs(a[i].glow - b[i].glow) > 0.01f) {
      return false;
    }
  }
  return true;
}

bool ConfigEquals(const DesktopLyricsWindow::Config& a,
                  const DesktopLyricsWindow::Config& b) {
  return a.style == b.style &&
         std::fabs(a.font_size - b.font_size) < 0.05 &&
         a.show_translation == b.show_translation &&
         a.show_cover == b.show_cover &&
         a.show_progress == b.show_progress &&
         a.bold_font == b.bold_font &&
         a.text_stroke == b.text_stroke &&
         std::fabs(a.width_scale - b.width_scale) < 0.005 &&
         a.bg_argb == b.bg_argb &&
         std::fabs(a.bg_opacity - b.bg_opacity) < 0.005 &&
         a.border_argb == b.border_argb &&
         a.text_argb == b.text_argb &&
         a.inactive_argb == b.inactive_argb &&
         a.secondary_argb == b.secondary_argb &&
         a.accent_argb == b.accent_argb &&
         a.progress_argb == b.progress_argb &&
         std::fabs(a.corner_radius - b.corner_radius) < 0.05 &&
         std::fabs(a.cover_radius - b.cover_radius) < 0.05 &&
         a.font_family == b.font_family &&
         a.font_path == b.font_path &&
         a.cjk_font_family == b.cjk_font_family &&
         a.cjk_font_path == b.cjk_font_path &&
         a.glow == b.glow &&
         std::fabs(a.glow_radius - b.glow_radius) < 0.05 &&
         std::fabs(a.glow_intensity - b.glow_intensity) < 0.005 &&
         a.word_float == b.word_float &&
         a.is_dark == b.is_dark;
}

bool ContainsCjk(const std::wstring& text) {
  return std::any_of(text.begin(), text.end(), [](wchar_t c) {
    return (c >= 0x2E80 && c <= 0x9FFF) || (c >= 0xAC00 && c <= 0xD7AF) ||
           (c >= 0xD840 && c <= 0xD8BF) || (c >= 0xF900 && c <= 0xFAFF) ||
           (c >= 0xFE30 && c <= 0xFE4F) || (c >= 0xFF00 && c <= 0xFFEF);
  });
}

int AvailableStyle(const Gdiplus::FontFamily* family, bool bold) {
  if (bold && family->IsStyleAvailable(Gdiplus::FontStyleBold)) {
    return Gdiplus::FontStyleBold;
  }
  for (int style : {Gdiplus::FontStyleRegular, Gdiplus::FontStyleBold,
                    Gdiplus::FontStyleItalic, Gdiplus::FontStyleBoldItalic}) {
    if (family->IsStyleAvailable(style)) return style;
  }
  return Gdiplus::FontStyleRegular;
}

}  // namespace

// FontLoader aliases are not installed Windows families. Load a managed
// copy privately and keep the collection alive until the family is released.
struct DesktopLyricsWindow::FontFace {
  std::unique_ptr<Gdiplus::PrivateFontCollection> collection;
  std::unique_ptr<Gdiplus::FontFamily> family;

  bool Use(std::unique_ptr<Gdiplus::FontFamily> face) {
    if (!face || !face->IsAvailable()) return false;
    Gdiplus::Font probe(face.get(), 16.0f, AvailableStyle(face.get(), false),
                        Gdiplus::UnitPixel);
    if (!probe.IsAvailable()) return false;
    family = std::move(face);
    return true;
  }

  FontFace(const std::wstring& name, const std::wstring& path) {
    if (!path.empty()) {
      collection = std::make_unique<Gdiplus::PrivateFontCollection>();
      if (collection->AddFontFile(path.c_str()) == Gdiplus::Ok) {
        const int count = collection->GetFamilyCount();
        // A TTC can expose several families. Prefer the requested face when
        // named, otherwise a Flutter-only alias uses the first usable family.
        if (count > 1 && !name.empty() &&
            Use(std::make_unique<Gdiplus::FontFamily>(name.c_str(),
                                                      collection.get()))) {
          return;
        }
        if (count > 0) {
          auto faces = std::make_unique<Gdiplus::FontFamily[]>(count);
          int found = 0;
          if (collection->GetFamilies(count, faces.get(), &found) == Gdiplus::Ok) {
            for (int i = 0; i < found; ++i) {
              if (faces[i].IsAvailable() &&
                  Use(std::unique_ptr<Gdiplus::FontFamily>(faces[i].Clone()))) {
                return;
              }
            }
          }
        }
      }
      collection.reset();
    }
    // A missing or unsupported managed file may still name an installed face.
    if (!name.empty()) {
      Use(std::make_unique<Gdiplus::FontFamily>(name.c_str()));
    }
  }
};

bool DesktopLyricsWindow::CanLoadFontFile(const std::wstring& path) {
  if (path.empty() || path.find(L'\0') != std::wstring::npos) return false;
  Gdiplus::GdiplusStartupInput input;
  ULONG_PTR token = 0;
  if (Gdiplus::GdiplusStartup(&token, &input, nullptr) != Gdiplus::Ok) {
    return false;
  }
  // No system fallback here. Release the private collection before shutdown.
  const bool usable = FontFace(L"", path).family != nullptr;
  Gdiplus::GdiplusShutdown(token);
  return usable;
}

std::vector<std::wstring> DesktopLyricsWindow::AvailableFontFamilies(
    const std::vector<std::wstring>& candidates) {
  std::vector<std::wstring> available;
  if (candidates.empty()) return available;
  Gdiplus::GdiplusStartupInput input;
  ULONG_PTR token = 0;
  if (Gdiplus::GdiplusStartup(&token, &input, nullptr) != Gdiplus::Ok) {
    return available;
  }
  for (const auto& name : candidates) {
    if (name.empty() || name.find(L'\0') != std::wstring::npos) continue;
    // Use the renderer's face validation, without its default substitution.
    FontFace face(name, L"");
    if (face.family) available.push_back(name);
  }
  Gdiplus::GdiplusShutdown(token);
  return available;
}

void DesktopLyricsWindow::ClearFontCache() {
  cjk_font_.reset();
  primary_font_.reset();
  word_widths_.clear();
  word_scale_ = 0;
  last_render_.valid = false;
}

const Gdiplus::FontFamily* DesktopLyricsWindow::FontFamilyFor(bool cjk) {
  // A single explicit override should only load one private collection.
  if (cjk && (!cfg_.cjk_font_family.empty() || !cfg_.cjk_font_path.empty()) &&
      (cfg_.cjk_font_family != cfg_.font_family ||
       cfg_.cjk_font_path != cfg_.font_path)) {
    if (!cjk_font_) {
      cjk_font_ = std::make_unique<FontFace>(cfg_.cjk_font_family, cfg_.cjk_font_path);
    }
    if (cjk_font_->family) return cjk_font_->family.get();
  }
  if (!primary_font_) {
    primary_font_ = std::make_unique<FontFace>(cfg_.font_family, cfg_.font_path);
    if (!primary_font_->family) {
      primary_font_ = std::make_unique<FontFace>(L"Microsoft YaHei UI", L"");
    }
  }
  return primary_font_->family ? primary_font_->family.get()
                               : Gdiplus::FontFamily::GenericSansSerif();
}

DesktopLyricsWindow::DesktopLyricsWindow(StateCallback on_state_changed,
                                         ActionCallback on_action,
                                         SeekCallback on_seek)
    : on_state_changed_(std::move(on_state_changed)),
      on_action_(std::move(on_action)),
      on_seek_(std::move(on_seek)) {}

DesktopLyricsWindow::~DesktopLyricsWindow() { Destroy(); }

void DesktopLyricsWindow::ClearCoverBitmap() {
  if (cover_bitmap_) {
    delete cover_bitmap_;
    cover_bitmap_ = nullptr;
  }
}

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
  wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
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
  ClearCoverBitmap();
  ClearFontCache();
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
    std::vector<uint32_t>().swap(blur_scratch_);
  }
  NotifyState();
}

void DesktopLyricsWindow::SetLocked(bool locked) {
  if (locked_ == locked) return;
  locked_ = locked;
  if (locked_) {
    hovered_ = false;
    hover_zone_ = HitZone::kNone;
    tracking_nc_mouse_ = false;
    tracking_client_mouse_ = false;
  }
  ApplyExtendedStyles();
  SavePosition();
  Render();
  NotifyState();
}

void DesktopLyricsWindow::SetStyle(Style style) {
  if (cfg_.style == style) return;
  word_widths_.clear();
  cfg_.style = style;
  has_saved_style_ = true;
  hover_zone_ = HitZone::kNone;
  tracking_nc_mouse_ = false;
  tracking_client_mouse_ = false;
  SavePosition();
  if (visible_) Render();
  NotifyState();
  // Reset transient flag so later show/hide notifications never overwrite Flutter prefs.
  has_saved_style_ = false;
}

void DesktopLyricsWindow::UpdateLyrics(const std::wstring& primary,
                                       const std::wstring& translation,
                                       const std::wstring& subtitle,
                                       bool playing, double song_progress,
                                       double karaoke_progress,
                                       std::vector<WordSlice> words) {
  const std::wstring next_p = primary.empty() ? L"Sonara" : primary;
  const double next_sp = std::clamp(song_progress, 0.0, 1.0);
  const double next_kp =
      karaoke_progress < 0.0 ? -1.0 : std::clamp(karaoke_progress, 0.0, 1.0);
  if (primary_ == next_p && translation_ == translation &&
      subtitle_ == subtitle && playing_ == playing &&
      std::fabs(song_progress_ - next_sp) < 0.001 &&
      ((karaoke_progress_ < 0.0) == (next_kp < 0.0)) &&
      std::fabs(karaoke_progress_ - next_kp) < 0.005 &&
      WordSlicesEqual(words_, words)) {
    return;
  }
  primary_ = next_p;
  translation_ = translation;
  subtitle_ = subtitle;
  playing_ = playing;
  song_progress_ = next_sp;
  karaoke_progress_ = next_kp;
  if (!word_widths_.empty() &&
      (words_.size() != words.size() ||
       !std::equal(words_.begin(), words_.end(), words.begin(),
                   [](const WordSlice& a, const WordSlice& b) {
                     return a.text == b.text;
                   }))) {
    word_widths_.clear();
  }
  words_ = std::move(words);
  if (visible_) Render();
}

void DesktopLyricsWindow::Configure(const Config& cfg) {
  Config next = cfg;
  next.font_size = std::clamp(next.font_size, 16.0, 56.0);
  next.bg_opacity = std::clamp(next.bg_opacity, 0.0, 1.0);
  next.corner_radius = std::clamp(next.corner_radius, 0.0, 36.0);
  next.cover_radius = std::clamp(next.cover_radius, 0.0, 28.0);
  next.width_scale = std::clamp(next.width_scale, 0.75, 1.4);
  next.glow_radius = std::clamp(next.glow_radius, 4.0, 36.0);
  next.glow_intensity = std::clamp(next.glow_intensity, 0.1, 1.0);
  if (ConfigEquals(cfg_, next)) return;
  if (cfg_.font_family != next.font_family || cfg_.font_path != next.font_path ||
      cfg_.cjk_font_family != next.cjk_font_family ||
      cfg_.cjk_font_path != next.cjk_font_path) {
    ClearFontCache();
  } else {
    word_widths_.clear();
  }
  const bool style_changed = cfg_.style != next.style;
  cfg_ = std::move(next);
  if (style_changed) {
    hover_zone_ = HitZone::kNone;
    tracking_nc_mouse_ = false;
    tracking_client_mouse_ = false;
  }
  if (visible_) Render();
}

void DesktopLyricsWindow::SetCoverBytes(const uint8_t* data, size_t len) {
  if (!gdiplus_ready_) return;
  ClearCoverBitmap();
  ++cover_gen_;
  if (!data || len == 0 || len > 4 * 1024 * 1024) {
    if (visible_ && cfg_.style == Style::kCard) Render();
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
      // Pre-rasterize into a crisp 160x160 offscreen bitmap so 30fps karaoke ticks are cheap.
      auto* cached = new Gdiplus::Bitmap(160, 160, PixelFormat32bppARGB);
      Gdiplus::Graphics cg(cached);
      cg.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
      cg.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
      cg.DrawImage(decoded, Gdiplus::Rect(0, 0, 160, 160));
      cover_bitmap_ = cached;
    }
    delete decoded;
    stream->Release();
  } else {
    GlobalFree(hmem);
  }
  if (visible_ && cfg_.style == Style::kCard) Render();
}

void DesktopLyricsWindow::NotifyState() {
  if (on_state_changed_) {
    on_state_changed_(visible_, locked_, cfg_.style, has_saved_style_);
  }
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
  AppendMenuW(menu, MF_STRING, kCmdToggleStyle,
              cfg_.style == Style::kCard ? L"Switch to Classic Lyrics"
                                         : L"Switch to Cover Card");
  AppendMenuW(menu, MF_STRING, kCmdToggleLock,
              locked_ ? L"Unlock Overlay" : L"Lock Click-Through");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kCmdHide, L"Hide Desktop Lyrics");
  SetForegroundWindow(hwnd_);
  const UINT cmd = TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, screen_pt.x,
      screen_pt.y, 0, hwnd_, nullptr);
  DestroyMenu(menu);
  if (destroying_ || !hwnd_ || !IsWindow(hwnd_)) return;
  if (cmd == kCmdToggleStyle) {
    SetStyle(cfg_.style == Style::kCard ? Style::kClassic : Style::kCard);
  } else if (cmd == kCmdToggleLock) {
    SetLocked(!locked_);
  } else if (cmd == kCmdHide) {
    SetVisible(false);
  }
}

void DesktopLyricsWindow::DrawKaraokeText(
    Gdiplus::Graphics& g, const std::wstring& text, const Gdiplus::Font& font,
    const Gdiplus::RectF& layout, const Gdiplus::StringFormat& fmt,
    uint32_t active_argb, uint32_t inactive_argb, double karaoke_progress,
    bool glow, float scale, bool center_align, float lift_scale) {
  const bool can_glow =
      glow && cfg_.glow_radius > 0.5 && cfg_.glow_intensity > 0.01;
  const int blur_r = std::clamp(
      static_cast<int>(std::lround(cfg_.glow_radius * 0.55 * scale)), 2, 24);
  const int glow_pad = blur_r * 2 + static_cast<int>(std::ceil(10.0f * scale));
  Gdiplus::RectF rect = layout;
  if (can_glow) {
    // Leave room for two blur passes at the physical edges of the layered
    // window. Keep the normal card/cover and classic margins when sufficient.
    const float inset = 2.0f * blur_r + 2.0f * scale;
    const float right = std::min(layout.GetRight(), win_w_ - inset);
    rect.X = std::max(layout.X, inset);
    rect.Width = std::max(1.0f, right - rect.X);
  }

  auto draw_stroke_or_shadow = [&](const Gdiplus::Font& face,
                                   const std::wstring& s,
                                   const Gdiplus::RectF& r,
                                   const Gdiplus::StringFormat& sf) {
    if (cfg_.text_stroke) {
      const BYTE outline_alpha = cfg_.is_dark ? 210 : 185;
      Gdiplus::SolidBrush outline_brush(
          cfg_.is_dark ? Gdiplus::Color(outline_alpha, 0, 0, 0)
                       : Gdiplus::Color(outline_alpha, 255, 255, 255));
      const float d = std::max(0.85f, 1.05f * scale);
      const float offsets[4][2] = {{-d, 0.0f}, {d, 0.0f}, {0.0f, -d}, {0.0f, d}};
      for (const auto& off : offsets) {
        Gdiplus::RectF orr = r;
        orr.X += off[0];
        orr.Y += off[1];
        g.DrawString(s.c_str(), -1, &face, orr, &sf, &outline_brush);
      }
    } else if (cfg_.is_dark) {
      Gdiplus::SolidBrush shadow_brush(Gdiplus::Color(150, 0, 0, 0));
      Gdiplus::RectF sr = r;
      sr.X += 1.0f * scale;
      sr.Y += 1.5f * scale;
      g.DrawString(s.c_str(), -1, &face, sr, &sf, &shadow_brush);
    }
  };

  // Per-word path with true offscreen soft Gaussian-like glow and wave-float.
  if (!words_.empty()) {
    // On mixed lines use the same face to measure, glow and paint each word.
    std::unique_ptr<Gdiplus::Font> latin;
    if ((!cfg_.cjk_font_family.empty() || !cfg_.cjk_font_path.empty()) &&
        ContainsCjk(primary_) && FontFamilyFor(true) != FontFamilyFor(false) &&
        std::any_of(words_.begin(), words_.end(), [](const WordSlice& word) {
          return !ContainsCjk(word.text);
        })) {
      const auto* family = FontFamilyFor(false);
      latin = std::make_unique<Gdiplus::Font>(
          family, font.GetSize(), AvailableStyle(family, cfg_.bold_font),
          Gdiplus::UnitPixel);
    }
    auto word_font = [&](const WordSlice& word) -> const Gdiplus::Font* {
      return latin && !ContainsCjk(word.text) ? latin.get() : &font;
    };
    Gdiplus::StringFormat typo(Gdiplus::StringFormat::GenericTypographic());
    typo.SetFormatFlags(typo.GetFormatFlags() |
                        Gdiplus::StringFormatFlagsMeasureTrailingSpaces |
                        Gdiplus::StringFormatFlagsNoClip |
                        Gdiplus::StringFormatFlagsNoWrap);
    typo.SetLineAlignment(Gdiplus::StringAlignmentCenter);

    // Only the fill, lift and glow change during a line. Shape the words
    // once per text, font configuration and monitor scale.
    if (word_scale_ != scale || word_widths_.size() != words_.size()) {
      word_scale_ = scale;
      word_widths_.resize(words_.size());
      for (size_t i = 0; i < words_.size(); ++i) {
        Gdiplus::RectF box{};
        g.MeasureString(words_[i].text.c_str(), -1, word_font(words_[i]),
                        Gdiplus::PointF(0.0f, 0.0f), &typo, &box);
        word_widths_[i] = std::max(0.0f, box.Width);
      }
    }
    const auto& widths = word_widths_;
    float total_w = 0.0f;
    float glow_left = 0.0f, glow_right = 0.0f;
    for (size_t i = 0; i < words_.size(); ++i) {
      if (words_[i].glow > 0.015f && !words_[i].text.empty()) {
        if (glow_right == 0.0f) glow_left = total_w;
        glow_right = total_w + widths[i];
      }
      total_w += widths[i];
    }

    if (total_w > 1.0f && total_w <= rect.Width + 2.0f) {
      const float start_x =
          center_align ? (rect.X + (rect.Width - total_w) * 0.5f) : rect.X;

      // Blur just the lit span. Keep both blur passes' full kernel even
      // when the first or last glyph sits near the window edge.
      if (can_glow && glow_right > glow_left) {
        const int ox =
            static_cast<int>(std::floor(start_x + glow_left)) - glow_pad;
        const int rx =
            static_cast<int>(std::ceil(start_x + glow_right)) + glow_pad;
        const int oy =
            static_cast<int>(std::floor(rect.Y - 8.0f * scale)) - glow_pad;
        const int ry =
            static_cast<int>(std::ceil(rect.GetBottom() + 6.0f * scale)) +
            glow_pad;
        const int bw = rx - ox;
        const int bh = ry - oy;
        if (bw > 2 && bh > 2) {
          Gdiplus::Bitmap glow_bmp(bw, bh, PixelFormat32bppPARGB);
          Gdiplus::Graphics gg(&glow_bmp);
          gg.SetSmoothingMode(Gdiplus::SmoothingModeHighQuality);
          gg.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
          gg.Clear(Gdiplus::Color(0, 0, 0, 0));

          float cx = start_x;
          for (size_t i = 0; i < words_.size(); ++i) {
            const auto& ws = words_[i];
            if (ws.glow > 0.015f && !ws.text.empty()) {
              const float lift_px =
                  cfg_.word_float ? (ws.lift * scale * lift_scale) : 0.0f;
              const BYTE alpha = static_cast<BYTE>(std::clamp(
                  std::lround(ws.glow * cfg_.glow_intensity * 230.0), 0L,
                  255L));
              Gdiplus::SolidBrush gb(ToGdiColor(active_argb, alpha));
              Gdiplus::RectF gr(cx - ox, rect.Y + lift_px - oy,
                                widths[i] + 4.0f * scale, rect.Height);
              gg.DrawString(ws.text.c_str(), -1, word_font(ws), gr, &typo, &gb);
            }
            cx += widths[i];
          }
          ApplySeparableBoxBlurPARGB(glow_bmp, blur_r, blur_scratch_);
          g.DrawImage(&glow_bmp, static_cast<float>(ox),
                      static_cast<float>(oy));
        }
      }

      // Draw crisp per-word stroke/shadow, inactive base, and active sweep.
      float cx = start_x;
      for (size_t i = 0; i < words_.size(); ++i) {
        const auto& ws = words_[i];
        const float lift_px =
            cfg_.word_float ? (ws.lift * scale * lift_scale) : 0.0f;
        const Gdiplus::RectF wr(cx, rect.Y + lift_px, widths[i] + 4.0f * scale,
                                rect.Height);
        if (!ws.text.empty()) {
          const auto* face = word_font(ws);
          draw_stroke_or_shadow(*face, ws.text, wr, typo);
          if (ws.frac <= 0.001f) {
            Gdiplus::SolidBrush ib(ToGdiColor(inactive_argb));
            g.DrawString(ws.text.c_str(), -1, face, wr, &typo, &ib);
          } else if (ws.frac >= 0.999f) {
            Gdiplus::SolidBrush ab(ToGdiColor(active_argb));
            g.DrawString(ws.text.c_str(), -1, face, wr, &typo, &ab);
          } else {
            Gdiplus::SolidBrush ib(ToGdiColor(inactive_argb));
            g.DrawString(ws.text.c_str(), -1, face, wr, &typo, &ib);
            const float fill_w =
                widths[i] * std::clamp(ws.frac, 0.0f, 1.0f);
            if (fill_w > 0.3f) {
              Gdiplus::GraphicsState saved = g.Save();
              const float overhang = 4.0f * scale;
              g.SetClip(Gdiplus::RectF(cx - overhang, wr.Y - 4.0f * scale,
                                       fill_w + overhang,
                                       wr.Height + 8.0f * scale),
                        Gdiplus::CombineModeIntersect);
              Gdiplus::SolidBrush ab(ToGdiColor(active_argb));
              g.DrawString(ws.text.c_str(), -1, face, wr, &typo, &ab);
              g.Restore(saved);
            }
          }
        }
        cx += widths[i];
      }
      return;
    }
  }

  // Fallback / overflow single-line path with true soft offscreen blur glow.
  if (can_glow && karaoke_progress != 0.0) {
    Gdiplus::RectF measured{};
    g.MeasureString(text.c_str(), -1, &font, rect, &fmt, &measured);
    if (measured.Width <= 1.0f) measured = rect;
    const int ox =
        std::max(0, static_cast<int>(std::floor(measured.X)) - glow_pad);
    const int oy =
        std::max(0, static_cast<int>(std::floor(measured.Y)) - glow_pad);
    const int rx = std::min(
        win_w_,
        static_cast<int>(std::ceil(measured.X + measured.Width)) + glow_pad);
    const int ry = std::min(
        win_h_,
        static_cast<int>(std::ceil(measured.Y + measured.Height)) + glow_pad);
    const int bw = rx - ox;
    const int bh = ry - oy;
    if (bw > 2 && bh > 2) {
      Gdiplus::Bitmap glow_bmp(bw, bh, PixelFormat32bppPARGB);
      Gdiplus::Graphics gg(&glow_bmp);
      gg.SetSmoothingMode(Gdiplus::SmoothingModeHighQuality);
      gg.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
      gg.Clear(Gdiplus::Color(0, 0, 0, 0));
      const BYTE alpha = static_cast<BYTE>(std::clamp(
          std::lround(0.72 * cfg_.glow_intensity * 220.0), 0L, 255L));
      Gdiplus::SolidBrush gb(ToGdiColor(active_argb, alpha));
      Gdiplus::RectF gr(rect.X - ox, rect.Y - oy, rect.Width, rect.Height);
      gg.DrawString(text.c_str(), -1, &font, gr, &fmt, &gb);
      ApplySeparableBoxBlurPARGB(glow_bmp, blur_r, blur_scratch_);
      g.DrawImage(&glow_bmp, static_cast<float>(ox), static_cast<float>(oy));
    }
  }

  draw_stroke_or_shadow(font, text, rect, fmt);

  if (karaoke_progress < 0.0) {
    Gdiplus::SolidBrush solid(
        ToGdiColor(playing_ ? active_argb : cfg_.text_argb));
    g.DrawString(text.c_str(), -1, &font, rect, &fmt, &solid);
    return;
  }

  Gdiplus::RectF measured{};
  g.MeasureString(text.c_str(), -1, &font, rect, &fmt, &measured);
  if (measured.Width <= 1.0f) {
    measured = rect;
  }

  Gdiplus::SolidBrush base_brush(ToGdiColor(inactive_argb));
  g.DrawString(text.c_str(), -1, &font, rect, &fmt, &base_brush);

  const float fill_w =
      measured.Width * static_cast<float>(std::clamp(karaoke_progress, 0.0, 1.0));
  if (fill_w > 0.5f) {
    Gdiplus::GraphicsState saved = g.Save();
    const float overhang = 4.0f * scale;
    const float right = karaoke_progress >= 1.0 ? overhang : 0.0f;
    g.SetClip(Gdiplus::RectF(measured.X - overhang, rect.Y - 4.0f * scale,
                             fill_w + overhang + right,
                             rect.Height + 8.0f * scale),
              Gdiplus::CombineModeIntersect);
    Gdiplus::SolidBrush active_brush(ToGdiColor(active_argb));
    g.DrawString(text.c_str(), -1, &font, rect, &fmt, &active_brush);
    g.Restore(saved);
  }
}

void DesktopLyricsWindow::RenderClassic(Gdiplus::Graphics& g, float scale) {
  rc_prev_ = rc_play_ = rc_next_ = rc_style_ = rc_lock_ = rc_progress_ = RECT{};
  const bool has_trans = cfg_.show_translation && !translation_.empty();
  const BYTE bg_alpha =
      static_cast<BYTE>(std::clamp(cfg_.bg_opacity, 0.0, 1.0) * 255.0);

  const bool is_transparent = cfg_.bg_opacity <= 0.01;
  if (!locked_) {
    Gdiplus::GraphicsPath bg_path;
    const Gdiplus::RectF box(4.0f * scale, 4.0f * scale,
                             static_cast<float>(win_w_) - 8.0f * scale,
                             static_cast<float>(win_h_) - 8.0f * scale);
    AddRoundedRect(bg_path, box, static_cast<float>(cfg_.corner_radius) * scale);
    if (!is_transparent) {
      Gdiplus::SolidBrush pill(
          ToGdiColor(cfg_.bg_argb,
                     hovered_ ? bg_alpha : static_cast<BYTE>(bg_alpha * 0.6f)));
      g.FillPath(&pill, &bg_path);
      Gdiplus::Pen border(
          ToGdiColor(cfg_.border_argb, hovered_ ? 140 : 72), 1.0f * scale);
      g.DrawPath(&border, &bg_path);
    } else if (hovered_) {
      Gdiplus::Pen guide(
          cfg_.is_dark ? Gdiplus::Color(70, 255, 255, 255)
                       : Gdiplus::Color(60, 0, 0, 0),
          1.0f * scale);
      guide.SetDashStyle(Gdiplus::DashStyleDash);
      g.DrawPath(&guide, &bg_path);
    }
  }

  const auto* main_family = FontFamilyFor(ContainsCjk(primary_));
  const auto* sub_family = FontFamilyFor(ContainsCjk(translation_));

  const float main_px = static_cast<float>(cfg_.font_size) * scale;
  const float sub_px = std::max(12.0f * scale, main_px * 0.56f);
  Gdiplus::Font main_font(main_family, main_px,
                          AvailableStyle(main_family, cfg_.bold_font),
                          Gdiplus::UnitPixel);
  Gdiplus::Font sub_font(sub_family, sub_px, AvailableStyle(sub_family, false),
                         Gdiplus::UnitPixel);

  Gdiplus::StringFormat fmt;
  fmt.SetAlignment(Gdiplus::StringAlignmentCenter);
  fmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
  fmt.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
  fmt.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap |
                     Gdiplus::StringFormatFlagsNoClip);

  const float pad_x = 22.0f * scale;
  const float main_y =
      (has_trans ? 10.0f * scale : 6.0f * scale) +
      (cfg_.word_float ? 2.0f * scale : 0.0f);
  const float main_h = has_trans ? (win_h_ * 0.52f) : (win_h_ - 12.0f * scale);
  Gdiplus::RectF main_rect(pad_x, main_y, win_w_ - pad_x * 2.0f, main_h);

  const uint32_t inactive_argb =
      cfg_.inactive_argb != 0
          ? cfg_.inactive_argb
          : ((cfg_.text_argb & 0x00FFFFFF) | (0x90u << 24));
  DrawKaraokeText(g, primary_, main_font, main_rect, fmt, cfg_.accent_argb,
                  inactive_argb, karaoke_progress_, cfg_.glow, scale, true,
                  1.0f);

  if (has_trans) {
    Gdiplus::RectF sub_rect(pad_x, main_y + main_h - 4.0f * scale,
                            win_w_ - pad_x * 2.0f, win_h_ * 0.36f);
    if (cfg_.is_dark) {
      Gdiplus::SolidBrush sb(Gdiplus::Color(150, 0, 0, 0));
      Gdiplus::RectF sr = sub_rect;
      sr.X += 1.0f * scale;
      sr.Y += 1.5f * scale;
      g.DrawString(translation_.c_str(), -1, &sub_font, sr, &fmt, &sb);
    }
    Gdiplus::SolidBrush sub_brush(ToGdiColor(cfg_.secondary_argb, 230));
    g.DrawString(translation_.c_str(), -1, &sub_font, sub_rect, &fmt,
                 &sub_brush);
  }
}

void DesktopLyricsWindow::RenderCard(Gdiplus::Graphics& g, float scale) {
  const float pad = 4.0f * scale;
  const float card_x = pad;
  const float card_y = pad;
  const float card_w = static_cast<float>(win_w_) - pad * 2.0f;
  const float card_h = static_cast<float>(win_h_) - pad * 2.0f;
  const float corner_r = static_cast<float>(cfg_.corner_radius) * scale;
  const float cover_r = static_cast<float>(cfg_.cover_radius) * scale;

  const bool is_transparent = cfg_.bg_opacity <= 0.01;
  const Gdiplus::RectF card_rect(card_x, card_y, card_w, card_h);
  Gdiplus::GraphicsPath card_path;
  AddRoundedRect(card_path, card_rect, corner_r);

  if (!is_transparent) {
    // Soft outer drop shadow.
    Gdiplus::GraphicsPath shadow_path;
    AddRoundedRect(shadow_path,
                   Gdiplus::RectF(card_x, card_y + 2.0f * scale, card_w, card_h),
                   corner_r);
    const BYTE drop_alpha = static_cast<BYTE>(
        (cfg_.is_dark ? 70.0 : 32.0) * std::clamp(cfg_.bg_opacity, 0.0, 1.0));
    Gdiplus::SolidBrush drop(Gdiplus::Color(drop_alpha, 0, 0, 0));
    g.FillPath(&drop, &shadow_path);

    // Main card surface.
    const BYTE bg_alpha =
        static_cast<BYTE>(std::clamp(cfg_.bg_opacity, 0.0, 1.0) * 255.0);
    Gdiplus::SolidBrush bg_brush(ToGdiColor(cfg_.bg_argb, bg_alpha));
    g.FillPath(&bg_brush, &card_path);
    const BYTE border_alpha = static_cast<BYTE>(
        static_cast<double>((cfg_.border_argb >> 24) & 0xFF) *
        std::clamp(cfg_.bg_opacity, 0.0, 1.0));
    Gdiplus::Pen border_pen(ToGdiColor(cfg_.border_argb, border_alpha),
                            1.0f * scale);
    g.DrawPath(&border_pen, &card_path);
  } else if (!locked_ && hovered_) {
    // Subtle hover guide so an invisible-background window remains easy to grab.
    Gdiplus::Pen guide(
        cfg_.is_dark ? Gdiplus::Color(70, 255, 255, 255)
                     : Gdiplus::Color(60, 0, 0, 0),
        1.0f * scale);
    guide.SetDashStyle(Gdiplus::DashStyleDash);
    g.DrawPath(&guide, &card_path);
  }

  // Left: optional rounded cover artwork (or subtle placeholder).
  const float cov_size = 66.0f * scale;
  const float cov_x = card_x + 14.0f * scale;
  const float cov_y =
      cfg_.show_progress ? (card_y + 12.0f * scale) : (card_y + (card_h - cov_size) * 0.5f);
  if (cfg_.show_cover) {
    const Gdiplus::RectF cov_rect(cov_x, cov_y, cov_size, cov_size);
    Gdiplus::GraphicsPath cov_path;
    AddRoundedRect(cov_path, cov_rect, cover_r);
    {
      Gdiplus::GraphicsState saved = g.Save();
      g.SetClip(&cov_path);
      if (cover_bitmap_) {
        g.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
        g.DrawImage(cover_bitmap_, cov_rect);
      } else {
        Gdiplus::SolidBrush ph_bg(
            ToGdiColor(cfg_.accent_argb, cfg_.is_dark ? 52 : 36));
        g.FillRectangle(&ph_bg, cov_rect);
        Gdiplus::FontFamily sym_fam(L"Segoe UI Symbol");
        const Gdiplus::FontFamily* sf =
            sym_fam.IsAvailable() ? &sym_fam
                                  : Gdiplus::FontFamily::GenericSansSerif();
        Gdiplus::Font note_font(sf, 24.0f * scale, Gdiplus::FontStyleRegular,
                                Gdiplus::UnitPixel);
        Gdiplus::StringFormat cfmt;
        cfmt.SetAlignment(Gdiplus::StringAlignmentCenter);
        cfmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
        Gdiplus::SolidBrush nb(ToGdiColor(cfg_.accent_argb, 220));
        g.DrawString(L"\u266B", -1, &note_font, cov_rect, &cfmt, &nb);
      }
      g.Restore(saved);
    }
    Gdiplus::Pen cov_border(
        Gdiplus::Color(cfg_.is_dark ? 40 : 28, 255, 255, 255), 0.75f * scale);
    g.DrawPath(&cov_border, &cov_path);
  }

  // Right: primary lyric + secondary translation (or song subtitle).
  const float text_x =
      cfg_.show_cover ? (cov_x + cov_size + 14.0f * scale) : (card_x + 16.0f * scale);
  const float controls_reserve =
      (!locked_ && hovered_) ? (152.0f * scale) : (16.0f * scale);
  const float text_w = std::max(80.0f * scale, (card_x + card_w) - text_x - 16.0f * scale);
  const float top_line_w =
      (!locked_ && hovered_) ? std::max(80.0f * scale, (card_x + card_w) - text_x - controls_reserve) : text_w;

  const auto& second_line =
      (cfg_.show_translation && !translation_.empty()) ? translation_ : subtitle_;
  const auto* main_family = FontFamilyFor(ContainsCjk(primary_));
  const auto* sub_family = FontFamilyFor(ContainsCjk(second_line));

  const float main_px = std::clamp(static_cast<float>(cfg_.font_size) * 0.68f,
                                   15.0f, 24.0f) *
                        scale;
  const float sub_px = std::max(11.5f * scale, main_px * 0.68f);
  Gdiplus::Font main_font(main_family, main_px,
                          AvailableStyle(main_family, cfg_.bold_font),
                          Gdiplus::UnitPixel);
  Gdiplus::Font sub_font(sub_family, sub_px, AvailableStyle(sub_family, false),
                         Gdiplus::UnitPixel);

  Gdiplus::StringFormat lfmt;
  lfmt.SetAlignment(Gdiplus::StringAlignmentNear);
  lfmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
  lfmt.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
  lfmt.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap |
                      Gdiplus::StringFormatFlagsNoClip);

  const bool has_second = !second_line.empty();
  const float main_y =
      (has_second ? (cov_y + 4.0f * scale) : (cov_y + 12.0f * scale)) +
      (cfg_.word_float ? 2.5f * scale : 0.0f);
  const float main_h = 34.0f * scale;
  const Gdiplus::RectF main_rect(text_x, main_y, top_line_w, main_h);

  const uint32_t inactive_argb =
      cfg_.inactive_argb != 0
          ? cfg_.inactive_argb
          : ((cfg_.text_argb & 0x00FFFFFF) |
             (cfg_.is_dark ? (0x88u << 24) : (0x66u << 24)));
  DrawKaraokeText(g, primary_, main_font, main_rect, lfmt, cfg_.accent_argb,
                  inactive_argb, karaoke_progress_, cfg_.glow, scale, false,
                  0.78f);

  if (has_second) {
    Gdiplus::RectF sub_rect(text_x, main_y + main_h - 4.0f * scale, text_w,
                            24.0f * scale);
    Gdiplus::SolidBrush sb(ToGdiColor(cfg_.secondary_argb, 225));
    g.DrawString(second_line.c_str(), -1, &sub_font, sub_rect, &lfmt, &sb);
  }

  // Bottom: optional sleek progress bar (clickable to seek when unlocked).
  if (cfg_.show_progress) {
    const float bar_x = cov_x;
    const float bar_w = card_w - 28.0f * scale;
    const float bar_h = (!locked_ && hover_zone_ == HitZone::kProgress)
                            ? 6.0f * scale
                            : 4.0f * scale;
    const float bar_y = card_y + card_h - 12.0f * scale - bar_h * 0.5f;
    rc_progress_ =
        ToRectPx(bar_x, bar_y - 6.0f * scale, bar_w, bar_h + 12.0f * scale);

    Gdiplus::GraphicsPath track_path;
    AddRoundedRect(track_path, Gdiplus::RectF(bar_x, bar_y, bar_w, bar_h),
                   bar_h * 0.5f);
    Gdiplus::SolidBrush track_brush(
        cfg_.is_dark ? Gdiplus::Color(48, 255, 255, 255)
                     : Gdiplus::Color(36, 0, 0, 0));
    g.FillPath(&track_brush, &track_path);

    const float fill_w =
        bar_w * static_cast<float>(std::clamp(song_progress_, 0.0, 1.0));
    if (fill_w > 1.0f) {
      Gdiplus::GraphicsPath fill_path;
      AddRoundedRect(fill_path, Gdiplus::RectF(bar_x, bar_y, fill_w, bar_h),
                     bar_h * 0.5f);
      Gdiplus::SolidBrush fill_brush(ToGdiColor(cfg_.progress_argb, 245));
      g.FillPath(&fill_brush, &fill_path);
    }
  } else {
    rc_progress_ = RECT{};
  }

  // Compact hover controls (ONLY when unlocked & hovered).
  if (!locked_ && hovered_) {
    const float btn_sz = 24.0f * scale;
    const float gap = 4.0f * scale;
    const float pill_h = 28.0f * scale;
    const float pill_w = btn_sz * 5.0f + gap * 4.0f + 8.0f * scale;
    const float pill_x = card_x + card_w - 12.0f * scale - pill_w;
    const float pill_y = card_y + 10.0f * scale;

    Gdiplus::GraphicsPath cp;
    AddRoundedRect(cp, Gdiplus::RectF(pill_x, pill_y, pill_w, pill_h),
                   pill_h * 0.5f);
    Gdiplus::SolidBrush cbg(
        cfg_.is_dark ? Gdiplus::Color(150, 12, 12, 16)
                     : Gdiplus::Color(220, 240, 238, 234));
    g.FillPath(&cbg, &cp);
    Gdiplus::Pen cbd(ToGdiColor(cfg_.border_argb), 0.75f * scale);
    g.DrawPath(&cbd, &cp);

    auto draw_btn = [&](int idx, HitZone zone, const wchar_t* glyph,
                        RECT& out_rc) {
      const float bx = pill_x + 4.0f * scale + idx * (btn_sz + gap);
      const float by = pill_y + 2.0f * scale;
      out_rc = ToRectPx(bx, by, btn_sz, btn_sz);
      if (hover_zone_ == zone) {
        Gdiplus::GraphicsPath hp;
        AddRoundedRect(hp, Gdiplus::RectF(bx, by, btn_sz, btn_sz),
                       btn_sz * 0.5f);
        Gdiplus::SolidBrush hb(ToGdiColor(cfg_.accent_argb, 70));
        g.FillPath(&hb, &hp);
      }
      Gdiplus::FontFamily bfam(L"Segoe UI Symbol");
      const Gdiplus::FontFamily* bf =
          bfam.IsAvailable() ? &bfam : Gdiplus::FontFamily::GenericSansSerif();
      Gdiplus::Font bfont(bf, 11.5f * scale, Gdiplus::FontStyleRegular,
                          Gdiplus::UnitPixel);
      Gdiplus::StringFormat bfmt;
      bfmt.SetAlignment(Gdiplus::StringAlignmentCenter);
      bfmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
      Gdiplus::SolidBrush bb(ToGdiColor(
          hover_zone_ == zone ? cfg_.accent_argb : cfg_.text_argb, 235));
      g.DrawString(glyph, -1, &bfont,
                   Gdiplus::RectF(bx, by, btn_sz, btn_sz), &bfmt, &bb);
    };

    draw_btn(0, HitZone::kPrev, L"\u23EE", rc_prev_);
    draw_btn(1, HitZone::kPlayPause, playing_ ? L"\u23F8" : L"\u25B6",
             rc_play_);
    draw_btn(2, HitZone::kNext, L"\u23ED", rc_next_);
    draw_btn(3, HitZone::kToggleStyle, L"\u25A3", rc_style_);
    draw_btn(4, HitZone::kToggleLock, L"\U0001F512", rc_lock_);
  } else {
    rc_prev_ = rc_play_ = rc_next_ = rc_style_ = rc_lock_ = RECT{};
  }
}

DesktopLyricsWindow::HitZone DesktopLyricsWindow::HitTestControls(
    int cx, int cy, double* out_seek_frac) const {
  if (locked_ || cfg_.style != Style::kCard) return HitZone::kNone;
  if (hovered_) {
    if (PtInRectPx(rc_prev_, cx, cy)) return HitZone::kPrev;
    if (PtInRectPx(rc_play_, cx, cy)) return HitZone::kPlayPause;
    if (PtInRectPx(rc_next_, cx, cy)) return HitZone::kNext;
    if (PtInRectPx(rc_style_, cx, cy)) return HitZone::kToggleStyle;
    if (PtInRectPx(rc_lock_, cx, cy)) return HitZone::kToggleLock;
  }
  if (PtInRectPx(rc_progress_, cx, cy) &&
      rc_progress_.right > rc_progress_.left) {
    if (out_seek_frac) {
      *out_seek_frac = std::clamp(
          static_cast<double>(cx - rc_progress_.left) /
              static_cast<double>(rc_progress_.right - rc_progress_.left),
          0.0, 1.0);
    }
    return HitZone::kProgress;
  }
  return HitZone::kNone;
}

void DesktopLyricsWindow::Render() {
  if (!hwnd_ || !gdiplus_ready_) return;

  const UINT dpi = GetDpiForWindow(hwnd_);
  const float scale = dpi > 0 ? static_cast<float>(dpi) / 96.0f : 1.0f;
  int w = 0;
  int h = 0;
  const double ws = std::clamp(cfg_.width_scale, 0.75, 1.4);
  if (cfg_.style == Style::kCard) {
    w = std::max(340, static_cast<int>(std::round(540 * ws * scale)));
    h = std::max(
        82, static_cast<int>(
                std::round((cfg_.show_progress ? 108 : 94) * scale)));
  } else {
    w = std::max(340, static_cast<int>(std::round(760 * ws * scale)));
    const bool has_trans = cfg_.show_translation && !translation_.empty();
    const int base_h = has_trans ? 114 : 76;
    h = std::max(
        64, static_cast<int>(
                std::round((base_h + (cfg_.font_size - 28.0) * 1.45) * scale)));
  }

  if (w != win_w_ || h != win_h_) {
    win_w_ = w;
    win_h_ = h;
    const RECT rc = ClampToWorkArea(win_x_, win_y_, win_w_, win_h_);
    win_x_ = rc.left;
    win_y_ = rc.top;
  }

  const int sp_q = static_cast<int>(std::lround(std::clamp(song_progress_, 0.0, 1.0) * 500.0));
  const int kp_q = karaoke_progress_ < 0.0
                       ? -1
                       : static_cast<int>(std::lround(std::clamp(karaoke_progress_, 0.0, 1.0) * 200.0));
  if (last_render_.valid && last_render_.dpi == dpi &&
      last_render_.win_w == win_w_ && last_render_.win_h == win_h_ &&
      last_render_.locked == locked_ && last_render_.hovered == hovered_ &&
      last_render_.hover_zone == hover_zone_ &&
      last_render_.playing == playing_ && last_render_.song_prog_q == sp_q &&
      last_render_.karaoke_prog_q == kp_q &&
      last_render_.cover_gen == cover_gen_ &&
      last_render_.primary == primary_ &&
      last_render_.translation == translation_ &&
      last_render_.subtitle == subtitle_ &&
      WordSlicesEqual(last_render_.words, words_) &&
      ConfigEquals(last_render_.cfg, cfg_)) {
    return;
  }
  last_render_.valid = true;
  last_render_.dpi = dpi;
  last_render_.win_w = win_w_;
  last_render_.win_h = win_h_;
  last_render_.locked = locked_;
  last_render_.hovered = hovered_;
  last_render_.hover_zone = hover_zone_;
  last_render_.playing = playing_;
  last_render_.song_prog_q = sp_q;
  last_render_.karaoke_prog_q = kp_q;
  last_render_.cover_gen = cover_gen_;
  last_render_.primary = primary_;
  last_render_.translation = translation_;
  last_render_.subtitle = subtitle_;
  last_render_.words = words_;
  last_render_.cfg = cfg_;

  HDC screen_dc = GetDC(nullptr);
  HDC mem_dc = CreateCompatibleDC(screen_dc);
  BITMAPINFO bi{};
  bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bi.bmiHeader.biWidth = win_w_;
  bi.bmiHeader.biHeight = -win_h_;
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

    if (cfg_.style == Style::kCard) {
      RenderCard(g, scale);
    } else {
      RenderClassic(g, scale);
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
    case WM_FONTCHANGE:
      // Installed fonts can change while the selected family name stays put.
      ClearFontCache();
      if (visible_) Render();
      return 0;
    case WM_NCHITTEST:
      if (locked_) return HTTRANSPARENT;
      // Card style handles client-area buttons & progress seek directly.
      return cfg_.style == Style::kCard ? HTCLIENT : HTCAPTION;
    case WM_LBUTTONDOWN: {
      if (locked_) break;
      const int cx = GET_X_LPARAM(lp);
      const int cy = GET_Y_LPARAM(lp);
      double seek_frac = 0.0;
      const HitZone z = HitTestControls(cx, cy, &seek_frac);
      if (z == HitZone::kPrev && on_action_) {
        on_action_("prev");
        return 0;
      }
      if (z == HitZone::kPlayPause && on_action_) {
        on_action_("togglePlay");
        return 0;
      }
      if (z == HitZone::kNext && on_action_) {
        on_action_("next");
        return 0;
      }
      if (z == HitZone::kToggleStyle) {
        SetStyle(cfg_.style == Style::kCard ? Style::kClassic : Style::kCard);
        return 0;
      }
      if (z == HitZone::kToggleLock) {
        SetLocked(true);
        return 0;
      }
      if (z == HitZone::kProgress && on_seek_) {
        on_seek_(seek_frac);
        return 0;
      }
      // Drag card from empty surface.
      ReleaseCapture();
      SendMessageW(hwnd_, WM_NCLBUTTONDOWN, HTCAPTION, 0);
      return 0;
    }
    case WM_NCRBUTTONUP:
    case WM_RBUTTONUP: {
      POINT pt{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
      if (msg == WM_RBUTTONUP) ClientToScreen(hwnd_, &pt);
      ShowContextMenu(pt);
      return 0;
    }
    case WM_NCMOUSEMOVE:
    case WM_MOUSEMOVE: {
      if (!locked_) {
        bool need_render = false;
        if (!hovered_) {
          hovered_ = true;
          need_render = true;
        }
        if (msg == WM_MOUSEMOVE) {
          const int cx = GET_X_LPARAM(lp);
          const int cy = GET_Y_LPARAM(lp);
          const HitZone z = HitTestControls(cx, cy, nullptr);
          if (z != hover_zone_) {
            hover_zone_ = z;
            need_render = true;
          }
          SetCursor(LoadCursorW(
              nullptr, z == HitZone::kNone ? IDC_SIZEALL : IDC_HAND));
        }
        if (need_render) Render();
        const bool is_nc = (msg == WM_NCMOUSEMOVE);
        bool& tracking_flag = is_nc ? tracking_nc_mouse_ : tracking_client_mouse_;
        if (!tracking_flag) {
          TRACKMOUSEEVENT tme{};
          tme.cbSize = sizeof(tme);
          tme.dwFlags = TME_LEAVE | (is_nc ? TME_NONCLIENT : 0);
          tme.hwndTrack = hwnd_;
          if (TrackMouseEvent(&tme)) {
            tracking_flag = true;
          }
        }
      }
      break;
    }
    case WM_NCMOUSELEAVE:
      tracking_nc_mouse_ = false;
      if (!tracking_client_mouse_ &&
          (hovered_ || hover_zone_ != HitZone::kNone)) {
        hovered_ = false;
        hover_zone_ = HitZone::kNone;
        Render();
      }
      break;
    case WM_MOUSELEAVE:
      tracking_client_mouse_ = false;
      if (!tracking_nc_mouse_ &&
          (hovered_ || hover_zone_ != HitZone::kNone)) {
        hovered_ = false;
        hover_zone_ = HitZone::kNone;
        Render();
      }
      break;
    case WM_MOVE:
      if (hwnd_) {
        RECT rc{};
        if (GetWindowRect(hwnd_, &rc)) {
          win_x_ = rc.left;
          win_y_ = rc.top;
        }
      }
      break;
    case WM_EXITSIZEMOVE:
      SavePosition();
      break;
    case WM_DPICHANGED:
      if (lp) {
        const auto* suggested = reinterpret_cast<const RECT*>(lp);
        win_x_ = suggested->left;
        win_y_ = suggested->top;
      }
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
