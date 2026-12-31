// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

#include "system_ops.h"
#include "common.h"

#include <objbase.h>
#include <propkey.h>
#include <propvarutil.h>
#include <restartmanager.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <tlhelp32.h>
#include <wrl/client.h>

#include <algorithm>
#include <cwctype>
#include <fstream>
#include <system_error>
#include <vector>

using Microsoft::WRL::ComPtr;

namespace sonara_setup {
namespace {

std::wstring ToLower(std::wstring s) {
  std::transform(s.begin(), s.end(), s.begin(),
                 [](wchar_t c) { return static_cast<wchar_t>(std::towlower(c)); });
  return s;
}

std::wstring StripTrailingSlashes(std::wstring s) {
  while (s.size() > 3 && (s.back() == L'\\' || s.back() == L'/')) {
    s.pop_back();
  }
  return s;
}

bool PathsEqual(const std::filesystem::path& a, const std::filesystem::path& b) {
  std::error_code ec1, ec2;
  const auto ca = std::filesystem::weakly_canonical(a, ec1);
  const auto cb = std::filesystem::weakly_canonical(b, ec2);
  const auto sa = StripTrailingSlashes(ToLower((ec1 ? a : ca).wstring()));
  const auto sb = StripTrailingSlashes(ToLower((ec2 ? b : cb).wstring()));
  return sa == sb;
}

bool IsReparsePoint(const std::filesystem::path& path) {
  const DWORD attrs = GetFileAttributesW(path.c_str());
  return attrs != INVALID_FILE_ATTRIBUTES &&
         (attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0;
}

std::wstring GetSandboxKeySuffix() {
  const auto root = GetTestSandboxRoot();
  std::wstring name = root.filename().wstring();
  if (name.empty()) name = L"default";
  // Simple FNV-1a hash suffix so different sandbox paths don't collide.
  uint64_t hash = 14695981039346656037ULL;
  for (wchar_t c : ToLower(root.wstring())) {
    hash ^= static_cast<uint64_t>(c);
    hash *= 1099511628211ULL;
  }
  wchar_t hex[20];
  swprintf_s(hex, L"-%016llx", static_cast<unsigned long long>(hash));
  return name + hex;
}

std::wstring UninstallSubkeyPath(bool legacyInno, bool* useSandboxHkcu = nullptr) {
  if (IsTestSandboxActive()) {
    if (useSandboxHkcu) *useSandboxHkcu = true;
    std::wstring base = L"Software\\SonaraInstallerTest\\" + GetSandboxKeySuffix() + L"\\Uninstall\\";
    base += kAppId;
    if (legacyInno) base += L"_is1";
    return base;
  }
  if (useSandboxHkcu) *useSandboxHkcu = false;
  return legacyInno ? kOldInnoUninstallKey : kUninstallKey;
}

std::wstring AutoStartSubkeyPath() {
  if (IsTestSandboxActive()) {
    return L"Software\\SonaraInstallerTest\\" + GetSandboxKeySuffix() + L"\\Run";
  }
  return kAutoStartKey;
}

std::wstring AumidSubkeyPath() {
  if (IsTestSandboxActive()) {
    return L"Software\\SonaraInstallerTest\\" + GetSandboxKeySuffix() + L"\\AUMID";
  }
  return kAumidClassesKey;
}

std::filesystem::path KnownFolderPath(REFKNOWNFOLDERID id) {
  PWSTR raw = nullptr;
  std::filesystem::path out;
  if (SUCCEEDED(SHGetKnownFolderPath(id, 0, nullptr, &raw)) && raw) {
    out = raw;
    CoTaskMemFree(raw);
  }
  return out;
}

bool ReadRegString(HKEY root, const std::wstring& subkey, const wchar_t* valueName,
                   std::wstring& out) {
  HKEY key = nullptr;
  if (RegOpenKeyExW(root, subkey.c_str(), 0, KEY_QUERY_VALUE | KEY_WOW64_64KEY, &key) !=
      ERROR_SUCCESS) {
    return false;
  }
  DWORD type = 0;
  DWORD bytes = 0;
  bool ok = false;
  if (RegQueryValueExW(key, valueName, nullptr, &type, nullptr, &bytes) == ERROR_SUCCESS &&
      (type == REG_SZ || type == REG_EXPAND_SZ) && bytes >= sizeof(wchar_t)) {
    std::wstring buf(bytes / sizeof(wchar_t), L'\0');
    if (RegQueryValueExW(key, valueName, nullptr, &type,
                         reinterpret_cast<BYTE*>(buf.data()), &bytes) == ERROR_SUCCESS) {
      while (!buf.empty() && buf.back() == L'\0') buf.pop_back();
      out = std::move(buf);
      ok = true;
    }
  }
  RegCloseKey(key);
  return ok;
}

bool WriteRegString(HKEY root, const std::wstring& subkey, const wchar_t* valueName,
                    const std::wstring& value) {
  HKEY key = nullptr;
  if (RegCreateKeyExW(root, subkey.c_str(), 0, nullptr, REG_OPTION_NON_VOLATILE,
                        KEY_SET_VALUE | KEY_WOW64_64KEY, nullptr, &key, nullptr) !=
      ERROR_SUCCESS) {
    return false;
  }
  const DWORD bytes = static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t));
  const LONG rc = RegSetValueExW(key, valueName, 0, REG_SZ,
                                 reinterpret_cast<const BYTE*>(value.c_str()), bytes);
  RegCloseKey(key);
  return rc == ERROR_SUCCESS;
}

bool WriteRegDword(HKEY root, const std::wstring& subkey, const wchar_t* valueName,
                   DWORD value) {
  HKEY key = nullptr;
  if (RegCreateKeyExW(root, subkey.c_str(), 0, nullptr, REG_OPTION_NON_VOLATILE,
                        KEY_SET_VALUE | KEY_WOW64_64KEY, nullptr, &key, nullptr) !=
      ERROR_SUCCESS) {
    return false;
  }
  const LONG rc = RegSetValueExW(key, valueName, 0, REG_DWORD,
                                 reinterpret_cast<const BYTE*>(&value), sizeof(value));
  RegCloseKey(key);
  return rc == ERROR_SUCCESS;
}

void DeleteRegTreeBestEffort(HKEY root, const std::wstring& subkey) {
  RegDeleteTreeW(root, subkey.c_str());
}

void LogSandboxFirewall(const std::wstring& line) {
  const auto logPath = GetTestSandboxRoot() / L"firewall.log";
  std::error_code ec;
  std::filesystem::create_directories(logPath.parent_path(), ec);
  std::ofstream out(logPath, std::ios::app | std::ios::binary);
  if (out) {
    out << WideToUtf8(line) << "\n";
  }
}

bool RunHiddenNetsh(const std::wstring& params) {
  if (IsTestSandboxActive()) {
    LogSandboxFirewall(params);
    return true;
  }
  if (!IsUserAdmin()) return false;
  wchar_t sysDir[MAX_PATH] = {};
  const UINT len = GetSystemDirectoryW(sysDir, MAX_PATH);
  if (len == 0 || len >= MAX_PATH) return false;
  std::wstring exe = std::wstring(sysDir) + L"\\netsh.exe";
  std::wstring cmdLine = L"\"" + exe + L"\" " + params;

  STARTUPINFOW si{};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESHOWWINDOW;
  si.wShowWindow = SW_HIDE;
  PROCESS_INFORMATION pi{};
  if (!CreateProcessW(exe.c_str(), cmdLine.data(), nullptr, nullptr, FALSE,
                      CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi)) {
    return false;
  }
  WaitForSingleObject(pi.hProcess, 15000);
  DWORD code = 1;
  GetExitCodeProcess(pi.hProcess, &code);
  CloseHandle(pi.hThread);
  CloseHandle(pi.hProcess);
  return code == 0;
}

BOOL CALLBACK CloseSonaraWindowProc(HWND hwnd, LPARAM) {
  if (GetPropW(hwnd, kSingleInstanceProp) == reinterpret_cast<HANDLE>(1)) {
    PostMessageW(hwnd, WM_CLOSE, 0, 0);
  }
  return TRUE;
}

std::wstring UnquoteExeCommand(const std::wstring& cmd) {
  std::wstring s = cmd;
  while (!s.empty() && std::iswspace(s.front())) s.erase(s.begin());
  if (s.empty()) return {};
  if (s.front() == L'"') {
    const size_t end = s.find(L'"', 1);
    if (end != std::wstring::npos) return s.substr(1, end - 1);
    return s.substr(1);
  }
  const size_t space = s.find(L' ');
  return space == std::wstring::npos ? s : s.substr(0, space);
}

bool TryReadExistingFromKey(HKEY root, const std::wstring& subkey, bool legacyInno,
                            bool allUsers, ExistingInstall& out) {
  std::wstring dir;
  if (!ReadRegString(root, subkey, L"InstallLocation", dir) || dir.empty()) {
    // Inno Setup sometimes stores path inside UninstallString if InstallLocation is empty.
    std::wstring uninst;
    if (ReadRegString(root, subkey, L"UninstallString", uninst)) {
      const std::wstring exe = UnquoteExeCommand(uninst);
      if (!exe.empty()) {
        dir = std::filesystem::path(exe).parent_path().wstring();
      }
    }
  }
  if (dir.empty()) return false;
  std::wstring ver;
  ReadRegString(root, subkey, L"DisplayVersion", ver);
  out.found = true;
  out.isLegacyInno = legacyInno;
  out.allUsers = allUsers;
  out.installDir = StripTrailingSlashes(dir);
  out.version = ver;
  return true;
}

bool IsTargetImageName(const std::wstring& name) {
  const auto lower = ToLower(name);
  return lower == L"sonara.exe" || lower == L"yesplaymusic.exe" ||
         lower == L"sonaraupdater.exe";
}

bool TerminateProcessesInDir(const std::filesystem::path& installDir) {
  HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snap == INVALID_HANDLE_VALUE) return false;
  PROCESSENTRY32W pe{};
  pe.dwSize = sizeof(pe);
  const DWORD selfPid = GetCurrentProcessId();
  bool anyRunning = false;
  if (Process32FirstW(snap, &pe)) {
    do {
      if (pe.th32ProcessID == selfPid || !IsTargetImageName(pe.szExeFile)) continue;
      HANDLE proc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_TERMINATE | SYNCHRONIZE,
                                FALSE, pe.th32ProcessID);
      if (!proc) continue;
      std::wstring img(32768, L'\0');
      DWORD sz = static_cast<DWORD>(img.size());
      if (QueryFullProcessImageNameW(proc, 0, img.data(), &sz)) {
        img.resize(sz);
        if (PathsEqual(std::filesystem::path(img).parent_path(), installDir)) {
          anyRunning = true;
          TerminateProcess(proc, 0);
          WaitForSingleObject(proc, 3000);
        }
      }
      CloseHandle(proc);
    } while (Process32NextW(snap, &pe));
  }
  CloseHandle(snap);
  return anyRunning;
}

