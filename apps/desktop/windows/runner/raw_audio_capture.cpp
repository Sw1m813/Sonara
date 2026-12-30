// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

#include "raw_audio_capture.h"

#include <windows.h>
#include <initguid.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <ksmedia.h>
#include <mmreg.h>
#include <propsys.h>
#include <propvarutil.h>
#include <functiondiscoverykeys_devpkey.h>
#include <wrl/client.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>

using Microsoft::WRL::ComPtr;

namespace {

std::string Utf8FromWide(const wchar_t* wide) {
  if (!wide || !*wide) return {};
  const int len = static_cast<int>(wcslen(wide));
  const int needed = WideCharToMultiByte(CP_UTF8, 0, wide, len, nullptr, 0,
                                         nullptr, nullptr);
  if (needed <= 0) return {};
  std::string out(static_cast<size_t>(needed), '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide, len, out.data(), needed, nullptr,
                      nullptr);
  return out;
}

std::string ReadDeviceFriendlyName(IMMDevice* device) {
  if (!device) return {};
  ComPtr<IPropertyStore> store;
  if (FAILED(device->OpenPropertyStore(STGM_READ, &store)) || !store) {
    return {};
  }
  PROPVARIANT var;
  PropVariantInit(&var);
  std::string name;
  if (SUCCEEDED(store->GetValue(PKEY_Device_FriendlyName, &var))) {
    if (var.vt == VT_LPWSTR && var.pwszVal) {
      name = Utf8FromWide(var.pwszVal);
    }
  }
  PropVariantClear(&var);
  return name;
}

bool IsFloatFormat(const WAVEFORMATEX* fmt) {
  if (!fmt) return false;
  if (fmt->wFormatTag == WAVE_FORMAT_IEEE_FLOAT) return true;
  if (fmt->wFormatTag == WAVE_FORMAT_EXTENSIBLE &&
      fmt->cbSize >= sizeof(WAVEFORMATEXTENSIBLE) - sizeof(WAVEFORMATEX)) {
    const auto* ext = reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(fmt);
    return IsEqualGUID(ext->SubFormat, KSDATAFORMAT_SUBTYPE_IEEE_FLOAT) != 0;
  }
  return false;
}

int EffectiveBitDepth(const WAVEFORMATEX* fmt) {
  if (!fmt) return 16;
  if (fmt->wFormatTag == WAVE_FORMAT_EXTENSIBLE &&
      fmt->cbSize >= sizeof(WAVEFORMATEXTENSIBLE) - sizeof(WAVEFORMATEX)) {
    const auto* ext = reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(fmt);
    if (ext->Samples.wValidBitsPerSample > 0) {
      return ext->Samples.wValidBitsPerSample;
    }
  }
  return fmt->wBitsPerSample > 0 ? fmt->wBitsPerSample : 16;
}

// Extracts primary channel (ch 0) from interleaved WASAPI packet into float.
void AppendPrimaryChannelSamples(const BYTE* data, UINT32 frames,
                                 const WAVEFORMATEX* fmt,
                                 std::vector<float>& out) {
  if (!data || frames == 0 || !fmt || fmt->nChannels == 0) return;
  const bool is_float = IsFloatFormat(fmt);
  const UINT32 ch = fmt->nChannels;
  const UINT32 bits = fmt->wBitsPerSample;
  const size_t stride = fmt->nBlockAlign;

  out.reserve(out.size() + frames);
  for (UINT32 i = 0; i < frames; ++i) {
    const BYTE* frame = data + i * stride;
    float sample = 0.0f;
    if (is_float && bits == 32) {
      std::memcpy(&sample, frame, sizeof(float));
    } else if (is_float && bits == 64) {
      double d = 0.0;
      std::memcpy(&d, frame, sizeof(double));
      sample = static_cast<float>(d);
    } else if (!is_float && bits == 16) {
      int16_t v = 0;
      std::memcpy(&v, frame, sizeof(int16_t));
      sample = static_cast<float>(v) / 32768.0f;
    } else if (!is_float && bits == 24) {
      int32_t v = (static_cast<int32_t>(frame[0])) |
                  (static_cast<int32_t>(frame[1]) << 8) |
                  (static_cast<int32_t>(static_cast<int8_t>(frame[2])) << 16);
      sample = static_cast<float>(v) / 8388608.0f;
    } else if (!is_float && bits == 32) {
      int32_t v = 0;
      std::memcpy(&v, frame, sizeof(int32_t));
      sample = static_cast<float>(static_cast<double>(v) / 2147483648.0);
    } else if (ch > 0) {
      sample = 0.0f;
    }
    if (!std::isfinite(sample)) sample = 0.0f;
    out.push_back(std::clamp(sample, -1.0f, 1.0f));
  }
}

// Mixes stereo/multi-channel WASAPI loopback packet to mono float reference.
void AppendMonoMixSamples(const BYTE* data, UINT32 frames,
                          const WAVEFORMATEX* fmt,
                          std::vector<float>& out) {
  if (!data || frames == 0 || !fmt || fmt->nChannels == 0) return;
  const bool is_float = IsFloatFormat(fmt);
  const UINT32 ch = fmt->nChannels;
  const UINT32 bits = fmt->wBitsPerSample;
  const size_t bytes_per_sample = bits / 8;
  const size_t stride = fmt->nBlockAlign;

  out.reserve(out.size() + frames);
  for (UINT32 i = 0; i < frames; ++i) {
    const BYTE* frame = data + i * stride;
    double sum = 0.0;
    const UINT32 mix_ch = std::min<UINT32>(ch, 2);
    for (UINT32 c = 0; c < mix_ch; ++c) {
      const BYTE* ptr = frame + c * bytes_per_sample;
      double sample = 0.0;
      if (is_float && bits == 32) {
        float f = 0.0f;
        std::memcpy(&f, ptr, sizeof(float));
        sample = f;
      } else if (!is_float && bits == 16) {
        int16_t v = 0;
        std::memcpy(&v, ptr, sizeof(int16_t));
        sample = static_cast<double>(v) / 32768.0;
      } else if (!is_float && bits == 24) {
        int32_t v = (static_cast<int32_t>(ptr[0])) |
                    (static_cast<int32_t>(ptr[1]) << 8) |
                    (static_cast<int32_t>(static_cast<int8_t>(ptr[2])) << 16);
        sample = static_cast<double>(v) / 8388608.0;
      } else if (!is_float && bits == 32) {
        int32_t v = 0;
        std::memcpy(&v, ptr, sizeof(int32_t));
        sample = static_cast<double>(v) / 2147483648.0;
      }
      if (std::isfinite(sample)) sum += sample;
    }
    const float mono = static_cast<float>(sum / static_cast<double>(mix_ch));
    out.push_back(std::clamp(mono, -1.0f, 1.0f));
  }
}

std::vector<float> ResampleLinearTo48k(const std::vector<float>& src,
                                       int src_rate) {
  if (src.empty() || src_rate <= 0 || src_rate == 48000) return src;
  const double ratio = 48000.0 / static_cast<double>(src_rate);
  const size_t out_len =
      std::max<size_t>(1, static_cast<size_t>(std::llround(src.size() * ratio)));
  std::vector<float> out(out_len, 0.0f);
  const double step = static_cast<double>(src_rate) / 48000.0;
  for (size_t i = 0; i < out_len; ++i) {
    const double pos = static_cast<double>(i) * step;
    const size_t idx = static_cast<size_t>(pos);
    const double frac = pos - static_cast<double>(idx);
    if (idx + 1 < src.size()) {
      out[i] = static_cast<float>(src[idx] * (1.0 - frac) + src[idx + 1] * frac);
    } else if (idx < src.size()) {
      out[i] = src[idx];
    }
  }
  return out;
}

bool TryActivateCaptureClient(IMMDevice* device,
                              ComPtr<IAudioClient2>& client2,
                              bool& out_raw) {
  out_raw = false;
  HRESULT hr = device->Activate(__uuidof(IAudioClient2), CLSCTX_ALL, nullptr,
                                reinterpret_cast<void**>(client2.GetAddressOf()));
  if (FAILED(hr) || !client2) return false;

  AudioClientProperties props{};
  props.cbSize = sizeof(AudioClientProperties);
  props.bIsOffload = FALSE;
  props.eCategory = AudioCategory_Other;
  props.Options = AUDCLNT_STREAMOPTIONS_RAW;
  if (SUCCEEDED(client2->SetClientProperties(&props))) {
    out_raw = true;
  } else {
    props.Options = AUDCLNT_STREAMOPTIONS_NONE;
    client2->SetClientProperties(&props);
    out_raw = false;
  }
  return true;
}

}  // namespace

