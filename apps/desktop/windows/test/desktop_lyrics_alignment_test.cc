// Render into memory only. Link this test with desktop_lyrics_window.cpp.
#include "desktop_lyrics_window.h"

#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>

struct DesktopLyricsWindowTest {
  using Window = DesktopLyricsWindow;
  using Align = Window::TextAlign;

  static void Check(Window& window, Align align, bool timed, bool card,
                    float scale, double glow_radius) {
    Window::Config cfg;
    cfg.style = card ? Window::Style::kCard : Window::Style::kClassic;
    cfg.text_align = align;
    cfg.show_cover = false;
    cfg.glow = glow_radius > 0;
    cfg.glow_radius = glow_radius;
    cfg.accent_argb = cfg.inactive_argb = 0xFFFFFFFF;
    cfg.secondary_argb = 0xFFAAAAAA;
    window.Configure(cfg);

    const int width = static_cast<int>((card ? 540 : 760) * scale);
    const int height = static_cast<int>((card ? 108 : 114) * scale);
    window.win_w_ = width;
    window.win_h_ = height;
    HDC dc = CreateCompatibleDC(nullptr);
    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = width;
    info.bmiHeader.biHeight = -height;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    void* bits = nullptr;
    HBITMAP dib = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
    assert(dc && dib && bits);
    auto old = SelectObject(dc, dib);
    auto* pixels = static_cast<uint32_t*>(bits);

    // Full-width brackets carry different side bearings at each font size.
    // A progress-only update must keep the cached word layout aligned.
    const std::wstring text = L"\u300Clonging\u300D";
    for (float progress : {0.0f, 0.5f, 1.0f}) {
      std::vector<Window::WordSlice> words;
      if (timed) {
        for (wchar_t c : text) {
          words.push_back({std::wstring(1, c), progress, 0.0f, progress});
        }
      }
      window.UpdateLyrics(text, text, L"", true, 0, progress, std::move(words));
      std::fill_n(pixels, width * height, 0u);
      if (card) {
        window.RenderCardText(dc, pixels, scale);
      } else {
        window.RenderClassicText(dc, pixels, scale);
      }

      int left[] = {width, width};
      int right[] = {-1, -1};
      for (int y = 0; y < height; ++y) {
        const int line = y >= (card ? 52 : 66) * scale ? 1 : 0;
        for (int x = 0; x < width; ++x) {
          // Ignore the dark outline and faint glow outside the glyphs.
          if ((pixels[y * width + x] & 0xFF) < 90) continue;
          left[line] = std::min(left[line], x);
          right[line] = std::max(right[line], x);
        }
      }
      assert(right[0] >= left[0] && right[1] >= left[1]);
      if (align == Align::kLeft) {
        assert(std::abs(left[0] - left[1]) <= 2);
      } else if (align == Align::kRight) {
        assert(std::abs(right[0] - right[1]) <= 2);
      } else {
        assert(std::abs(left[0] + right[0] - left[1] - right[1]) <= 4);
      }
    }
    if (timed && align == Align::kLeft) {
      // A new line can have exactly the same word count. Both cached and
      // freshly measured layouts must render the replacement identically.
      const std::wstring replacement(text.size(), L'W');
      std::vector<Window::WordSlice> words(
          replacement.size(), {L"W", 0.5f, -2.0f, 0.25f});
      window.UpdateLyrics(replacement, L"New translation", L"", true, 0, 0.5,
                          std::move(words));
      const auto draw = [&] {
        std::fill_n(pixels, width * height, 0u);
        const bool ok = card ? window.RenderCardText(dc, pixels, scale)
                             : window.RenderClassicText(dc, pixels, scale);
        assert(ok);
      };
      draw();
      const std::vector<uint32_t> warm(pixels, pixels + width * height);
      window.ClearFontCache();
      draw();
      assert(std::equal(warm.begin(), warm.end(), pixels));
    }
    SelectObject(dc, old);
    DeleteObject(dib);
    DeleteDC(dc);
  }
};

int main() {
  using Test = DesktopLyricsWindowTest;
  using Align = Test::Align;
  DesktopLyricsWindow window;
  for (float scale : {1.0f, 1.5f}) {
    for (double radius : {0.0, 24.0, 36.0}) {
      for (bool timed : {false, true}) {
        for (Align align : {Align::kLeft, Align::kCenter, Align::kRight}) {
          Test::Check(window, align, timed, false, scale, radius);
        }
        Test::Check(window, Align::kLeft, timed, true, scale, radius);
      }
    }
  }
  std::puts("desktop_lyrics_alignment_test: ok");
}
