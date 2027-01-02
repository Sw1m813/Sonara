<p align="center">
  <img src="./apps/desktop/assets/app_icons/3.png" alt="Sonara" width="112" height="112" />
</p>
<h1 align="center">Sonara</h1>
<p align="center">
  在电脑和手机之间接着听。<br />
  Pick up where you left off on your computer or phone. 
</p>
<p align="center">
  <a href="#简体中文">简体中文</a> · <a href="#english">English</a> · <a href="#运行截图--screenshots">运行截图 / Screenshots</a> · <a href="https://github.com/Sw1m813/Sonara/releases/latest">Releases</a> · <a href="./CHANGELOG.md">Changelog</a>
</p>
<p align="center">
  <a href="https://github.com/Sw1m813/Sonara/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/Sw1m813/Sonara" /></a>
  <a href="./skills/sonara-theme-and-plugin/references/plugin-api-3.2.md"><img alt="Plugin API 3.2.0" src="https://img.shields.io/badge/Plugin_API-3.2.0-8A2BE2.svg" /></a>
  <a href="./LICENSE"><img alt="GPL-3.0" src="https://img.shields.io/badge/license-GPL--3.0-blue.svg" /></a>
  <a href="https://discord.gg/rQKvzzxzvU"><img alt="Discord" src="https://img.shields.io/badge/Discord-Join-5865F2.svg?logo=discord&logoColor=white" /></a>
  QQ 交流群：<code>1140138671</code>
</p>
<p align="center">Sw1m813, Rhinemor &amp; 9mb-Project</p>

> **上游项目 / Upstream projects**<br />
> Sonara 基于 [qier222/YesPlayMusic][ypm]（Flutter 版 `v3.1.1`）和 [zhuzhengjundev/JMusic][jmusic]（`v3.1.2`）开发。原项目版权归各自作者所有。<br />
> Sonara builds on [qier222/YesPlayMusic][ypm] (Flutter `v3.1.1`) and [zhuzhengjundev/JMusic][jmusic] (`v3.1.2`). The original authors retain copyright in their work.

## 运行截图 / Screenshots

<table>
  <tr>
    <th colspan="2" width="50%">macOS</th>
    <th colspan="2" width="50%">Windows</th>
  </tr>
  <tr>
    <td colspan="2" align="center"><a href="./docs/screenshots/macos.webp"><img src="./docs/screenshots/macos.webp" alt="macOS 上的专辑架与播放栏 / Album shelf and playback controls on macOS" width="100%" /></a></td>
    <td colspan="2" align="center"><a href="./docs/screenshots/windows.webp"><img src="./docs/screenshots/windows.webp" alt="Windows 上的歌曲列表 / Song library on Windows" width="100%" /></a></td>
  </tr>
  <tr>
    <th colspan="2" width="50%">iOS</th>
    <th colspan="2" width="50%">Android</th>
  </tr>
  <tr>
    <td align="center" width="25%"><a href="./docs/screenshots/ios-albums.webp"><img src="./docs/screenshots/ios-albums.webp" alt="iPhone 专辑库与迷你播放器 / Albums and mini player on iPhone" width="100%" /></a></td>
    <td align="center" width="25%"><a href="./docs/screenshots/ios-player.webp"><img src="./docs/screenshots/ios-player.webp" alt="iPhone 正在播放 / Now Playing on iPhone" width="100%" /></a></td>
    <td colspan="2" align="center" width="50%"><a href="./docs/screenshots/android-home.webp"><img src="./docs/screenshots/android-home.webp" alt="Android 首页与悬浮迷你播放器 / Home and floating mini player on Android" width="50%" /></a></td>
  </tr>
  <tr>
    <th colspan="2" width="50%">iPadOS</th>
    <th colspan="2" width="50%">watchOS</th>
  </tr>
  <tr>
    <td colspan="2" align="center" width="50%"><a href="./docs/screenshots/ipados.webp"><img src="./docs/screenshots/ipados.webp" alt="iPad 横屏音乐库 / Music library in landscape on iPad" width="100%" /></a></td>
    <td align="center" width="25%"><a href="./docs/screenshots/watchos-albums.webp"><img src="./docs/screenshots/watchos-albums.webp" alt="在 Apple Watch 上浏览专辑 / Browsing albums on Apple Watch" width="100%" /></a></td>
    <td align="center" width="25%"><a href="./docs/screenshots/watchos-playing.webp"><img src="./docs/screenshots/watchos-playing.webp" alt="Apple Watch 播放遥控 / Playback remote on Apple Watch" width="100%" /></a></td>
  </tr>
</table>

