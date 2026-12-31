// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

#include "archive.h"
#include "common.h"

#include <bcrypt.h>
#include <compressapi.h>

#include <algorithm>
#include <array>
#include <cstring>
#include <fstream>
#include <iomanip>
#include <sstream>
#include <system_error>
#include <vector>

namespace sonara_setup {
namespace {

bool IsReparsePoint(const std::filesystem::path& path) {
  const DWORD attrs = GetFileAttributesW(path.c_str());
  return attrs != INVALID_FILE_ATTRIBUTES &&
         (attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0;
}

bool EqualsInsensitive(std::string_view a, std::string_view b) {
  if (a.size() != b.size()) return false;
  for (size_t i = 0; i < a.size(); ++i) {
    if (std::tolower(static_cast<unsigned char>(a[i])) !=
        std::tolower(static_cast<unsigned char>(b[i]))) {
      return false;
    }
  }
  return true;
}

bool IsExcludedBundleFile(const std::string& relPathUtf8) {
  return EqualsInsensitive(relPathUtf8, "YesPlayMusic.exe") ||
         EqualsInsensitive(relPathUtf8, "unins000.exe") ||
         EqualsInsensitive(relPathUtf8, "unins000.dat");
}

bool IsReservedWindowsName(std::string_view seg) {
  std::string_view base = seg;
  const size_t dot = seg.find('.');
  if (dot != std::string_view::npos) base = seg.substr(0, dot);
  static constexpr const char* kReserved[] = {
      "CON",  "PRN",  "AUX",  "NUL",  "COM1", "COM2", "COM3", "COM4",
      "COM5", "COM6", "COM7", "COM8", "COM9", "LPT1", "LPT2", "LPT3",
      "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"};
  for (const char* name : kReserved) {
    if (EqualsInsensitive(base, name)) return true;
  }
  return false;
}

class Sha256Hasher {
 public:
  Sha256Hasher() = default;
  ~Sha256Hasher() { Cleanup(); }
  Sha256Hasher(const Sha256Hasher&) = delete;
  Sha256Hasher& operator=(const Sha256Hasher&) = delete;

  bool Init() {
    Cleanup();
    if (BCryptOpenAlgorithmProvider(&alg_, BCRYPT_SHA256_ALGORITHM, nullptr, 0) != 0) {
      return false;
    }
    DWORD objLen = 0;
    DWORD dataLen = 0;
    if (BCryptGetProperty(alg_, BCRYPT_OBJECT_LENGTH,
                          reinterpret_cast<PUCHAR>(&objLen), sizeof(objLen),
                          &dataLen, 0) != 0) {
      return false;
    }
    obj_.resize(objLen);
    if (BCryptCreateHash(alg_, &hash_, obj_.data(), objLen, nullptr, 0, 0) != 0) {
      return false;
    }
    return true;
  }

  bool Update(const void* data, size_t size) {
    if (!hash_) return false;
    const auto* ptr = static_cast<const uint8_t*>(data);
    while (size > 0) {
      const ULONG chunk = static_cast<ULONG>(std::min<size_t>(size, 64 * 1024 * 1024));
      if (BCryptHashData(hash_, const_cast<PUCHAR>(ptr), chunk, 0) != 0) {
        return false;
      }
      ptr += chunk;
      size -= chunk;
    }
    return true;
  }

  bool Final(std::string& outHex) {
    if (!hash_) return false;
    std::array<uint8_t, 32> digest{};
    if (BCryptFinishHash(hash_, digest.data(), static_cast<ULONG>(digest.size()), 0) != 0) {
      return false;
    }
    static constexpr char kHex[] = "0123456789abcdef";
    outHex.resize(64);
    for (size_t i = 0; i < 32; ++i) {
      outHex[i * 2] = kHex[(digest[i] >> 4) & 0xF];
      outHex[i * 2 + 1] = kHex[digest[i] & 0xF];
    }
    return true;
  }

 private:
  void Cleanup() {
    if (hash_) {
      BCryptDestroyHash(hash_);
      hash_ = nullptr;
    }
    if (alg_) {
      BCryptCloseAlgorithmProvider(alg_, 0);
      alg_ = nullptr;
    }
    obj_.clear();
  }

  BCRYPT_ALG_HANDLE alg_ = nullptr;
  BCRYPT_HASH_HANDLE hash_ = nullptr;
  std::vector<uint8_t> obj_;
};

// Finds the end of the PE overlay before any Authenticode security directory.
bool FindOverlayEnd(HANDLE file, uint64_t fileSize, uint64_t& overlayEnd) {
  overlayEnd = fileSize;
  LARGE_INTEGER zero{};
  if (!SetFilePointerEx(file, zero, nullptr, FILE_BEGIN)) return false;
  IMAGE_DOS_HEADER dos{};
  DWORD read = 0;
  if (!ReadFile(file, &dos, sizeof(dos), &read, nullptr) || read != sizeof(dos)) {
    return false;
  }
  if (dos.e_magic != IMAGE_DOS_SIGNATURE || dos.e_lfanew <= 0) return false;

  LARGE_INTEGER ntPos{};
  ntPos.QuadPart = dos.e_lfanew;
  if (!SetFilePointerEx(file, ntPos, nullptr, FILE_BEGIN)) return false;

  DWORD sig = 0;
  IMAGE_FILE_HEADER fh{};
  if (!ReadFile(file, &sig, sizeof(sig), &read, nullptr) || read != sizeof(sig) ||
      sig != IMAGE_NT_SIGNATURE) {
    return false;
  }
  if (!ReadFile(file, &fh, sizeof(fh), &read, nullptr) || read != sizeof(fh)) {
    return false;
  }
  WORD magic = 0;
  if (!ReadFile(file, &magic, sizeof(magic), &read, nullptr) || read != sizeof(magic)) {
    return false;
  }

  // Rewind 2 bytes to read optional header cleanly.
  LARGE_INTEGER optPos{};
  optPos.QuadPart = ntPos.QuadPart + sizeof(DWORD) + sizeof(IMAGE_FILE_HEADER);
  if (!SetFilePointerEx(file, optPos, nullptr, FILE_BEGIN)) return false;

  IMAGE_DATA_DIRECTORY secDir{};
  if (magic == IMAGE_NT_OPTIONAL_HDR64_MAGIC) {
    IMAGE_OPTIONAL_HEADER64 opt{};
    if (!ReadFile(file, &opt, sizeof(opt), &read, nullptr) || read != sizeof(opt)) {
      return false;
    }
    if (opt.NumberOfRvaAndSizes > IMAGE_DIRECTORY_ENTRY_SECURITY) {
      secDir = opt.DataDirectory[IMAGE_DIRECTORY_ENTRY_SECURITY];
    }
  } else if (magic == IMAGE_NT_OPTIONAL_HDR32_MAGIC) {
    IMAGE_OPTIONAL_HEADER32 opt{};
    if (!ReadFile(file, &opt, sizeof(opt), &read, nullptr) || read != sizeof(opt)) {
      return false;
    }
    if (opt.NumberOfRvaAndSizes > IMAGE_DIRECTORY_ENTRY_SECURITY) {
      secDir = opt.DataDirectory[IMAGE_DIRECTORY_ENTRY_SECURITY];
    }
  } else {
    return false;
  }

  if (secDir.VirtualAddress > 0 && secDir.Size > 0 &&
      static_cast<uint64_t>(secDir.VirtualAddress) + secDir.Size <= fileSize) {
    overlayEnd = secDir.VirtualAddress;
  }
  return true;
}

bool ReadExact(HANDLE file, void* buf, size_t len) {
  auto* p = static_cast<uint8_t*>(buf);
  while (len > 0) {
    const DWORD toRead = static_cast<DWORD>(std::min<size_t>(len, 16 * 1024 * 1024));
    DWORD got = 0;
    if (!ReadFile(file, p, toRead, &got, nullptr) || got == 0) return false;
    p += got;
    len -= got;
  }
  return true;
}

bool WriteExact(HANDLE file, const void* buf, size_t len) {
  const auto* p = static_cast<const uint8_t*>(buf);
  while (len > 0) {
    const DWORD toWrite = static_cast<DWORD>(std::min<size_t>(len, 16 * 1024 * 1024));
    DWORD put = 0;
    if (!WriteFile(file, p, toWrite, &put, nullptr) || put != toWrite) return false;
    p += put;
    len -= put;
  }
  return true;
}

class ChunkWriter {
 public:
  ChunkWriter(HANDLE outFile, COMPRESSOR_HANDLE compressor, Sha256Hasher& hasher)
      : outFile_(outFile), compressor_(compressor), hasher_(hasher) {
    buf_.reserve(kArchiveChunkSize);
  }

  bool Append(const void* data, size_t len) {
    const auto* p = static_cast<const uint8_t*>(data);
    while (len > 0) {
      const size_t space = kArchiveChunkSize - buf_.size();
      const size_t take = std::min(space, len);
      buf_.insert(buf_.end(), p, p + take);
      p += take;
      len -= take;
      if (buf_.size() == kArchiveChunkSize) {
        if (!Flush()) return false;
      }
    }
    return true;
  }

  bool Flush() {
    if (buf_.empty()) return true;
    SIZE_T compressedSize = 0;
    Compress(compressor_, buf_.data(), buf_.size(), nullptr, 0, &compressedSize);
    if (GetLastError() != ERROR_INSUFFICIENT_BUFFER && compressedSize == 0) {
      return false;
    }
    compressed_.resize(compressedSize);
    if (!Compress(compressor_, buf_.data(), buf_.size(), compressed_.data(),
                  compressed_.size(), &compressedSize)) {
      return false;
    }
    const uint32_t rawLen = static_cast<uint32_t>(buf_.size());
    const uint32_t compLen = static_cast<uint32_t>(compressedSize);
    if (!WriteExact(outFile_, &rawLen, sizeof(rawLen)) ||
        !WriteExact(outFile_, &compLen, sizeof(compLen)) ||
        !WriteExact(outFile_, compressed_.data(), compLen)) {
      return false;
    }
    if (!hasher_.Update(&rawLen, sizeof(rawLen)) ||
        !hasher_.Update(&compLen, sizeof(compLen)) ||
        !hasher_.Update(compressed_.data(), compLen)) {
      return false;
    }
    payloadSize_ += sizeof(rawLen) + sizeof(compLen) + compLen;
    ++chunkCount_;
    buf_.clear();
    return true;
  }

  uint64_t payloadSize() const { return payloadSize_; }
  uint64_t chunkCount() const { return chunkCount_; }

 private:
  HANDLE outFile_;
  COMPRESSOR_HANDLE compressor_;
  Sha256Hasher& hasher_;
  std::vector<uint8_t> buf_;
  std::vector<uint8_t> compressed_;
  uint64_t payloadSize_ = 0;
  uint64_t chunkCount_ = 0;
};

class ChunkReader {
 public:
  ChunkReader(HANDLE file, uint64_t payloadStart, uint64_t payloadSize,
              DECOMPRESSOR_HANDLE decompressor)
      : file_(file),
        decompressor_(decompressor),
        remaining_(payloadSize) {
    LARGE_INTEGER pos{};
    pos.QuadPart = static_cast<LONGLONG>(payloadStart);
    SetFilePointerEx(file_, pos, nullptr, FILE_BEGIN);
  }

  bool Read(void* dst, size_t len) {
    auto* out = static_cast<uint8_t*>(dst);
    while (len > 0) {
      if (offset_ == raw_.size()) {
        if (!LoadNextChunk()) return false;
      }
      const size_t avail = raw_.size() - offset_;
      const size_t take = std::min(avail, len);
      std::memcpy(out, raw_.data() + offset_, take);
      offset_ += take;
      out += take;
      len -= take;
    }
    return true;
  }

 private:
  bool LoadNextChunk() {
    if (remaining_ < 8) return false;
    uint32_t rawLen = 0;
    uint32_t compLen = 0;
    if (!ReadExact(file_, &rawLen, sizeof(rawLen)) ||
        !ReadExact(file_, &compLen, sizeof(compLen))) {
      return false;
    }
    remaining_ -= 8;
    if (rawLen == 0 || rawLen > kArchiveChunkSize || compLen == 0 ||
        compLen > remaining_) {
      return false;
    }
    compressed_.resize(compLen);
    if (!ReadExact(file_, compressed_.data(), compLen)) return false;
    remaining_ -= compLen;

    raw_.resize(rawLen);
    SIZE_T actualRaw = 0;
    if (!Decompress(decompressor_, compressed_.data(), compressed_.size(),
                    raw_.data(), raw_.size(), &actualRaw) ||
        actualRaw != rawLen) {
      return false;
    }
    offset_ = 0;
    return true;
  }

  HANDLE file_;
  DECOMPRESSOR_HANDLE decompressor_;
  uint64_t remaining_;
  std::vector<uint8_t> compressed_;
  std::vector<uint8_t> raw_;
  size_t offset_ = 0;
};

struct HandleCloser {
  HANDLE h = INVALID_HANDLE_VALUE;
  ~HandleCloser() {
    if (h != INVALID_HANDLE_VALUE) CloseHandle(h);
  }
};

bool EnsureSafeParentDirectories(const std::filesystem::path& destRoot,
                                 const std::filesystem::path& targetFile) {
  std::filesystem::path current = destRoot;
  std::error_code ec;
  const auto rel = targetFile.lexically_relative(destRoot);
  const auto parentRel = rel.parent_path();
  for (const auto& part : parentRel) {
    current /= part;
    if (std::filesystem::exists(current, ec)) {
      if (IsReparsePoint(current) || !std::filesystem::is_directory(current, ec)) {
        return false;
      }
    } else {
      if (!std::filesystem::create_directory(current, ec)) {
        if (!std::filesystem::is_directory(current, ec)) return false;
      }
    }
  }
  return true;
}

}  // namespace

bool IsSafeRelativePath(const std::string& relPathUtf8) {
  if (relPathUtf8.empty()) return false;
  if (relPathUtf8.front() == '/' || relPathUtf8.front() == '\\') return false;
  if (relPathUtf8.find('\0') != std::string::npos ||
      relPathUtf8.find(':') != std::string::npos) {
    return false;
  }
  size_t start = 0;
  while (start <= relPathUtf8.size()) {
    size_t slash = relPathUtf8.find_first_of("/\\", start);
    std::string_view seg = (slash == std::string::npos)
                               ? std::string_view(relPathUtf8).substr(start)
                               : std::string_view(relPathUtf8).substr(start, slash - start);
    if (seg.empty() || seg == "." || seg == "..") return false;
    if (seg.back() == '.' || seg.back() == ' ') return false;
    if (IsReservedWindowsName(seg)) return false;
    if (slash == std::string::npos) break;
    start = slash + 1;
  }
  return true;
}

bool ReadEmbeddedArchiveInfo(const std::filesystem::path& exePath,
                             ArchiveInfo& out,
                             std::string* error) {
  out = ArchiveInfo{};
  HANDLE raw = CreateFileW(exePath.c_str(), GENERIC_READ, FILE_SHARE_READ,
                           nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (raw == INVALID_HANDLE_VALUE) {
    if (error) *error = "Failed to open executable";
    return false;
  }
  HandleCloser closer{raw};

  LARGE_INTEGER sizeLi{};
  if (!GetFileSizeEx(raw, &sizeLi) || sizeLi.QuadPart <= static_cast<LONGLONG>(sizeof(ArchiveFooter))) {
    if (error) *error = "No embedded archive";
    return false;
  }
  const uint64_t fileSize = static_cast<uint64_t>(sizeLi.QuadPart);
  uint64_t overlayEnd = fileSize;
  if (!FindOverlayEnd(raw, fileSize, overlayEnd) ||
      overlayEnd < sizeof(ArchiveFooter)) {
    if (error) *error = "Invalid PE header";
    return false;
  }

  LARGE_INTEGER footerPos{};
  footerPos.QuadPart = static_cast<LONGLONG>(overlayEnd - sizeof(ArchiveFooter));
  if (!SetFilePointerEx(raw, footerPos, nullptr, FILE_BEGIN)) {
    if (error) *error = "Failed to seek archive footer";
    return false;
  }
  ArchiveFooter footer{};
  if (!ReadExact(raw, &footer, sizeof(footer))) {
    if (error) *error = "Failed to read archive footer";
    return false;
  }
  if (std::memcmp(footer.magic, kArchiveMagic, sizeof(kArchiveMagic)) != 0 ||
      footer.formatVersion != kArchiveFormatVersion) {
    if (error) *error = "No embedded archive";
    return false;
  }
  if (footer.payloadOffset == 0 ||
      footer.payloadOffset + footer.payloadSize > overlayEnd ||
      footer.metaOffset != footer.payloadOffset + footer.payloadSize ||
      footer.metaOffset + footer.metaSize != overlayEnd - sizeof(ArchiveFooter) ||
      footer.metaSize == 0 || footer.metaSize > 4 * 1024 * 1024) {
    if (error) *error = "Corrupt archive layout";
    return false;
  }

  LARGE_INTEGER metaPos{};
  metaPos.QuadPart = static_cast<LONGLONG>(footer.metaOffset);
  if (!SetFilePointerEx(raw, metaPos, nullptr, FILE_BEGIN)) {
    if (error) *error = "Failed to seek archive metadata";
    return false;
  }
  std::string metaJson(static_cast<size_t>(footer.metaSize), '\0');
  if (!ReadExact(raw, metaJson.data(), metaJson.size())) {
    if (error) *error = "Failed to read archive metadata";
    return false;
  }
  FlatJson json;
  if (!json.Parse(metaJson)) {
    if (error) *error = "Invalid archive metadata JSON";
    return false;
  }
  out.valid = true;
  out.payloadOffset = footer.payloadOffset;
  out.payloadSize = footer.payloadSize;
  out.metaOffset = footer.metaOffset;
  out.metaSize = footer.metaSize;
  out.version = json.GetString("version");
  out.arch = json.GetString("arch");
  out.appName = json.GetString("appName", "Sonara");
  out.publisher = json.GetString("publisher");
  out.appId = json.GetString("appId");
  out.aumid = json.GetString("aumid");
  out.fileCount = json.GetUint64("fileCount");
  out.uncompressedBytes = json.GetUint64("uncompressedBytes");
  out.chunkCount = json.GetUint64("chunkCount");
  out.payloadSha256 = json.GetString("payloadSha256");
  if (out.version.empty() || out.arch.empty() || out.payloadSha256.size() != 64) {
    out.valid = false;
    if (error) *error = "Incomplete archive metadata";
    return false;
  }
  return true;
}

bool ComputeFileRangeSha256(const std::filesystem::path& path,
                            uint64_t offset,
                            uint64_t length,
                            std::string& outHex,
                            std::function<void(uint64_t done, uint64_t total)> onProgress,
                            const std::atomic<bool>* cancel) {
  HANDLE raw = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ,
                           nullptr, OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
  if (raw == INVALID_HANDLE_VALUE) return false;
  HandleCloser closer{raw};

  LARGE_INTEGER pos{};
  pos.QuadPart = static_cast<LONGLONG>(offset);
  if (!SetFilePointerEx(raw, pos, nullptr, FILE_BEGIN)) return false;

  Sha256Hasher hasher;
  if (!hasher.Init()) return false;

  std::vector<uint8_t> buf(1024 * 1024);
  uint64_t done = 0;
  while (done < length) {
    if (cancel && cancel->load()) return false;
    const size_t want = static_cast<size_t>(std::min<uint64_t>(buf.size(), length - done));
    if (!ReadExact(raw, buf.data(), want)) return false;
    if (!hasher.Update(buf.data(), want)) return false;
    done += want;
    if (onProgress) onProgress(done, length);
  }
  return hasher.Final(outHex);
}

bool ExtractStubBinary(const std::filesystem::path& exePath,
                       const ArchiveInfo& info,
                       const std::filesystem::path& destPath,
                       std::string& error) {
  if (!info.valid || info.payloadOffset == 0) {
    error = "Invalid archive info";
    return false;
  }
  HANDLE inFile = CreateFileW(exePath.c_str(), GENERIC_READ, FILE_SHARE_READ,
                              nullptr, OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
  if (inFile == INVALID_HANDLE_VALUE) {
    error = "Cannot open installer binary";
    return false;
  }
  HandleCloser inCloser{inFile};

  std::error_code ec;
  std::filesystem::create_directories(destPath.parent_path(), ec);
  if (IsReparsePoint(destPath)) {
    error = "Target uninstaller path is a symbolic link";
    return false;
  }
  HANDLE outFile = CreateFileW(destPath.c_str(), GENERIC_WRITE, 0, nullptr,
                               CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (outFile == INVALID_HANDLE_VALUE) {
    error = "Cannot write uninstaller binary";
    return false;
  }
  HandleCloser outCloser{outFile};

  std::vector<uint8_t> buf(512 * 1024);
  uint64_t rem = info.payloadOffset;
  while (rem > 0) {
    const size_t want = static_cast<size_t>(std::min<uint64_t>(buf.size(), rem));
    if (!ReadExact(inFile, buf.data(), want) || !WriteExact(outFile, buf.data(), want)) {
      error = "Failed to extract uninstaller binary";
      return false;
    }
    rem -= want;
  }
  return true;
}

bool VerifyAndExtractPayload(
    const std::filesystem::path& exePath,
    const ArchiveInfo& info,
    const std::filesystem::path& destDir,
    std::function<void(double fraction, const std::wstring& currentFile)> onProgress,
    std::string& error,
    const std::atomic<bool>* cancel) {
  if (!info.valid) {
    error = "Invalid archive info";
    return false;
  }
  std::string actualSha256;
  if (!ComputeFileRangeSha256(
          exePath, info.payloadOffset, info.payloadSize, actualSha256,
          [&](uint64_t done, uint64_t total) {
            if (onProgress && total > 0) {
              onProgress(0.15 * (static_cast<double>(done) / total), L"");
            }
          },
          cancel)) {
    error = (cancel && cancel->load()) ? "Cancelled" : "Failed to verify package integrity";
    return false;
  }
  if (!EqualsInsensitive(actualSha256, info.payloadSha256)) {
    error = "Installer integrity check failed (SHA-256 mismatch)";
    return false;
  }

  std::error_code ec;
  if (std::filesystem::exists(destDir, ec) && IsReparsePoint(destDir)) {
    error = "Destination directory is a symbolic link";
    return false;
  }
  std::filesystem::create_directories(destDir, ec);
  if (ec) {
    error = "Cannot create destination directory";
    return false;
  }

  HANDLE raw = CreateFileW(exePath.c_str(), GENERIC_READ, FILE_SHARE_READ,
                           nullptr, OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
  if (raw == INVALID_HANDLE_VALUE) {
    error = "Cannot open installer package";
    return false;
  }
  HandleCloser closer{raw};

  DECOMPRESSOR_HANDLE decompressor = nullptr;
  if (!CreateDecompressor(COMPRESS_ALGORITHM_LZMS, nullptr, &decompressor)) {
    error = "Failed to initialize LZMS decompressor";
    return false;
  }
  struct DecompGuard {
    DECOMPRESSOR_HANDLE h;
    ~DecompGuard() { if (h) CloseDecompressor(h); }
  } guard{decompressor};

  ChunkReader reader(raw, info.payloadOffset, info.payloadSize, decompressor);
  uint32_t fileCount = 0;
  if (!reader.Read(&fileCount, sizeof(fileCount)) || fileCount == 0 || fileCount > 100000) {
    error = "Corrupt archive directory";
    return false;
  }

  struct FileEntry {
    std::string relPathUtf8;
    uint64_t size = 0;
  };
  std::vector<FileEntry> entries;
  entries.reserve(fileCount);
  uint64_t totalBytes = 0;
  for (uint32_t i = 0; i < fileCount; ++i) {
    uint32_t nameLen = 0;
    if (!reader.Read(&nameLen, sizeof(nameLen)) || nameLen == 0 || nameLen > 4096) {
      error = "Corrupt file entry name length";
      return false;
    }
    std::string relPath(nameLen, '\0');
    if (!reader.Read(relPath.data(), nameLen)) {
      error = "Corrupt file entry name";
      return false;
    }
    uint64_t fileSize = 0;
    if (!reader.Read(&fileSize, sizeof(fileSize))) {
      error = "Corrupt file entry size";
      return false;
    }
    if (!IsSafeRelativePath(relPath)) {
      error = "Unsafe path rejected in archive: " + relPath;
      return false;
    }
    totalBytes += fileSize;
    entries.push_back({std::move(relPath), fileSize});
  }

  std::vector<uint8_t> buf(1024 * 1024);
  uint64_t writtenBytes = 0;
  for (const auto& entry : entries) {
    if (cancel && cancel->load()) {
      error = "Cancelled";
      return false;
    }
    std::wstring relWide = Utf8ToWide(entry.relPathUtf8);
    std::replace(relWide.begin(), relWide.end(), L'/', L'\\');
    const auto target = destDir / relWide;
    if (!EnsureSafeParentDirectories(destDir, target)) {
      error = "Refused unsafe target directory";
      return false;
    }
    if (std::filesystem::exists(target, ec) && IsReparsePoint(target)) {
      error = "Refused symbolic link overwrite";
      return false;
    }
    if (onProgress) {
      const double frac = totalBytes > 0
                              ? 0.15 + 0.85 * (static_cast<double>(writtenBytes) / totalBytes)
                              : 1.0;
      onProgress(frac, relWide);
    }

    HANDLE outFile = CreateFileW(target.c_str(), GENERIC_WRITE, 0, nullptr,
                                 CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (outFile == INVALID_HANDLE_VALUE) {
      error = "Failed to write file: " + entry.relPathUtf8;
      return false;
    }
    HandleCloser outCloser{outFile};

    uint64_t rem = entry.size;
    while (rem > 0) {
      if (cancel && cancel->load()) {
        error = "Cancelled";
        return false;
      }
      const size_t want = static_cast<size_t>(std::min<uint64_t>(buf.size(), rem));
      if (!reader.Read(buf.data(), want)) {
        error = "Corrupt compressed data stream";
        return false;
      }
      if (!WriteExact(outFile, buf.data(), want)) {
        error = "Disk write failed: " + entry.relPathUtf8;
        return false;
      }
      rem -= want;
      writtenBytes += want;
    }
    if (onProgress && totalBytes > 0) {
      onProgress(0.15 + 0.85 * (static_cast<double>(writtenBytes) / totalBytes), relWide);
    }
  }
  return true;
}

PackResult PackDirectoryToSetupExe(const std::filesystem::path& stubPath,
                                   const std::filesystem::path& sourceDir,
                                   const std::filesystem::path& outputExe,
                                   const std::string& version,
                                   const std::string& arch) {
  PackResult res;
  if (arch != "x64" && arch != "arm64") {
    res.error = "Unsupported arch (expected x64 or arm64)";
    return res;
  }
  std::error_code ec;
  if (!std::filesystem::is_regular_file(stubPath, ec)) {
    res.error = "Stub executable not found";
    return res;
  }
  if (!std::filesystem::is_directory(sourceDir, ec)) {
    res.error = "Source directory not found";
    return res;
  }
  if (!std::filesystem::is_regular_file(sourceDir / L"Sonara.exe", ec) ||
      !std::filesystem::is_regular_file(sourceDir / L"data" / L"icudtl.dat", ec)) {
    res.error = "Source bundle is incomplete (missing Sonara.exe or data/icudtl.dat)";
    return res;
  }

  struct SrcEntry {
    std::filesystem::path fullPath;
    std::string relPathUtf8;
    uint64_t size = 0;
  };
  std::vector<SrcEntry> entries;
  uint64_t totalBytes = 0;
  for (const auto& item : std::filesystem::recursive_directory_iterator(sourceDir, ec)) {
    if (ec) {
      res.error = "Failed iterating source directory";
      return res;
    }
    if (!item.is_regular_file(ec)) continue;
    const auto rel = item.path().lexically_relative(sourceDir);
    std::string relUtf8 = WideToUtf8(rel.generic_wstring());
    if (IsExcludedBundleFile(relUtf8)) continue;
    if (!IsSafeRelativePath(relUtf8)) {
      res.error = "Unsafe source path: " + relUtf8;
      return res;
    }
    const uint64_t sz = item.file_size(ec);
    entries.push_back({item.path(), std::move(relUtf8), sz});
    totalBytes += sz;
  }
  if (entries.empty()) {
    res.error = "Source directory has no files to pack";
    return res;
  }
  std::sort(entries.begin(), entries.end(),
            [](const SrcEntry& a, const SrcEntry& b) {
              return a.relPathUtf8 < b.relPathUtf8;
            });

  std::filesystem::create_directories(outputExe.parent_path(), ec);
  HANDLE outFile = CreateFileW(outputExe.c_str(), GENERIC_WRITE, 0, nullptr,
                               CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (outFile == INVALID_HANDLE_VALUE) {
    res.error = "Cannot create output installer file";
    return res;
  }
  HandleCloser outCloser{outFile};

  // 1. Copy stub PE binary verbatim.
  uint64_t payloadOffset = 0;
  {
    HANDLE stubFile = CreateFileW(stubPath.c_str(), GENERIC_READ, FILE_SHARE_READ,
                                  nullptr, OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
    if (stubFile == INVALID_HANDLE_VALUE) {
      res.error = "Cannot open stub executable";
      return res;
    }
    HandleCloser stubCloser{stubFile};
    std::vector<uint8_t> buf(512 * 1024);
    for (;;) {
      DWORD got = 0;
      if (!ReadFile(stubFile, buf.data(), static_cast<DWORD>(buf.size()), &got, nullptr)) {
        res.error = "Failed reading stub executable";
        return res;
      }
      if (got == 0) break;
      if (!WriteExact(outFile, buf.data(), got)) {
        res.error = "Failed writing stub executable";
        return res;
      }
      payloadOffset += got;
    }
  }

  // 2. Compress logical stream into 4 MiB LZMS chunks and hash payload.
  COMPRESSOR_HANDLE compressor = nullptr;
  if (!CreateCompressor(COMPRESS_ALGORITHM_LZMS, nullptr, &compressor)) {
    res.error = "Failed to initialize LZMS compressor";
    return res;
  }
  struct CompGuard {
    COMPRESSOR_HANDLE h;
    ~CompGuard() { if (h) CloseCompressor(h); }
  } guard{compressor};

  Sha256Hasher hasher;
  if (!hasher.Init()) {
    res.error = "Failed to initialize SHA-256 hasher";
    return res;
  }

  ChunkWriter writer(outFile, compressor, hasher);
  const uint32_t fileCount = static_cast<uint32_t>(entries.size());
  if (!writer.Append(&fileCount, sizeof(fileCount))) {
    res.error = "Failed compressing file count";
    return res;
  }
  for (const auto& entry : entries) {
    const uint32_t nameLen = static_cast<uint32_t>(entry.relPathUtf8.size());
    if (!writer.Append(&nameLen, sizeof(nameLen)) ||
        !writer.Append(entry.relPathUtf8.data(), nameLen) ||
        !writer.Append(&entry.size, sizeof(entry.size))) {
      res.error = "Failed compressing file entry header";
      return res;
    }
  }
  std::vector<uint8_t> ioBuf(1024 * 1024);
  for (const auto& entry : entries) {
    HANDLE inFile = CreateFileW(entry.fullPath.c_str(), GENERIC_READ, FILE_SHARE_READ,
                                nullptr, OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
    if (inFile == INVALID_HANDLE_VALUE) {
      res.error = "Cannot open source file: " + entry.relPathUtf8;
      return res;
    }
    HandleCloser inCloser{inFile};
    uint64_t rem = entry.size;
    while (rem > 0) {
      const size_t want = static_cast<size_t>(std::min<uint64_t>(ioBuf.size(), rem));
      if (!ReadExact(inFile, ioBuf.data(), want) || !writer.Append(ioBuf.data(), want)) {
        res.error = "Failed compressing source file: " + entry.relPathUtf8;
        return res;
      }
      rem -= want;
    }
  }
  if (!writer.Flush()) {
    res.error = "Failed flushing final LZMS chunk";
    return res;
  }

  std::string payloadSha256;
  if (!hasher.Final(payloadSha256)) {
    res.error = "Failed finalizing payload SHA-256";
    return res;
  }

  // 3. Write UTF-8 metadata JSON.
  std::ostringstream meta;
  meta << "{"
       << "\"version\":" << JsonEscape(version) << ","
       << "\"arch\":" << JsonEscape(arch) << ","
       << "\"appName\":" << JsonEscapeWide(kAppName) << ","
       << "\"publisher\":" << JsonEscapeWide(kAppPublisher) << ","
       << "\"appId\":" << JsonEscapeWide(kAppId) << ","
       << "\"aumid\":" << JsonEscapeWide(kAppUserModelId) << ","
       << "\"fileCount\":" << fileCount << ","
       << "\"uncompressedBytes\":" << totalBytes << ","
       << "\"chunkCount\":" << writer.chunkCount() << ","
       << "\"payloadSha256\":" << JsonEscape(payloadSha256)
       << "}";
  const std::string metaStr = meta.str();
  const uint64_t metaOffset = payloadOffset + writer.payloadSize();
  if (!WriteExact(outFile, metaStr.data(), metaStr.size())) {
    res.error = "Failed writing metadata JSON";
    return res;
  }

  // 4. Write 48-byte footer.
  ArchiveFooter footer{};
  std::memcpy(footer.magic, kArchiveMagic, sizeof(kArchiveMagic));
  footer.formatVersion = kArchiveFormatVersion;
  footer.flags = 0;
  footer.payloadOffset = payloadOffset;
  footer.payloadSize = writer.payloadSize();
  footer.metaOffset = metaOffset;
  footer.metaSize = metaStr.size();
  if (!WriteExact(outFile, &footer, sizeof(footer))) {
    res.error = "Failed writing archive footer";
    return res;
  }

  res.ok = true;
  res.fileCount = fileCount;
  res.uncompressedBytes = totalBytes;
  res.payloadSize = writer.payloadSize();
  res.chunkCount = writer.chunkCount();
  res.outputBytes = metaOffset + metaStr.size() + sizeof(footer);
  res.payloadSha256 = payloadSha256;
  return res;
}

}  // namespace sonara_setup