bool AnyProcessRunningInDir(const std::filesystem::path& installDir) {
  HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snap == INVALID_HANDLE_VALUE) return false;
  PROCESSENTRY32W pe{};
  pe.dwSize = sizeof(pe);
  const DWORD selfPid = GetCurrentProcessId();
  bool found = false;
  if (Process32FirstW(snap, &pe)) {
    do {
      if (pe.th32ProcessID == selfPid || !IsTargetImageName(pe.szExeFile)) continue;
      HANDLE proc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pe.th32ProcessID);
      if (!proc) continue;
      std::wstring img(32768, L'\0');
      DWORD sz = static_cast<DWORD>(img.size());
      if (QueryFullProcessImageNameW(proc, 0, img.data(), &sz)) {
        img.resize(sz);
        if (PathsEqual(std::filesystem::path(img).parent_path(), installDir)) {
          found = true;
          CloseHandle(proc);
          break;
        }
      }
      CloseHandle(proc);
    } while (Process32NextW(snap, &pe));
  }
  CloseHandle(snap);
  return found;
}

}  // namespace

std::filesystem::path GetTestSandboxRoot() {
  wchar_t buf[32768] = {};
  const DWORD len = GetEnvironmentVariableW(L"SONARA_INSTALLER_TEST_SANDBOX", buf,
                                            static_cast<DWORD>(std::size(buf)));
  if (len == 0 || len >= std::size(buf)) return {};
  return std::filesystem::path(std::wstring(buf, len));
}