<p>点击图片可放大查看。桌面截图来自 macOS 和 Windows 11，iPhone、iPad 和 Apple Watch 截图来自模拟器，Android 截图由 Flutter 手机分辨率渲染。所有画面均使用示例曲目。<br />
Select an image to enlarge it. Sonara is shown with a sample library on macOS, Windows 11, the iPhone, iPad and Apple Watch simulators, and an Android phone render.</p>

## 简体中文

Sonara 可以播放本地音乐，也可以通过插件接入在线音源。用 **Sonara Connect** 把正在听的歌从手机接到电脑上，或用手机遥控音箱旁的电脑。应用不内置在线音源。

### 下载与安装

[**v1.7.7 更新日志**][release] · [全部版本][releases]

| 平台 | 安装包 | 安装说明 | 校验 |
| --- | --- | --- | --- |
| Windows x64 | [安装版 EXE][win] | 运行原生安装程序，可选择为当前用户或所有用户安装。 | [SHA-256][win-sha] |
| Windows x64 | [便携版 ZIP][portable] | 完整解压到可写目录，再运行 `Sonara.exe`。 | [SHA-256][portable-sha] |
| macOS 13+ | [通用 DMG][mac] | Apple Silicon 和 Intel 共用。退出 Sonara，将应用拖入「应用程序」，更新时选择「替换」。 | [SHA-256][mac-sha] |
| Android 手机 ARM64 | [APK][android] | 应用标识为 `com.sw1m813.sonara`。更新时请确认安装来源和签名一致。 | [SHA-256][android-sha] |
| iOS / iPadOS 26+ | [未签名 IPA][ios] | iPhone 和 iPad 共用，内含 watchOS 26+ 配套应用。安装前请阅读[签名指南][signing]。 | [SHA-256][ios-sha] |

**Mac 更新提示**　通用 DMG 使用本地临时签名，未经 Apple 公证。旧版更新器可能找不到通用包。如果「关于」显示 1.7.7（33），但设置侧栏没有「实验性」，请手动安装上表的 DMG 并重新启动 Sonara。