RawAudioCapture::~RawAudioCapture() { Cancel(); }

RawCaptureProbe RawAudioCapture::Probe() {
  RawCaptureProbe info;
  HRESULT hr_init = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  const bool com_owned = SUCCEEDED(hr_init);

  ComPtr<IMMDeviceEnumerator> enumerator;
  HRESULT hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                CLSCTX_ALL, IID_PPV_ARGS(&enumerator));
  if (FAILED(hr) || !enumerator) {
    info.error = "wasapi_enumerator_failed";
    if (com_owned) CoUninitialize();
    return info;
  }

  ComPtr<IMMDevice> device;
  hr = enumerator->GetDefaultAudioEndpoint(eCapture, eConsole, &device);
  if (FAILED(hr) || !device) {
    info.error = "no_microphone_device";
    if (com_owned) CoUninitialize();
    return info;
  }

  info.device_name = ReadDeviceFriendlyName(device.Get());
  ComPtr<IAudioClient2> client2;
  bool raw = false;
  if (!TryActivateCaptureClient(device.Get(), client2, raw)) {
    info.error = "wasapi_client_failed";
    if (com_owned) CoUninitialize();
    return info;
  }

  WAVEFORMATEX* mix = nullptr;
  hr = client2->GetMixFormat(&mix);
  if (SUCCEEDED(hr) && mix) {
    info.available = true;
    info.is_lossless_raw = raw;
    info.sample_rate_hz = static_cast<int>(mix->nSamplesPerSec);
    info.bit_depth = EffectiveBitDepth(mix);
    CoTaskMemFree(mix);
  } else {
    info.error = "wasapi_mix_format_failed";
  }

  if (com_owned) CoUninitialize();
  return info;
}

