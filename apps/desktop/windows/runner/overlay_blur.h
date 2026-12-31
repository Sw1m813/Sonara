#ifndef RUNNER_OVERLAY_BLUR_H_
#define RUNNER_OVERLAY_BLUR_H_

#include <algorithm>
#include <cstdint>
#include <vector>

// Fast 2-pass separable box blur on premultiplied 32-bit BGRA pixels (O(W*H))
// producing a smooth Gaussian-like diffuse glow with zero hard edges.
inline void ApplySeparableBoxBlurRaw(uint32_t* pixels_buf, int w, int h,
                                     int radius, std::vector<uint32_t>& tmp) {
  if (!pixels_buf || w <= 1 || h <= 1 || radius <= 0) return;
  const int r = std::clamp(radius, 1, 28);
  const uint32_t win = r * 2 + 1;
  // One reciprocal for both passes. With win <= 57, each sum <= 255 * 57,
  // so the product fits in 32 bits and the error is < 1/win. Truncating
  // therefore gives exactly the same value as integer division.
  const uint32_t inverse = ((1u << 24) + win - 1) / win;
  const auto mean = [inverse](uint32_t sum) { return (sum * inverse) >> 24; };
  const size_t pixels = static_cast<size_t>(w) * h;
  if (tmp.size() < pixels) tmp.resize(pixels);

  for (int pass = 0; pass < 2; ++pass) {
    // Horizontal pass: pixels_buf -> tmp
    for (int y = 0; y < h; ++y) {
      const uint32_t* src = pixels_buf + static_cast<size_t>(y) * w;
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
        dst[x] = (mean(sa) << 24) | (mean(sr) << 16) | (mean(sg) << 8) |
                 mean(sb);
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

    // Vertical pass: tmp -> pixels_buf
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
        uint32_t* dst = pixels_buf + static_cast<size_t>(y) * w;
        dst[x] = (mean(sa) << 24) | (mean(sr) << 16) | (mean(sg) << 8) |
                 mean(sb);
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
}

#endif  // RUNNER_OVERLAY_BLUR_H_
