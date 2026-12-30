#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <unordered_map>

#include "desktop_lyrics_window.h"
#include "raw_audio_capture.h"
#include "track_banner_window.h"
#include "media_session.h"
#include "notifications.h"
#include "taskbar_controls.h"
#include "web_sign_in.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project,
                         bool start_minimized = false);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<TaskbarControls> taskbar_controls_;
  std::unique_ptr<WindowsMediaSession> media_session_;
  std::unique_ptr<WindowsNotifications> notifications_;
  std::unique_ptr<WebSignInHost> web_sign_in_;
  std::unique_ptr<DesktopLyricsWindow> desktop_lyrics_;
  std::unique_ptr<TrackBannerWindow> track_banner_;
  std::unique_ptr<RawAudioCapture> raw_capture_;
  std::mutex room_capture_mutex_;
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
      pending_room_capture_;
  std::optional<RawCaptureResult> completed_room_capture_;

  // "yesplaymusic/window": drag, caption buttons and their state. The title
  // bar is drawn by Flutter; see WindowButtons in lib/shell.dart.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> window_channel_;

  // "sonara/desktop_lyrics": independent Win32 desktop lyrics overlay window.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> lyrics_channel_;

  // "sonara/room_capture": WASAPI lossless raw mic capture for Room Acoustics.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      room_capture_channel_;

  // "yesplaymusic/hotkeys": system-wide global hotkeys via RegisterHotKey.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> hotkey_channel_;
  std::unordered_map<int, std::string> hotkeys_;
  int next_hotkey_id_ = 1;

  flutter::EncodableList RegisterGlobalHotkeys(
      bool enabled, const flutter::EncodableList& bindings);
  void UnregisterAllHotkeys();

  // Last state sent over |window_channel_|, so it's only sent on change.
  bool maximized_ = false;
  bool minimized_ = false;
  bool hidden_ = false;
  bool active_ = true;

  // Compact always-on-top Mini-Player window state.
  bool mini_mode_ = false;
  bool mini_always_on_top_ = true;
  bool has_normal_rect_ = false;
  bool normal_maximized_ = false;
  RECT normal_rect_{};

  void SendWindowState(bool active,
                       std::optional<bool> force_minimized = std::nullopt,
                       std::optional<bool> force_hidden = std::nullopt);
  void OnPlaybackStateChanged(const MediaPlaybackState& state);

  // Settings → "keep running after closing the window" (sent by Dart as
  // "prefs"). While on, a tray icon is shown and closing only hides the window.
  bool keep_running_ = true;
  bool start_minimized_ = false;
  bool tray_added_ = false;
  HICON selected_icon_ = nullptr;
  MediaPlaybackState playback_state_;
  std::wstring tray_tip_ = L"Sonara";
  std::wstring tray_show_label_ = L"Show window";
  std::wstring tray_quit_label_ = L"Quit";
  std::wstring tray_play_label_ = L"Play";
  std::wstring tray_pause_label_ = L"Pause";
  std::wstring tray_prev_label_ = L"Previous";
  std::wstring tray_next_label_ = L"Next";
  std::wstring tray_like_label_ = L"Like";
  std::wstring tray_unlike_label_ = L"Unlike";
  std::wstring tray_shuffle_label_ = L"Shuffle";
  std::wstring tray_repeat_label_ = L"Repeat All";
  std::wstring tray_repeat_one_label_;

  void SetKeepRunning(bool keep_running);
  void AddTrayIcon();
  void RemoveTrayIcon();
  void UpdateTrayTooltip();
  void ShowTrayMenu(POINT at);
  void RestoreWindow();
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
