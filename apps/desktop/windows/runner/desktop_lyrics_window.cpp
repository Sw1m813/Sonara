#include "desktop_lyrics_window.h"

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
#include <set>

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

// Premultiplied BGRA SrcOver composite of a glow buffer onto the main DIB.
void BlendPremulOver(uint32_t* dst_buf, int dst_w, int dst_h,
                     const uint32_t* src_buf, int src_w, int src_h, int ox,
                     int oy) {
  if (!dst_buf || !src_buf) return;
  const int x0 = std::max(0, -ox);
  const int y0 = std::max(0, -oy);
  const int x1 = std::min(src_w, dst_w - ox);
  const int y1 = std::min(src_h, dst_h - oy);
  for (int sy = y0; sy < y1; ++sy) {
    uint32_t* drow = dst_buf + static_cast<size_t>(oy + sy) * dst_w;
    const uint32_t* srow = src_buf + static_cast<size_t>(sy) * src_w;
    for (int sx = x0; sx < x1; ++sx) {
      const uint32_t sp = srow[sx];
      const uint32_t sa = (sp >> 24) & 0xFF;
      if (sa == 0) continue;
      // A leading full-width glyph can put the glow buffer left of the DIB.
      uint32_t& pixel = drow[ox + sx];
      if (sa == 255) {
        pixel = sp;
        continue;
      }
      const uint32_t dp = pixel;
      const uint32_t inv = 255 - sa;
      const uint32_t oa = std::min<uint32_t>(255, sa + (((dp >> 24) & 0xFF) * inv + 127) / 255);
      const uint32_t or_ = std::min<uint32_t>(255, ((sp >> 16) & 0xFF) + (((dp >> 16) & 0xFF) * inv + 127) / 255);
      const uint32_t og = std::min<uint32_t>(255, ((sp >> 8) & 0xFF) + (((dp >> 8) & 0xFF) * inv + 127) / 255);
      const uint32_t ob = std::min<uint32_t>(255, (sp & 0xFF) + ((dp & 0xFF) * inv + 127) / 255);
      pixel = (oa << 24) | (or_ << 16) | (og << 8) | ob;
    }
  }
}

D2D1_COLOR_F ToD2DColor(uint32_t argb, float override_alpha = -1.0f) {
  const float a = override_alpha >= 0.0f
                      ? std::clamp(override_alpha, 0.0f, 1.0f)
                      : static_cast<float>((argb >> 24) & 0xFF) / 255.0f;
  return D2D1::ColorF(static_cast<float>((argb >> 16) & 0xFF) / 255.0f,
                      static_cast<float>((argb >> 8) & 0xFF) / 255.0f,
                      static_cast<float>(argb & 0xFF) / 255.0f, a);
}

int GlowBlurRadius(const DesktopLyricsWindow::Config& cfg, float scale) {
  if (!cfg.glow || cfg.glow_radius <= 0.5 || cfg.glow_intensity <= 0.01) {
    return 0;
  }
  return std::clamp(
      static_cast<int>(std::lround(cfg.glow_radius * 0.55 * scale)), 2, 24);
}

// DirectWrite aligns the advance box. Full-width punctuation can have more
// than half an em of empty space inside that box, different for each font.
struct InkBounds {
  float left = 0;
  float right = 0;

  float Offset(float width, DesktopLyricsWindow::TextAlign align) const {
    if (right <= left) return 0;
    using Align = DesktopLyricsWindow::TextAlign;
    if (align == Align::kLeft) return -left;
    if (align == Align::kRight) return width - right;
    return (width - left - right) * 0.5f;
  }
};

InkBounds LayoutInk(IDWriteTextLayout* layout) {
  DWRITE_OVERHANG_METRICS ink{};
  if (!layout || FAILED(layout->GetOverhangMetrics(&ink))) return {};
  return {-ink.left, layout->GetMaxWidth() + ink.right};
}

DWRITE_TEXT_ALIGNMENT ToDWriteAlignment(DesktopLyricsWindow::TextAlign align) {
  switch (align) {
    case DesktopLyricsWindow::TextAlign::kLeft:
      return DWRITE_TEXT_ALIGNMENT_LEADING;
    case DesktopLyricsWindow::TextAlign::kRight:
      return DWRITE_TEXT_ALIGNMENT_TRAILING;
    case DesktopLyricsWindow::TextAlign::kCenter:
    default:
      return DWRITE_TEXT_ALIGNMENT_CENTER;
  }
}

std::wstring ReadLocalizedString(IDWriteLocalizedStrings* names,
                                 const wchar_t* preferred_locale) {
  if (!names || names->GetCount() == 0) return {};
  UINT32 index = 0;
  BOOL exists = FALSE;
  if (preferred_locale && preferred_locale[0] != L'\0') {
    if (FAILED(names->FindLocaleName(preferred_locale, &index, &exists)) ||
        !exists) {
      index = 0;
    }
  }
  if (!exists) {
    if (FAILED(names->FindLocaleName(L"en-us", &index, &exists)) || !exists) {
      index = 0;
    }
  }
  UINT32 len = 0;
  if (FAILED(names->GetStringLength(index, &len)) || len == 0) return {};
  std::wstring out(len + 1, L'\0');
  if (FAILED(names->GetString(index, out.data(), len + 1))) return {};
  out.resize(len);
  return out;
}

bool MatchesFamilyLocalizedName(IDWriteFontFamily* family,
                                const std::wstring& target) {
  if (!family || target.empty()) return false;
  Microsoft::WRL::ComPtr<IDWriteLocalizedStrings> names;
  if (FAILED(family->GetFamilyNames(&names)) || !names) return false;
  const UINT32 count = names->GetCount();
  for (UINT32 i = 0; i < count; ++i) {
    UINT32 len = 0;
    if (FAILED(names->GetStringLength(i, &len)) || len == 0) continue;
    std::wstring buf(len + 1, L'\0');
    if (SUCCEEDED(names->GetString(i, buf.data(), len + 1))) {
      buf.resize(len);
      if (_wcsicmp(buf.c_str(), target.c_str()) == 0) return true;
    }
  }
  return false;
}

