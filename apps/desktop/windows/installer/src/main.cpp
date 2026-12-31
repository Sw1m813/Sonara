// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <commctrl.h>
#include <dwmapi.h>
#include <objbase.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <wrl.h>

#include <WebView2.h>

#include <algorithm>
#include <atomic>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <string>
#include <thread>
#include <vector>

#include "archive.h"
#include "common.h"
#include "install_engine.h"
#include "resource.h"
#include "system_ops.h"

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;

namespace sonara_setup {
namespace {

constexpr wchar_t kWindowClass[] = L"SonaraLiquidGlassSetup";
constexpr UINT kMsgWorkerEvent = WM_APP + 10;

// DWM attributes (compatible with older Windows SDK headers if missing).
#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif
#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif
#ifndef DWMWA_SYSTEMBACKDROP_TYPE
#define DWMWA_SYSTEMBACKDROP_TYPE 38
#endif
#ifndef DWMWCP_ROUND
#define DWMWCP_ROUND 2
#endif
#ifndef DWMSBT_TRANSIENTWINDOW
#define DWMSBT_TRANSIENTWINDOW 3
#endif

enum class AppMode { kInstall, kUninstall, kPreview };

struct CliArgs {
  bool silent = false;
  bool uninstall = false;
  bool purgeData = false;
  bool noIcons = false;
  bool previewUi = false;
  bool expandCustom = false;
  bool previewProgress = false;
  bool previewDone = false;
  bool forceAllUsers = false;
  bool forceCurrentUser = false;
  std::wstring dirOverride;
  std::wstring uninstallTarget;
  std::wstring elevatedStatePath;
  std::wstring themeOverride;
};

struct ElevatedState {
  bool active = false;
  bool uninstall = false;
  bool allUsers = false;
  bool desktopIcon = false;
  bool firewall = true;
  bool autoStart = false;
  bool purgeData = false;
  std::wstring installDir;
  std::string lang;
  std::string theme;
};

struct AppContext {
  HWND hwnd = nullptr;
  HINSTANCE hInstance = nullptr;
  ComPtr<ICoreWebView2Environment> wvEnv;
  ComPtr<ICoreWebView2Controller> wvController;
  ComPtr<ICoreWebView2> wv;
  std::filesystem::path wvUserDataDir;

  std::filesystem::path selfExe;
  ArchiveInfo archive;
  ExistingInstall existing;
  AppMode mode = AppMode::kInstall;
  CliArgs cli;
  ElevatedState elevated;

  std::wstring currentInstallDir;
  bool isDark = false;
  bool isChinese = true;
  bool windowShown = false;
  bool workerRunning = false;
  int currentDipW = 540;
  int currentDipH = 378;
  std::thread worker;
  std::atomic<bool> cancelFlag{false};
};

AppContext* g_ctx = nullptr;

std::wstring GetSelfExePath() {
  std::wstring buf(MAX_PATH, L'\0');
  for (;;) {
    DWORD len = GetModuleFileNameW(nullptr, buf.data(), static_cast<DWORD>(buf.size()));
    if (len == 0) return {};
    if (len < buf.size()) {
      buf.resize(len);
      return buf;
    }
    buf.resize(buf.size() * 2);
  }
}

std::string LoadRcData(HINSTANCE hInst, int id) {
  HRSRC res = FindResourceW(hInst, MAKEINTRESOURCEW(id), RT_RCDATA);
  if (!res) return {};
  HGLOBAL mem = LoadResource(hInst, res);
  if (!mem) return {};
  DWORD size = SizeofResource(hInst, res);
  const void* ptr = LockResource(mem);
  if (!ptr || size == 0) return {};
  return std::string(static_cast<const char*>(ptr), size);
}

ComPtr<IStream> CreateMemoryStream(const std::string& data) {
  ComPtr<IStream> stream;
  HGLOBAL hg = GlobalAlloc(GMEM_MOVEABLE, data.size());
  if (!hg) return nullptr;
  void* dst = GlobalLock(hg);
  if (dst) {
    memcpy(dst, data.data(), data.size());
    GlobalUnlock(hg);
  }
  if (FAILED(CreateStreamOnHGlobal(hg, TRUE, &stream))) {
    GlobalFree(hg);
    return nullptr;
  }
  return stream;
}

void ApplyDwmStyle(HWND hwnd, bool isDark) {
  const BOOL dark = isDark ? TRUE : FALSE;
  DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark, sizeof(dark));
  const DWORD corner = DWMWCP_ROUND;
  DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, &corner, sizeof(corner));
  const DWORD backdrop = DWMSBT_TRANSIENTWINDOW;  // Win11 Acrylic glass
  DwmSetWindowAttribute(hwnd, DWMWA_SYSTEMBACKDROP_TYPE, &backdrop, sizeof(backdrop));
  MARGINS margins = {-1, -1, -1, -1};
  DwmExtendFrameIntoClientArea(hwnd, &margins);
}

void SyncWebViewBounds(AppContext& ctx) {
  if (!ctx.wvController) return;
  RECT rc{};
  GetClientRect(ctx.hwnd, &rc);
  ctx.wvController->put_Bounds(rc);
  ctx.wvController->NotifyParentWindowPositionChanged();
}

