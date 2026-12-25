# macOS build and verification / macOS 构建与验证

## 简体中文

Sonara 的 macOS 版本保留 Flutter 界面与播放器，窗口按钮使用 AppKit 原生红绿灯，位于左上角。标题栏透明，应用背景（包括正在播放页）延伸到红绿灯后方；普通页面和迷你播放器根据 AppKit 报告的标题栏高度避让窗口按钮。开启主题设置中的液态玻璃后，macOS 26+ 使用系统 `NSGlassEffectView`；macOS 12–25 使用 `NSVisualEffectView` 毛玻璃回退。系统玻璃的外观由 macOS 控制，和 Windows 的自定义折射着色器不完全相同。详见 [液态玻璃实现](liquid-glass.md)。

### 环境与构建

- Flutter 3.50.1+（Dart 3.14+）和 CocoaPods。
- 完整 Xcode，内含 macOS SDK 26+；仅安装 Command Line Tools 不够。
- 最低运行系统为 macOS 12.0。Apple Silicon 和 Intel 分别打包。

在仓库根目录运行：

```sh
# 如果系统尚未选择完整 Xcode，可为当前终端指定它：
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
cd apps/desktop
flutter pub get
python3 -m venv .dart_tool/dmg-tools
.dart_tool/dmg-tools/bin/pip install -r scripts/dmg-requirements.txt
flutter analyze
flutter test
bash scripts/build-macos.sh arm64
# Intel 包：bash scripts/build-macos.sh x64
```

如果使用 Xcode Beta，把路径改为实际的 `Xcode-beta.app`。首次运行 Xcode 需要先完成其组件安装与许可步骤。

脚本检查构建 SDK、可执行文件架构、原生依赖的架构以及 macOS 12.0 部署目标，然后生成：

```text
build/macos/packages/arm64/Sonara.app
build/macos/packages/arm64/Sonara-<version>-macos-arm64.zip
build/macos/packages/arm64/Sonara-<version>-macos-arm64.dmg
build/macos/packages/arm64/Sonara-<version>-macos-arm64.zip.sha256
```

Intel 输出位于 `packages/x64/`。ZIP 使用 `ditto` 保留应用包中的符号链接和执行权限；分发或上传时使用 ZIP，不要把 `.app` 内的文件逐个上传。CI 的 `macos-release` artifact 包含当前 runner 架构的 ZIP、DMG 和校验文件。

本地构建和 CI 包默认没有 Developer ID 签名或 Apple 公证。需要对外发布经过签名、公证的版本时，请配置自己的签名身份并使用 [发布文档](releasing.md) 中的签名流程；编译成功不代表已经公证。

### 人工验证

1. 启动 `Sonara.app`，确认左上角只有一组红绿灯，顶部导航没有被覆盖。
2. 检查关闭/保持后台运行、最小化、全屏及退出全屏、标题区域拖动和窗口缩放。
3. 在主题设置中开启液态玻璃，检查侧栏、浮动播放器、搜索、菜单及设置卡片；滚动和缩放后材质应跟随控件。
4. 切换明暗主题和减少模糊设置，并检查系统“降低透明度”设置下的可读性。
5. 使用自己选择的本地音频检查播放器和系统媒体键。旧版 macOS 的兼容性需要在对应系统上另行运行验证。

## English

Sonara keeps its Flutter interface and player, with native AppKit traffic lights at the top left. The transparent title bar lets app backgrounds, including Now Playing, extend behind the traffic lights. Normal page controls and the mini-player reserve the title-bar inset reported by AppKit. With Liquid Glass enabled in theme settings, macOS 26+ uses `NSGlassEffectView`; macOS 12–25 falls back to `NSVisualEffectView` vibrancy. macOS controls the native material's appearance, so it differs from the custom Windows refraction shader. See [the rendering documentation](liquid-glass.md).

### Build

Install Flutter 3.50.1+ (Dart 3.14+), CocoaPods, and full Xcode with macOS SDK 26+. Command Line Tools alone are insufficient. Set `DEVELOPER_DIR` to your Xcode's `Contents/Developer` directory if needed; this can also select Xcode Beta without changing the global developer directory.

From `apps/desktop`, run:

```sh
flutter pub get
python3 -m venv .dart_tool/dmg-tools
.dart_tool/dmg-tools/bin/pip install -r scripts/dmg-requirements.txt
flutter analyze
flutter test
bash scripts/build-macos.sh arm64
# Intel: bash scripts/build-macos.sh x64
```

The script validates the linked SDK, macOS 12.0 deployment target, executable architecture, and bundled native libraries. It writes `Sonara.app`, a versioned ZIP, a styled DMG, and SHA-256 checksums under `build/macos/packages/arm64/` (or `x64/`). ZIP packaging uses `ditto` to preserve bundle symlinks and executable modes. The `macos-release` CI artifact contains the ZIP, DMG and checksums for the runner's architecture.

These local/CI packages are not Developer ID signed or Apple notarized by default. For signed distribution, configure your own signing identity and follow [the release signing instructions](releasing.md).

### Manual checks

Check traffic-light placement, close/background behavior, minimize, full-screen transitions, dragging, and resizing. Enable Liquid Glass and inspect the sidebar, floating player, search, menus, and settings while scrolling and resizing. Check light/dark themes, reduced blur, and macOS Reduce Transparency. Test playback and media keys using audio you provide. Compatibility with older macOS releases requires testing on those releases.

DMG 安装：打开磁盘映像，将 Sonara 拖到 Applications，然后推出磁盘。

DMG installation: open the disk image, drag Sonara to Applications, then eject it.

The DMG uses `assets/installer/dmg-background.png` at 720 × 460 with Sonara and Applications aligned around the arrow. `DMGBUILD_PYTHON` can select an existing Python environment containing the pinned requirements.

DMG 使用 `assets/installer/dmg-background.png` 的 720 × 460 背景，应用与 Applications 位于箭头两侧。可通过 `DMGBUILD_PYTHON` 指定已安装固定版本依赖的 Python 环境。
