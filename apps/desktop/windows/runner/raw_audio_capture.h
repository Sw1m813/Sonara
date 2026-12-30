// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

#ifndef RUNNER_RAW_AUDIO_CAPTURE_H_
#define RUNNER_RAW_AUDIO_CAPTURE_H_

#include <atomic>
#include <cstdint>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

struct RawCaptureProbe {
  bool available = false;
  bool is_lossless_raw = false;
  int sample_rate_hz = 48000;
  int bit_depth = 32;
  std::string device_name;
  std::string error;
};

struct RawCaptureResult {
  bool ok = false;
  bool is_lossless_raw = false;
  int sample_rate_hz = 48000;
  int bit_depth = 32;
  std::string device_name;
  std::string error;
  // Raw IEEE Float32 little-endian bytes (mono, 48 kHz) ready for Flutter.
  std::vector<uint8_t> pcm_float_bytes;
  // Optional synchronized WASAPI render loopback reference (mono, 48 kHz Float32).
  std::vector<uint8_t> ref_float_bytes;
};

/// WASAPI lossless raw microphone capture using AUDCLNT_STREAMOPTIONS_RAW to
/// bypass Windows APO noise suppression, echo cancellation, and AGC.
class RawAudioCapture {
 public:
  RawAudioCapture() = default;
  ~RawAudioCapture();

  RawAudioCapture(const RawAudioCapture&) = delete;
  RawAudioCapture& operator=(const RawAudioCapture&) = delete;

  RawCaptureProbe Probe();
  bool StartCapture(int duration_ms,
                    std::function<void(RawCaptureResult)> on_complete);
  bool StartDualCapture(int duration_ms,
                        std::function<void(RawCaptureResult)> on_complete);
  void Cancel();

 private:
  void RunCapture(int duration_ms,
                  std::function<void(RawCaptureResult)> on_complete);
  void RunDualCapture(int duration_ms,
                      std::function<void(RawCaptureResult)> on_complete);

  std::mutex mutex_;
  std::atomic<bool> cancel_requested_{false};
  std::atomic<bool> running_{false};
  std::thread worker_;
};

#endif  // RUNNER_RAW_AUDIO_CAPTURE_H_