bool IsTestSandboxActive() {
  return !GetTestSandboxRoot().empty();
}

bool IsUserAdmin() {
  BOOL isAdmin = FALSE;
  PSID adminGroup = nullptr;
  SID_IDENTIFIER_AUTHORITY ntAuth = SECURITY_NT_AUTHORITY;
  if (AllocateAndInitializeSid(&ntAuth, 2, SECURITY_BUILTIN_DOMAIN_RID,
                               DOMAIN_ALIAS_RID_ADMINS, 0, 0, 0, 0, 0, 0,
                               &adminGroup)) {
    CheckTokenMembership(nullptr, adminGroup, &isAdmin);
    FreeSid(adminGroup);
  }
  return isAdmin == TRUE;
}

bool IsSystemDarkTheme() {
  HKEY key = nullptr;
  if (RegOpenKeyExW(
          HKEY_CURRENT_USER,
          L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
          0, KEY_QUERY_VALUE, &key) != ERROR_SUCCESS) {
    return false;
  }
  DWORD val = 1;
  DWORD bytes = sizeof(val);
  DWORD type = 0;
  RegQueryValueExW(key, L"AppsUseLightTheme", nullptr, &type,
                   reinterpret_cast<BYTE*>(&val), &bytes);
  RegCloseKey(key);
  return type == REG_DWORD && val == 0;
}

bool IsSystemChinese() {
  const LANGID lang = GetUserDefaultUILanguage();
  return PRIMARYLANGID(lang) == LANG_CHINESE;
}

bool IsArchCompatible(const std::string& targetArch) {
  using IsWow64Process2Fn = BOOL(WINAPI*)(HANDLE, USHORT*, USHORT*);
  USHORT nativeMachine = IMAGE_FILE_MACHINE_UNKNOWN;
  if (auto fn = reinterpret_cast<IsWow64Process2Fn>(
          GetProcAddress(GetModuleHandleW(L"kernel32.dll"), "IsWow64Process2"))) {
    USHORT processMachine = IMAGE_FILE_MACHINE_UNKNOWN;
    if (!fn(GetCurrentProcess(), &processMachine, &nativeMachine)) {
      nativeMachine = IMAGE_FILE_MACHINE_UNKNOWN;
    }
  }
  if (nativeMachine == IMAGE_FILE_MACHINE_UNKNOWN) {
    SYSTEM_INFO si{};
    GetNativeSystemInfo(&si);
    if (si.wProcessorArchitecture == PROCESSOR_ARCHITECTURE_AMD64) {
      nativeMachine = IMAGE_FILE_MACHINE_AMD64;
    } else if (si.wProcessorArchitecture == PROCESSOR_ARCHITECTURE_ARM64) {
      nativeMachine = IMAGE_FILE_MACHINE_ARM64;
    }
  }
  if (targetArch == "arm64") {
    return nativeMachine == IMAGE_FILE_MACHINE_ARM64;
  }
  if (targetArch == "x64") {
    return nativeMachine == IMAGE_FILE_MACHINE_AMD64 ||
           nativeMachine == IMAGE_FILE_MACHINE_ARM64;
  }
  return false;
}

