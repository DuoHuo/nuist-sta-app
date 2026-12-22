#include "client_metadata_channel.h"

#include <windows.h>
#include <bcrypt.h>
#include <flutter/standard_method_codec.h>

#include <array>
#include <cctype>
#include <cstdint>
#include <string>
#include <vector>

#include "utils.h"

namespace {

constexpr char kChannelName[] = "nuist/client_metadata";
constexpr char kMachineGuidHashPrefix[] = "nuist-sta:win-machine-guid:v1:";
constexpr char kZeroGuid[] = "00000000-0000-0000-0000-000000000000";
constexpr int32_t kMaxOsBuild = 10000000;

struct ScopedRegKey {
  HKEY handle = nullptr;
  ~ScopedRegKey() {
    if (handle != nullptr) {
      ::RegCloseKey(handle);
    }
  }
};

struct ScopedBCryptAlg {
  BCRYPT_ALG_HANDLE handle = nullptr;
  ~ScopedBCryptAlg() {
    if (handle != nullptr) {
      ::BCryptCloseAlgorithmProvider(handle, 0);
    }
  }
};

struct ScopedBCryptHash {
  BCRYPT_HASH_HANDLE handle = nullptr;
  ~ScopedBCryptHash() {
    if (handle != nullptr) {
      ::BCryptDestroyHash(handle);
    }
  }
};

std::optional<std::string> ReadRegistryString(HKEY root,
                                              const wchar_t* subkey,
                                              const wchar_t* value_name) {
  constexpr DWORD kFlags =
      RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ | RRF_NOEXPAND |
      RRF_SUBKEY_WOW6464KEY;
  DWORD byte_size = 0;
  LONG query_status = ::RegGetValueW(
      root, subkey, value_name, kFlags, nullptr, nullptr, &byte_size);
  if (query_status != ERROR_SUCCESS || byte_size == 0 || byte_size > 1024) {
    return std::nullopt;
  }

  std::vector<wchar_t> buffer((byte_size / sizeof(wchar_t)) + 1, L'\0');
  DWORD actual_size = static_cast<DWORD>(buffer.size() * sizeof(wchar_t));
  query_status = ::RegGetValueW(
      root, subkey, value_name, kFlags, nullptr, buffer.data(), &actual_size);
  if (query_status != ERROR_SUCCESS) {
    return std::nullopt;
  }
  buffer.back() = L'\0';
  std::string utf8 = Utf8FromUtf16(buffer.data());
  if (utf8.empty()) {
    return std::nullopt;
  }
  return utf8;
}

std::optional<DWORD> ReadRegistryDword(HKEY root,
                                       const wchar_t* subkey,
                                       const wchar_t* value_name) {
  ScopedRegKey key;
  LONG open_status = ::RegOpenKeyExW(
      root, subkey, 0, KEY_READ | KEY_WOW64_64KEY, &key.handle);
  if (open_status != ERROR_SUCCESS || key.handle == nullptr) {
    return std::nullopt;
  }

  DWORD type = 0;
  DWORD value = 0;
  DWORD size = sizeof(value);
  LONG query_status = ::RegQueryValueExW(
      key.handle, value_name, nullptr, &type,
      reinterpret_cast<LPBYTE>(&value), &size);
  if (query_status != ERROR_SUCCESS || type != REG_DWORD ||
      size != sizeof(value)) {
    return std::nullopt;
  }
  return value;
}

bool IsAsciiHex(char ch) {
  return (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f') ||
         (ch >= 'A' && ch <= 'F');
}

// 规范化 MachineGuid 为小写 36 位连字符格式，拒绝格式异常和全零值。
std::optional<std::string> NormalizeMachineGuid(const std::string& raw) {
  size_t begin = 0;
  size_t end = raw.size();
  while (begin < end &&
         std::isspace(static_cast<unsigned char>(raw[begin])) != 0) {
    ++begin;
  }
  while (end > begin &&
         std::isspace(static_cast<unsigned char>(raw[end - 1])) != 0) {
    --end;
  }
  if (end - begin >= 2 && raw[begin] == '{' && raw[end - 1] == '}') {
    ++begin;
    --end;
  }

  const std::string trimmed = raw.substr(begin, end - begin);
  std::string hex;
  hex.reserve(32);
  if (trimmed.size() == 36) {
    for (size_t i = 0; i < trimmed.size(); ++i) {
      const char ch = trimmed[i];
      if (i == 8 || i == 13 || i == 18 || i == 23) {
        if (ch != '-') return std::nullopt;
      } else {
        if (!IsAsciiHex(ch)) return std::nullopt;
        hex.push_back(
            static_cast<char>(std::tolower(static_cast<unsigned char>(ch))));
      }
    }
  } else if (trimmed.size() == 32) {
    for (char ch : trimmed) {
      if (!IsAsciiHex(ch)) return std::nullopt;
      hex.push_back(
          static_cast<char>(std::tolower(static_cast<unsigned char>(ch))));
    }
  } else {
    return std::nullopt;
  }

  std::string canonical;
  canonical.reserve(36);
  canonical.append(hex, 0, 8);
  canonical.push_back('-');
  canonical.append(hex, 8, 4);
  canonical.push_back('-');
  canonical.append(hex, 12, 4);
  canonical.push_back('-');
  canonical.append(hex, 16, 4);
  canonical.push_back('-');
  canonical.append(hex, 20, 12);
  if (canonical == kZeroGuid) {
    return std::nullopt;
  }
  return canonical;
}

std::optional<std::string> Sha256Hex(const std::string& input) {
  ScopedBCryptAlg alg;
  NTSTATUS status = ::BCryptOpenAlgorithmProvider(
      &alg.handle, BCRYPT_SHA256_ALGORITHM, nullptr, 0);
  if (status < 0 || alg.handle == nullptr) {
    return std::nullopt;
  }

  DWORD hash_object_size = 0;
  DWORD copied = 0;
  status = ::BCryptGetProperty(
      alg.handle, BCRYPT_OBJECT_LENGTH,
      reinterpret_cast<PUCHAR>(&hash_object_size), sizeof(hash_object_size),
      &copied, 0);
  if (status < 0 || hash_object_size == 0) {
    return std::nullopt;
  }

  DWORD hash_length = 0;
  status = ::BCryptGetProperty(
      alg.handle, BCRYPT_HASH_LENGTH, reinterpret_cast<PUCHAR>(&hash_length),
      sizeof(hash_length), &copied, 0);
  if (status < 0 || hash_length != 32) {
    return std::nullopt;
  }

  std::vector<UCHAR> hash_object(hash_object_size);
  ScopedBCryptHash hash;
  status = ::BCryptCreateHash(alg.handle, &hash.handle, hash_object.data(),
                              hash_object_size, nullptr, 0, 0);
  if (status < 0 || hash.handle == nullptr) {
    return std::nullopt;
  }

  status = ::BCryptHashData(
      hash.handle,
      reinterpret_cast<PUCHAR>(const_cast<char*>(input.data())),
      static_cast<ULONG>(input.size()), 0);
  if (status < 0) {
    return std::nullopt;
  }

  std::array<UCHAR, 32> digest{};
  status = ::BCryptFinishHash(hash.handle, digest.data(),
                              static_cast<ULONG>(digest.size()), 0);
  if (status < 0) {
    return std::nullopt;
  }

  static constexpr char kHexDigits[] = "0123456789abcdef";
  std::string output;
  output.reserve(64);
  for (UCHAR byte : digest) {
    output.push_back(kHexDigits[(byte >> 4) & 0x0f]);
    output.push_back(kHexDigits[byte & 0x0f]);
  }
  return output;
}

std::optional<std::string> DeriveClientId() {
  const auto raw = ReadRegistryString(
      HKEY_LOCAL_MACHINE, L"SOFTWARE\\Microsoft\\Cryptography",
      L"MachineGuid");
  if (!raw.has_value()) {
    return std::nullopt;
  }
  const auto canonical = NormalizeMachineGuid(*raw);
  if (!canonical.has_value()) {
    return std::nullopt;
  }
  return Sha256Hex(std::string(kMachineGuidHashPrefix) + *canonical);
}

std::string FormatWindowsVersion(DWORD major, DWORD minor, DWORD build) {
  if (major == 10 && build >= 22000) {
    return "11";
  }
  if (major == 10) {
    return "10";
  }
  if (minor > 0) {
    return std::to_string(major) + "." + std::to_string(minor);
  }
  return std::to_string(major);
}

struct OsVersionInfo {
  std::optional<std::string> version;
  std::optional<int32_t> build;
};

OsVersionInfo ReadOsVersion() {
  OsVersionInfo info;
  HMODULE ntdll = ::GetModuleHandleW(L"ntdll.dll");
  if (ntdll != nullptr) {
    using RtlGetVersionFn = LONG(WINAPI*)(PRTL_OSVERSIONINFOW);
    const auto rtl_get_version = reinterpret_cast<RtlGetVersionFn>(
        ::GetProcAddress(ntdll, "RtlGetVersion"));
    if (rtl_get_version != nullptr) {
      RTL_OSVERSIONINFOW raw{};
      raw.dwOSVersionInfoSize = sizeof(raw);
      if (rtl_get_version(&raw) == 0 && raw.dwMajorVersion > 0) {
        info.version = FormatWindowsVersion(
            raw.dwMajorVersion, raw.dwMinorVersion, raw.dwBuildNumber);
        if (raw.dwBuildNumber > 0 &&
            raw.dwBuildNumber <= static_cast<DWORD>(kMaxOsBuild)) {
          info.build = static_cast<int32_t>(raw.dwBuildNumber);
        }
        return info;
      }
    }
  }

  // RtlGetVersion 不可用时回退读取注册表 CurrentVersion。
  const wchar_t* kCurrentVersionKey =
      L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion";
  DWORD build = 0;
  if (const auto build_text = ReadRegistryString(
          HKEY_LOCAL_MACHINE, kCurrentVersionKey, L"CurrentBuildNumber");
      build_text.has_value()) {
    bool all_digits = !build_text->empty();
    for (char ch : *build_text) {
      if (ch < '0' || ch > '9') {
        all_digits = false;
        break;
      }
    }
    if (all_digits && build_text->size() <= 8) {
      const unsigned long parsed = std::stoul(*build_text);
      if (parsed > 0 && parsed <= static_cast<unsigned long>(kMaxOsBuild)) {
        build = static_cast<DWORD>(parsed);
        info.build = static_cast<int32_t>(build);
      }
    }
  }
  const auto major = ReadRegistryDword(
      HKEY_LOCAL_MACHINE, kCurrentVersionKey, L"CurrentMajorVersionNumber");
  const auto minor = ReadRegistryDword(
      HKEY_LOCAL_MACHINE, kCurrentVersionKey, L"CurrentMinorVersionNumber");
  // 主版本为 10 时必须依靠 Build 号区分 Windows 10 与 Windows 11，缺 Build 时省略系统版本。
  if (major.has_value() && *major > 0 && (*major != 10 || build > 0)) {
    info.version = FormatWindowsVersion(*major, minor.value_or(0), build);
  }
  return info;
}

flutter::EncodableMap ReadMetadata() {
  flutter::EncodableMap result;
  if (const auto client_id = DeriveClientId(); client_id.has_value()) {
    result[flutter::EncodableValue("clientId")] =
        flutter::EncodableValue(*client_id);
  }
  const OsVersionInfo os = ReadOsVersion();
  if (os.version.has_value()) {
    result[flutter::EncodableValue("osVersion")] =
        flutter::EncodableValue(*os.version);
  }
  if (os.build.has_value()) {
    result[flutter::EncodableValue("osBuild")] =
        flutter::EncodableValue(*os.build);
  }
  return result;
}

}  // namespace

ClientMetadataChannel::ClientMetadataChannel(
    flutter::BinaryMessenger* messenger) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, kChannelName, &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) { HandleMethodCall(call, std::move(result)); });
}

ClientMetadataChannel::~ClientMetadataChannel() {
  if (channel_) {
    channel_->SetMethodCallHandler(nullptr);
  }
}

void ClientMetadataChannel::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (call.method_name() != "getMetadata") {
    result->NotImplemented();
    return;
  }
  if (!cached_.has_value()) {
    cached_ = ReadMetadata();
  }
  result->Success(flutter::EncodableValue(*cached_));
}