void ResizeAndCenter(HWND hwnd, int dipW, int dipH, bool recenter) {
  const UINT dpi = GetDpiForWindow(hwnd);
  const int pxW = MulDiv(dipW, dpi, 96);
  const int pxH = MulDiv(dipH, dpi, 96);

  if (recenter) {
    MONITORINFO mi{};
    mi.cbSize = sizeof(mi);
    HMONITOR mon = MonitorFromWindow(hwnd, MONITOR_DEFAULTTOPRIMARY);
    GetMonitorInfoW(mon, &mi);
    const int x = mi.rcWork.left + ((mi.rcWork.right - mi.rcWork.left) - pxW) / 2;
    const int y = mi.rcWork.top + ((mi.rcWork.bottom - mi.rcWork.top) - pxH) / 2;
    SetWindowPos(hwnd, nullptr, x, y, pxW, pxH, SWP_NOZORDER | SWP_NOACTIVATE);
  } else {
    RECT rc{};
    GetWindowRect(hwnd, &rc);
    const int cx = (rc.left + rc.right) / 2;
    const int cy = (rc.top + rc.bottom) / 2;
    SetWindowPos(hwnd, nullptr, cx - pxW / 2, cy - pxH / 2, pxW, pxH,
                 SWP_NOZORDER | SWP_NOACTIVATE);
  }
  if (g_ctx && g_ctx->hwnd == hwnd) {
    SyncWebViewBounds(*g_ctx);
  }
}

void PostJsonToWeb(AppContext& ctx, const std::string& json) {
  if (!ctx.wv) return;
  ctx.wv->PostWebMessageAsJson(Utf8ToWide(json).c_str());
}

void PostWorkerMessage(HWND hwnd, const std::string& json) {
  auto* copy = new std::string(json);
  if (!PostMessageW(hwnd, kMsgWorkerEvent, 0, reinterpret_cast<LPARAM>(copy))) {
    delete copy;
  }
}

bool TryReadValueArg(const std::wstring& arg, const wchar_t* prefix, std::wstring& out) {
  const size_t len = wcslen(prefix);
  if (_wcsnicmp(arg.c_str(), prefix, len) == 0) {
    out = arg.substr(len);
    if (out.size() >= 2 && out.front() == L'"' && out.back() == L'"') {
      out = out.substr(1, out.size() - 2);
    }
    return true;
  }
  return false;
}

CliArgs ParseCommandLine() {
  CliArgs out;
  int argc = 0;
  LPWSTR* argv = CommandLineToArgvW(GetCommandLineW(), &argc);
  if (!argv) return out;
  for (int i = 1; i < argc; ++i) {
    std::wstring arg = argv[i];
    if (_wcsicmp(arg.c_str(), L"/SILENT") == 0 ||
        _wcsicmp(arg.c_str(), L"/VERYSILENT") == 0 ||
        _wcsicmp(arg.c_str(), L"--silent") == 0) {
      out.silent = true;
    } else if (_wcsicmp(arg.c_str(), L"/SP-") == 0) {
      // Compatible with Inno Setup silent upgrade arguments.
    } else if (_wcsicmp(arg.c_str(), L"/NOICONS") == 0) {
      out.noIcons = true;
    } else if (_wcsicmp(arg.c_str(), L"/CURRENTUSER") == 0) {
      out.forceCurrentUser = true;
    } else if (_wcsicmp(arg.c_str(), L"/ALLUSERS") == 0) {
      out.forceAllUsers = true;
    } else if (_wcsicmp(arg.c_str(), L"/UNINSTALL") == 0 ||
               _wcsicmp(arg.c_str(), L"--uninstall") == 0) {
      out.uninstall = true;
    } else if (_wcsicmp(arg.c_str(), L"/PURGE-DATA") == 0 ||
               _wcsicmp(arg.c_str(), L"--purge-data") == 0) {
      out.purgeData = true;
    } else if (_wcsicmp(arg.c_str(), L"--preview-ui") == 0) {
      out.previewUi = true;
    } else if (_wcsicmp(arg.c_str(), L"--expand") == 0) {
      out.expandCustom = true;
    } else if (_wcsicmp(arg.c_str(), L"--progress") == 0) {
      out.previewProgress = true;
    } else if (_wcsicmp(arg.c_str(), L"--done") == 0) {
      out.previewDone = true;
    } else if (TryReadValueArg(arg, L"/DIR=", out.dirOverride) ||
               TryReadValueArg(arg, L"--dir=", out.dirOverride)) {
    } else if (TryReadValueArg(arg, L"--uninstall-target=", out.uninstallTarget)) {
      out.uninstall = true;
    } else if (TryReadValueArg(arg, L"--elevated-state=", out.elevatedStatePath)) {
    } else if (TryReadValueArg(arg, L"--theme=", out.themeOverride)) {
    }
  }
  LocalFree(argv);
  return out;
}

bool LoadAndDeleteElevatedState(const std::wstring& path, ElevatedState& out) {
  if (path.empty()) return false;
  std::ifstream in(path, std::ios::binary);
  if (!in) return false;
  std::ostringstream ss;
  ss << in.rdbuf();
  in.close();
  DeleteFileW(path.c_str());

  FlatJson json;
  if (!json.Parse(ss.str())) return false;
  out.active = true;
  out.uninstall = json.GetString("action") == "uninstall";
  out.installDir = json.GetWide("installDir");
  out.allUsers = json.GetBool("allUsers");
  out.desktopIcon = json.GetBool("desktopIcon");
  out.firewall = json.GetBool("firewall", true);
  out.autoStart = json.GetBool("autoStart");
  out.purgeData = json.GetBool("purgeData");
  out.lang = json.GetString("lang");
  out.theme = json.GetString("theme");
  return true;
}