bool IsDirectoryWritable(const std::filesystem::path& dir) {
  if (dir.empty()) return false;
  std::error_code ec;
  std::filesystem::path probe = dir;
  while (!probe.empty() && !std::filesystem::exists(probe, ec)) {
    const auto parent = probe.parent_path();
    if (parent == probe) break;
    probe = parent;
  }
  if (probe.empty() || !std::filesystem::is_directory(probe, ec)) return false;

  wchar_t name[64];
  swprintf_s(name, L".sonara-write-test-%lu-%llu",
             static_cast<unsigned long>(GetCurrentProcessId()),
             static_cast<unsigned long long>(GetTickCount64()));
  const auto testFile = probe / name;
  HANDLE h = CreateFileW(testFile.c_str(), GENERIC_WRITE, 0, nullptr,
                         CREATE_NEW, FILE_ATTRIBUTE_HIDDEN | FILE_FLAG_DELETE_ON_CLOSE,
                         nullptr);
  if (h == INVALID_HANDLE_VALUE) return false;
  CloseHandle(h);
  return true;
}

bool IsSafeInstallOrUninstallDir(const std::filesystem::path& dir) {
  if (dir.empty()) return false;
  std::error_code ec;
  const auto abs = std::filesystem::weakly_canonical(dir, ec);
  const auto p = ec ? dir : abs;
  if (!p.is_absolute()) return false;
  // Refuse drive roots (e.g. C:\).
  if (p == p.root_path()) return false;
  // Refuse critical OS folders.
  const std::wstring lower = StripTrailingSlashes(ToLower(p.wstring()));
  auto isBlocked = [&](REFKNOWNFOLDERID id) {
    const auto kf = KnownFolderPath(id);
    if (kf.empty()) return false;
    return lower == StripTrailingSlashes(ToLower(kf.wstring()));
  };
  if (isBlocked(FOLDERID_Windows) || isBlocked(FOLDERID_System) ||
      isBlocked(FOLDERID_ProgramFiles) || isBlocked(FOLDERID_ProgramFilesX86) ||
      isBlocked(FOLDERID_Profile) || isBlocked(FOLDERID_Desktop) ||
      isBlocked(FOLDERID_Documents) || isBlocked(FOLDERID_Downloads) ||
      isBlocked(FOLDERID_RoamingAppData) || isBlocked(FOLDERID_LocalAppData)) {
    return false;
  }
  return true;
}

uint64_t GetDiskFreeBytes(const std::filesystem::path& dir) {
  std::error_code ec;
  std::filesystem::path probe = dir;
  while (!probe.empty() && !std::filesystem::exists(probe, ec)) {
    const auto parent = probe.parent_path();
    if (parent == probe) break;
    probe = parent;
  }
  if (probe.empty()) probe = dir.root_path();
  ULARGE_INTEGER freeBytes{};
  if (!GetDiskFreeSpaceExW(probe.c_str(), &freeBytes, nullptr, nullptr)) {
    return 0;
  }
  return freeBytes.QuadPart;
}

std::filesystem::path DefaultInstallDir(bool allUsers) {
  if (IsTestSandboxActive()) {
    return GetTestSandboxRoot() / (allUsers ? L"ProgramFiles\\Sonara" : L"LocalPrograms\\Sonara");
  }
  if (allUsers) {
    const auto pf = KnownFolderPath(FOLDERID_ProgramFiles);
    if (!pf.empty()) return pf / kAppName;
    return L"C:\\Program Files\\Sonara";
  }
  const auto local = KnownFolderPath(FOLDERID_LocalAppData);
  if (!local.empty()) return local / L"Programs" / kAppName;
  return L"C:\\Users\\Default\\AppData\\Local\\Programs\\Sonara";
}

bool IsLegacyInstallDirName(const std::filesystem::path& dir) {
  if (dir.empty()) return false;
  const std::wstring cleaned = StripTrailingSlashes(dir.wstring());
  const std::wstring name = ToLower(std::filesystem::path(cleaned).filename().wstring());
  return name == L"musicplayernext" || name == L"yesplaymusic";
}

std::filesystem::path NormalizeLegacyInstallDir(const std::filesystem::path& dir) {
  if (dir.empty()) return {};
  const std::filesystem::path clean(StripTrailingSlashes(dir.wstring()));
  if (IsLegacyInstallDirName(clean) && clean.has_parent_path() &&
      clean.parent_path() != clean) {
    return clean.parent_path() / kAppName;
  }
  return clean;
}

std::filesystem::path UserDataDir() {
  if (IsTestSandboxActive()) {
    return GetTestSandboxRoot() / L"appdata" / kAppName;
  }
  const auto appData = KnownFolderPath(FOLDERID_RoamingAppData);
  if (!appData.empty()) return appData / kAppName;
  return {};
}

std::filesystem::path StartMenuShortcutPath(bool allUsers) {
  if (IsTestSandboxActive()) {
    return GetTestSandboxRoot() / L"shortcuts" / (allUsers ? L"common_programs" : L"user_programs") /
           L"Sonara.lnk";
  }
  return KnownFolderPath(allUsers ? FOLDERID_CommonPrograms : FOLDERID_Programs) /
         L"Sonara.lnk";
}

std::filesystem::path DesktopShortcutPath(bool allUsers) {
  if (IsTestSandboxActive()) {
    return GetTestSandboxRoot() / L"shortcuts" / (allUsers ? L"common_desktop" : L"user_desktop") /
           L"Sonara.lnk";
  }
  return KnownFolderPath(allUsers ? FOLDERID_PublicDesktop : FOLDERID_Desktop) /
         L"Sonara.lnk";
}