std::wstring ResolveInCollection(IDWriteFontCollection* coll,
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
        const std::wstring canonical = ReadLocalizedString(names.Get(), L"en-us");
        if (!canonical.empty()) return canonical;
      }
    }
    return requested;
  }
  const UINT32 count = coll->GetFontFamilyCount();
  for (UINT32 i = 0; i < count; ++i) {
    Microsoft::WRL::ComPtr<IDWriteFontFamily> fam;
    if (FAILED(coll->GetFontFamily(i, &fam)) || !fam) continue;
    if (MatchesFamilyLocalizedName(fam.Get(), requested)) {
      Microsoft::WRL::ComPtr<IDWriteLocalizedStrings> names;
      if (SUCCEEDED(fam->GetFamilyNames(&names)) && names) {
        const std::wstring canonical = ReadLocalizedString(names.Get(), L"en-us");
        if (!canonical.empty()) return canonical;
      }
    }
  }
  return {};
}

std::wstring ResolveSystemFamily(IDWriteFontCollection* sys_coll,
                                 const std::wstring& requested) {
  if (!sys_coll || requested.empty()) return {};
  if (auto direct = ResolveInCollection(sys_coll, requested); !direct.empty()) {
    return direct;
  }
  // Common CJK cross-platform preset aliases on Windows.
  static const std::pair<const wchar_t*, std::vector<const wchar_t*>> kAliases[] = {
      {L"Noto Sans CJK SC",
       {L"Noto Sans SC", L"Source Han Sans SC", L"Source Han Sans CN"}},
      {L"Noto Serif CJK SC",
       {L"Noto Serif SC", L"Source Han Serif SC", L"Source Han Serif CN"}},
      {L"Microsoft YaHei UI", {L"Microsoft YaHei", L"\u5fae\u8f6f\u96c5\u9ed1"}},
      {L"Microsoft YaHei", {L"Microsoft YaHei UI", L"\u5fae\u8f6f\u96c5\u9ed1"}},
      {L"Sarasa UI SC", {L"Sarasa Gothic SC", L"Sarasa Mono SC"}},
      {L"PingFang SC", {L"\u82f9\u65b9-\u7b80", L"PingFang"}},
  };
  for (const auto& entry : kAliases) {
    if (_wcsicmp(requested.c_str(), entry.first) == 0) {
      for (const wchar_t* alt : entry.second) {
        if (auto found = ResolveInCollection(sys_coll, alt); !found.empty()) {
          return found;
        }
      }
    }
  }
  return {};
}

Microsoft::WRL::ComPtr<IDWriteFactory> CreateSharedDWriteFactory() {
  Microsoft::WRL::ComPtr<IDWriteFactory> factory;
  DWriteCreateFactory(
      DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
      reinterpret_cast<IUnknown**>(factory.GetAddressOf()));
  return factory;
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
         a.text_align == b.text_align &&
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

}  // namespace

// Top-down DIBs are reusable for the whole animation. They belong to the
// runner thread and are discarded when the lyrics window is hidden.
struct DesktopLyricsWindow::Surface {
  HDC dc = nullptr;
  HBITMAP bitmap = nullptr;
  HGDIOBJ original = nullptr;
  uint32_t* pixels = nullptr;
  int width = 0;
  int height = 0;

  ~Surface() {
    if (original) SelectObject(dc, original);
    if (bitmap) DeleteObject(bitmap);
    if (dc) DeleteDC(dc);
  }

  bool Resize(int w, int h) {
    if (!dc) dc = CreateCompatibleDC(nullptr);
    if (!dc || w <= 0 || h <= 0) return false;
    if (width == w && height == h) return true;
    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = w;
    info.bmiHeader.biHeight = -h;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    void* bits = nullptr;
    HBITMAP next = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (!next) return false;
    HGDIOBJ old = SelectObject(dc, next);
    if (!old) {
      DeleteObject(next);
      return false;
    }
    if (!original) original = old;
    if (bitmap) DeleteObject(bitmap);
    bitmap = next;
    width = w;
    height = h;
    pixels = static_cast<uint32_t*>(bits);
    return true;
  }
};

struct DesktopLyricsWindow::TextEngine {
  Microsoft::WRL::ComPtr<ID2D1Factory> d2d_factory;
  Microsoft::WRL::ComPtr<ID2D1DCRenderTarget> dc_target;
  Microsoft::WRL::ComPtr<IDWriteFactory> dwrite_factory;
  Microsoft::WRL::ComPtr<IDWriteFactory5> dwrite_factory5;

  // BindDC can change the bitmap each frame without invalidating the target's
  // brushes. Release them together with the target on device loss.
  using Brush = Microsoft::WRL::ComPtr<ID2D1SolidColorBrush>;
  Brush active, inactive, outline, secondary, glow;

  // Both text lines share one DIB transfer. The optional glow pass runs on
  // its own surface before either line starts drawing on the main canvas.
  bool drawing = false;
  bool failed = false;
  bool BeginCanvas(HDC dc, int width, int height) {
    if (failed) return false;
    if (drawing) return true;
    const RECT bounds{0, 0, width, height};
    if (FAILED(dc_target->BindDC(dc, &bounds))) {
      failed = true;
      return false;
    }
    dc_target->BeginDraw();
    drawing = true;
    return true;
  }

  bool EndCanvas() {
    if (!drawing) return false;
    drawing = false;
    // Always end an open draw, but never publish a partial frame.
    return SUCCEEDED(dc_target->EndDraw()) && !failed;
  }

  ID2D1SolidColorBrush* BrushFor(Brush& brush, const D2D1_COLOR_F& color) {
    if (brush) {
      brush->SetColor(color);
    } else {
      if (FAILED(dc_target->CreateSolidColorBrush(color, &brush))) {
        failed = true;
        return nullptr;
      }
    }
    return brush.Get();
  }

  // Keep only the current line of each type. Scrolling and word animation
  // change the draw origin or color, never the underlying text geometry.
  struct Line {
    Microsoft::WRL::ComPtr<IDWriteTextLayout> layout;
    std::wstring text;
    std::wstring family;
    IDWriteFontCollection* collection = nullptr;
    float font_px = 0;
    bool bold = false;
    TextAlign align = TextAlign::kLeft;
    float width = 0;
    float height = 0;
    float offset = 0;
    float measured_left = 0;
    float measured_width = 0;
  };
  Line primary_line, secondary_line;
  std::vector<Microsoft::WRL::ComPtr<IDWriteTextLayout>> word_layouts;
  float word_height = 0;