bool RawAudioCapture::StartCapture(
    int duration_ms, std::function<void(RawCaptureResult)> on_complete) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (running_.load()) return false;
  if (worker_.joinable()) worker_.join();
  cancel_requested_.store(false);
  running_.store(true);
  const int clamped = std::clamp(duration_ms, 1000, 15000);
  worker_ = std::thread(&RawAudioCapture::RunCapture, this, clamped,
                        std::move(on_complete));
  return true;
}

bool RawAudioCapture::StartDualCapture(
    int duration_ms, std::function<void(RawCaptureResult)> on_complete) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (running_.load()) return false;
  if (worker_.joinable()) worker_.join();
  cancel_requested_.store(false);
  running_.store(true);
  const int clamped = std::clamp(duration_ms, 2000, 12000);
  worker_ = std::thread(&RawAudioCapture::RunDualCapture, this, clamped,
                        std::move(on_complete));
  return true;
}

void RawAudioCapture::Cancel() {
  cancel_requested_.store(true);
  std::thread to_join;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (worker_.joinable()) {
      to_join = std::move(worker_);
    }
  }
  if (to_join.joinable()) {
    to_join.join();
  }
}

void RawAudioCapture::RunCapture(
    int duration_ms, std::function<void(RawCaptureResult)> on_complete) {
  RawCaptureResult res;
  HRESULT hr_init = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  const bool com_owned = SUCCEEDED(hr_init);

  auto finish = [&]() {
    if (com_owned) CoUninitialize();
    running_.store(false);
    if (on_complete) on_complete(std::move(res));
  };

  ComPtr<IMMDeviceEnumerator> enumerator;
  HRESULT hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                CLSCTX_ALL, IID_PPV_ARGS(&enumerator));
  if (FAILED(hr) || !enumerator) {
    res.error = "wasapi_enumerator_failed";
    finish();
    return;
  }

  ComPtr<IMMDevice> device;
  hr = enumerator->GetDefaultAudioEndpoint(eCapture, eConsole, &device);
  if (FAILED(hr) || !device) {
    res.error = "no_microphone_device";
    finish();
    return;
  }
  res.device_name = ReadDeviceFriendlyName(device.Get());

  ComPtr<IAudioClient2> client2;
  bool raw = false;
  if (!TryActivateCaptureClient(device.Get(), client2, raw)) {
    res.error = "wasapi_client_failed";
    finish();
    return;
  }

  WAVEFORMATEX* mix = nullptr;
  hr = client2->GetMixFormat(&mix);
  if (FAILED(hr) || !mix) {
    res.error = "wasapi_mix_format_failed";
    finish();
    return;
  }

  const int src_rate = static_cast<int>(mix->nSamplesPerSec);
  res.is_lossless_raw = raw;
  res.sample_rate_hz = 48000;
  res.bit_depth = EffectiveBitDepth(mix);

  // 100 ms buffer in 100-ns units
  constexpr REFERENCE_TIME kBufferDuration = 1000000;
  hr = client2->Initialize(AUDCLNT_SHAREMODE_SHARED, 0, kBufferDuration, 0, mix,
                           nullptr);
  if (FAILED(hr)) {
    CoTaskMemFree(mix);
    res.error = "wasapi_initialize_failed";
    finish();
    return;
  }

  ComPtr<IAudioCaptureClient> capture;
  hr = client2->GetService(IID_PPV_ARGS(&capture));
  if (FAILED(hr) || !capture) {
    CoTaskMemFree(mix);
    res.error = "wasapi_capture_service_failed";
    finish();
    return;
  }

  hr = client2->Start();
  if (FAILED(hr)) {
    CoTaskMemFree(mix);
    res.error = "wasapi_start_failed";
    finish();
    return;
  }

  const size_t target_frames = static_cast<size_t>(
      std::llround(static_cast<double>(src_rate) * duration_ms / 1000.0));
  std::vector<float> captured;
  captured.reserve(target_frames + static_cast<size_t>(src_rate / 4));

  const auto deadline = std::chrono::steady_clock::now() +
                        std::chrono::milliseconds(duration_ms + 400);

  while (!cancel_requested_.load() && captured.size() < target_frames &&
         std::chrono::steady_clock::now() < deadline) {
    UINT32 packet_len = 0;
    if (FAILED(capture->GetNextPacketSize(&packet_len))) break;
    if (packet_len == 0) {
      std::this_thread::sleep_for(std::chrono::milliseconds(5));
      continue;
    }
    while (packet_len > 0 && !cancel_requested_.load()) {
      BYTE* data = nullptr;
      UINT32 num_frames = 0;
      DWORD flags = 0;
      hr = capture->GetBuffer(&data, &num_frames, &flags, nullptr, nullptr);
      if (FAILED(hr)) break;
      if (flags & AUDCLNT_BUFFERFLAGS_SILENT) {
        captured.insert(captured.end(), num_frames, 0.0f);
      } else {
        AppendPrimaryChannelSamples(data, num_frames, mix, captured);
      }
      capture->ReleaseBuffer(num_frames);
      if (captured.size() >= target_frames) break;
      if (FAILED(capture->GetNextPacketSize(&packet_len))) break;
    }
  }

  client2->Stop();
  CoTaskMemFree(mix);

  if (cancel_requested_.load()) {
    res.error = "cancelled";
    finish();
    return;
  }

  if (captured.size() > target_frames) {
    captured.resize(target_frames);
  }
  auto mono_48k = ResampleLinearTo48k(captured, src_rate);
  if (mono_48k.empty()) {
    res.error = "empty_capture";
    finish();
    return;
  }

  res.pcm_float_bytes.resize(mono_48k.size() * sizeof(float));
  std::memcpy(res.pcm_float_bytes.data(), mono_48k.data(),
              res.pcm_float_bytes.size());
  res.ok = true;
  finish();
}

