// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

#pragma once

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>

#include <cctype>
#include <cstdint>
#include <cstdio>
#include <map>
#include <string>
#include <string_view>

namespace sonara_setup {

inline constexpr wchar_t kAppName[] = L"Sonara";
inline constexpr wchar_t kAppPublisher[] = L"Sw1m813, Rhinemor & 9mb-Project";
inline constexpr wchar_t kAppId[] = L"{B7A8E4D2-3C91-4F6E-9A25-8D41F2C6E901}";
inline constexpr wchar_t kUninstallKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\{B7A8E4D2-3C91-4F6E-9A25-8D41F2C6E901}";
inline constexpr wchar_t kOldInnoUninstallKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\{B7A8E4D2-3C91-4F6E-9A25-8D41F2C6E901}_is1";
inline constexpr wchar_t kAppUserModelId[] = L"Sw1m813.Sonara";
inline constexpr wchar_t kSingleInstanceProp[] = L"Sw1m813.Sonara.MainWindow";
inline constexpr wchar_t kPublisherUrl[] = L"https://github.com/Sw1m813/Sonara";
inline constexpr wchar_t kSupportUrl[] = L"https://github.com/Sw1m813/Sonara/issues";
inline constexpr wchar_t kUpdatesUrl[] = L"https://github.com/Sw1m813/Sonara/releases";
inline constexpr wchar_t kUninstallExeName[] = L"SonaraUninstall.exe";
inline constexpr wchar_t kMainExeName[] = L"Sonara.exe";
inline constexpr wchar_t kAutoStartKey[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
inline constexpr wchar_t kAutoStartValueName[] = L"Sonara";
inline constexpr wchar_t kLegacyAutoStartValueName[] = L"MusicPlayerNext";
inline constexpr wchar_t kAumidClassesKey[] =
    L"Software\\Classes\\AppUserModelId\\Sw1m813.Sonara";

inline std::wstring Utf8ToWide(std::string_view utf8) {
  if (utf8.empty()) return {};
  const int len = MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
  if (len <= 0) return {};
  std::wstring out(static_cast<size_t>(len), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                      out.data(), len);
  return out;
}

inline std::string WideToUtf8(std::wstring_view wide) {
  if (wide.empty()) return {};
  const int len = WideCharToMultiByte(
      CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()), nullptr, 0,
      nullptr, nullptr);
  if (len <= 0) return {};
  std::string out(static_cast<size_t>(len), '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()),
                      out.data(), len, nullptr, nullptr);
  return out;
}

inline std::string JsonEscape(std::string_view s) {
  std::string out;
  out.reserve(s.size() + 8);
  out.push_back('"');
  for (unsigned char c : s) {
    switch (c) {
      case '"': out += "\\\""; break;
      case '\\': out += "\\\\"; break;
      case '\b': out += "\\b"; break;
      case '\f': out += "\\f"; break;
      case '\n': out += "\\n"; break;
      case '\r': out += "\\r"; break;
      case '\t': out += "\\t"; break;
      default:
        if (c < 0x20) {
          char buf[8];
          std::snprintf(buf, sizeof(buf), "\\u%04x", c);
          out += buf;
        } else {
          out.push_back(static_cast<char>(c));
        }
        break;
    }
  }
  out.push_back('"');
  return out;
}

inline std::string JsonEscapeWide(std::wstring_view ws) {
  return JsonEscape(WideToUtf8(ws));
}

// Minimal flat JSON object parser (supports string, bool, integer, null).
class FlatJson {
 public:
  bool Parse(std::string_view text) {
    values_.clear();
    size_t i = 0;
    SkipWs(text, i);
    if (i >= text.size() || text[i] != '{') return false;
    ++i;
    SkipWs(text, i);
    if (i < text.size() && text[i] == '}') return true;
    while (i < text.size()) {
      SkipWs(text, i);
      std::string key;
      if (!ParseString(text, i, key)) return false;
      SkipWs(text, i);
      if (i >= text.size() || text[i] != ':') return false;
      ++i;
      SkipWs(text, i);
      if (i >= text.size()) return false;
      if (text[i] == '"') {
        std::string val;
        if (!ParseString(text, i, val)) return false;
        values_[key] = std::move(val);
      } else if (text.compare(i, 4, "true") == 0) {
        values_[key] = "true";
        i += 4;
      } else if (text.compare(i, 5, "false") == 0) {
        values_[key] = "false";
        i += 5;
      } else if (text.compare(i, 4, "null") == 0) {
        values_[key] = "";
        i += 4;
      } else {
        size_t start = i;
        if (text[i] == '-') ++i;
        while (i < text.size() && (std::isdigit(static_cast<unsigned char>(text[i])) ||
                                   text[i] == '.' || text[i] == 'e' ||
                                   text[i] == 'E' || text[i] == '+' || text[i] == '-')) {
          ++i;
        }
        if (i == start) return false;
        values_[key] = std::string(text.substr(start, i - start));
      }
      SkipWs(text, i);
      if (i < text.size() && text[i] == ',') {
        ++i;
        continue;
      }
      if (i < text.size() && text[i] == '}') return true;
      return false;
    }
    return false;
  }