  bool PrepareLine(Line& line, const std::wstring& text,
                   const std::wstring& family, IDWriteFontCollection* collection,
                   float font_px, bool bold, TextAlign align, float width,
                   float height) {
    if (line.layout && line.text == text && line.family == family &&
        line.collection == collection && line.font_px == font_px &&
        line.bold == bold && line.align == align && line.width == width &&
        line.height == height) {
      return true;
    }
    auto fmt = CreateFormat(family, collection, font_px, bold, align, true);
    if (!fmt) return false;
    Microsoft::WRL::ComPtr<IDWriteTextLayout> layout;
    if (FAILED(dwrite_factory->CreateTextLayout(
            text.c_str(), static_cast<UINT32>(text.size()), fmt.Get(), width,
            height, &layout)) || !layout) {
      return false;
    }
    line.layout = std::move(layout);
    line.text = text;
    line.family = family;
    line.collection = collection;
    line.font_px = font_px;
    line.bold = bold;
    line.align = align;
    line.width = width;
    line.height = height;
    line.offset = LayoutInk(line.layout.Get()).Offset(width, align);
    DWRITE_TEXT_METRICS metrics{};
    const bool measured =
        SUCCEEDED(line.layout->GetMetrics(&metrics)) && metrics.width > 1.0f;
    line.measured_left = measured ? metrics.left : 0.f;
    line.measured_width = measured ? metrics.width : width;
    return true;
  }

  Microsoft::WRL::ComPtr<IDWriteTextFormat> CreateFormat(
      const std::wstring& family_name, IDWriteFontCollection* collection,
      float font_px, bool bold, TextAlign align, bool trim_ellipsis) const {
    if (!dwrite_factory) return nullptr;
    Microsoft::WRL::ComPtr<IDWriteTextFormat> fmt;
    const DWRITE_FONT_WEIGHT weight =
        bold ? DWRITE_FONT_WEIGHT_BOLD : DWRITE_FONT_WEIGHT_REGULAR;
    const wchar_t* fam =
        family_name.empty() ? L"Microsoft YaHei UI" : family_name.c_str();
    if (FAILED(dwrite_factory->CreateTextFormat(
            fam, collection, weight, DWRITE_FONT_STYLE_NORMAL,
            DWRITE_FONT_STRETCH_NORMAL, font_px, L"", &fmt)) ||
        !fmt) {
      return nullptr;
    }
    fmt->SetTextAlignment(ToDWriteAlignment(align));
    fmt->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
    fmt->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
    if (trim_ellipsis) {
      Microsoft::WRL::ComPtr<IDWriteInlineObject> ellipsis;
      if (SUCCEEDED(
              dwrite_factory->CreateEllipsisTrimmingSign(fmt.Get(), &ellipsis)) &&
          ellipsis) {
        DWRITE_TRIMMING trimming{};
        trimming.granularity = DWRITE_TRIMMING_GRANULARITY_CHARACTER;
        fmt->SetTrimming(&trimming, ellipsis.Get());
      }
    }
    return fmt;
  }
};

// Resolves custom .ttf/.otf/.ttc files via DirectWrite private font sets
// (supporting CFF OpenType .otf and variable fonts that GDI+ rejects) as well
// as installed system and per-user Windows fonts.
struct DesktopLyricsWindow::FontFace {
  Microsoft::WRL::ComPtr<IDWriteFontCollection> collection;
  std::wstring family_name;
  bool valid = false;

  FontFace(IDWriteFactory* factory, IDWriteFactory5* factory5,
           const std::wstring& name, const std::wstring& path) {
    if (!factory) return;
    if (!path.empty() && factory5) {
      Microsoft::WRL::ComPtr<IDWriteFontFile> font_file;
      if (SUCCEEDED(factory5->CreateFontFileReference(path.c_str(), nullptr,
                                                      &font_file)) &&
          font_file) {
        Microsoft::WRL::ComPtr<IDWriteFontSetBuilder1> builder;
        if (SUCCEEDED(factory5->CreateFontSetBuilder(&builder)) && builder &&
            SUCCEEDED(builder->AddFontFile(font_file.Get()))) {
          Microsoft::WRL::ComPtr<IDWriteFontSet> font_set;
          Microsoft::WRL::ComPtr<IDWriteFontCollection1> custom_coll;
          if (SUCCEEDED(builder->CreateFontSet(&font_set)) && font_set &&
              font_set->GetFontCount() > 0 &&
              SUCCEEDED(factory5->CreateFontCollectionFromFontSet(
                  font_set.Get(), &custom_coll)) &&
              custom_coll && custom_coll->GetFontFamilyCount() > 0) {
            std::wstring resolved;
            if (custom_coll->GetFontFamilyCount() > 1 && !name.empty()) {
              resolved = ResolveInCollection(custom_coll.Get(), name);
            }
            if (resolved.empty()) {
              Microsoft::WRL::ComPtr<IDWriteFontFamily> first_fam;
              if (SUCCEEDED(custom_coll->GetFontFamily(0, &first_fam)) &&
                  first_fam) {
                Microsoft::WRL::ComPtr<IDWriteLocalizedStrings> names;
                if (SUCCEEDED(first_fam->GetFamilyNames(&names)) && names) {
                  resolved = ReadLocalizedString(names.Get(), L"en-us");
                }
              }
            }
            if (!resolved.empty()) {
              collection = custom_coll;
              family_name = std::move(resolved);
              valid = true;
              return;
            }
          }
        }
      }
    }
    if (!name.empty()) {
      Microsoft::WRL::ComPtr<IDWriteFontCollection> sys_coll;
      if (SUCCEEDED(factory->GetSystemFontCollection(&sys_coll, TRUE)) &&
          sys_coll) {
        std::wstring resolved = ResolveSystemFamily(sys_coll.Get(), name);
        if (!resolved.empty()) {
          family_name = std::move(resolved);
          valid = true;
        }
      }
    }
  }
};