带更新器的桌面版和 Android 版可在 **设置 → 关于** 检查更新。手动下载时，请将安装包的 SHA-256 与同一行的校验文件比对。[更新与签名说明](./apps/desktop/docs/releasing.zh-CN.md#在线更新)

### 播放与接力

- **本地音乐与插件**　添加音乐文件夹，或在「设置 → 插件」中安装音源。安装前可以查看插件来源、功能和权限。[查找社区插件][community]
- **播放接力**　在同一局域网内打开两端的 Sonara Connect，用六位 PIN 配对。选择另一台设备接着播放时，Sonara 保留播放进度和暂停状态。也可以只遥控对方的播放和音量。
- **歌词与外观**　调整强调色、壁纸和歌词样式。Windows 与 Android 可在「外观」中把液态玻璃强度调到 10%–100%，还可分别通过悬停或轻点预览应用图标动效。Mac 可在「歌词与悬浮窗」中打开桌面歌词。
- **iPhone 与 iPad**　在迷你播放器的封面或歌名上左右滑动切歌。轻点进度条跳转，拖动时预览，松手后定位。暂停时拖动会保持暂停。遇到问题可在 **设置 → 关于 → 导出日志** 保存诊断文件，分享前请检查歌名和插件消息。
- **Apple Watch**　从手表控制 iPhone，或通过局域网直连已配对的 Mac，浏览歌单和专辑。初次同步后，直连 Mac 时手机可以锁屏。[配对和使用说明][watch]
- **音频与信号链**　在桌面端按输出设备保存 10 段均衡器设置和音量上限。信号链会显示音源、解码、音效处理、重采样和输出。Windows 和 Mac 还可尝试独占输出。

### 导入 LRC 歌词（1.8.0 开发版）

iPhone 和 iPad 在「正在播放 → ⋯」选择「导入 LRC 歌词」，Mac 在「正在播放 → ⋯ → 歌词管理」操作。可为本地或在线歌曲指定带时间戳的 LRC（UTF-8 或带 BOM 的 UTF-16，最大 2 MiB）。手动选择优先，移除后恢复默认歌词。

自动匹配时，把 `歌名.flac`、`歌名.lrc` 和可选的 `歌名.trans.lrc` 放在同一目录。若 iOS 文件提供商只允许访问选中的文件，请同时选择音频和歌词，或导入整个文件夹。

### 房间声学

在常听的位置测量音箱的频响，比较原声与校准效果。可在本机做单点或三点扫频，也可以按房间单独开启随音乐自动感知。

| 设备 | 设置入口 |
| --- | --- |
| Mac、Windows、Android | 在 **设置 → 实验性** 打开 **启用实验性功能**。看到「房间声学」卡片后，再打开 **启用房间声学**。 |
| iPhone、iPad | 打开 **设置 → 播放与音频 → 房间声学**。本机校准使用内置扬声器。 |

**用 iPhone 校准 Mac 音箱**

1. 在 Sonara Connect 中配对并连接 Mac 和 iPhone。暂停手机上的本地播放，让 Sonara 保持在前台。
2. 在 Mac 的「房间声学」卡片选择 **扫频校准**，在向导中选中已连接的 iPhone。
3. 将手机放在听音位置，在手机的 **房间声学 → 为 Mac 校准** 中选择 **仅允许这一次**。测量完成后，在 Mac 上查看结果并决定是否保存。

通过 Connect 代测时仅支持单点测量。手机在内存中处理录音，只向 Mac 发送频响曲线和测量质量信息。若听不到校准前后的区别，请检查是否开启了 Bit-Perfect 直通或耳机自动旁路。

### 开发与构建

在线音源使用 QuickJS 插件。插件清单的 `minAppVersion` 与 **Plugin API 3.2.0** 比较。iOS 无法运行依赖桌面进程或外部可执行文件的插件功能。

[桌面插件指南](./apps/desktop/docs/plugins.zh-CN.md) · [移动插件指南](./apps/android/docs/plugins.zh-CN.md) · [API 参考][plugin-api] · [插件模板][plugin-template]

<details>
<summary>查看源码目录、构建环境与测试命令</summary>

各平台发布包的[对应源码版本][release]列在发行说明的下载区。以下命令从仓库根目录执行。CI 使用 Flutter 3.50.1 和 Dart 3.14.0。保留完整目录结构，各应用依赖 [共享核心][core]、[Flutter 组件][flutter-lib]、[原生代码][native] 和 [Prism UI][prism]。

```bash
(cd packages/ypm_extensions_core && dart pub get && dart analyze && dart test)
(cd packages/sonara_flutter && flutter pub get && flutter analyze)
(cd apps/desktop && flutter pub get && flutter analyze && flutter test)
(cd apps/android && flutter pub get && flutter analyze && flutter test)
```

| 目标 | 构建方式 |
| --- | --- |
| [Windows][desktop] | 使用 Visual Studio 2022 的 C++ 桌面开发工具。按 [Windows 构建指南][windows-build] 生成 x64 或 ARM64 安装包。 |
| [macOS][desktop] | 需要 Xcode、macOS SDK 26+ 和 CocoaPods。按 [Mac 构建指南][mac-build] 配置打包工具后，在 `apps/desktop` 运行 `bash scripts/build-macos.sh arm64`，Intel 使用 `x64`。 |
| [Linux][linux] | 安装 [CI 中列出的依赖][ci]，在 `apps/desktop` 运行 `flutter build linux --release`。 |
| [Android][mobile] | 使用 JDK 17 和 Android SDK，在 `apps/android` 运行 `flutter build apk --release --target-platform android-arm64`。 |
| [iOS、iPadOS 与 watchOS][apple] | 在 Mac 上按 [Xcode 构建说明][ios-build] 安装依赖，从仓库根目录运行 `bash apps/android/ios/Tools/build.sh device` 生成未签名 IPA。 |

[相对上游的修改](./PATCHES.md) · [项目沿革](./yesplaymusic_jmusic_fork.md) · [持续集成][ci]

</details>

---

## English

Sonara plays local music and uses plugins for online services. With **Sonara Connect**, you can hand a track off from your phone to your computer or use the phone as a remote. You choose which online sources to install.

### Download and install

[**v1.7.7 release notes**][release] · [All releases][releases]

| Platform | Download | Installation | Verify |
| --- | --- | --- | --- |
| Windows x64 | [Setup EXE][win] | Run the native installer for the current user or all users. | [SHA-256][win-sha] |
| Windows x64 | [Portable ZIP][portable] | Extract the entire archive to a writable folder and run `Sonara.exe`. | [SHA-256][portable-sha] |
| macOS 13+ | [Universal DMG][mac] | For Apple Silicon and Intel. Quit Sonara, drag the app into Applications and choose Replace when updating. | [SHA-256][mac-sha] |
| Android phones · ARM64 | [APK][android] | The app ID is `com.sw1m813.sonara`. Use an update from the same source with a matching signature. | [SHA-256][android-sha] |
| iOS / iPadOS 26+ | [Unsigned IPA][ios] | One package for iPhone and iPad, including the watchOS 26+ companion. Follow the [signing guide][signing] before installing. | [SHA-256][ios-sha] |

**Updating on Mac** — The universal build is ad hoc signed and has not been notarized by Apple. Older updaters may miss the universal DMG. If About shows 1.7.7 (33) but Experimental is missing from Settings, install the DMG above manually and relaunch Sonara.

Desktop and Android builds with an updater can check for updates under **Settings → About**. For manual downloads, compare the SHA-256 of your file with the checksum in the same row. [Update and signing details](./apps/desktop/docs/releasing.md#in-app-updates)

### Playback and handoff

- **Music sources** — Add a local folder or install a source under **Settings → Plugins**. Review the plugin's origin, capabilities and permissions before installing. [Browse community plugins][community].
- **Sonara Connect** — Open Connect on two devices on the same local network and pair them with a six-digit PIN. Handoff keeps your position and pause state. You can also control playback and volume remotely without moving the queue.
- **Lyrics and appearance** — Customize the accent color, wallpaper and lyric styling. On Windows and Android, adjust Liquid Glass intensity from 10% to 100% in Appearance. Hover over an icon on Windows or tap one on Android to preview its animation. On Mac, enable desktop lyrics under Lyrics & Overlay.
- **iPhone and iPad** — Swipe across the mini player's artwork or title to change tracks. Tap the progress bar to jump, or drag to preview and release to seek. Seeking while paused keeps playback paused. Save diagnostics under **Settings → About → Export Logs** and review song titles and plugin messages before sharing.
- **Apple Watch** — Control an iPhone or connect directly to a paired Mac to browse playlists and albums. After the initial sync, the phone can stay locked while the watch controls the Mac. [Pairing and controls][watch].
- **Audio and signal path** — On desktop, save 10-band EQ settings and volume limits per output device. Inspect the source, decoding, processing, resampling and output stages. Windows and Mac also offer exclusive output.

### Import LRC lyrics (1.8.0 development build)

On iPhone and iPad, choose **Now Playing → ⋯ → Import LRC Lyrics**. On Mac, use **Now Playing → ⋯ → Lyrics Management**. Choose a timed LRC file for a local or online track (UTF-8 or UTF-16 with BOM, up to 2 MiB). Remove the imported lyrics to restore the default.

For automatic matching, put `Song.flac`, `Song.lrc` and optionally `Song.trans.lrc` in the same folder. If an iOS file provider restricts access to selected files, select both the audio and lyrics or import the folder.

### Room acoustics

Measure your speakers from your listening position and compare the original sound with the corrected result. Run a one- or three-position sweep locally, or opt into music-based sensing for each room.

| Device | Where to start |
| --- | --- |
| Mac, Windows, Android | Open **Settings → Experimental** and turn on **Enable Experimental Features**. When the Room Acoustics card appears, turn on **Enable Room Acoustics**. |
| iPhone, iPad | Open **Settings → Playback & Audio → Room Acoustics**. Local calibration uses the built-in speakers. |

**Calibrate Mac speakers with an iPhone**

1. Pair and connect both devices in Sonara Connect. Pause local playback on the iPhone and keep Sonara in the foreground.
2. On the Mac, select **Sweep calibration** on the Room Acoustics card and choose the connected iPhone.
3. Place the phone at your listening position. On the iPhone, select **Allow Once** under **Room Acoustics → Calibrate a Mac**. Review the measurement on the Mac before saving it.

Connect supports a single measurement position. The iPhone processes microphone samples in memory and sends only the frequency response and quality metrics to the Mac. If you hear no difference, check whether Bit-Perfect mode or automatic headphone bypass is active.

### Development and builds

Online sources use QuickJS plugins. Sonara checks the manifest's `minAppVersion` against **Plugin API 3.2.0**. Plugin features that require desktop processes or external executables are unavailable on iOS.

[Desktop plugin guide](./apps/desktop/docs/plugins.md) · [Mobile plugin guide](./apps/android/docs/plugins.md) · [API reference][plugin-api] · [Starter template][plugin-template]

<details>
<summary>Source directories, build requirements and test commands</summary>

The [release notes][release] link to the source revision for each platform. Run these commands from the repository root. CI uses Flutter 3.50.1 and Dart 3.14.0. Keep the repository layout intact so the apps can resolve the [shared core][core], [Flutter components][flutter-lib], [native code][native] and [Prism UI][prism].

```bash
(cd packages/ypm_extensions_core && dart pub get && dart analyze && dart test)
(cd packages/sonara_flutter && flutter pub get && flutter analyze)
(cd apps/desktop && flutter pub get && flutter analyze && flutter test)
(cd apps/android && flutter pub get && flutter analyze && flutter test)
```

| Target | Build |
| --- | --- |
| [Windows][desktop] | Use Visual Studio 2022 with the Desktop development with C++ workload. Follow the [Windows build guide][windows-build] for x64 and ARM64 packages. |
| [macOS][desktop] | Install Xcode with macOS SDK 26+ and CocoaPods. Set up the [DMG tools][mac-build], then run `bash scripts/build-macos.sh arm64` in `apps/desktop`. Use `x64` for Intel. |
| [Linux][linux] | Install the [dependencies listed in CI][ci], then run `flutter build linux --release` in `apps/desktop`. |
| [Android][mobile] | Install JDK 17 and the Android SDK, then run `flutter build apk --release --target-platform android-arm64` in `apps/android`. |
| [iOS, iPadOS and watchOS][apple] | On Mac, follow the [Xcode build guide][ios-build]. Run `bash apps/android/ios/Tools/build.sh device` from the repository root to produce the unsigned IPA. |

[Upstream changes](./PATCHES.md) · [Project history](./yesplaymusic_jmusic_fork.md) · [Continuous integration][ci]

</details>

---

## 开源协议 / License

本项目采用 [GPL-3.0](./LICENSE) 协议。第三方组件许可见[桌面端声明](./apps/desktop/THIRD_PARTY_NOTICES.zh-CN.md)和[移动端声明](./apps/android/THIRD_PARTY_NOTICES.zh-CN.md)。

Licensed under [GPL-3.0](./LICENSE). See the [desktop](./apps/desktop/THIRD_PARTY_NOTICES.md) and [mobile](./apps/android/THIRD_PARTY_NOTICES.md) third-party notices.

[release]: https://github.com/Sw1m813/Sonara/releases/tag/v1.7.7
[releases]: https://github.com/Sw1m813/Sonara/releases
[win]: https://github.com/Sw1m813/Sonara/releases/download/v1.7.7/Sonara-1.7.7-windows-x64-setup.exe
[win-sha]: https://github.com/Sw1m813/Sonara/releases/download/v1.7.7/Sonara-1.7.7-windows-x64-setup.exe.sha256
[portable]: https://github.com/Sw1m813/Sonara/releases/download/v1.7.7/Sonara-1.7.7-windows-x64-portable.zip
[portable-sha]: https://github.com/Sw1m813/Sonara/releases/download/v1.7.7/Sonara-1.7.7-windows-x64-portable.zip.sha256
[mac]: https://github.com/Sw1m813/Sonara/releases/download/v1.7.7/Sonara-1.7.7-macOS-Universal.dmg
[mac-sha]: https://github.com/Sw1m813/Sonara/releases/download/v1.7.7/Sonara-1.7.7-macOS-Universal.dmg.sha256
[android]: https://github.com/Sw1m813/Sonara/releases/download/v1.7.7/Sonara-1.7.7-android-arm64.apk
[android-sha]: https://github.com/Sw1m813/Sonara/releases/download/v1.7.7/Sonara-1.7.7-android-arm64.apk.sha256
[ios]: https://github.com/Sw1m813/Sonara/releases/download/v1.7.7/Sonara-1.7.7-ios-arm64-unsigned.ipa
[ios-sha]: https://github.com/Sw1m813/Sonara/releases/download/v1.7.7/Sonara-1.7.7-ios-arm64-unsigned.ipa.sha256
[signing]: ./apps/android/ios/SIGNING.md
[watch]: ./apps/android/ios/README.md#用-apple-watch-遥控播放
[community]: https://github.com/topics/yesplaymusic-plugin
[plugin-api]: ./skills/sonara-theme-and-plugin/references/plugin-api-3.2.md
[plugin-template]: ./skills/sonara-theme-and-plugin/templates/plugin-3.2/
[core]: ./packages/ypm_extensions_core/
[flutter-lib]: ./packages/sonara_flutter/
[native]: ./packages/sonara_native/
[prism]: ./packages/prism_ui/
[desktop]: ./apps/desktop/
[linux]: ./apps/desktop/linux/
[mobile]: ./apps/android/
[apple]: ./apps/android/ios/
[windows-build]: ./apps/desktop/docs/windows-build.md
[mac-build]: ./apps/desktop/docs/macos.md
[ios-build]: ./apps/android/ios/README.md#从源码构建
[ci]: ./.github/workflows/ci.yml
[ypm]: https://github.com/qier222/YesPlayMusic
[jmusic]: https://github.com/zhuzhengjundev/JMusic
