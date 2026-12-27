# Sonara for iOS 和 iPadOS

iPhone 和 iPad 使用同一个 `Runner` 目标，最低系统版本为 26.0。界面位于 [Runner/Native](Runner/Native)，使用 SwiftUI、系统导航和 Liquid Glass 控件。[Dart 宿主](../lib/ios) 通过 Flutter 通道连接移动端共享的音乐库、播放状态和插件运行时。版本和构建号取自 [移动端 pubspec.yaml](../pubspec.yaml)，当前为 `1.7.4+20`。

## 从源码构建

在 macOS 安装完整的 Xcode（含 iOS 26 或更高版本 SDK）、Flutter 3.50.1 或更新版本（Dart 3.14）、CocoaPods、Python 3、Meson、Ninja 和 pkg-config。使用支持 Swift 6.4.1 和 iOS 27.1 SDK 的工具链可编译折叠布局的专用代码。保留仓库目录结构，移动端依赖 `packages/ypm_extensions_core` 和 `packages/prism_ui`。

以下命令从仓库根目录执行。首次准备依赖和构建音频库需要联网。

```bash
flutter precache --ios
bash apps/android/ios/Tools/build.sh device
```

脚本按锁文件安装 Dart 和 CocoaPods 依赖，使用 Xcode 编译 arm64 Release，并检查应用标识、架构、Flutter AOT 和音频组件。默认输出到 `outputs/Sonara-<版本>-<构建号>-iOS-unsigned.ipa`。这是供本地检查的未签名包，不能直接安装。需要在 iPhone 或 iPad 运行时，请按[本地签名指南](SIGNING.md)打开工作区并签名。

可用 `SONARA_OUTPUT` 指定输出目录，`SONARA_BUILD` 指定构建缓存目录，`SONARA_JOBS` 控制 Xcode 并发数。音频库由 [audio_unit.py](Tools/audio_unit.py) 构建，相关许可见 [Notices.txt](Runner/Notices.txt) 和 [LGPL-2.1.txt](Runner/LGPL-2.1.txt)。

## 歌词回归测试

在 Mac 上运行以下 Swift 像素测试，无需连接设备、启动模拟器或导入音频。测试覆盖 2× 和 3× 渲染、文本对齐、跨行逐字高亮、停顿和回拖。测试按给定时间逐帧取样，无法衡量设备的实际刷新率。

```bash
(
  set -eu
  scratch="$(mktemp -d)"
  xcrun --sdk macosx swiftc -parse-as-library \
    apps/android/ios/Runner/Native/LyricSweep.swift \
    apps/android/ios/Tools/test_lyric_sweep.swift \
    -o "$scratch/lyric-test"
  "$scratch/lyric-test"
  rm -f "$scratch/lyric-test"
  rmdir "$scratch"
)
```

完成依赖准备后，可单独运行 Dart 歌词时间和播放状态测试。

```bash
(
  cd apps/android && flutter test --no-pub test/ios/lyric_cues_test.dart \
    test/app/gapless_test.dart test/app/player_bridge_test.dart
)
```

## 调试与插件

在 Xcode 通过 `Runner` 方案调试时，可从控制台查看启动或通道解码错误。可用本地音频及同名 LRC 检查播放、拖动和歌词同步。真实逐字时间优先，关闭模拟逐字后仍可使用文件提供的时间。

「设置 → 插件」支持导入插件、查看权限和管理音乐源。详情页仅在插件提供相应操作时显示连接测试等入口。依赖桌面进程或外部可执行文件的插件功能无法在 iOS 上运行。仓库不包含独立 Apple Music 插件的 ZIP、源码或令牌服务。使用兼容插件时，请先阅读 [MusicKit 配置](SIGNING.md#musickit)。