std::filesystem::path LegacyStartMenuShortcutPath(bool allUsers) {
  if (IsTestSandboxActive()) {
    return GetTestSandboxRoot() / L"shortcuts" / (allUsers ? L"common_programs" : L"user_programs") /
           L"MusicPlayerNext.lnk";
  }
  return KnownFolderPath(allUsers ? FOLDERID_CommonPrograms : FOLDERID_Programs) /
         L"MusicPlayerNext.lnk";
}

std::filesystem::path LegacyDesktopShortcutPath(bool allUsers) {
  if (IsTestSandboxActive()) {
    return GetTestSandboxRoot() / L"shortcuts" / (allUsers ? L"common_desktop" : L"user_desktop") /
           L"MusicPlayerNext.lnk";
  }
  return KnownFolderPath(allUsers ? FOLDERID_PublicDesktop : FOLDERID_Desktop) /
         L"MusicPlayerNext.lnk";
}

ExistingInstall DetectExistingInstall() {
  ExistingInstall out;
  bool useSandbox = false;
  const std::wstring newKey = UninstallSubkeyPath(false, &useSandbox);
  const std::wstring oldKey = UninstallSubkeyPath(true, &useSandbox);

  if (useSandbox) {
    if (TryReadExistingFromKey(HKEY_CURRENT_USER, newKey, false, false, out)) return out;
    if (TryReadExistingFromKey(HKEY_CURRENT_USER, oldKey, true, false, out)) return out;
    return out;
  }

  if (TryReadExistingFromKey(HKEY_LOCAL_MACHINE, newKey, false, true, out)) return out;
  if (TryReadExistingFromKey(HKEY_CURRENT_USER, newKey, false, false, out)) return out;
  if (TryReadExistingFromKey(HKEY_LOCAL_MACHINE, oldKey, true, true, out)) return out;
  if (TryReadExistingFromKey(HKEY_CURRENT_USER, oldKey, true, false, out)) return out;
  return out;
}

bool IsAutoStartConfigured(const std::filesystem::path& installDir) {
  std::wstring cmd;
  if (ReadRegString(HKEY_CURRENT_USER, AutoStartSubkeyPath(), kAutoStartValueName, cmd)) {
    const std::wstring exe = UnquoteExeCommand(cmd);
    if (!exe.empty() && PathsEqual(std::filesystem::path(exe).parent_path(), installDir)) {
      return true;
    }
  }
  if (ReadRegString(HKEY_CURRENT_USER, AutoStartSubkeyPath(), kLegacyAutoStartValueName, cmd)) {
    const std::wstring exe = UnquoteExeCommand(cmd);
    if (!exe.empty() && PathsEqual(std::filesystem::path(exe).parent_path(), installDir)) {
      return true;
    }
  }
  return false;
}

bool CloseRunningInstances(const std::filesystem::path& installDir,
                           bool allowForceKill,
                           std::string* error) {
  if (!AnyProcessRunningInDir(installDir)) return true;

  // Step 1: Politely ask Sonara's main window to close.
  EnumWindows(CloseSonaraWindowProc, 0);

  // Step 2: Use Restart Manager for any runtime binaries locked in installDir.
  DWORD rmSession = 0;
  wchar_t rmKey[CCH_RM_SESSION_KEY + 1] = {};
  if (RmStartSession(&rmSession, 0, rmKey) == ERROR_SUCCESS) {
    std::vector<std::wstring> files;
    std::error_code ec;
    if (std::filesystem::is_directory(installDir, ec)) {
      for (const auto& entry : std::filesystem::recursive_directory_iterator(installDir, ec)) {
        if (ec || !entry.is_regular_file(ec)) continue;
        const auto ext = ToLower(entry.path().extension().wstring());
        const auto name = ToLower(entry.path().filename().wstring());
        if (ext == L".exe" || ext == L".dll" || name == L"app.so" || name == L"icudtl.dat") {
          files.push_back(entry.path().wstring());
          if (files.size() >= 64) break;
        }
      }
    }
    if (!files.empty()) {
      std::vector<LPCWSTR> ptrs;
      ptrs.reserve(files.size());
      for (const auto& f : files) ptrs.push_back(f.c_str());
      if (RmRegisterResources(rmSession, static_cast<UINT>(ptrs.size()),
                              ptrs.data(), 0, nullptr, 0, nullptr) == ERROR_SUCCESS) {
        UINT needed = 0;
        UINT count = 0;
        DWORD reason = 0;
        if (RmGetList(rmSession, &needed, &count, nullptr, &reason) == ERROR_MORE_DATA &&
            needed > 0) {
          RmShutdown(rmSession, RmForceShutdown, nullptr);
        }
      }
    }
    RmEndSession(rmSession);
  }

  for (int i = 0; i < 25; ++i) {
    if (!AnyProcessRunningInDir(installDir)) return true;
    Sleep(200);
  }

  if (allowForceKill) {
    TerminateProcessesInDir(installDir);
    for (int i = 0; i < 15; ++i) {
      if (!AnyProcessRunningInDir(installDir)) return true;
      Sleep(150);
    }
  }

  if (AnyProcessRunningInDir(installDir)) {
    if (error) *error = "Sonara is still running. Please close it and retry.";
    return false;
  }
  return true;
}