void RawAudioCapture::RunDualCapture(
    int duration_ms, std::function<void(RawCaptureResult)> on_complete) {
  RawCaptureResult res;
  HRESULT hr_init = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  const bool com_owned = SUCCEEDED(hr_init);

  auto finish = [&]() {
    if (com_owned) CoUninitialize();
    running_.store(false);
    if (on_complete) on_complete(std::move(res));
  };

  ComPtr<IMMDeviceEnumerator> enumerator;
  HRESULT hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                CLSCTX_ALL, IID_PPV_ARGS(&enumerator));
  if (FAILED(hr) || !enumerator) {
    res.error = "wasapi_enumerator_failed";
    finish();
    return;
  }

  // 1. Microphone endpoint (AUDCLNT_STREAMOPTIONS_RAW)
  ComPtr<IMMDevice> mic_device;
  hr = enumerator->GetDefaultAudioEndpoint(eCapture, eConsole, &mic_device);
  if (FAILED(hr) || !mic_device) {
    res.error = "no_microphone_device";
    finish();
    return;
  }
  res.device_name = ReadDeviceFriendlyName(mic_device.Get());

  ComPtr<IAudioClient2> mic_client;
  bool raw = false;
  if (!TryActivateCaptureClient(mic_device.Get(), mic_client, raw)) {
    res.error = "wasapi_mic_client_failed";
    finish();
    return;
  }
  WAVEFORMATEX* mic_mix = nullptr;
  hr = mic_client->GetMixFormat(&mic_mix);
  if (FAILED(hr) || !mic_mix) {
    res.error = "wasapi_mic_format_failed";
    finish();
    return;
  }

  // 2. Render loopback endpoint (captures playing music digital reference)
  ComPtr<IMMDevice> render_device;
  hr = enumerator->GetDefaultAudioEndpoint(eRender, eConsole, &render_device);
  if (FAILED(hr) || !render_device) {
    CoTaskMemFree(mic_mix);
    res.error = "no_render_device";
    finish();
    return;
  }
  ComPtr<IAudioClient> ref_client;
  hr = render_device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                               reinterpret_cast<void**>(ref_client.GetAddressOf()));
  if (FAILED(hr) || !ref_client) {
    CoTaskMemFree(mic_mix);
    res.error = "wasapi_loopback_client_failed";
    finish();
    return;
  }
  WAVEFORMATEX* ref_mix = nullptr;
  hr = ref_client->GetMixFormat(&ref_mix);
  if (FAILED(hr) || !ref_mix) {
    CoTaskMemFree(mic_mix);
    res.error = "wasapi_loopback_format_failed";
    finish();
    return;
  }

  constexpr REFERENCE_TIME kBuf = 1000000;  // 100 ms
  hr = mic_client->Initialize(AUDCLNT_SHAREMODE_SHARED, 0, kBuf, 0, mic_mix,
                              nullptr);
  if (FAILED(hr)) {
    CoTaskMemFree(mic_mix);
    CoTaskMemFree(ref_mix);
    res.error = "wasapi_mic_init_failed";
    finish();
    return;
  }
  hr = ref_client->Initialize(AUDCLNT_SHAREMODE_SHARED,
                              AUDCLNT_STREAMFLAGS_LOOPBACK, kBuf, 0, ref_mix,
                              nullptr);
  if (FAILED(hr)) {
    CoTaskMemFree(mic_mix);
    CoTaskMemFree(ref_mix);
    res.error = "wasapi_loopback_init_failed";
    finish();
    return;
  }

  ComPtr<IAudioCaptureClient> mic_cap;
  ComPtr<IAudioCaptureClient> ref_cap;
  if (FAILED(mic_client->GetService(IID_PPV_ARGS(&mic_cap))) || !mic_cap ||
      FAILED(ref_client->GetService(IID_PPV_ARGS(&ref_cap))) || !ref_cap) {
    CoTaskMemFree(mic_mix);
    CoTaskMemFree(ref_mix);
    res.error = "wasapi_capture_service_failed";
    finish();
    return;
  }

  const int mic_rate = static_cast<int>(mic_mix->nSamplesPerSec);
  const int ref_rate = static_cast<int>(ref_mix->nSamplesPerSec);
  res.is_lossless_raw = raw;
  res.sample_rate_hz = 48000;
  res.bit_depth = EffectiveBitDepth(mic_mix);

  if (FAILED(ref_client->Start()) || FAILED(mic_client->Start())) {
    ref_client->Stop();
    mic_client->Stop();
    CoTaskMemFree(mic_mix);
    CoTaskMemFree(ref_mix);
    res.error = "wasapi_dual_start_failed";
    finish();
    return;
  }

  const size_t mic_target = static_cast<size_t>(
      std::llround(static_cast<double>(mic_rate) * duration_ms / 1000.0));
  const size_t ref_target = static_cast<size_t>(
      std::llround(static_cast<double>(ref_rate) * duration_ms / 1000.0));

  std::vector<float> mic_buf;
  std::vector<float> ref_buf;
  mic_buf.reserve(mic_target + static_cast<size_t>(mic_rate / 4));
  ref_buf.reserve(ref_target + static_cast<size_t>(ref_rate / 4));

  const auto deadline = std::chrono::steady_clock::now() +
                        std::chrono::milliseconds(duration_ms + 500);

  while (!cancel_requested_.load() &&
         (mic_buf.size() < mic_target || ref_buf.size() < ref_target) &&
         std::chrono::steady_clock::now() < deadline) {
    bool drained = false;

    UINT32 ref_pkt = 0;
    while (ref_buf.size() < ref_target &&
           SUCCEEDED(ref_cap->GetNextPacketSize(&ref_pkt)) && ref_pkt > 0 &&
           !cancel_requested_.load()) {
      BYTE* data = nullptr;
      UINT32 frames = 0;
      DWORD flags = 0;
      if (FAILED(ref_cap->GetBuffer(&data, &frames, &flags, nullptr, nullptr)))
        break;
      if (flags & AUDCLNT_BUFFERFLAGS_SILENT) {
        ref_buf.insert(ref_buf.end(), frames, 0.0f);
      } else {
        AppendMonoMixSamples(data, frames, ref_mix, ref_buf);
      }
      ref_cap->ReleaseBuffer(frames);
      drained = true;
    }

    UINT32 mic_pkt = 0;
    while (mic_buf.size() < mic_target &&
           SUCCEEDED(mic_cap->GetNextPacketSize(&mic_pkt)) && mic_pkt > 0 &&
           !cancel_requested_.load()) {
      BYTE* data = nullptr;
      UINT32 frames = 0;
      DWORD flags = 0;
      if (FAILED(mic_cap->GetBuffer(&data, &frames, &flags, nullptr, nullptr)))
        break;
      if (flags & AUDCLNT_BUFFERFLAGS_SILENT) {
        mic_buf.insert(mic_buf.end(), frames, 0.0f);
      } else {
        AppendPrimaryChannelSamples(data, frames, mic_mix, mic_buf);
      }
      mic_cap->ReleaseBuffer(frames);
      drained = true;
    }

    if (!drained) {
      std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
  }

  mic_client->Stop();
  ref_client->Stop();
  CoTaskMemFree(mic_mix);
  CoTaskMemFree(ref_mix);

  if (cancel_requested_.load()) {
    res.error = "cancelled";
    finish();
    return;
  }

  if (mic_buf.size() > mic_target) mic_buf.resize(mic_target);
  if (ref_buf.size() > ref_target) ref_buf.resize(ref_target);

  auto mic_48k = ResampleLinearTo48k(mic_buf, mic_rate);
  auto ref_48k = ResampleLinearTo48k(ref_buf, ref_rate);
  if (mic_48k.empty() || ref_48k.empty()) {
    res.error = "empty_capture";
    finish();
    return;
  }

  res.pcm_float_bytes.resize(mic_48k.size() * sizeof(float));
  std::memcpy(res.pcm_float_bytes.data(), mic_48k.data(),
              res.pcm_float_bytes.size());
  res.ref_float_bytes.resize(ref_48k.size() * sizeof(float));
  std::memcpy(res.ref_float_bytes.data(), ref_48k.data(),
              res.ref_float_bytes.size());
  res.ok = true;
  finish();
}
