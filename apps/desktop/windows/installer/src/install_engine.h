// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

#pragma once

#include "archive.h"

#include <atomic>
#include <filesystem>
#include <functional>
#include <string>

namespace sonara_setup {

struct InstallOptions {
  std::filesystem::path selfExePath;
  std::filesystem::path installDir;
  std::filesystem::path previousInstallDir;
  bool allUsers = false;
  bool createStartMenuIcon = true;
  bool createDesktopIcon = false;
  bool addFirewallRules = true;
  bool autoStart = false;
  bool isUpgrade = false;
  bool silent = false;
};

struct UninstallOptions {
  std::filesystem::path installDir;
  bool purgeUserData = false;
  bool silent = false;
};

// Progress callback: percent [0..100], stageKey (for i18n in UI), detail (e.g. filename).
using ProgressCallback =
    std::function<void(int percent, const std::string& stageKey, const std::wstring& detail)>;

bool RunInstall(const InstallOptions& options,
                const ArchiveInfo& info,
                ProgressCallback onProgress,
                std::string& error,
                const std::atomic<bool>* cancel = nullptr);

bool RunUninstall(const UninstallOptions& options,
                  ProgressCallback onProgress,
                  std::string& error);

}  // namespace sonara_setup