bool DesktopLyricsWindow::CanLoadFontFile(const std::wstring& path) {
  if (path.empty() || path.find(L'\0') != std::wstring::npos) return false;
  auto factory = CreateSharedDWriteFactory();
  if (!factory) return false;
  Microsoft::WRL::ComPtr<IDWriteFactory5> factory5;
  factory.As(&factory5);
  return FontFace(factory.Get(), factory5.Get(), L"", path).valid;
}

std::vector<std::wstring> DesktopLyricsWindow::AvailableFontFamilies(
    const std::vector<std::wstring>& candidates) {
  std::vector<std::wstring> available;
  if (candidates.empty()) return available;
  auto factory = CreateSharedDWriteFactory();
  if (!factory) return available;
  Microsoft::WRL::ComPtr<IDWriteFontCollection> sys_coll;
  if (FAILED(factory->GetSystemFontCollection(&sys_coll, TRUE)) || !sys_coll) {
    return available;
  }
  for (const auto& name : candidates) {
    if (name.empty() || name.find(L'\0') != std::wstring::npos) continue;
    if (!ResolveSystemFamily(sys_coll.Get(), name).empty()) {
      available.push_back(name);
    }
  }
  return available;
}

std::vector<std::wstring> DesktopLyricsWindow::InstalledFontFamilies() {
  std::vector<std::wstring> result;
  auto factory = CreateSharedDWriteFactory();
  if (!factory) return result;
  Microsoft::WRL::ComPtr<IDWriteFontCollection> sys_coll;
  if (FAILED(factory->GetSystemFontCollection(&sys_coll, TRUE)) || !sys_coll) {
    return result;
  }
  wchar_t locale_name[LOCALE_NAME_MAX_LENGTH]{};
  const wchar_t* pref_locale =
      GetUserDefaultLocaleName(locale_name, LOCALE_NAME_MAX_LENGTH) > 0
          ? locale_name
          : L"en-us";
  std::set<std::wstring> seen;
  const UINT32 count = sys_coll->GetFontFamilyCount();
  for (UINT32 i = 0; i < count; ++i) {
    Microsoft::WRL::ComPtr<IDWriteFontFamily> fam;
    if (FAILED(sys_coll->GetFontFamily(i, &fam)) || !fam) continue;
    Microsoft::WRL::ComPtr<IDWriteLocalizedStrings> names;
    if (FAILED(fam->GetFamilyNames(&names)) || !names) continue;
    std::wstring display = ReadLocalizedString(names.Get(), pref_locale);
    if (!display.empty() && seen.insert(display).second) {
      result.push_back(std::move(display));
    }
  }
  std::sort(result.begin(), result.end(),
            [](const std::wstring& a, const std::wstring& b) {
              return _wcsicmp(a.c_str(), b.c_str()) < 0;
            });
  return result;
}

bool DesktopLyricsWindow::EnsureTextEngine() {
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
  engine->dwrite_factory = CreateSharedDWriteFactory();
  if (!engine->dwrite_factory) return false;
  engine->dwrite_factory.As(&engine->dwrite_factory5);
  text_engine_ = std::move(engine);
  return true;
}

void DesktopLyricsWindow::ClearFontCache() {
  if (text_engine_) {
    text_engine_->primary_line = {};
    text_engine_->secondary_line = {};
    text_engine_->word_layouts.clear();
  }
  cjk_font_.reset();
  primary_font_.reset();
  word_widths_.clear();
  word_scale_ = 0;
  last_render_.valid = false;
}