  std::string GetString(const std::string& key, std::string def = {}) const {
    auto it = values_.find(key);
    return it == values_.end() ? def : it->second;
  }

  std::wstring GetWide(const std::string& key, std::wstring def = {}) const {
    auto it = values_.find(key);
    return it == values_.end() ? def : Utf8ToWide(it->second);
  }

  bool GetBool(const std::string& key, bool def = false) const {
    auto it = values_.find(key);
    if (it == values_.end()) return def;
    if (it->second == "true" || it->second == "1") return true;
    if (it->second == "false" || it->second == "0") return false;
    return def;
  }

  uint64_t GetUint64(const std::string& key, uint64_t def = 0) const {
    auto it = values_.find(key);
    if (it == values_.end() || it->second.empty()) return def;
    try {
      return std::stoull(it->second);
    } catch (...) {
      return def;
    }
  }

  bool Has(const std::string& key) const {
    return values_.find(key) != values_.end();
  }

 private:
  static void SkipWs(std::string_view s, size_t& i) {
    while (i < s.size() && (s[i] == ' ' || s[i] == '\t' || s[i] == '\r' || s[i] == '\n')) {
      ++i;
    }
  }

  static void AppendUtf8(std::string& out, uint32_t cp) {
    if (cp <= 0x7F) {
      out.push_back(static_cast<char>(cp));
    } else if (cp <= 0x7FF) {
      out.push_back(static_cast<char>(0xC0 | (cp >> 6)));
      out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else if (cp <= 0xFFFF) {
      out.push_back(static_cast<char>(0xE0 | (cp >> 12)));
      out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
      out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else if (cp <= 0x10FFFF) {
      out.push_back(static_cast<char>(0xF0 | (cp >> 18)));
      out.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
      out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
      out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    }
  }

  static bool ParseHex4(std::string_view s, size_t& i, uint32_t& out) {
    if (i + 4 > s.size()) return false;
    uint32_t val = 0;
    for (int k = 0; k < 4; ++k) {
      char c = s[i++];
      val <<= 4;
      if (c >= '0' && c <= '9') val |= static_cast<uint32_t>(c - '0');
      else if (c >= 'a' && c <= 'f') val |= static_cast<uint32_t>(c - 'a' + 10);
      else if (c >= 'A' && c <= 'F') val |= static_cast<uint32_t>(c - 'A' + 10);
      else return false;
    }
    out = val;
    return true;
  }

  static bool ParseString(std::string_view s, size_t& i, std::string& out) {
    if (i >= s.size() || s[i] != '"') return false;
    ++i;
    out.clear();
    while (i < s.size()) {
      char c = s[i++];
      if (c == '"') return true;
      if (c == '\\') {
        if (i >= s.size()) return false;
        char e = s[i++];
        switch (e) {
          case '"': out.push_back('"'); break;
          case '\\': out.push_back('\\'); break;
          case '/': out.push_back('/'); break;
          case 'b': out.push_back('\b'); break;
          case 'f': out.push_back('\f'); break;
          case 'n': out.push_back('\n'); break;
          case 'r': out.push_back('\r'); break;
          case 't': out.push_back('\t'); break;
          case 'u': {
            uint32_t cp = 0;
            if (!ParseHex4(s, i, cp)) return false;
            if (cp >= 0xD800 && cp <= 0xDBFF && i + 2 <= s.size() &&
                s[i] == '\\' && s[i + 1] == 'u') {
              size_t saved = i;
              i += 2;
              uint32_t low = 0;
              if (ParseHex4(s, i, low) && low >= 0xDC00 && low <= 0xDFFF) {
                cp = 0x10000 + (((cp - 0xD800) << 10) | (low - 0xDC00));
              } else {
                i = saved;
              }
            }
            AppendUtf8(out, cp);
            break;
          }
          default: return false;
        }
      } else {
        out.push_back(c);
      }
    }
    return false;
  }

  std::map<std::string, std::string> values_;
};

}  // namespace sonara_setup
