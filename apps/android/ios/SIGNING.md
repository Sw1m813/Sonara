# iPhone 和 iPad 本地签名

## 准备工作区

按[构建说明](README.md)安装工具后，在仓库根目录执行以下命令。`prepare` 会解析依赖、生成 Flutter 配置并安装 Pods，无需先制作未签名 IPA。

```bash
bash apps/android/ios/Tools/build.sh prepare
open apps/android/ios/Runner.xcworkspace
```

## 选择团队和运行方案

1. 在 Xcode 的 **Settings → Apple Accounts** 登录开发者账号。进入 **Runner → TARGETS → Runner → Signing & Capabilities**，选中 **Automatically manage signing**，再选择有权为该 App ID 签名的团队。参见 [Apple 的设备运行指南](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)。
2. 在 **Build Settings** 核对 `SONARA_BUNDLE_ID`。iOS 和 iPadOS 默认使用 `com.Fclosesource.sonara`。维护独立分支时，可在本地将该项改为自己团队注册的标识。此设置仅作用于 iOS 工程。修改标识会创建独立的应用数据容器，仓库的两个产物检查脚本也按默认标识校验。
3. 在 Xcode 选中已配对的 iPhone 或 iPad。需要连接调试器时使用 `Runner` 方案（Debug）。需要从主屏幕独立启动时选用 `Sonara-Device` 方案（Release，Flutter AOT），再执行 **Product → Run**。

保持证书、私钥、描述文件和设备标识在本地，不要提交到仓库。

## 导出并检查测试包

需要分发给已注册设备时，在 `Sonara-Device` 方案中执行 **Product → Archive**，然后通过 Organizer 的 **Distribute App** 选择 **Release Testing** 或 **Debugging** 并导出。详见 [Apple 的注册设备分发指南](https://developer.apple.com/documentation/xcode/distributing-apps-to-your-development-devices)。

将下方路径替换为本机导出的已签名 IPA 或应用目录。脚本读取 [pubspec.yaml](../pubspec.yaml) 的版本号和构建号，核对默认 Bundle ID、签名、证书和描述文件，并检查应用中是否还留有旧版音乐授权的权限声明、框架依赖、登录文案或插件通道。加上 `--ask-device` 可以在本机交互输入设备 UDID，核对它是否在描述文件中。

```bash
python3 apps/android/ios/Tools/check_device_ipa.py "/path/to/Sonara.ipa"
```

通过检查后，仍需在目标设备上验证安装、冷启动和音频输出。
