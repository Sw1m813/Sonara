// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

#include "install_engine.h"
#include "common.h"
#include "system_ops.h"

#include <system_error>

namespace sonara_setup {
namespace {

bool IsReparsePoint(const std::filesystem::path& path) {
  const DWORD attrs = GetFileAttributesW(path.c_str());
  return attrs != INVALID_FILE_ATTRIBUTES &&
         (attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0;
}

void RemoveFileQuiet(const std::filesystem::path& path) {
  std::error_code ec;
  if (std::filesystem::exists(path, ec) && !IsReparsePoint(path)) {
    std::filesystem::remove(path, ec);
  }
}

void RemoveDirTreeSafe(const std::filesystem::path& root) {
  std::error_code ec;
  if (!std::filesystem::exists(root, ec) || IsReparsePoint(root)) return;
  for (const auto& entry : std::filesystem::recursive_directory_iterator(
           root, std::filesystem::directory_options::skip_permission_denied, ec)) {
    if (ec) break;
    if (IsReparsePoint(entry.path())) {
      // Never recurse into or delete through a reparse point.
      continue;
    }
    if (!entry.is_directory(ec)) {
      SetFileAttributesW(entry.path().c_str(), FILE_ATTRIBUTE_NORMAL);
    }
  }
  std::filesystem::remove_all(root, ec);
}

}  // namespace

bool RunInstall(const InstallOptions& options,
                const ArchiveInfo& info,
                ProgressCallback onProgress,
                std::string& error,
                const std::atomic<bool>* cancel) {
  auto report = [&](int pct, const char* stage, const std::wstring& detail = {}) {
    if (onProgress) onProgress(pct, stage, detail);
  };

  if (!info.valid) {
    error = "Invalid installer package.";
    return false;
  }
  if (!IsArchCompatible(info.arch)) {
    error = "This installer architecture (" + info.arch +
            ") is not compatible with this Windows system.";
    return false;
  }
  if (!IsSafeInstallOrUninstallDir(options.installDir)) {
    error = "Please choose a valid application folder (not a drive root or system folder).";
    return false;
  }

  // Require enough space for uncompressed payload + uninstaller + 32 MiB margin.
  const uint64_t requiredBytes = info.uncompressedBytes + 32ULL * 1024 * 1024;
  const uint64_t freeBytes = GetDiskFreeBytes(options.installDir);
  if (freeBytes > 0 && freeBytes < requiredBytes) {
    error = "Not enough disk space in the selected folder.";
    return false;
  }

  report(2, "closing_app");
  std::string closeErr;
  if (!CloseRunningInstances(options.installDir, true, &closeErr)) {
    error = closeErr;
    return false;
  }
  if (!options.previousInstallDir.empty() &&
      _wcsicmp(options.previousInstallDir.lexically_normal().c_str(),
               options.installDir.lexically_normal().c_str()) != 0) {
    if (!CloseRunningInstances(options.previousInstallDir, true, &closeErr)) {
      error = closeErr;
      return false;
    }
  }

  if (cancel && cancel->load()) {
    error = "Cancelled";
    return false;
  }

  report(5, "verifying");
  auto extractCb = [&](double frac, const std::wstring& currentFile) {
    const int pct = 5 + static_cast<int>(frac * 75.0);
    const char* stage = (frac < 0.15) ? "verifying" : "extracting";
    report(pct, stage, currentFile);
  };
  if (!VerifyAndExtractPayload(options.selfExePath, info, options.installDir,
                               extractCb, error, cancel)) {
    return false;
  }

  report(82, "finalizing", kUninstallExeName);
  const auto uninstPath = options.installDir / kUninstallExeName;
  if (!ExtractStubBinary(options.selfExePath, info, uninstPath, error)) {
    return false;
  }

  // Upgrade cleanup & legacy Inno migration.
  report(86, "migrating");
  RemoveFileQuiet(options.installDir / L"YesPlayMusic.exe");
  RemoveFileQuiet(options.installDir / L"unins000.exe");
  RemoveFileQuiet(options.installDir / L"unins000.dat");
  RemoveFileQuiet(LegacyStartMenuShortcutPath(true));
  RemoveFileQuiet(LegacyStartMenuShortcutPath(false));
  RemoveFileQuiet(LegacyDesktopShortcutPath(true));
  RemoveFileQuiet(LegacyDesktopShortcutPath(false));
  MigrateAutoStartFromDir(options.previousInstallDir, options.installDir);
  MigrateLegacyAutoStart(options.installDir);
  if (options.isUpgrade) {
    RemoveLegacyInnoRegistry();
  }

  // Shortcuts & AUMID.
  report(90, "shortcuts");
  const auto mainExe = options.installDir / kMainExeName;
  if (options.createStartMenuIcon) {
    CreateAppShortcut(StartMenuShortcutPath(options.allUsers), mainExe, options.installDir);
  }
  if (options.createDesktopIcon) {
    CreateAppShortcut(DesktopShortcutPath(options.allUsers), mainExe, options.installDir);
  }
  RegisterAumid(options.installDir);

  // Autostart (respect user choice; preserve existing migrated entry on upgrade).
  if (options.autoStart) {
    SetAutoStart(true, options.installDir);
  } else if (!options.isUpgrade) {
    SetAutoStart(false, options.installDir);
  }

  // Uninstall registry entry.
  report(94, "registering");
  const std::wstring versionWide = Utf8ToWide(info.version);
  WriteUninstallRegistry(options.allUsers, versionWide, options.installDir,
                         info.uncompressedBytes);

  // Firewall rules (requires admin unless running in test sandbox).
  if (options.addFirewallRules) {
    report(97, "firewall");
    AddFirewallRules(options.installDir);
  }

  report(100, "done");
  return true;
}

bool RunUninstall(const UninstallOptions& options,
                  ProgressCallback onProgress,
                  std::string& error) {
  auto report = [&](int pct, const char* stage, const std::wstring& detail = {}) {
    if (onProgress) onProgress(pct, stage, detail);
  };

  if (!IsSafeInstallOrUninstallDir(options.installDir)) {
    error = "Invalid installation directory.";
    return false;
  }

  // Safety guard: never delete an arbitrary directory that doesn't look like Sonara.
  std::error_code ec;
  const bool hasMainExe =
      std::filesystem::is_regular_file(options.installDir / kMainExeName, ec);
  const bool hasUninstExe =
      std::filesystem::is_regular_file(options.installDir / kUninstallExeName, ec);
  if (!hasMainExe && !hasUninstExe) {
    error = "Sonara installation was not found in the specified folder.";
    return false;
  }

  report(10, "closing_app");
  std::string closeErr;
  if (!CloseRunningInstances(options.installDir, true, &closeErr)) {
    error = closeErr;
    return false;
  }

  report(25, "removing_shortcuts");
  RemoveFileQuiet(StartMenuShortcutPath(true));
  RemoveFileQuiet(StartMenuShortcutPath(false));
  RemoveFileQuiet(DesktopShortcutPath(true));
  RemoveFileQuiet(DesktopShortcutPath(false));
  RemoveFileQuiet(LegacyStartMenuShortcutPath(true));
  RemoveFileQuiet(LegacyStartMenuShortcutPath(false));
  RemoveFileQuiet(LegacyDesktopShortcutPath(true));
  RemoveFileQuiet(LegacyDesktopShortcutPath(false));

  report(40, "removing_registry");
  RemoveAutoStartIfOwned(options.installDir);
  UnregisterAumid(options.installDir);
  RemoveUninstallRegistry(true);
  if (IsUserAdmin() || IsTestSandboxActive()) {
    RemoveFirewallRules();
  }

  report(60, "removing_files");
  RemoveDirTreeSafe(options.installDir);

  if (options.purgeUserData) {
    report(85, "removing_data");
    const auto dataDir = UserDataDir();
    if (!dataDir.empty() && IsSafeInstallOrUninstallDir(dataDir)) {
      RemoveDirTreeSafe(dataDir);
    }
  }

  report(100, "done");
  return true;
}

}  // namespace sonara_setup
