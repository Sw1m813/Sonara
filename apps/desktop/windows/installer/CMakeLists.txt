cmake_minimum_required(VERSION 3.20)
cmake_policy(SET CMP0091 NEW)
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")

project(sonara_installer LANGUAGES CXX)

if(NOT WIN32)
  message(FATAL_ERROR "sonara_installer only supports Windows.")
endif()

add_definitions(-DUNICODE -D_UNICODE -DNOMINMAX)

# Pinned Microsoft.Web.WebView2 SDK (matches windows/runner/CMakeLists.txt).
set(YPM_WEBVIEW2_VERSION "1.0.2903.40")
set(YPM_WEBVIEW2_SHA256 "ef128016dd1e51c59178c827ed5b8aa3322c57afa8675d930f8109505542ad74")
set(YPM_WEBVIEW2_ROOT "${CMAKE_BINARY_DIR}/webview2" CACHE PATH "Cache directory for Microsoft.Web.WebView2 SDK")
set(YPM_WEBVIEW2_ARCHIVE "${YPM_WEBVIEW2_ROOT}/Microsoft.Web.WebView2.${YPM_WEBVIEW2_VERSION}.nupkg")
set(YPM_WEBVIEW2_PACKAGE "${YPM_WEBVIEW2_ROOT}/package-${YPM_WEBVIEW2_VERSION}")

set(YPM_WEBVIEW2_ARCH "")
foreach(YPM_ARCH_CANDIDATE IN LISTS CMAKE_CXX_COMPILER_ARCHITECTURE_ID)
  string(TOLOWER "${YPM_ARCH_CANDIDATE}" YPM_ARCH_LOWER)
  if(NOT YPM_WEBVIEW2_ARCH)
    if(YPM_ARCH_LOWER MATCHES "^(arm64|aarch64)$")
      set(YPM_WEBVIEW2_ARCH "arm64")
    elseif(YPM_ARCH_LOWER MATCHES "^(x64|amd64|x86_64)$")
      set(YPM_WEBVIEW2_ARCH "x64")
    elseif(YPM_ARCH_LOWER MATCHES "^(x86|win32|i386|i486|i586|i686)$")
      set(YPM_WEBVIEW2_ARCH "x86")
    endif()
  endif()
endforeach()
if(NOT YPM_WEBVIEW2_ARCH)
  foreach(YPM_ARCH_CANDIDATE IN ITEMS
      "${CMAKE_VS_PLATFORM_NAME}"
      "${CMAKE_GENERATOR_PLATFORM}")
    string(TOLOWER "${YPM_ARCH_CANDIDATE}" YPM_ARCH_LOWER)
    if(NOT YPM_WEBVIEW2_ARCH)
      if(YPM_ARCH_LOWER MATCHES "^(arm64|aarch64)(,|$)")
        set(YPM_WEBVIEW2_ARCH "arm64")
      elseif(YPM_ARCH_LOWER MATCHES "^(x64|amd64|x86_64|win64)(,|$)")
        set(YPM_WEBVIEW2_ARCH "x64")
      elseif(YPM_ARCH_LOWER MATCHES "^(x86|win32|i386|i486|i586|i686)(,|$)")
        set(YPM_WEBVIEW2_ARCH "x86")
      endif()
    endif()
  endforeach()
endif()
if(NOT YPM_WEBVIEW2_ARCH)
  string(TOLOWER "${CMAKE_SYSTEM_PROCESSOR}" YPM_ARCH_LOWER)
  if(YPM_ARCH_LOWER MATCHES "^(arm64|aarch64)(,|$)")
    set(YPM_WEBVIEW2_ARCH "arm64")
  elseif(YPM_ARCH_LOWER MATCHES "^(x64|amd64|x86_64|win64)(,|$)")
    set(YPM_WEBVIEW2_ARCH "x64")
  elseif(YPM_ARCH_LOWER MATCHES "^(x86|win32|i386|i486|i586|i686)(,|$)")
    set(YPM_WEBVIEW2_ARCH "x86")
  endif()
endif()
if(NOT YPM_WEBVIEW2_ARCH)
  message(FATAL_ERROR "Could not determine the Windows target architecture for WebView2")
endif()

set(YPM_WEBVIEW2_STATIC_LIB
  "${YPM_WEBVIEW2_PACKAGE}/build/native/${YPM_WEBVIEW2_ARCH}/WebView2LoaderStatic.lib")