bool CreateAppShortcut(const std::filesystem::path& shortcutPath,
                       const std::filesystem::path& targetExe,
                       const std::filesystem::path& workingDir) {
  std::error_code ec;
  std::filesystem::create_directories(shortcutPath.parent_path(), ec);
  const auto normShortcut = shortcutPath.lexically_normal().wstring();
  const auto normTarget = targetExe.lexically_normal().wstring();
  const auto normWork = workingDir.lexically_normal().wstring();

  ComPtr<IShellLinkW> link;
  if (FAILED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&link)))) {
    return false;
  }
  link->SetPath(normTarget.c_str());
  link->SetWorkingDirectory(normWork.c_str());
  link->SetIconLocation(normTarget.c_str(), 0);
  link->SetDescription(kAppName);

  ComPtr<IPropertyStore> props;
  if (SUCCEEDED(link.As(&props))) {
    PROPVARIANT pv{};
    if (SUCCEEDED(InitPropVariantFromString(kAppUserModelId, &pv))) {
      props->SetValue(PKEY_AppUserModel_ID, pv);
      props->Commit();
      PropVariantClear(&pv);
    }
    props.Reset();
  }

  ComPtr<IPersistFile> pf;
  if (SUCCEEDED(link.As(&pf)) && SUCCEEDED(pf->Save(normShortcut.c_str(), TRUE))) {
    return true;
  }

  // Fallback: serialize via IPersistStream (preserves PKEY_AppUserModel_ID) and write directly.
  ComPtr<IPersistStream> pstm;
  if (FAILED(link.As(&pstm))) return false;
  ComPtr<IStream> memStream;
  if (FAILED(CreateStreamOnHGlobal(nullptr, TRUE, &memStream))) return false;
  if (FAILED(pstm->Save(memStream.Get(), TRUE))) return false;

  STATSTG stat{};
  if (FAILED(memStream->Stat(&stat, STATFLAG_NONAME)) || stat.cbSize.QuadPart == 0) {
    return false;
  }
  HGLOBAL hg = nullptr;
  if (FAILED(GetHGlobalFromStream(memStream.Get(), &hg)) || !hg) return false;
  const void* data = GlobalLock(hg);
  if (!data) return false;

  bool wrote = false;
  HANDLE hFile = CreateFileW(normShortcut.c_str(), GENERIC_WRITE, 0, nullptr,
                             CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (hFile != INVALID_HANDLE_VALUE) {
    const DWORD total = static_cast<DWORD>(stat.cbSize.QuadPart);
    DWORD written = 0;
    wrote = WriteFile(hFile, data, total, &written, nullptr) && written == total;
    CloseHandle(hFile);
  }
  GlobalUnlock(hg);
  return wrote;
}

void RegisterAumid(const std::filesystem::path& installDir) {
  const std::wstring subkey = AumidSubkeyPath();
  WriteRegString(HKEY_CURRENT_USER, subkey, L"DisplayName", kAppName);
  const auto iconPng = installDir / L"data" / L"flutter_assets" / L"assets" / L"app_icon.png";
  WriteRegString(HKEY_CURRENT_USER, subkey, L"IconUri", iconPng.wstring());
}

void UnregisterAumid(const std::filesystem::path& installDir) {
  const std::wstring subkey = AumidSubkeyPath();
  std::wstring iconUri;
  if (ReadRegString(HKEY_CURRENT_USER, subkey, L"IconUri", iconUri)) {
    // Only delete if pointing at this installation (or inside sandbox).
    if (!IsTestSandboxActive()) {
      const auto lowerIcon = ToLower(iconUri);
      const auto lowerDir = StripTrailingSlashes(ToLower(installDir.wstring()));
      if (lowerIcon.find(lowerDir) != 0) return;
    }
  }
  DeleteRegTreeBestEffort(HKEY_CURRENT_USER, subkey);
}

bool WriteUninstallRegistry(bool allUsers,
                            const std::wstring& version,
                            const std::filesystem::path& installDir,
                            uint64_t estimatedBytes) {
  bool useSandbox = false;
  const std::wstring subkey = UninstallSubkeyPath(false, &useSandbox);
  HKEY root = (useSandbox || !allUsers) ? HKEY_CURRENT_USER : HKEY_LOCAL_MACHINE;
  const std::wstring dirStr = StripTrailingSlashes(installDir.wstring());
  const std::wstring mainExe = (installDir / kMainExeName).wstring();
  const std::wstring uninstExe = (installDir / kUninstallExeName).wstring();

  bool ok = true;
  ok &= WriteRegString(root, subkey, L"DisplayName", kAppName);
  ok &= WriteRegString(root, subkey, L"DisplayVersion", version);
  ok &= WriteRegString(root, subkey, L"Publisher", kAppPublisher);
  ok &= WriteRegString(root, subkey, L"DisplayIcon", mainExe);
  ok &= WriteRegString(root, subkey, L"InstallLocation", dirStr);
  ok &= WriteRegString(root, subkey, L"UninstallString", L"\"" + uninstExe + L"\" /UNINSTALL");
  ok &= WriteRegString(root, subkey, L"QuietUninstallString",
                       L"\"" + uninstExe + L"\" /UNINSTALL /SILENT");
  ok &= WriteRegString(root, subkey, L"URLInfoAbout", kPublisherUrl);
  ok &= WriteRegString(root, subkey, L"HelpLink", kSupportUrl);
  ok &= WriteRegString(root, subkey, L"URLUpdateInfo", kUpdatesUrl);
  ok &= WriteRegDword(root, subkey, L"EstimatedSize",
                      static_cast<DWORD>(estimatedBytes / 1024));
  ok &= WriteRegDword(root, subkey, L"NoModify", 1);
  ok &= WriteRegDword(root, subkey, L"NoRepair", 1);
  ok &= WriteRegDword(root, subkey, L"AllUsers", allUsers ? 1 : 0);
  return ok;
}

