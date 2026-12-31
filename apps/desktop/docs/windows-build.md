# Windows native x64 and ARM64 builds

Sonara builds separate native Windows packages for Intel/AMD x64 and Windows on ARM64. The active workflow is **the repository-root** `.github/workflows/ci.yml`; the workflows archived under `apps/desktop/.github/` are not executed by GitHub for this monorepo.

## Prerequisites

- Windows host matching the target architecture, PowerShell 7, Git, Python 3 and 7-Zip on `PATH`.
- Visual Studio with the Desktop development with C++ workload and the Windows SDK. ARM64 needs the ARM64 C++ tools.
- Flutter 3.50.1 or newer (Dart 3.14 or newer). Run `flutter doctor -v` to check the toolchain.

Flutter chooses the Windows target from its Dart SDK host architecture. Use a native ARM64 Dart SDK for ARM64 builds, not the x64 SDK running under emulation. The packaging script checks `dart --version` before building and rejects the wrong architecture.

For ARM64, bootstrap the pinned Flutter source tag on the ARM64 Windows computer:

```powershell
git clone --depth 1 --branch 3.50.1 https://github.com/flutter/flutter.git C:\dev\flutter-arm64
$env:FLUTTER_HOST_ARCH = 'arm64'
$env:PATH = "C:\dev\flutter-arm64\bin;$env:PATH"
flutter --version
dart --version # Must report windows_arm64.
```

## Build and package

From `apps/desktop`, run one of these commands on the corresponding native host:

```powershell
./scripts/build-windows.ps1 -Arch arm64
./scripts/build-windows.ps1 -Arch x64
```

The script resolves dependencies, verifies and extracts the pinned libmpv runtime, builds the release app, checks all bundled `.exe`/`.dll` PE machine types and creates:

- `build/windows/packages/<arch>/Sonara-<version>-windows-<arch>-portable.zip`
- A SHA-256 checksum file.
- An architecture report listing each executable and DLL.

Extract the whole ZIP before opening `Sonara.exe`. The DLLs and `data` directory must stay beside the executable. CI uploads the ZIP and reports as `windows-arm64-release` and `windows-x64-release` artifacts.

The native QuickJS runtime is compiled for the selected Dart code-assets target. CMake selects the matching WebView2 loader and substitutes ARM64 WinSparkle when building ARM64. The pinned `media_kit_libs_windows_audio` dependency supplies ARM64 libmpv; `verify-media-kit-libmpv.py` validates its hashes and uses 7-Zip to avoid the ARM runner's CMake extraction issue. The final PE check covers these runtime dependencies, so an x64 DLL cannot silently ship in the ARM64 package.

The native Windows installer under `windows/installer/` replaces Inno Setup. Run `scripts/build-windows.ps1 -Arch arm64 -WithSetup` or `scripts/build-windows.ps1 -Arch x64 -WithSetup` (or call `scripts/build-installer.ps1` directly) to produce the single-file setup executable with the same AppId and seamless overwrite support for legacy Inno Setup installations. Portable CI packages are not signed or published as GitHub Releases automatically.

## 中文说明

Windows x64 和 ARM64 分别在对应架构的原生 runner 上编译。ARM64 使用 Flutter Git 标签引导原生 Dart SDK，构建前检查 `windows_arm64`，构建后逐个检查主程序、Flutter 引擎、QuickJS、libmpv、WinSparkle 及插件 DLL 的 PE 架构；不会把 x64 模拟运行包标成 ARM64。

在 `apps/desktop` 中执行 `./scripts/build-windows.ps1 -Arch arm64`。完成后从 `build/windows/packages/arm64/` 取得便携 ZIP、SHA-256 和架构报告。GitHub Actions 对应产物名称是 `windows-arm64-release`。将 ZIP 完整解压后运行 `Sonara.exe`，不要单独移动 EXE。