bool ElevateAndRelaunch(HWND hwnd, const std::filesystem::path& selfExe,
                        const std::string& action, const std::wstring& installDir,
                        bool allUsers, bool desktopIcon, bool firewall,
                        bool autoStart, bool purgeData,
                        const std::string& lang, const std::string& theme,
                        bool& userCancelled) {
  userCancelled = false;
  wchar_t tmpDir[MAX_PATH] = {};
  GetTempPathW(MAX_PATH, tmpDir);
  std::wstring statePath = std::wstring(tmpDir) + L"sonara-elev-" +
                           std::to_wstring(GetCurrentProcessId()) + L".json";
  {
    std::ostringstream ss;
    ss << "{"
       << "\"action\":" << JsonEscape(action) << ","
       << "\"installDir\":" << JsonEscapeWide(installDir) << ","
       << "\"allUsers\":" << (allUsers ? "true" : "false") << ","
       << "\"desktopIcon\":" << (desktopIcon ? "true" : "false") << ","
       << "\"firewall\":" << (firewall ? "true" : "false") << ","
       << "\"autoStart\":" << (autoStart ? "true" : "false") << ","
       << "\"purgeData\":" << (purgeData ? "true" : "false") << ","
       << "\"lang\":" << JsonEscape(lang) << ","
       << "\"theme\":" << JsonEscape(theme)
       << "}";
    std::ofstream out(statePath, std::ios::binary | std::ios::trunc);
    if (!out) return false;
    out << ss.str();
  }
  std::wstring params = L"--elevated-state=\"" + statePath + L"\"";
  SHELLEXECUTEINFOW sei{};
  sei.cbSize = sizeof(sei);
  sei.hwnd = hwnd;
  sei.lpVerb = L"runas";
  sei.lpFile = selfExe.c_str();
  sei.lpParameters = params.c_str();
  sei.nShow = SW_SHOWNORMAL;
  if (!ShellExecuteExW(&sei)) {
    DeleteFileW(statePath.c_str());
    if (GetLastError() == ERROR_CANCELLED) {
      userCancelled = true;
    }
    return false;
  }
  return true;
}

std::wstring GetRawCommandLineArgs() {
  const wchar_t* cmd = GetCommandLineW();
  if (!cmd) return {};
  bool inQuote = false;
  while (*cmd) {
    if (*cmd == L'"') inQuote = !inQuote;
    else if (!inQuote && (*cmd == L' ' || *cmd == L'\t')) break;
    ++cmd;
  }
  while (*cmd == L' ' || *cmd == L'\t') ++cmd;
  return cmd;
}

bool SpawnTempUninstallerIfInsideTarget(const std::filesystem::path& selfExe,
                                        const std::filesystem::path& targetDir,
                                        const CliArgs& cli,
                                        int& outExitCode) {
  outExitCode = 0;
  std::error_code ec1, ec2;
  const auto selfParent = std::filesystem::weakly_canonical(selfExe.parent_path(), ec1);
  const auto target = std::filesystem::weakly_canonical(targetDir, ec2);
  if (_wcsicmp(selfParent.c_str(), target.c_str()) != 0) {
    return false;
  }
  wchar_t tmpDir[MAX_PATH] = {};
  GetTempPathW(MAX_PATH, tmpDir);
  const auto tempCopy = std::filesystem::path(tmpDir) /
                        (L"SonaraUninstall-" + std::to_wstring(GetCurrentProcessId()) + L".exe");
  std::error_code ec;
  std::filesystem::copy_file(selfExe, tempCopy,
                             std::filesystem::copy_options::overwrite_existing, ec);
  if (ec) return false;

  std::wstring params = L"--uninstall-target=\"" + targetDir.wstring() + L"\"";
  if (cli.silent) params += L" /SILENT";
  if (cli.purgeData) params += L" /PURGE-DATA";

  // Request UAC in one step when relaunching the temp uninstaller copy.
  if (!IsUserAdmin() && !IsTestSandboxActive() && !cli.previewUi) {
    SHELLEXECUTEINFOW sei{};
    sei.cbSize = sizeof(sei);
    sei.lpVerb = L"runas";
    sei.lpFile = tempCopy.c_str();
    sei.lpParameters = params.c_str();
    sei.nShow = cli.silent ? SW_HIDE : SW_SHOWNORMAL;
    if (!ShellExecuteExW(&sei)) {
      DeleteFileW(tempCopy.c_str());
      outExitCode = (GetLastError() == ERROR_CANCELLED) ? ERROR_CANCELLED : 1;
    }
    return true;
  }

  STARTUPINFOW si{};
  si.cb = sizeof(si);
  PROCESS_INFORMATION pi{};
  std::wstring cmd = L"\"" + tempCopy.wstring() + L"\" " + params;
  if (CreateProcessW(tempCopy.c_str(), cmd.data(), nullptr, nullptr, FALSE,
                     0, nullptr, tmpDir, &si, &pi)) {
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return true;
  }
  return false;
}

struct ComAptGuard {
  HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  ~ComAptGuard() {
    if (SUCCEEDED(hr)) CoUninitialize();
  }
};

void StartInstallWorker(AppContext& ctx, const InstallOptions& opts) {
  if (ctx.workerRunning) return;
  ctx.workerRunning = true;
  ctx.currentInstallDir = opts.installDir.wstring();
  if (ctx.worker.joinable()) ctx.worker.join();
  ctx.worker = std::thread([hwnd = ctx.hwnd, opts, info = ctx.archive,
                            cancel = &ctx.cancelFlag]() {
    ComAptGuard com;
    std::string err;
    auto cb = [hwnd](int pct, const std::string& stage, const std::wstring& detail) {
      std::ostringstream ss;
      ss << "{\"type\":\"progress\",\"percent\":" << pct
         << ",\"stage\":" << JsonEscape(stage)
         << ",\"detail\":" << JsonEscapeWide(detail) << "}";
      PostWorkerMessage(hwnd, ss.str());
    };
    const bool ok = RunInstall(opts, info, cb, err, cancel);
    if (ok) {
      PostWorkerMessage(hwnd, "{\"type\":\"done\"}");
    } else {
      std::ostringstream ss;
      ss << "{\"type\":\"error\",\"message\":" << JsonEscape(err) << "}";
      PostWorkerMessage(hwnd, ss.str());
    }
  });
}

