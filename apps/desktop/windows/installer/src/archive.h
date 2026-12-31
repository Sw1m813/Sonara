// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

#pragma once

#include <atomic>
#include <cstdint>
#include <filesystem>
#include <functional>
#include <string>

namespace sonara_setup {

inline constexpr char kArchiveMagic[8] = {'S', 'N', 'R', 'A', 'I', 'N', 'S', 'T'};
inline constexpr uint32_t kArchiveFormatVersion = 1;
inline constexpr size_t kArchiveChunkSize = 4 * 1024 * 1024;  // 4 MiB

#pragma pack(push, 1)
struct ArchiveFooter {
  char magic[8];
  uint32_t formatVersion;
  uint32_t flags;
  uint64_t payloadOffset;
  uint64_t payloadSize;
  uint64_t metaOffset;
  uint64_t metaSize;
};
#pragma pack(pop)

static_assert(sizeof(ArchiveFooter) == 48, "ArchiveFooter must be 48 bytes");

struct ArchiveInfo {
  bool valid = false;
  uint64_t payloadOffset = 0;
  uint64_t payloadSize = 0;
  uint64_t metaOffset = 0;
  uint64_t metaSize = 0;
  std::string version;
  std::string arch;
  std::string appName;
  std::string publisher;
  std::string appId;
  std::string aumid;
  uint64_t fileCount = 0;
  uint64_t uncompressedBytes = 0;
  uint64_t chunkCount = 0;
  std::string payloadSha256;
};

struct PackResult {
  bool ok = false;
  std::string error;
  uint64_t fileCount = 0;
  uint64_t uncompressedBytes = 0;
  uint64_t payloadSize = 0;
  uint64_t chunkCount = 0;
  uint64_t outputBytes = 0;
  std::string payloadSha256;
};

// Reads and validates the embedded SonaraArchive v1 footer and metadata JSON.
// Properly locates overlay end even after Authenticode signing.
bool ReadEmbeddedArchiveInfo(const std::filesystem::path& exePath,
                             ArchiveInfo& out,
                             std::string* error = nullptr);

// Validates relative path safety inside an archive payload.
bool IsSafeRelativePath(const std::string& relPathUtf8);

// Computes SHA-256 hex digest of a byte region in a file using Windows CNG.
bool ComputeFileRangeSha256(const std::filesystem::path& path,
                            uint64_t offset,
                            uint64_t length,
                            std::string& outHex,
                            std::function<void(uint64_t done, uint64_t total)> onProgress = nullptr,
                            const std::atomic<bool>* cancel = nullptr);

// Verifies SHA-256 of embedded payload, then decompresses LZMS chunks and
// writes all files into destDir.
bool VerifyAndExtractPayload(
    const std::filesystem::path& exePath,
    const ArchiveInfo& info,
    const std::filesystem::path& destDir,
    std::function<void(double fraction, const std::wstring& currentFile)> onProgress,
    std::string& error,
    const std::atomic<bool>* cancel = nullptr);

// Extracts the clean stub PE binary ([0, info.payloadOffset)) to destPath
// so it can serve as SonaraUninstall.exe.
bool ExtractStubBinary(const std::filesystem::path& exePath,
                       const ArchiveInfo& info,
                       const std::filesystem::path& destPath,
                       std::string& error);

// Packs stubPath + LZMS-compressed sourceDir + metadata JSON + footer to outputExe.
PackResult PackDirectoryToSetupExe(const std::filesystem::path& stubPath,
                                   const std::filesystem::path& sourceDir,
                                   const std::filesystem::path& outputExe,
                                   const std::string& version,
                                   const std::string& arch);

}  // namespace sonara_setup