void RemoveLegacyInnoRegistry() {
  bool useSandbox = false;
  const std::wstring oldKey = UninstallSubkeyPath(true, &useSandbox);
  if (useSandbox) {
    DeleteRegTreeBestEffort(HKEY_CURRENT_USER, oldKey);
    return;
  }
  DeleteRegTreeBestEffort(HKEY_CURRENT_USER, oldKey);
  if (IsUserAdmin()) {
    DeleteRegTreeBestEffort(HKEY_LOCAL_MACHINE, oldKey);
  }
}

void RemoveUninstallRegistry(bool includeLegacyInno) {
  bool useSandbox = false;
  const std::wstring newKey = UninstallSubkeyPath(false, &useSandbox);
  if (useSandbox) {
    DeleteRegTreeBestEffort(HKEY_CURRENT_USER, newKey);
  } else {
    DeleteRegTreeBestEffort(HKEY_CURRENT_USER, newKey);
    if (IsUserAdmin()) {
      DeleteRegTreeBestEffort(HKEY_LOCAL_MACHINE, newKey);
    }
  }
  if (includeLegacyInno) RemoveLegacyInnoRegistry();
}

void MigrateAutoStartFromDir(const std::filesystem::path& oldInstallDir,
                             const std::filesystem::path& newInstallDir) {
  if (oldInstallDir.empty() || PathsEqual(oldInstallDir, newInstallDir)) return;
  const std::wstring subkey = AutoStartSubkeyPath();
  const std::wstring quotedNew = L"\"" + (newInstallDir / kMainExeName).wstring() + L"\"";
  const std::wstring minimizedSuffix = L" --minimized";

  std::wstring existingSonara;
  const bool hasSonara =
      ReadRegString(HKEY_CURRENT_USER, subkey, kAutoStartValueName, existingSonara);
  if (hasSonara) {
    const std::wstring exe = UnquoteExeCommand(existingSonara);
    if (!exe.empty() && PathsEqual(std::filesystem::path(exe).parent_path(), oldInstallDir)) {
      const std::wstring lowerCmd = ToLower(existingSonara);
      const bool minimized =
          lowerCmd.size() >= minimizedSuffix.size() &&
          lowerCmd.compare(lowerCmd.size() - minimizedSuffix.size(),
                           minimizedSuffix.size(), minimizedSuffix) == 0;
      const std::wstring newCmd = minimized ? (quotedNew + minimizedSuffix) : quotedNew;
      WriteRegString(HKEY_CURRENT_USER, subkey, kAutoStartValueName, newCmd);
    }
    return;
  }

  std::wstring legacyCmd;
  if (!ReadRegString(HKEY_CURRENT_USER, subkey, kLegacyAutoStartValueName, legacyCmd)) {
    return;
  }
  const std::wstring exe = UnquoteExeCommand(legacyCmd);
  if (exe.empty() || !PathsEqual(std::filesystem::path(exe).parent_path(), oldInstallDir)) {
    return;
  }
  const std::wstring lowerCmd = ToLower(legacyCmd);
  const bool minimized =
      lowerCmd.size() >= minimizedSuffix.size() &&
      lowerCmd.compare(lowerCmd.size() - minimizedSuffix.size(),
                       minimizedSuffix.size(), minimizedSuffix) == 0;
  const std::wstring newCmd = minimized ? (quotedNew + minimizedSuffix) : quotedNew;
  if (WriteRegString(HKEY_CURRENT_USER, subkey, kAutoStartValueName, newCmd)) {
    HKEY key = nullptr;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, subkey.c_str(), 0, KEY_SET_VALUE, &key) ==
        ERROR_SUCCESS) {
      RegDeleteValueW(key, kLegacyAutoStartValueName);
      RegCloseKey(key);
    }
  }
}

void MigrateLegacyAutoStart(const std::filesystem::path& installDir) {
  const std::wstring subkey = AutoStartSubkeyPath();
  std::wstring existingSonara;
  if (ReadRegString(HKEY_CURRENT_USER, subkey, kAutoStartValueName, existingSonara)) {
    return;
  }
  std::wstring legacyCmd;
  if (!ReadRegString(HKEY_CURRENT_USER, subkey, kLegacyAutoStartValueName, legacyCmd)) {
    return;
  }
  const std::wstring oldExe = (installDir / L"YesPlayMusic.exe").wstring();
  const std::wstring quotedOld = L"\"" + oldExe + L"\"";
  const std::wstring lowerCmd = ToLower(legacyCmd);
  const std::wstring lowerOld = ToLower(quotedOld);

  std::wstring newCmd;
  const std::wstring quotedNew = L"\"" + (installDir / kMainExeName).wstring() + L"\"";
  if (lowerCmd == lowerOld + L" --minimized") {
    newCmd = quotedNew + L" --minimized";
  } else if (lowerCmd == lowerOld) {
    newCmd = quotedNew;
  } else {
    return;
  }

  if (WriteRegString(HKEY_CURRENT_USER, subkey, kAutoStartValueName, newCmd)) {
    HKEY key = nullptr;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, subkey.c_str(), 0, KEY_SET_VALUE, &key) ==
        ERROR_SUCCESS) {
      RegDeleteValueW(key, kLegacyAutoStartValueName);
      RegCloseKey(key);
    }
  }
}