void StartUninstallWorker(AppContext& ctx, const UninstallOptions& opts) {
  if (ctx.workerRunning) return;
  ctx.workerRunning = true;
  if (ctx.worker.joinable()) ctx.worker.join();
  ctx.worker = std::thread([hwnd = ctx.hwnd, opts, selfExe = ctx.selfExe]() {
    ComAptGuard com;
    std::string err;
    auto cb = [hwnd](int pct, const std::string& stage, const std::wstring& detail) {
      std::ostringstream ss;
      ss << "{\"type\":\"progress\",\"percent\":" << pct
         << ",\"stage\":" << JsonEscape(stage)
         << ",\"detail\":" << JsonEscapeWide(detail) << "}";
      PostWorkerMessage(hwnd, ss.str());
    };
    const bool ok = RunUninstall(opts, cb, err);
    if (ok) {
      // Schedule temporary uninstaller copy for cleanup on reboot if in %TEMP%.
      wchar_t tmpDir[MAX_PATH] = {};
      GetTempPathW(MAX_PATH, tmpDir);
      if (_wcsnicmp(selfExe.c_str(), tmpDir, wcslen(tmpDir)) == 0) {
        MoveFileExW(selfExe.c_str(), nullptr, MOVEFILE_DELAY_UNTIL_REBOOT);
      }
      PostWorkerMessage(hwnd, "{\"type\":\"done\"}");
    } else {
      std::ostringstream ss;
      ss << "{\"type\":\"error\",\"message\":" << JsonEscape(err) << "}";
      PostWorkerMessage(hwnd, ss.str());
    }
  });
}

void SendInitState(AppContext& ctx) {
  const bool defaultAllUsers =
      ctx.cli.forceAllUsers
          ? true
          : (ctx.cli.forceCurrentUser
                 ? false
                 : (ctx.existing.found ? ctx.existing.allUsers : true));
  const auto defUserDir = DefaultInstallDir(false);
  const auto defAllDir = DefaultInstallDir(true);
  const auto existingDir = ctx.existing.found
                               ? NormalizeLegacyInstallDir(ctx.existing.installDir)
                               : std::filesystem::path{};
  std::filesystem::path chosenDir =
      !ctx.cli.dirOverride.empty()
          ? std::filesystem::path(ctx.cli.dirOverride)
          : (ctx.existing.found ? existingDir
                                : (defaultAllUsers ? defAllDir : defUserDir));
  if (ctx.mode == AppMode::kUninstall) {
    chosenDir = !ctx.cli.uninstallTarget.empty()
                    ? std::filesystem::path(ctx.cli.uninstallTarget)
                    : ctx.selfExe.parent_path();
  }
  ctx.currentInstallDir = chosenDir.wstring();
  const uint64_t freeBytes = GetDiskFreeBytes(chosenDir);
  const uint64_t reqBytes = ctx.archive.valid ? (ctx.archive.uncompressedBytes + 16ULL * 1024 * 1024)
                                              : (150ULL * 1024 * 1024);

  const bool autoStartDefault =
      ctx.existing.found ? (IsAutoStartConfigured(chosenDir) ||
                            IsAutoStartConfigured(ctx.existing.installDir))
                         : false;

  std::string lang = ctx.isChinese ? "zh" : "en";
  std::string theme = ctx.isDark ? "dark" : "light";
  if (ctx.elevated.active) {
    if (!ctx.elevated.lang.empty()) lang = ctx.elevated.lang;
    if (!ctx.elevated.theme.empty()) theme = ctx.elevated.theme;
  }

  std::string modeStr = "install";
  if (ctx.mode == AppMode::kUninstall) modeStr = "uninstall";
  else if (ctx.mode == AppMode::kPreview) modeStr = "preview";

  std::ostringstream ss;
  ss << "{"
     << "\"type\":\"initState\","
     << "\"lang\":" << JsonEscape(lang) << ","
     << "\"theme\":" << JsonEscape(theme) << ","
     << "\"mode\":" << JsonEscape(modeStr) << ","
     << "\"version\":" << JsonEscape(ctx.archive.valid ? ctx.archive.version : "1.7.6") << ","
     << "\"arch\":" << JsonEscape(ctx.archive.valid ? ctx.archive.arch : "x64") << ","
     << "\"isUpgrade\":" << (ctx.existing.found ? "true" : "false") << ","
     << "\"isLegacyInno\":" << (ctx.existing.isLegacyInno ? "true" : "false") << ","
     << "\"existingVersion\":" << JsonEscapeWide(ctx.existing.version) << ","
     << "\"isAdmin\":" << (IsUserAdmin() ? "true" : "false") << ","
     << "\"allUsers\":" << (defaultAllUsers ? "true" : "false") << ","
     << "\"defaultUserDir\":" << JsonEscapeWide(defUserDir.wstring()) << ","
     << "\"defaultAllDir\":" << JsonEscapeWide(defAllDir.wstring()) << ","
     << "\"installDir\":" << JsonEscapeWide(chosenDir.wstring()) << ","
     << "\"requiredBytes\":" << reqBytes << ","
     << "\"freeBytes\":" << freeBytes << ","
     << "\"desktopIcon\":false,"
     << "\"firewall\":true,"
     << "\"autoStart\":" << (autoStartDefault ? "true" : "false") << ","
     << "\"expandCustom\":" << (ctx.cli.expandCustom ? "true" : "false") << ","
     << "\"previewProgress\":" << (ctx.cli.previewProgress ? "true" : "false") << ","
     << "\"previewDone\":" << (ctx.cli.previewDone ? "true" : "false") << ","
     << "\"startProgress\":" << (ctx.elevated.active ? "true" : "false")
     << "}";
  PostJsonToWeb(ctx, ss.str());

  if (ctx.elevated.active) {
    if (ctx.elevated.uninstall) {
      UninstallOptions uo;
      uo.installDir = ctx.elevated.installDir;
      uo.purgeUserData = ctx.elevated.purgeData;
      StartUninstallWorker(ctx, uo);
    } else {
      InstallOptions io;
      io.selfExePath = ctx.selfExe;
      io.installDir = ctx.elevated.installDir;
      io.previousInstallDir = ctx.existing.found
                                  ? std::filesystem::path(ctx.existing.installDir)
                                  : std::filesystem::path{};
      io.allUsers = ctx.elevated.allUsers;
      io.createStartMenuIcon = true;
      io.createDesktopIcon = ctx.elevated.desktopIcon;
      io.addFirewallRules = ctx.elevated.firewall;
      io.autoStart = ctx.elevated.autoStart;
      io.isUpgrade = ctx.existing.found;
      StartInstallWorker(ctx, io);
    }
  }
}