const DesktopLyricsWindow::FontFace* DesktopLyricsWindow::FontFaceFor(
    bool cjk) {
  if (!EnsureTextEngine()) return nullptr;
  auto* dw = text_engine_->dwrite_factory.Get();
  auto* dw5 = text_engine_->dwrite_factory5.Get();
  // A single explicit override should only load one private collection.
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
  overlay_.Stop();
  if (hwnd_) {
    EndMenu();
    SavePosition();
    DestroyWindow(hwnd_);
    hwnd_ = nullptr;
  }
  ReleaseSurfaces();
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

void DesktopLyricsWindow::ReleaseSurfaces() {
  last_render_.valid = false;
  canvas_.reset();
  glow_canvas_.reset();
  std::vector<uint32_t>().swap(chrome_pixels_);
  std::vector<uint32_t>().swap(blur_scratch_);
}

void DesktopLyricsWindow::SetVisible(bool visible) {
  if (visible && !hwnd_) {
    if (!Create()) return;
  }
  visible_ = visible;
  if (!hwnd_) return;
  ApplyVisibility();
  NotifyState();
}

void DesktopLyricsWindow::SetHiddenForPause(bool hidden) {
  if (hidden_for_pause_ == hidden) return;
  hidden_for_pause_ = hidden;
  // A pause must not turn off the user's menu toggle.
  if (visible_ && hwnd_) ApplyVisibility();
}

void DesktopLyricsWindow::ApplyVisibility() {
  if (visible_ && !hidden_for_pause_) {
    Render();
    overlay_.Show(hwnd_, locked_);
  } else {
    overlay_.Stop();
    hovered_ = false;
    hover_zone_ = HitZone::kNone;
    tracking_nc_mouse_ = tracking_client_mouse_ = false;
    SavePosition();
    ShowWindow(hwnd_, SW_HIDE);
    ReleaseSurfaces();
    text_engine_.reset();
  }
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
  overlay_.Refresh(locked_);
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
  if (last_render_.valid && primary_ == next_p && translation_ == translation &&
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

void DesktopLyricsWindow::DrawSingleLineText(
    HDC mem_dc, const std::wstring& text, const FontFace& face, float font_px,
    bool bold, float left, float top, float width, float height, uint32_t argb,
    bool drop_shadow, float scale, TextAlign align) {
  if (text.empty() || !EnsureTextEngine()) return;
  auto& line = text_engine_->secondary_line;
  if (!text_engine_->PrepareLine(line, text, face.family_name,
                                 face.collection.Get(), font_px, bold, align,
                                 width, height)) {
    text_engine_->failed = true;
    return;
  }
  left += line.offset;
  auto* rt = text_engine_->dc_target.Get();
  if (!text_engine_->BeginCanvas(mem_dc, win_w_, win_h_)) return;
  if (drop_shadow) {
    if (auto* shadow = text_engine_->BrushFor(
            text_engine_->outline, D2D1::ColorF(0, 0, 0, 150.0f / 255.0f))) {
      rt->DrawTextLayout(D2D1::Point2F(left + 1.0f * scale, top + 1.5f * scale),
                         line.layout.Get(), shadow,
                         D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
    }
  }
  if (auto* brush = text_engine_->BrushFor(text_engine_->secondary,
                                          ToD2DColor(argb))) {
    rt->DrawTextLayout(D2D1::Point2F(left, top), line.layout.Get(), brush,
                       D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
  }
}

void DesktopLyricsWindow::DrawKaraokeText(
    HDC mem_dc, uint32_t* canvas_bits, const std::wstring& text,
    const FontFace& face, float font_px, bool bold, float rect_x, float top,
    float rect_w, float height, uint32_t active_argb, uint32_t inactive_argb,
    double karaoke_progress, int blur_r, float scale, TextAlign align,
    float lift_scale) {
  if (text.empty() || !EnsureTextEngine()) return;
  const bool can_glow = blur_r > 0;
  const int glow_pad = blur_r * 2 + static_cast<int>(std::ceil(10.0f * scale));

  auto* dw = text_engine_->dwrite_factory.Get();
  auto* rt = text_engine_->dc_target.Get();

  ID2D1SolidColorBrush* edge = nullptr;
  auto draw_stroke_or_shadow = [&](IDWriteTextLayout* layout, float x, float y) {
    if (!cfg_.text_stroke && !cfg_.is_dark) return;
    if (!edge) {
      const float color = cfg_.is_dark ? 0.0f : 1.0f;
      const float alpha = !cfg_.text_stroke ? 150.0f
                                            : (cfg_.is_dark ? 210.0f : 185.0f);
      edge = text_engine_->BrushFor(text_engine_->outline,
                                    D2D1::ColorF(color, color, color, alpha / 255.0f));
      if (!edge) return;
    }
    if (cfg_.text_stroke) {
      const float d = std::max(0.85f, 1.05f * scale);
      const float offsets[][2] = {{-d, 0}, {d, 0}, {0, -d}, {0, d}};
      for (const auto& off : offsets) {
        rt->DrawTextLayout(D2D1::Point2F(x + off[0], y + off[1]), layout, edge,
                           D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
      }
    } else {
      rt->DrawTextLayout(D2D1::Point2F(x + 1.0f * scale, y + 1.5f * scale),
                         layout, edge, D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
    }
  };

  auto render_glow_buffer =
      [&](int ox, int oy, int bw, int bh,
          const std::function<void(ID2D1DCRenderTarget*)>& paint_fn) {
        if (bw <= 2 || bh <= 2 || !canvas_bits) return;
        if (!glow_canvas_) glow_canvas_ = std::make_unique<Surface>();
        if (!glow_canvas_->Resize(bw, bh)) return;
        auto* pixels = glow_canvas_->pixels;
        std::fill_n(pixels, static_cast<size_t>(bw) * bh, 0u);
        const RECT grc{0, 0, bw, bh};
        if (FAILED(rt->BindDC(glow_canvas_->dc, &grc))) return;
        rt->BeginDraw();
        paint_fn(rt);
        if (FAILED(rt->EndDraw())) {
          text_engine_->failed = true;
          return;
        }
        ApplySeparableBoxBlurRaw(pixels, bw, bh, blur_r, blur_scratch_);
        BlendPremulOver(canvas_bits, win_w_, win_h_, pixels, bw, bh, ox, oy);
      };

  // Per-word path with true offscreen soft Gaussian-like glow and wave-float.
  if (words_.empty()) {
    text_engine_->word_layouts.clear();
  } else {
    // UpdateLyrics invalidates widths on any word text change, including
    // equal-length replacements. Config and font changes do the same.
    auto& layouts = text_engine_->word_layouts;
    const bool measure =
        word_scale_ != scale || word_widths_.size() != words_.size() ||
        layouts.size() != words_.size() || text_engine_->word_height != height;
    if (measure) {
      const FontFace* latin = FontFaceFor(false);
      auto main_fmt = text_engine_->CreateFormat(
          face.family_name, face.collection.Get(), font_px, bold,
          TextAlign::kLeft, false);
      Microsoft::WRL::ComPtr<IDWriteTextFormat> latin_fmt;
      if (latin && latin != &face && ContainsCjk(primary_)) {
        latin_fmt = text_engine_->CreateFormat(
            latin->family_name, latin->collection.Get(), font_px, bold,
            TextAlign::kLeft, false);
      }
      layouts.clear();
      word_widths_.clear();
      if (main_fmt) {
        layouts.resize(words_.size());
        word_widths_.resize(words_.size());
        text_engine_->word_height = height;
        word_scale_ = scale;
        for (size_t i = 0; i < words_.size(); ++i) {
          const auto& word = words_[i].text;
          if (word.empty()) continue;
          auto* fmt = latin_fmt && !ContainsCjk(word) ? latin_fmt.Get()
                                                       : main_fmt.Get();
          DWRITE_TEXT_METRICS metrics{};
          if (FAILED(dw->CreateTextLayout(
                  word.c_str(), static_cast<UINT32>(word.size()), fmt, 10000.0f,
                  height, &layouts[i])) || !layouts[i] ||
              FAILED(layouts[i]->GetMetrics(&metrics))) {
            // Render the complete fallback line and retry on the next frame.
            layouts.clear();
            word_widths_.clear();
            break;
          }
          word_widths_[i] =
              std::max(0.0f, metrics.widthIncludingTrailingWhitespace);
        }
      }
    }
    if (!layouts.empty()) {
      const auto& widths = word_widths_;
      float total_w = 0.0f;
      float glow_left = 0.0f, glow_right = 0.0f;
      InkBounds ink;
      for (size_t i = 0; i < words_.size(); ++i) {
        if (measure && layouts[i] &&
            words_[i].text.find_first_not_of(L" \t\r\n\u3000") !=
                std::wstring::npos) {
          const auto run = LayoutInk(layouts[i].Get());
          if (run.right > run.left) {
            if (ink.right <= ink.left) ink.left = total_w + run.left;
            ink.right = total_w + run.right;
          }
        }
        if (words_[i].glow > 0.015f && !words_[i].text.empty()) {
          if (glow_right == 0.0f) glow_left = total_w;
          glow_right = total_w + widths[i];
        }
        total_w += widths[i];
      }
      if (measure) {
        word_ink_left_ = ink.left;
        word_ink_right_ = ink.right;
      }

      if (total_w > 1.0f && total_w <= rect_w + 2.0f) {
        // Shift the entire run once, preserving word spacing and the sweep.
        const InkBounds bounds = word_ink_right_ > word_ink_left_
                                     ? InkBounds{word_ink_left_, word_ink_right_}
                                     : InkBounds{0.0f, total_w};
        const float start_x = rect_x + bounds.Offset(rect_w, align);

        if (can_glow && glow_right > glow_left) {
          const int ox =
              static_cast<int>(std::floor(start_x + glow_left)) - glow_pad;
          const int rx =
              static_cast<int>(std::ceil(start_x + glow_right)) + glow_pad;
          const int oy =
              static_cast<int>(std::floor(top - 8.0f * scale)) - glow_pad;
          const int ry =
              static_cast<int>(std::ceil(top + height + 6.0f * scale)) +
              glow_pad;
          render_glow_buffer(
              ox, oy, rx - ox, ry - oy, [&](ID2D1DCRenderTarget* grt) {
                auto* glow_brush = text_engine_->BrushFor(
                    text_engine_->glow, ToD2DColor(active_argb));
                if (!glow_brush) return;
                float cx = start_x;
                for (size_t i = 0; i < words_.size(); ++i) {
                  const auto& ws = words_[i];
                  if (ws.glow > 0.015f && layouts[i]) {
                    const float lift_px =
                        cfg_.word_float ? (ws.lift * scale * lift_scale) : 0.0f;
                    const float a = std::clamp(
                        static_cast<float>(ws.glow * cfg_.glow_intensity *
                                           (230.0 / 255.0)),
                        0.0f, 1.0f);
                    glow_brush->SetColor(ToD2DColor(active_argb, a));
                    grt->DrawTextLayout(
                        D2D1::Point2F(cx - ox, top + lift_px - oy),
                        layouts[i].Get(), glow_brush,
                        D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
                  }
                  cx += widths[i];
                }
              });
        }

        if (text_engine_->BeginCanvas(mem_dc, win_w_, win_h_)) {
          auto* ib = text_engine_->BrushFor(text_engine_->inactive,
                                           ToD2DColor(inactive_argb));
          auto* ab = text_engine_->BrushFor(text_engine_->active,
                                           ToD2DColor(active_argb));
          float cx = start_x;
          for (size_t i = 0; i < words_.size(); ++i) {
            const auto& ws = words_[i];
            if (layouts[i] && ib && ab) {
              const float lift_px =
                  cfg_.word_float ? (ws.lift * scale * lift_scale) : 0.0f;
              const float wy = top + lift_px;
              draw_stroke_or_shadow(layouts[i].Get(), cx, wy);
              if (ws.frac <= 0.001f) {
                rt->DrawTextLayout(D2D1::Point2F(cx, wy), layouts[i].Get(),
                                   ib,
                                   D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
              } else if (ws.frac >= 0.999f) {
                rt->DrawTextLayout(D2D1::Point2F(cx, wy), layouts[i].Get(),
                                   ab,
                                   D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
              } else {
                rt->DrawTextLayout(D2D1::Point2F(cx, wy), layouts[i].Get(),
                                   ib,
                                   D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
                const float fill_w =
                    widths[i] * std::clamp(ws.frac, 0.0f, 1.0f);
                if (fill_w > 0.3f) {
                  const float overhang = 4.0f * scale;
                  rt->PushAxisAlignedClip(
                      D2D1::RectF(cx - overhang, wy - 4.0f * scale,
                                  cx + fill_w, wy + height + 4.0f * scale),
                      D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
                  rt->DrawTextLayout(D2D1::Point2F(cx, wy), layouts[i].Get(),
                                     ab,
                                     D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
                  rt->PopAxisAlignedClip();
                }
              }
            }
            cx += widths[i];
          }
        }
        return;
      }
    }
  }

  // Fallback / overflow single-line path with true soft offscreen blur glow.
  auto& line = text_engine_->primary_line;
  if (!text_engine_->PrepareLine(line, text, face.family_name,
                                 face.collection.Get(), font_px, bold, align,
                                 rect_w, height)) {
    text_engine_->failed = true;
    return;
  }
  const auto& layout = line.layout;
  rect_x += line.offset;
  const float meas_x = rect_x + line.measured_left;
  const float meas_w = line.measured_width;

  if (can_glow && karaoke_progress != 0.0) {
    const int ox = std::max(0, static_cast<int>(std::floor(meas_x)) - glow_pad);
    const int oy = std::max(0, static_cast<int>(std::floor(top)) - glow_pad);
    const int rx =
        std::min(win_w_, static_cast<int>(std::ceil(meas_x + meas_w)) + glow_pad);
    const int ry =
        std::min(win_h_, static_cast<int>(std::ceil(top + height)) + glow_pad);
    render_glow_buffer(ox, oy, rx - ox, ry - oy, [&](ID2D1DCRenderTarget* grt) {
      const float a = std::clamp(
          static_cast<float>(0.72 * cfg_.glow_intensity * (220.0 / 255.0)), 0.0f,
          1.0f);
      if (auto* gb = text_engine_->BrushFor(text_engine_->glow,
                                            ToD2DColor(active_argb, a))) {
        grt->DrawTextLayout(D2D1::Point2F(rect_x - ox, top - oy), layout.Get(),
                            gb, D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
      }
    });
  }

  if (!text_engine_->BeginCanvas(mem_dc, win_w_, win_h_)) return;
  draw_stroke_or_shadow(layout.Get(), rect_x, top);

  if (karaoke_progress < 0.0) {
    if (auto* solid = text_engine_->BrushFor(
            text_engine_->active, ToD2DColor(playing_ ? active_argb : cfg_.text_argb))) {
      rt->DrawTextLayout(D2D1::Point2F(rect_x, top), layout.Get(), solid,
                         D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
    }
  } else {
    if (auto* base_brush = text_engine_->BrushFor(text_engine_->inactive,
                                                 ToD2DColor(inactive_argb))) {
      rt->DrawTextLayout(D2D1::Point2F(rect_x, top), layout.Get(),
                         base_brush,
                         D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
    }
    const float fill_w =
        meas_w * static_cast<float>(std::clamp(karaoke_progress, 0.0, 1.0));
    if (fill_w > 0.5f) {
      const float overhang = 4.0f * scale;
      const float right = karaoke_progress >= 1.0 ? overhang : 0.0f;
      if (auto* active_brush = text_engine_->BrushFor(text_engine_->active,
                                                     ToD2DColor(active_argb))) {
        rt->PushAxisAlignedClip(
            D2D1::RectF(meas_x - overhang, top - 4.0f * scale,
                        meas_x + fill_w + right, top + height + 4.0f * scale),
            D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
        rt->DrawTextLayout(D2D1::Point2F(rect_x, top), layout.Get(),
                           active_brush,
                           D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
        rt->PopAxisAlignedClip();
      }
    }
  }
}

void DesktopLyricsWindow::RenderClassicChrome(Gdiplus::Graphics& g,
                                              float scale) {
  rc_prev_ = rc_play_ = rc_next_ = rc_style_ = rc_lock_ = rc_progress_ = RECT{};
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
}

bool DesktopLyricsWindow::RenderClassicText(HDC mem_dc, uint32_t* canvas_bits,
                                            float scale) {
  const bool has_trans = cfg_.show_translation && !translation_.empty();
  const FontFace* main_face = FontFaceFor(ContainsCjk(primary_));
  const FontFace* sub_face = FontFaceFor(ContainsCjk(translation_));
  if (!main_face) return false;

  const float main_px = static_cast<float>(cfg_.font_size) * scale;
  const float sub_px = std::max(12.0f * scale, main_px * 0.56f);
  // Reserve the same glow margin for both lines, even when only one glows.
  const int blur_r = GlowBlurRadius(cfg_, scale);
  const float pad_x = std::max(22.0f * scale, 2.0f * blur_r + 2.0f * scale);
  const float main_y =
      (has_trans ? 10.0f * scale : 6.0f * scale) +
      (cfg_.word_float ? 2.0f * scale : 0.0f);
  const float main_h = has_trans ? (win_h_ * 0.52f) : (win_h_ - 12.0f * scale);
  const float line_w = std::max(40.0f * scale, win_w_ - pad_x * 2.0f);

  const uint32_t inactive_argb =
      cfg_.inactive_argb != 0
          ? cfg_.inactive_argb
          : ((cfg_.text_argb & 0x00FFFFFF) | (0x90u << 24));
  DrawKaraokeText(mem_dc, canvas_bits, primary_, *main_face, main_px,
                  cfg_.bold_font, pad_x, main_y, line_w, main_h,
                  cfg_.accent_argb, inactive_argb, karaoke_progress_, blur_r,
                  scale, cfg_.text_align, 1.0f);

  if (has_trans && sub_face) {
    const uint32_t sub_argb =
        (cfg_.secondary_argb & 0x00FFFFFF) | (230u << 24);
    DrawSingleLineText(mem_dc, translation_, *sub_face, sub_px, false, pad_x,
                       main_y + main_h - 4.0f * scale, line_w, win_h_ * 0.36f,
                       sub_argb, cfg_.is_dark, scale, cfg_.text_align);
  }
  return text_engine_->EndCanvas();
}

void DesktopLyricsWindow::RenderCardChrome(Gdiplus::Graphics& g, float scale) {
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

bool DesktopLyricsWindow::RenderCardText(HDC mem_dc, uint32_t* canvas_bits,
                                         float scale) {
  const float pad = 4.0f * scale;
  const float card_x = pad;
  const float card_y = pad;
  const float card_w = static_cast<float>(win_w_) - pad * 2.0f;
  const float card_h = static_cast<float>(win_h_) - pad * 2.0f;
  const float cov_size = 66.0f * scale;
  const float cov_x = card_x + 14.0f * scale;
  const float cov_y = cfg_.show_progress
                          ? (card_y + 12.0f * scale)
                          : (card_y + (card_h - cov_size) * 0.5f);
  const int blur_r = GlowBlurRadius(cfg_, scale);
  const float inset = 2.0f * blur_r + 2.0f * scale;
  const float text_x = cfg_.show_cover
                           ? cov_x + cov_size + 14.0f * scale
                           : std::max(card_x + 16.0f * scale, inset);
  const float text_right = std::min(card_x + card_w - 16.0f * scale,
                                    win_w_ - inset);
  const float text_w = std::max(80.0f * scale, text_right - text_x);
  // The hover controls are 144 DIPs wide, with a 12 DIP outer margin.
  const float controls_reserve = (144.0f + 12.0f + 8.0f) * scale;
  const float top_line_w =
      (!locked_ && hovered_)
          ? std::max(80.0f * scale,
                     (card_x + card_w) - text_x - controls_reserve)
          : text_w;

  const auto& second_line =
      (cfg_.show_translation && !translation_.empty()) ? translation_
                                                       : subtitle_;
  const FontFace* main_face = FontFaceFor(ContainsCjk(primary_));
  const FontFace* sub_face = FontFaceFor(ContainsCjk(second_line));
  if (!main_face) return false;

  const float main_px =
      std::clamp(static_cast<float>(cfg_.font_size) * 0.68f, 15.0f, 24.0f) *
      scale;
  const float sub_px = std::max(11.5f * scale, main_px * 0.68f);

  const bool has_second = !second_line.empty();
  const float main_y =
      (has_second ? (cov_y + 4.0f * scale) : (cov_y + 12.0f * scale)) +
      (cfg_.word_float ? 2.5f * scale : 0.0f);
  const float main_h = 34.0f * scale;

  const uint32_t inactive_argb =
      cfg_.inactive_argb != 0
          ? cfg_.inactive_argb
          : ((cfg_.text_argb & 0x00FFFFFF) |
             (cfg_.is_dark ? (0x88u << 24) : (0x66u << 24)));
  DrawKaraokeText(mem_dc, canvas_bits, primary_, *main_face, main_px,
                  cfg_.bold_font, text_x, main_y, top_line_w, main_h,
                  cfg_.accent_argb, inactive_argb, karaoke_progress_, blur_r,
                  scale, TextAlign::kLeft, 0.78f);

  if (has_second && sub_face) {
    const uint32_t sub_argb =
        (cfg_.secondary_argb & 0x00FFFFFF) | (225u << 24);
    DrawSingleLineText(mem_dc, second_line, *sub_face, sub_px, false, text_x,
                       main_y + main_h - 4.0f * scale, text_w, 24.0f * scale,
                       sub_argb, false, scale, TextAlign::kLeft);
  }
  return text_engine_->EndCanvas();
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
  if (!visible_ || hidden_for_pause_ || !hwnd_ || !gdiplus_ready_) return;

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

  const int sp_q = cfg_.style == Style::kCard && cfg_.show_progress
                       ? static_cast<int>(std::lround(song_progress_ * 500.0))
                       : 0;
  const int kp_q = karaoke_progress_ < 0.0
                       ? -1
                       : static_cast<int>(std::lround(std::clamp(karaoke_progress_, 0.0, 1.0) * 200.0));
  const bool same_chrome =
      last_render_.valid && last_render_.dpi == dpi &&
      last_render_.win_w == win_w_ && last_render_.win_h == win_h_ &&
      last_render_.locked == locked_ && last_render_.hovered == hovered_ &&
      last_render_.hover_zone == hover_zone_ &&
      last_render_.playing == playing_ && last_render_.song_prog_q == sp_q &&
      last_render_.cover_gen == cover_gen_ &&
      ConfigEquals(last_render_.cfg, cfg_);
  if (same_chrome && last_render_.karaoke_prog_q == kp_q &&
      last_render_.primary == primary_ &&
      last_render_.translation == translation_ &&
      last_render_.subtitle == subtitle_ &&
      WordSlicesEqual(last_render_.words, words_)) {
    return;
  }
  // A failed upload during a display mode switch must not suppress a retry.
  last_render_.valid = false;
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

  if (!canvas_) canvas_ = std::make_unique<Surface>();
  if (!canvas_->Resize(win_w_, win_h_)) return;
  HDC mem_dc = canvas_->dc;
  auto* canvas_bits = canvas_->pixels;
  const size_t pixels = static_cast<size_t>(win_w_) * win_h_;
  // The background and controls are independent of the moving words.
  if (same_chrome && chrome_pixels_.size() == pixels) {
    std::copy(chrome_pixels_.begin(), chrome_pixels_.end(), canvas_bits);
  } else {
    {
      Gdiplus::Graphics g(mem_dc);
      g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
      g.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
      g.Clear(Gdiplus::Color(0, 0, 0, 0));
      if (cfg_.style == Style::kCard) {
        RenderCardChrome(g, scale);
      } else {
        RenderClassicChrome(g, scale);
      }
    }
    chrome_pixels_.assign(canvas_bits, canvas_bits + pixels);
  }

  const bool drawn = cfg_.style == Style::kCard
                         ? RenderCardText(mem_dc, canvas_bits, scale)
                         : RenderClassicText(mem_dc, canvas_bits, scale);
  if (!drawn) {
    text_engine_.reset();
    return;
  }

  POINT dst_pos{win_x_, win_y_};
  SIZE win_size{win_w_, win_h_};
  POINT src_pos{0, 0};
  BLENDFUNCTION blend{};
  blend.BlendOp = AC_SRC_OVER;
  blend.SourceConstantAlpha = 255;
  blend.AlphaFormat = AC_SRC_ALPHA;
  last_render_.valid = UpdateLayeredWindow(hwnd_, nullptr, &dst_pos,
                                           &win_size, mem_dc, &src_pos, 0,
                                           &blend, ULW_ALPHA) != FALSE;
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
  if (overlay_.HandleMessage(msg, wp, locked_)) {
    if (overlay_.fullscreen() && hovered_) {
      hovered_ = false;
      hover_zone_ = HitZone::kNone;
      tracking_nc_mouse_ = false;
      tracking_client_mouse_ = false;
      Render();
    }
    return 0;
  }
  switch (msg) {
    case WM_FONTCHANGE:
      // Installed fonts can change while the selected family name stays put.
      ClearFontCache();
      if (visible_) Render();
      return 0;
    case WM_NCHITTEST:
      if (locked_ || overlay_.fullscreen()) return HTTRANSPARENT;
      // Card style handles client-area buttons & progress seek directly.
      return cfg_.style == Style::kCard ? HTCLIENT : HTCAPTION;
    case WM_LBUTTONDOWN: {
      if (locked_ || overlay_.fullscreen()) break;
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
      if (locked_ || overlay_.fullscreen()) break;
      POINT pt{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
      if (msg == WM_RBUTTONUP) ClientToScreen(hwnd_, &pt);
      ShowContextMenu(pt);
      return 0;
    }
    case WM_NCMOUSEMOVE:
    case WM_MOUSEMOVE: {
      if (!locked_ && !overlay_.fullscreen()) {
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
    case WM_DISPLAYCHANGE: {
      const RECT rc = ClampToWorkArea(win_x_, win_y_, win_w_, win_h_);
      if (rc.left != win_x_ || rc.top != win_y_) {
        SetWindowPos(hwnd_, nullptr, rc.left, rc.top, 0, 0,
                     SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOZORDER);
      }
      last_render_.valid = false;
      if (visible_) Render();
      overlay_.Refresh(locked_);
      return 0;
    }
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
      overlay_.Stop();
      last_render_.valid = false;
      SetWindowLongPtrW(hwnd_, GWLP_USERDATA, 0);
      hwnd_ = nullptr;
      return 0;
  }
  return DefWindowProcW(hwnd_, msg, wp, lp);
}
