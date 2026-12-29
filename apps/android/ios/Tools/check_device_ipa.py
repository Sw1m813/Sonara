#!/usr/bin/env python3
"""Preflight a signed Sonara device build locally, without installing it."""
import argparse
from datetime import datetime
from getpass import getpass
import os
from pathlib import Path
import plistlib
import re
import shutil
import stat
import subprocess
import tempfile
from zipfile import BadZipFile, ZipFile

import check_product


BUNDLE = "com.Fclosesource.sonara"


def require(condition, message):
    if not condition:
        raise SystemExit("未通过检查 · " + message)


def unpack(ipa, directory):
    with ZipFile(ipa) as archive:
        entries = archive.infolist()
        require(len(entries) <= 25000 and sum(i.file_size for i in entries) <= 1024**3,
                "文件超过 Sonara 测试包的大小或条目限制")
        for entry in entries:
            parts = entry.filename.rstrip("/").split("/")
            require(not set(parts).intersection({"", ".", ".."}) and "\\" not in entry.filename
                    and entry.filename == entry.orig_filename
                    and stat.S_IFMT(entry.external_attr >> 16) in (0, stat.S_IFREG, stat.S_IFDIR),
                    "压缩包内含异常路径或链接")
            if len(parts) < 2 or parts[0] != "Payload" or not parts[1].endswith(".app"):
                continue
            path = directory.joinpath(*parts)
            if entry.is_dir():
                path.mkdir(parents=True, exist_ok=True)
                continue
            path.parent.mkdir(parents=True, exist_ok=True)
            with archive.open(entry) as source, path.open("xb") as target:
                shutil.copyfileobj(source, target)
            if (entry.external_attr >> 16) & 0o111:
                path.chmod(0o700)
    apps = list((directory / "Payload").glob("*.app"))
    require(len(apps) == 1 and apps[0].is_dir(), "IPA 应当仅含一个主应用")
    return apps[0]


def run(message, *args, cwd=None):
    result = subprocess.run(args, cwd=cwd, capture_output=True)
    require(result.returncode == 0, message)
    return result.stdout


def mobile_version():
    # Match the Flutter values used by the iOS build, including after a version bump.
    manifest = Path(__file__).resolve().parents[2] / "pubspec.yaml"
    match = re.search(r"^version:[ \t]*(\d+\.\d+\.\d+)\+(\d+)[ \t]*(?:#.*)?$",
                      manifest.read_text(encoding="utf-8"), re.MULTILINE)
    require(match, "无法读取移动端 pubspec.yaml 中的版本和构建号")
    return match.groups()


def check(app, directory, udid):
    info = plistlib.loads((app / "Info.plist").read_bytes())
    require(info.get("CFBundleIdentifier") == BUNDLE, "套装 ID 应为 " + BUNDLE)
    version, build = mobile_version()
    require(info.get("CFBundleShortVersionString") == version and info.get("CFBundleVersion") == build,
            f"请确认版本为 {version}（{build}）")
    require({1, 2} <= set(info.get("UIDeviceFamily", [])) and info.get("CFBundleSupportedPlatforms") == ["iPhoneOS"],
            "需要支持 iPhone 和 iPad 的真机构建")
    profile = app / "embedded.mobileprovision"
    require(profile.is_file(), "缺少真机描述文件，请导出 Release Testing 或 Debugging 包")
    run("应用签名或嵌入的组件校验失败", "/usr/bin/codesign", "--verify", "--deep",
        "--strict", "-R=anchor apple generic", app)
    signing = plistlib.loads(run("未找到签名权限", "/usr/bin/codesign", "-d", "--entitlements",
                                 "-", "--xml", app))
    require(not any("musickit" in key.lower() for key in signing), "仍有 MusicKit 签名权限")
    check_product.check_music_bridge(app, info)
    for table in ("Localizable", "InfoPlist"):
        for path in app.glob(f"*.lproj/{table}.strings"):
            check_product.checked_strings(path)
    frameworks = (app / "Frameworks").glob("*.framework")
    for binary in [app / info["CFBundleExecutable"], *app.glob("*.dylib"), *(f / f.stem for f in frameworks)]:
        check_product.dependencies(binary)
    data = plistlib.loads(run("无法解码描述文件", "/usr/bin/security", "cms", "-D", "-i", profile))
    require("iOS" in data["Platform"], "描述文件与 iOS 平台不匹配")
    require(data["CreationDate"] <= datetime.utcnow() < data["ExpirationDate"], "描述文件尚未生效或已过期")
    app_id = signing.get("application-identifier")
    require(app_id in [prefix + "." + BUNDLE for prefix in data["ApplicationIdentifierPrefix"]]
            and app_id == data["Entitlements"].get("application-identifier"),
            "请使用与此 App ID 匹配的显式描述文件")
    team = signing.get("com.apple.developer.team-identifier")
    require(team in data["TeamIdentifier"] and team == data["Entitlements"].get("com.apple.developer.team-identifier"),
            "签名与描述文件的开发团队不一致")
    run("无法核对签名证书", "/usr/bin/codesign", "--display", "--extract-certificates", app, cwd=directory)
    require((directory / "codesign0").read_bytes() in data["DeveloperCertificates"], "签名证书与描述文件不匹配")
    devices = data.get("ProvisionedDevices", [])
    require(devices, "描述文件未包含测试设备，请检查导出方式")
    if udid:
        require(udid.upper() in {device.upper() for device in devices}, "描述文件没有包含指定设备")
    print("签名与描述文件匹配 ·", BUNDLE, f"· {version}（{build}）")
    print("描述文件有效期至", data["ExpirationDate"].isoformat(), "UTC")
    print("已包含指定设备" if udid else "尚未核对具体设备，可在本机设置 SONARA_TEST_UDID 后重试")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("product", type=Path)
    parser.add_argument("--ask-device", action="store_true", help="Read the device UDID without echoing it.")
    args = parser.parse_args()
    path = args.product.resolve()
    try:
        udid = getpass("设备 UDID（可留空） ") if args.ask_device else os.environ.get("SONARA_TEST_UDID", "")
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            if path.is_file() and path.suffix.lower() == ".ipa":
                app = unpack(path, directory)
            else:
                require(path.is_dir() and path.suffix == ".app", "请指定 .ipa 文件或 .app 目录")
                app = path
            check(app, directory, udid.strip())
    except (OSError, EOFError, BadZipFile, ValueError, KeyError, RuntimeError, TypeError,
            subprocess.CalledProcessError, plistlib.InvalidFileException):
        raise SystemExit("无法读取应用、签名信息或描述文件，请检查导出包。") from None


if __name__ == "__main__":
    main()