void HandleWebMessage(AppContext& ctx, const std::wstring& jsonWide) {
  FlatJson msg;
  if (!msg.Parse(WideToUtf8(jsonWide))) return;
  const std::string type = msg.GetString("type");

  if (type == "ready") {
    SendInitState(ctx);
    if (!ctx.windowShown) {
      ctx.windowShown = true;
      ResizeAndCenter(ctx.hwnd, ctx.currentDipW, ctx.currentDipH, true);
      ShowWindow(ctx.hwnd, SW_SHOW);
      if (ctx.wvController) {
        ctx.wvController->put_IsVisible(TRUE);
      }
      SyncWebViewBounds(ctx);
      SetForegroundWindow(ctx.hwnd);
    }
  } else if (type == "dragWindow") {
    ReleaseCapture();
    SendMessageW(ctx.hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
  } else if (type == "minimize") {
    ShowWindow(ctx.hwnd, SW_MINIMIZE);
  } else if (type == "close") {
    if (ctx.workerRunning) {
      ctx.cancelFlag.store(true);
    }
    DestroyWindow(ctx.hwnd);
  } else if (type == "resize") {
    const int w = static_cast<int>(std::clamp<uint64_t>(msg.GetUint64("width", 540), 380, 960));
    const int h = static_cast<int>(std::clamp<uint64_t>(msg.GetUint64("height", 378), 180, 760));
    if (w != ctx.currentDipW || h != ctx.currentDipH) {
      ctx.currentDipW = w;
      ctx.currentDipH = h;
      ResizeAndCenter(ctx.hwnd, w, h, false);
    }
  } else if (type == "setTheme") {
    ctx.isDark = (msg.GetString("theme") == "dark");
    ApplyDwmStyle(ctx.hwnd, ctx.isDark);
  } else if (type == "browseDir") {
    const std::wstring cur = msg.GetWide("currentDir");
    const std::wstring title =
        ctx.isChinese ? L"选择 Sonara 安装目录" : L"Select Sonara install folder";
    std::wstring picked = BrowseForFolder(ctx.hwnd, cur, title);
    if (!picked.empty()) {
      if (!IsSafeInstallOrUninstallDir(picked)) {
        picked = (std::filesystem::path(picked) / kAppName).wstring();
      }
      const uint64_t freeBytes = GetDiskFreeBytes(picked);
      std::ostringstream ss;
      ss << "{\"type\":\"dirSelected\",\"dir\":" << JsonEscapeWide(picked)
         << ",\"freeBytes\":" << freeBytes << "}";
      PostJsonToWeb(ctx, ss.str());
    }
  } else if (type == "getLicense") {
    const std::string lic = LoadRcData(ctx.hInstance, IDR_LICENSE_TXT);
    std::ostringstream ss;
    ss << "{\"type\":\"licenseText\",\"text\":" << JsonEscape(lic) << "}";
    PostJsonToWeb(ctx, ss.str());
  } else if (type == "launchApp") {
    const auto exe = std::filesystem::path(ctx.currentInstallDir) / kMainExeName;
    LaunchApp(exe);
    DestroyWindow(ctx.hwnd);
  } else if (type == "startInstall") {
    const std::wstring dir = msg.GetWide("installDir");
    const bool allUsers = msg.GetBool("allUsers");
    const bool desktopIcon = msg.GetBool("desktopIcon");
    const bool firewall = msg.GetBool("firewall", true);
    const bool autoStart = msg.GetBool("autoStart");
    const std::string lang = msg.GetString("lang", "zh");
    const std::string theme = msg.GetString("theme", "light");

    const bool needAdmin =
        !IsTestSandboxActive() && !IsUserAdmin() &&
        (allUsers || firewall || !IsDirectoryWritable(dir));
    if (needAdmin) {
      bool cancelled = false;
      if (ElevateAndRelaunch(ctx.hwnd, ctx.selfExe, "install", dir, allUsers,
                             desktopIcon, firewall, autoStart, false, lang, theme,
                             cancelled)) {
        DestroyWindow(ctx.hwnd);
        return;
      }
      if (cancelled) {
        PostJsonToWeb(ctx, "{\"type\":\"error\",\"code\":\"uac_cancelled\"}");
        return;
      }
    }

    InstallOptions io;
    io.selfExePath = ctx.selfExe;
    io.installDir = dir;
    io.previousInstallDir = ctx.existing.found
                                ? std::filesystem::path(ctx.existing.installDir)
                                : std::filesystem::path{};
    io.allUsers = allUsers;
    io.createStartMenuIcon = !ctx.cli.noIcons;
    io.createDesktopIcon = desktopIcon;
    io.addFirewallRules = firewall;
    io.autoStart = autoStart;
    io.isUpgrade = ctx.existing.found;
    StartInstallWorker(ctx, io);
  } else if (type == "startUninstall") {
    const bool purgeData = msg.GetBool("purgeData");
    const std::string lang = msg.GetString("lang", "zh");
    const std::string theme = msg.GetString("theme", "light");
    const bool needAdmin =
        !IsTestSandboxActive() && !IsUserAdmin() &&
        !IsDirectoryWritable(ctx.currentInstallDir);
    if (needAdmin) {
      bool cancelled = false;
      if (ElevateAndRelaunch(ctx.hwnd, ctx.selfExe, "uninstall",
                             ctx.currentInstallDir, false, false, false, false,
                             purgeData, lang, theme, cancelled)) {
        DestroyWindow(ctx.hwnd);
        return;
      }
      if (cancelled) {
        PostJsonToWeb(ctx, "{\"type\":\"error\",\"code\":\"uac_cancelled\"}");
        return;
      }
    }
    UninstallOptions uo;
    uo.installDir = ctx.currentInstallDir;
    uo.purgeUserData = purgeData;
    StartUninstallWorker(ctx, uo);
  }
}

void RunTaskDialogFallback(AppContext& ctx) {
  TASKDIALOGCONFIG cfg{};
  cfg.cbSize = sizeof(cfg);
  cfg.hwndParent = nullptr;
  cfg.dwFlags = TDF_ALLOW_DIALOG_CANCELLATION;
  cfg.pszWindowTitle = L"Sonara Setup";
  if (ctx.mode == AppMode::kUninstall) {
    cfg.pszMainInstruction = ctx.isChinese ? L"卸载 Sonara" : L"Uninstall Sonara";
    cfg.pszContent = ctx.isChinese
                         ? L"未能加载 WebView2 运行时，是否使用简洁模式继续卸载？（保留用户数据）"
                         : L"WebView2 runtime is unavailable. Uninstall using basic mode? (User data preserved)";
    cfg.dwCommonButtons = TDCBF_YES_BUTTON | TDCBF_NO_BUTTON;
    int btn = 0;
    if (SUCCEEDED(TaskDialogIndirect(&cfg, &btn, nullptr, nullptr)) && btn == IDYES) {
      UninstallOptions uo;
      uo.installDir = !ctx.cli.uninstallTarget.empty()
                          ? std::filesystem::path(ctx.cli.uninstallTarget)
                          : ctx.selfExe.parent_path();
      std::string err;
      RunUninstall(uo, nullptr, err);
    }
    return;
  }
  cfg.pszMainInstruction = ctx.isChinese ? L"安装 Sonara" : L"Install Sonara";
  cfg.pszContent = ctx.isChinese
                       ? L"未能加载 WebView2 运行时，是否使用简洁模式继续安装？"
                       : L"WebView2 runtime is unavailable. Continue installation in basic mode?";
  cfg.dwCommonButtons = TDCBF_YES_BUTTON | TDCBF_NO_BUTTON;
  int btn = 0;
  if (SUCCEEDED(TaskDialogIndirect(&cfg, &btn, nullptr, nullptr)) && btn == IDYES) {
    InstallOptions io;
    io.selfExePath = ctx.selfExe;
    io.installDir = DefaultInstallDir(IsUserAdmin());
    io.allUsers = IsUserAdmin();
    io.isUpgrade = ctx.existing.found;
    std::string err;
    if (RunInstall(io, ctx.archive, nullptr, err)) {
      LaunchApp(io.installDir / kMainExeName);
    } else {
      MessageBoxW(nullptr, Utf8ToWide(err).c_str(), L"Sonara Setup", MB_ICONERROR);
    }
  }
}

void InitializeWebView(AppContext& ctx) {
  wchar_t tmpDir[MAX_PATH] = {};
  GetTempPathW(MAX_PATH, tmpDir);
  ctx.wvUserDataDir = std::filesystem::path(tmpDir) /
                      (L"SonaraSetup-wv2-" + std::to_wstring(GetCurrentProcessId()));

  HRESULT hr = CreateCoreWebView2EnvironmentWithOptions(
      nullptr, ctx.wvUserDataDir.c_str(), nullptr,
      Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
          [&ctx](HRESULT envHr, ICoreWebView2Environment* env) -> HRESULT {
            if (FAILED(envHr) || !env) {
              DestroyWindow(ctx.hwnd);
              RunTaskDialogFallback(ctx);
              return S_OK;
            }
            ctx.wvEnv = env;
            env->CreateCoreWebView2Controller(
                ctx.hwnd,
                Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
                    [&ctx](HRESULT ctrlHr, ICoreWebView2Controller* controller) -> HRESULT {
                      if (FAILED(ctrlHr) || !controller) {
                        DestroyWindow(ctx.hwnd);
                        RunTaskDialogFallback(ctx);
                        return S_OK;
                      }
                      ctx.wvController = controller;
                      controller->get_CoreWebView2(&ctx.wv);

                      // Transparent WebView2 background so DWM Acrylic shows through.
                      ComPtr<ICoreWebView2Controller2> ctrl2;
                      if (SUCCEEDED(controller->QueryInterface(IID_PPV_ARGS(&ctrl2)))) {
                        COREWEBVIEW2_COLOR transparent{0, 0, 0, 0};
                        ctrl2->put_DefaultBackgroundColor(transparent);
                      }

                      controller->put_IsVisible(TRUE);
                      RECT rc{};
                      GetClientRect(ctx.hwnd, &rc);
                      controller->put_Bounds(rc);
                      controller->NotifyParentWindowPositionChanged();

                      ComPtr<ICoreWebView2Settings> settings;
                      if (SUCCEEDED(ctx.wv->get_Settings(&settings))) {
                        settings->put_AreDefaultContextMenusEnabled(FALSE);
                        settings->put_AreDevToolsEnabled(FALSE);
                        settings->put_IsStatusBarEnabled(FALSE);
                        settings->put_IsZoomControlEnabled(FALSE);
                      }

                      // Serve embedded UI/icon/license directly from RCDATA memory.
                      ctx.wv->AddWebResourceRequestedFilter(
                          L"https://sonara.installer/*",
                          COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL);
                      ctx.wv->add_WebResourceRequested(
                          Callback<ICoreWebView2WebResourceRequestedEventHandler>(
                              [&ctx](ICoreWebView2*,
                                     ICoreWebView2WebResourceRequestedEventArgs* args) -> HRESULT {
                                ComPtr<ICoreWebView2WebResourceRequest> req;
                                if (FAILED(args->get_Request(&req))) return S_OK;
                                LPWSTR uriRaw = nullptr;
                                req->get_Uri(&uriRaw);
                                std::wstring uri = uriRaw ? uriRaw : L"";
                                if (uriRaw) CoTaskMemFree(uriRaw);

                                std::string body;
                                LPCWSTR headers = L"Content-Type: text/plain; charset=utf-8";
                                if (uri.find(L"/index.html") != std::wstring::npos ||
                                    uri == L"https://sonara.installer/") {
                                  body = LoadRcData(ctx.hInstance, IDR_UI_HTML);
                                  headers = L"Content-Type: text/html; charset=utf-8";
                                } else if (uri.find(L"/app_icon.png") != std::wstring::npos) {
                                  body = LoadRcData(ctx.hInstance, IDR_APP_ICON_PNG);
                                  headers = L"Content-Type: image/png";
                                } else if (uri.find(L"/license.txt") != std::wstring::npos) {
                                  body = LoadRcData(ctx.hInstance, IDR_LICENSE_TXT);
                                  headers = L"Content-Type: text/plain; charset=utf-8";
                                } else {
                                  return S_OK;
                                }
                                auto stream = CreateMemoryStream(body);
                                if (!stream) return S_OK;
                                ComPtr<ICoreWebView2WebResourceResponse> resp;
                                if (SUCCEEDED(ctx.wvEnv->CreateWebResourceResponse(
                                        stream.Get(), 200, L"OK", headers, &resp))) {
                                  args->put_Response(resp.Get());
                                }
                                return S_OK;
                              })
                              .Get(),
                          nullptr);

                      ctx.wv->add_WebMessageReceived(
                          Callback<ICoreWebView2WebMessageReceivedEventHandler>(
                              [&ctx](ICoreWebView2*,
                                     ICoreWebView2WebMessageReceivedEventArgs* args) -> HRESULT {
                                LPWSTR raw = nullptr;
                                if (SUCCEEDED(args->get_WebMessageAsJson(&raw)) && raw) {
                                  HandleWebMessage(ctx, raw);
                                  CoTaskMemFree(raw);
                                }
                                return S_OK;
                              })
                              .Get(),
                          nullptr);

                      ctx.wv->Navigate(L"https://sonara.installer/index.html");
                      return S_OK;
                    })
                    .Get());
            return S_OK;
          })
          .Get());

  if (FAILED(hr)) {
    DestroyWindow(ctx.hwnd);
    RunTaskDialogFallback(ctx);
  }
}

LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  switch (msg) {
    case WM_ERASEBKGND: {
      RECT rc{};
      GetClientRect(hwnd, &rc);
      FillRect(reinterpret_cast<HDC>(wp), &rc,
               static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH)));
      return 1;
    }
    case WM_SIZE:
      if (g_ctx) SyncWebViewBounds(*g_ctx);
      return 0;
    case WM_SETTINGCHANGE:
      if (g_ctx && lp && wcscmp(reinterpret_cast<LPCWSTR>(lp), L"ImmersiveColorSet") == 0) {
        g_ctx->isDark = IsSystemDarkTheme();
        ApplyDwmStyle(hwnd, g_ctx->isDark);
        std::ostringstream ss;
        ss << "{\"type\":\"systemThemeChanged\",\"theme\":"
           << JsonEscape(g_ctx->isDark ? "dark" : "light") << "}";
        PostJsonToWeb(*g_ctx, ss.str());
      }
      return 0;
    case kMsgWorkerEvent: {
      auto* json = reinterpret_cast<std::string*>(lp);
      if (json && g_ctx) {
        if (json->find("\"type\":\"done\"") != std::string::npos ||
            json->find("\"type\":\"error\"") != std::string::npos) {
          g_ctx->workerRunning = false;
        }
        PostJsonToWeb(*g_ctx, *json);
      }
      delete json;
      return 0;
    }
    case WM_DESTROY:
      if (g_ctx) {
        g_ctx->cancelFlag.store(true);
        if (g_ctx->worker.joinable()) g_ctx->worker.join();
        if (g_ctx->wvController) {
          g_ctx->wvController->Close();
          g_ctx->wvController.Reset();
        }
        g_ctx->wv.Reset();
        g_ctx->wvEnv.Reset();
      }
      PostQuitMessage(0);
      return 0;
    default:
      return DefWindowProcW(hwnd, msg, wp, lp);
  }
}

