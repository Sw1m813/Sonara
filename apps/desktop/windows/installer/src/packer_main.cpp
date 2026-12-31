// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

#include "archive.h"
#include "common.h"

#include <cstdio>
#include <filesystem>
#include <string>

int wmain(int argc, wchar_t* argv[]) {
  std::filesystem::path stubPath;
  std::filesystem::path sourceDir;
  std::filesystem::path outputExe;
  std::string version;
  std::string arch;

  for (int i = 1; i < argc; ++i) {
    std::wstring arg = argv[i];
    auto nextVal = [&]() -> std::wstring {
      if (i + 1 < argc) return argv[++i];
      return {};
    };
    if (arg == L"--stub") {
      stubPath = nextVal();
    } else if (arg == L"--source") {
      sourceDir = nextVal();
    } else if (arg == L"--output") {
      outputExe = nextVal();
    } else if (arg == L"--version") {
      version = sonara_setup::WideToUtf8(nextVal());
    } else if (arg == L"--arch") {
      arch = sonara_setup::WideToUtf8(nextVal());
    } else {
      std::fprintf(stderr, "Unknown argument: %s\n", sonara_setup::WideToUtf8(arg).c_str());
      return 2;
    }
  }

  if (stubPath.empty() || sourceDir.empty() || outputExe.empty() ||
      version.empty() || arch.empty()) {
    std::fprintf(stderr,
                 "Usage: sonara_installer_packer --stub <exe> --source <dir> "
                 "--output <exe> --version <semver> --arch <x64|arm64>\n");
    return 2;
  }

  const auto res = sonara_setup::PackDirectoryToSetupExe(
      stubPath, sourceDir, outputExe, version, arch);
  if (!res.ok) {
    std::fprintf(stderr, "Pack failed: %s\n", res.error.c_str());
    return 1;
  }

  const double ratio = res.uncompressedBytes > 0
                           ? 100.0 * static_cast<double>(res.payloadSize) /
                                 static_cast<double>(res.uncompressedBytes)
                           : 0.0;
  std::printf(
      "Packed %llu files (%llu bytes -> %llu bytes LZMS, %.1f%%, %llu chunks)\n"
      "Output: %s (%llu bytes)\n"
      "Payload SHA-256: %s\n",
      static_cast<unsigned long long>(res.fileCount),
      static_cast<unsigned long long>(res.uncompressedBytes),
      static_cast<unsigned long long>(res.payloadSize),
      ratio,
      static_cast<unsigned long long>(res.chunkCount),
      sonara_setup::WideToUtf8(outputExe.wstring()).c_str(),
      static_cast<unsigned long long>(res.outputBytes),
      res.payloadSha256.c_str());
  return 0;
}
