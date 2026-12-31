// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

#pragma once

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>

#include <cstdint>
#include <filesystem>
#include <string>

namespace sonara_setup {

struct ExistingInstall {
  bool found = false;
  bool isLegacyInno = false;
  bool allUsers = false;
  std::wstring installDir;
  std::wstring version;
};

// Optional isolated sandbox path from SONARA_INSTALLER_TEST_SANDBOX env var
// (used exclusively by automated end-to-end tests).
std::filesystem::path GetTestSandboxRoot();
bool IsTestSandboxActive();

// System detection helpers.
bool IsUserAdmin();
bool IsSystemDarkTheme();
bool IsSystemChinese();
bool IsArchCompatible(const std::string& targetArch);
bool IsDirectoryWritable(const std::filesystem::path& dir);
bool IsSafeInstallOrUninstallDir(const std::filesystem::path& dir);
uint64_t GetDiskFreeBytes(const std::filesystem::path& dir);

// Default install paths.
std::filesystem::path DefaultInstallDir(bool allUsers);
bool IsLegacyInstallDirName(const std::filesystem::path& dir);
std::filesystem::path NormalizeLegacyInstallDir(const std::filesystem::path& dir);
std::filesystem::path UserDataDir();
std::filesystem::path StartMenuShortcutPath(bool allUsers);
std::filesystem::path DesktopShortcutPath(bool allUsers);
std::filesystem::path LegacyStartMenuShortcutPath(bool allUsers);
std::filesystem::path LegacyDesktopShortcutPath(bool allUsers);

// Existing installation & autostart inspection.
ExistingInstall DetectExistingInstall();
bool IsAutoStartConfigured(const std::filesystem::path& installDir);

// Process lifecycle & file unlocking.
bool CloseRunningInstances(const std::filesystem::path& installDir,
                           bool allowForceKill,
                           std::string* error = nullptr);

// Shortcuts, AUMID, firewall, autostart, and ARP registry operations.
bool CreateAppShortcut(const std::filesystem::path& shortcutPath,
                       const std::filesystem::path& targetExe,
                       const std::filesystem::path& workingDir);
void RegisterAumid(const std::filesystem::path& installDir);
void UnregisterAumid(const std::filesystem::path& installDir);

bool WriteUninstallRegistry(bool allUsers,
                            const std::wstring& version,
                            const std::filesystem::path& installDir,
                            uint64_t estimatedBytes);
void RemoveUninstallRegistry(bool includeLegacyInno);
void RemoveLegacyInnoRegistry();

void MigrateAutoStartFromDir(const std::filesystem::path& oldInstallDir,
                             const std::filesystem::path& newInstallDir);
void MigrateLegacyAutoStart(const std::filesystem::path& installDir);
void SetAutoStart(bool enabled, const std::filesystem::path& installDir);
void RemoveAutoStartIfOwned(const std::filesystem::path& installDir);

bool AddFirewallRules(const std::filesystem::path& installDir);
bool RemoveFirewallRules();

// UI & OS helpers.
std::wstring BrowseForFolder(HWND owner, const std::wstring& initialDir, const std::wstring& title);
bool LaunchApp(const std::filesystem::path& exePath, const std::wstring& args = {});
void OpenExternalUrl(const std::wstring& url);

}  // namespace sonara_setup