int RunSilent(AppContext& ctx) {
  if (ctx.mode == AppMode::kUninstall) {
    UninstallOptions uo;
    uo.installDir = !ctx.cli.uninstallTarget.empty()
                        ? std::filesystem::path(ctx.cli.uninstallTarget)
                        : ctx.selfExe.parent_path();
    uo.purgeUserData = ctx.cli.purgeData;
    uo.silent = true;
    std::string err;
    const bool ok = RunUninstall(uo, nullptr, err);
    if (ok) {
      wchar_t tmpDir[MAX_PATH] = {};
      GetTempPathW(MAX_PATH, tmpDir);
      if (_wcsnicmp(ctx.selfExe.c_str(), tmpDir, wcslen(tmpDir)) == 0) {
        MoveFileExW(ctx.selfExe.c_str(), nullptr, MOVEFILE_DELAY_UNTIL_REBOOT);
      }
      return 0;
    }
    return 1;
  }

  if (!ctx.archive.valid) return 1;
  const bool allUsers =
      ctx.cli.forceAllUsers
          ? true
          : (ctx.cli.forceCurrentUser
                 ? false
                 : (ctx.existing.found ? ctx.existing.allUsers : IsUserAdmin()));
  InstallOptions io;
  io.selfExePath = ctx.selfExe;
  io.installDir = !ctx.cli.dirOverride.empty()
                      ? std::filesystem::path(ctx.cli.dirOverride)
                      : (ctx.existing.found ? NormalizeLegacyInstallDir(ctx.existing.installDir)
                                            : DefaultInstallDir(allUsers));
  io.previousInstallDir = ctx.existing.found
                              ? std::filesystem::path(ctx.existing.installDir)
                              : std::filesystem::path{};
  io.allUsers = allUsers;
  io.createStartMenuIcon = !ctx.cli.noIcons;
  io.createDesktopIcon = false;
  io.addFirewallRules = IsUserAdmin() || IsTestSandboxActive();
  io.autoStart = ctx.existing.found ? (IsAutoStartConfigured(io.installDir) ||
                                       IsAutoStartConfigured(ctx.existing.installDir))
                                    : false;
  io.isUpgrade = ctx.existing.found;
  io.silent = true;
  std::string err;
  return RunInstall(io, ctx.archive, nullptr, err) ? 0 : 1;
}

}  // namespace

