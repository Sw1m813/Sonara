# Sonara for iOS 和 iPadOS

iPhone 和 iPad 使用同一个 `Runner` 目标，最低系统版本为 26.0。界面位于 [Runner/Native](Runner/Native)，使用 SwiftUI、系统导航和 Liquid Glass 控件。[Dart 宿主](../lib/ios) 通过 Flutter 通道连接移动端共享的音乐库、播放状态和插件运行时。版本和构建号取自 [移动端 pubspec.yaml](../pubspec.yaml)。

## 播放与外观

在迷你播放器的歌名或封面上左右滑动可切歌，轻点打开播放页。在播放页轻点进度条可以跳转，拖动时预览，松手后定位。暂停时定位会保持暂停。下滑页头、封面或歌名可以收起播放页，下次打开时会回到上次选择的封面或歌词页。

「设置 → 外观」可调整深浅模式、强调色、壁纸和玻璃效果。歌词页可单独设置背景与文字样式。iOS 不再注册或导入主题包，已有个人文件可保留。

## 用 Apple Watch 遥控播放

手表端需要 watchOS 26.0 或更高版本，初次安装和同步配对资料时需要配对的 iPhone。手表通过 [Watch Connectivity](https://developer.apple.com/documentation/watchconnectivity/transferring-data-with-watch-connectivity) 遥控 iPhone，通过局域网 HTTPS 优先直连支持该功能的 Mac。音乐在所选设备上播放，手表只下载资料库信息和封面。

1. **安装并连接**　按[签名说明](SIGNING.md)装好 iPhone 版。若手表上还没有 Sonara，在 iPhone 的 Watch App 中找到「我的手表 → App → 可用 App」，轻点 Sonara 旁的「安装」。详见 [Apple 的安装说明](https://support.apple.com/zh-cn/109023)。先在 iPhone 打开 Sonara，再打开手表端。只遥控 iPhone 时无需开启 Connect。
2. **选择设备**　先在 iPhone 的「设置 → Sonara Connect」与 Mac 配对。Mac 保持唤醒并开启 Connect，手表需能访问同一局域网。轻点手表左上角的设备图标，选择带 Wi-Fi 图标和「直连」的 Mac。切换控制对象不会移交播放队列。已选设备离线时，手表会提示重新选择，避免误控手机。
3. **从歌单点播**　轻点播放页左下角的音符列表图标。尚未播放时，可直接点「音乐库」。根据所选设备当前音源提供的内容，可以浏览歌曲、收藏、播放队列和已有歌单。每页最多 20 项，点「加载更多」继续。点歌名从该曲开始，点「播放全部」从头开始。点播普通歌单会更新所选设备的播放队列，在播放队列中选曲则保留原队列。
4. **按专辑选歌**　从「音乐库」进入「专辑」。轻转数码表冠，每格移动一张。快速转动按右上角选定的分组跳转，可选专辑首字母、发行年代或添加年月。中文标题使用拼音首字母，缺少日期时显示「—」。点中间的封面或标题查看曲目，点左右两侧的封面或左右滑动也可以翻阅。
5. **调整播放**　中间三个按钮控制上一首、播放或暂停、下一首。轻点进度条，再转动数码表冠或前后跳转 15 秒，点「完成」生效。支持音量控制时，在播放页转动表冠可调节 Sonara 播放音量，点扬声器可静音。右下角「更多选项」提供随机、循环和可用的音量按钮。

**直连时可锁屏。** 初次配对后，手机会把局域网地址、证书指纹和手表专用凭据发到手表，凭据保存在本机钥匙串。手表直接向 Mac 请求播放状态、控制播放、浏览歌单和专辑，无需 iPhone 版 Sonara 在后台转发。[watchOS 的网络路径由系统选择](https://developer.apple.com/documentation/technotes/tn3135-low-level-networking-on-watchos)，可能使用附近的 iPhone 提供网络。要撤销权限，可在 Mac 上移除对应的手机配对。

**未出现「直连」时**，若手机仍在线，手表可以继续通过手机遥控 Mac。确认 Mac 运行的是支持直连的配套版，且手表和 Mac 能在局域网内互访。电脑更换地址后，在 iPhone 上重新连接一次，再点手表设备页的「刷新」。收到控制请求后若连接中断，手表不会自动再发一次，避免连跳两首。浏览和点播还取决于目标设备的音源、登录状态和曲目可用性。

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

遇到问题后，打开「设置 → 关于 → 导出日志」，选择「文件」中的保存位置。文本包含版本、构建号、系统信息和最近的诊断记录，最多约 256 KiB。导出会遮盖常见凭据、网址和本地路径。分享前请检查歌名、插件消息等个人信息。导出或取消均不会停止记录。

在 Xcode 通过 `Runner` 方案调试时，可从控制台查看启动或通道解码错误。可用本地音频及同名 LRC 检查播放、拖动和歌词同步。真实逐字时间优先，关闭模拟逐字后仍可使用文件提供的时间。

「设置 → 插件」支持导入插件、查看权限和管理音乐源。详情页仅在插件提供相应操作时显示连接测试等入口。依赖桌面进程或外部可执行文件的插件功能无法在 iOS 上运行。兼容插件仍可打开 Apple Music 网页或跳转到官方 App。网页会话与插件账号相互独立。仓库不包含用户安装的插件或账号数据。