void SetAutoStart(bool enabled, const std::filesystem::path& installDir) {
  const std::wstring subkey = AutoStartSubkeyPath();
  if (enabled) {
    // Preserve an existing entry for this installation (e.g. --minimized flag).
    std::wstring existing;
    if (ReadRegString(HKEY_CURRENT_USER, subkey, kAutoStartValueName, existing)) {
      const std::wstring exe = UnquoteExeCommand(existing);
      if (!exe.empty() && PathsEqual(std::filesystem::path(exe).parent_path(), installDir)) {
        return;
      }
    }
    const std::wstring cmd = L"\"" + (installDir / kMainExeName).wstring() + L"\"";
    WriteRegString(HKEY_CURRENT_USER, subkey, kAutoStartValueName, cmd);
  } else {
    RemoveAutoStartIfOwned(installDir);
  }
}

void RemoveAutoStartIfOwned(const std::filesystem::path& installDir) {
  const std::wstring subkey = AutoStartSubkeyPath();
  std::wstring cmd;
  if (!ReadRegString(HKEY_CURRENT_USER, subkey, kAutoStartValueName, cmd)) return;
  const std::wstring exe = UnquoteExeCommand(cmd);
  if (!exe.empty() && !PathsEqual(std::filesystem::path(exe).parent_path(), installDir)) {
    return;
  }
  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, subkey.c_str(), 0, KEY_SET_VALUE, &key) ==
      ERROR_SUCCESS) {
    RegDeleteValueW(key, kAutoStartValueName);
    RegCloseKey(key);
  }
}

bool AddFirewallRules(const std::filesystem::path& installDir) {
  RemoveFirewallRules();
  const std::wstring exe = (installDir / kMainExeName).wstring();
  bool ok = true;
  ok &= RunHiddenNetsh(
      L"advfirewall firewall add rule name=\"Sonara Connect TCP\" dir=in action=allow "
      L"profile=any protocol=TCP localport=37421 program=\"" + exe + L"\"");
  ok &= RunHiddenNetsh(
      L"advfirewall firewall add rule name=\"Sonara Connect UDP\" dir=in action=allow "
      L"profile=any protocol=UDP localport=37422 program=\"" + exe + L"\"");
  ok &= RunHiddenNetsh(
      L"advfirewall firewall add rule name=\"Sonara Connect mDNS\" dir=in action=allow "
      L"profile=any protocol=UDP localport=5353 program=\"" + exe + L"\"");
  return ok;
}

bool RemoveFirewallRules() {
  bool ok = true;
  ok &= RunHiddenNetsh(L"advfirewall firewall delete rule name=\"Sonara Connect TCP\"");
  ok &= RunHiddenNetsh(L"advfirewall firewall delete rule name=\"Sonara Connect UDP\"");
  ok &= RunHiddenNetsh(L"advfirewall firewall delete rule name=\"Sonara Connect mDNS\"");
  return ok;
}

std::wstring BrowseForFolder(HWND owner, const std::wstring& initialDir,
                             const std::wstring& title) {
  ComPtr<IFileOpenDialog> dlg;
  if (FAILED(CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&dlg)))) {
    return {};
  }
  DWORD opts = 0;
  dlg->GetOptions(&opts);
  dlg->SetOptions(opts | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM | FOS_NOCHANGEDIR);
  if (!title.empty()) dlg->SetTitle(title.c_str());

  if (!initialDir.empty()) {
    std::error_code ec;
    std::filesystem::path start = initialDir;
    while (!start.empty() && !std::filesystem::exists(start, ec)) {
      auto parent = start.parent_path();
      if (parent == start) break;
      start = parent;
    }
    ComPtr<IShellItem> folder;
    if (SUCCEEDED(SHCreateItemFromParsingName(start.c_str(), nullptr,
                                              IID_PPV_ARGS(&folder)))) {
      dlg->SetFolder(folder.Get());
    }
  }

  if (FAILED(dlg->Show(owner))) return {};
  ComPtr<IShellItem> result;
  if (FAILED(dlg->GetResult(&result))) return {};
  PWSTR raw = nullptr;
  std::wstring out;
  if (SUCCEEDED(result->GetDisplayName(SIGDN_FILESYSPATH, &raw)) && raw) {
    out = raw;
    CoTaskMemFree(raw);
  }
  return out;
}

bool LaunchApp(const std::filesystem::path& exePath, const std::wstring& args) {
  const std::wstring dir = exePath.parent_path().wstring();
  HINSTANCE h = ShellExecuteW(nullptr, L"open", exePath.c_str(),
                              args.empty() ? nullptr : args.c_str(),
                              dir.c_str(), SW_SHOWNORMAL);
  return reinterpret_cast<INT_PTR>(h) > 32;
}

void OpenExternalUrl(const std::wstring& url) {
  if (url.rfind(L"https://", 0) != 0 && url.rfind(L"http://", 0) != 0) return;
  ShellExecuteW(nullptr, L"open", url.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
}

}  // namespace sonara_setup