int RunMain(HINSTANCE hInstance) {
  CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  INITCOMMONCONTROLSEX icc{sizeof(icc), ICC_STANDARD_CLASSES};
  InitCommonControlsEx(&icc);

  AppContext ctx;
  g_ctx = &ctx;
  ctx.hInstance = hInstance;
  ctx.selfExe = GetSelfExePath();
  ctx.cli = ParseCommandLine();
  ctx.isDark = IsSystemDarkTheme();
  if (_wcsicmp(ctx.cli.themeOverride.c_str(), L"dark") == 0) {
    ctx.isDark = true;
  } else if (_wcsicmp(ctx.cli.themeOverride.c_str(), L"light") == 0) {
    ctx.isDark = false;
  }
  ctx.isChinese = IsSystemChinese();
  ctx.existing = DetectExistingInstall();
  LoadAndDeleteElevatedState(ctx.cli.elevatedStatePath, ctx.elevated);

  std::string archErr;
  const bool hasArchive =
      ReadEmbeddedArchiveInfo(ctx.selfExe, ctx.archive, &archErr);

  if (ctx.elevated.active) {
    ctx.mode = ctx.elevated.uninstall ? AppMode::kUninstall : AppMode::kInstall;
  } else if (ctx.cli.previewUi) {
    ctx.mode = AppMode::kPreview;
  } else if (ctx.cli.uninstall || !hasArchive) {
    ctx.mode = AppMode::kUninstall;
  } else {
    ctx.mode = AppMode::kInstall;
  }

  // If running as uninstaller from inside the install folder, copy self to %TEMP% first
  // (and request UAC if needed) so the install folder can be deleted cleanly.
  if (ctx.mode == AppMode::kUninstall && !ctx.elevated.active &&
      ctx.cli.uninstallTarget.empty()) {
    const auto targetDir = ctx.selfExe.parent_path();
    int spawnExit = 0;
    if (SpawnTempUninstallerIfInsideTarget(ctx.selfExe, targetDir, ctx.cli, spawnExit)) {
      CoUninitialize();
      return spawnExit;
    }
  }

  // Default to prompting UAC on launch so firewall rules and Program Files
  // installs work automatically without exposing a firewall checkbox in the UI.
  const bool skipAutoUac = ctx.cli.previewUi || IsTestSandboxActive() ||
                           IsUserAdmin() || ctx.elevated.active ||
                           (ctx.cli.silent && ctx.cli.forceCurrentUser);
  if (!skipAutoUac) {
    const std::wstring rawArgs = GetRawCommandLineArgs();
    SHELLEXECUTEINFOW sei{};
    sei.cbSize = sizeof(sei);
    sei.lpVerb = L"runas";
    sei.lpFile = ctx.selfExe.c_str();
    sei.lpParameters = rawArgs.empty() ? nullptr : rawArgs.c_str();
    sei.nShow = ctx.cli.silent ? SW_HIDE : SW_SHOWNORMAL;
    const BOOL ok = ShellExecuteExW(&sei);
    const DWORD err = ok ? 0 : GetLastError();
    CoUninitialize();
    if (ok) return 0;
    return (err == ERROR_CANCELLED) ? ERROR_CANCELLED : 1;
  }

  if (ctx.cli.silent) {
    const int rc = RunSilent(ctx);
    CoUninitialize();
    return rc;
  }

  WNDCLASSEXW wc{};
  wc.cbSize = sizeof(wc);
  wc.lpfnWndProc = WndProc;
  wc.hInstance = hInstance;
  wc.hIcon = LoadIconW(hInstance, MAKEINTRESOURCEW(IDI_APP_ICON));
  wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
  wc.hbrBackground = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
  wc.lpszClassName = kWindowClass;
  RegisterClassExW(&wc);

  ctx.hwnd = CreateWindowExW(
      WS_EX_APPWINDOW,
      kWindowClass,
      L"Sonara",
      WS_POPUP | WS_CLIPCHILDREN | WS_MINIMIZEBOX | WS_SYSMENU,
      CW_USEDEFAULT, CW_USEDEFAULT,
      540, 378,
      nullptr, nullptr, hInstance, nullptr);
  if (!ctx.hwnd) {
    CoUninitialize();
    return 1;
  }

  ApplyDwmStyle(ctx.hwnd, ctx.isDark);
  InitializeWebView(ctx);

  MSG msg{};
  while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
    TranslateMessage(&msg);
    DispatchMessageW(&msg);
  }

  if (!ctx.wvUserDataDir.empty()) {
    std::error_code ec;
    std::filesystem::remove_all(ctx.wvUserDataDir, ec);
  }
  CoUninitialize();
  return 0;
}

}  // namespace sonara_setup

int WINAPI wWinMain(HINSTANCE hInstance, HINSTANCE, PWSTR, int) {
  return sonara_setup::RunMain(hInstance);
}