if(NOT EXISTS "${YPM_WEBVIEW2_STATIC_LIB}")
  file(MAKE_DIRECTORY "${YPM_WEBVIEW2_ROOT}")
  if(EXISTS "${YPM_WEBVIEW2_ARCHIVE}")
    file(SHA256 "${YPM_WEBVIEW2_ARCHIVE}" YPM_WEBVIEW2_EXISTING_SHA256)
  else()
    set(YPM_WEBVIEW2_EXISTING_SHA256 "")
  endif()
  if(NOT YPM_WEBVIEW2_EXISTING_SHA256 STREQUAL YPM_WEBVIEW2_SHA256)
    message(STATUS "Downloading Microsoft.Web.WebView2 ${YPM_WEBVIEW2_VERSION}")
    file(DOWNLOAD
      "https://www.nuget.org/api/v2/package/Microsoft.Web.WebView2/${YPM_WEBVIEW2_VERSION}"
      "${YPM_WEBVIEW2_ARCHIVE}"
      EXPECTED_HASH "SHA256=${YPM_WEBVIEW2_SHA256}"
      TLS_VERIFY ON
      SHOW_PROGRESS)
  endif()
  file(REMOVE_RECURSE "${YPM_WEBVIEW2_PACKAGE}")
  file(MAKE_DIRECTORY "${YPM_WEBVIEW2_PACKAGE}")
  execute_process(
    COMMAND "${CMAKE_COMMAND}" -E tar xf "${YPM_WEBVIEW2_ARCHIVE}"
    WORKING_DIRECTORY "${YPM_WEBVIEW2_PACKAGE}"
    RESULT_VARIABLE YPM_WEBVIEW2_EXTRACT_RESULT)
  if(NOT YPM_WEBVIEW2_EXTRACT_RESULT EQUAL 0)
    message(FATAL_ERROR "Could not extract the pinned Microsoft.Web.WebView2 SDK")
  endif()
  if(NOT EXISTS "${YPM_WEBVIEW2_STATIC_LIB}")
    message(FATAL_ERROR "The pinned Microsoft.Web.WebView2 SDK is incomplete")
  endif()
endif()

# GUI Stub / Uninstaller executable.
add_executable(SonaraSetupStub WIN32
  "src/main.cpp"
  "src/archive.cpp"
  "src/system_ops.cpp"
  "src/install_engine.cpp"
  "resources/installer.rc"
)
set_source_files_properties("resources/installer.rc" PROPERTIES
  OBJECT_DEPENDS "${CMAKE_SOURCE_DIR}/ui/index.html;${CMAKE_SOURCE_DIR}/../../assets/app_icon.png;${CMAKE_SOURCE_DIR}/../../../LICENSE"
)
target_compile_features(SonaraSetupStub PRIVATE cxx_std_17)
target_compile_options(SonaraSetupStub PRIVATE /utf-8 /W4 /EHsc)
target_include_directories(SonaraSetupStub PRIVATE
  "${CMAKE_SOURCE_DIR}/src"
  "${CMAKE_SOURCE_DIR}/resources"
  "${YPM_WEBVIEW2_PACKAGE}/build/native/include"
)
target_link_libraries(SonaraSetupStub PRIVATE
  "${YPM_WEBVIEW2_STATIC_LIB}"
  cabinet.lib
  bcrypt.lib
  dwmapi.lib
  comctl32.lib
  ole32.lib
  oleaut32.lib
  uuid.lib
  shell32.lib
  shlwapi.lib
  rstrtmgr.lib
  advapi32.lib
  user32.lib
  gdi32.lib
  propsys.lib
  version.lib
)
# Embed our own manifest (Disable VS auto-manifest so no duplicate manifest).
set_target_properties(SonaraSetupStub PROPERTIES
  LINK_FLAGS "/MANIFEST:NO"
)

# Host CLI packer tool that appends LZMS payload + metadata + footer to stub.
add_executable(sonara_installer_packer
  "src/packer_main.cpp"
  "src/archive.cpp"
)
target_compile_features(sonara_installer_packer PRIVATE cxx_std_17)
target_compile_options(sonara_installer_packer PRIVATE /utf-8 /W4 /EHsc)
target_include_directories(sonara_installer_packer PRIVATE
  "${CMAKE_SOURCE_DIR}/src"
)
target_link_libraries(sonara_installer_packer PRIVATE
  cabinet.lib
  bcrypt.lib
  shell32.lib
)
