#!/usr/bin/env python3
"""Check the bundle, its launch metadata, native libraries and platform slices."""
import argparse
from pathlib import Path
import plistlib
import re
import subprocess


def output(*args):
    return subprocess.check_output([str(x) for x in args], text=True)


def check(valid, label):
    if not valid:
        raise SystemExit(f"Invalid iOS product: {label}")


def check_music_bridge(app, info):
    check("NSAppleMusicUsageDescription" not in info, "unexpected Apple Music permission")
    # Inspect the actual channel names, not generic plugin headers or web links.
    flutter = app / "Frameworks/App.framework"
    binaries = [app / info["CFBundleExecutable"], *app.glob("*.debug.dylib"), flutter / "App",
                *flutter.glob("flutter_assets/kernel_blob.bin")]
    for binary in binaries:
        data = binary.read_bytes()
        for marker in (b"musicKit.authorize", b"plugin.musicKitService", b"musicKitVerified"):
            check(marker not in data, f"{binary.name}: obsolete channel {marker.decode()}")


def checked_strings(path):
    strings = plistlib.loads(subprocess.check_output(["plutil", "-convert", "xml1", "-o", "-", path]))
    removed = {"Developer Token Service", "Verify and Save", "NSAppleMusicUsageDescription"}
    check(removed.isdisjoint(strings) and not any("MusicKit" in s for s in (*strings, *strings.values())),
          f"{path}: MusicKit authorization")
    return strings


def dependencies(binary):
    links = output("xcrun", "otool", "-L", binary)
    check(not re.search(r"(?m)^[ \t]+.*/(?:MusicKit\w*\.framework/|libswiftMusicKit\w*\.dylib)", links),
          f"{binary.name}: MusicKit dependency")
    return links


def check_watch(app, parent, simulator):
    watch = app / "Watch" / "SonaraWatch.app"
    check(watch.is_dir(), "embedded Apple Watch app")
    info = plistlib.loads((watch / "Info.plist").read_bytes())
    for key in ["CFBundleShortVersionString", "CFBundleVersion", "CFBundleDisplayName"]:
        check(info[key] == parent[key], "watch " + key)
    check(info["WKCompanionAppBundleIdentifier"] == parent["CFBundleIdentifier"], "watch companion ID")
    check(info["CFBundleIdentifier"] == parent["CFBundleIdentifier"] + ".watchkitapp", "watch app ID")
    check(info["WKApplication"] and not info["WKRunsIndependentlyOfCompanionApp"], "paired watch app")
    check(info["MinimumOSVersion"] == "26.0" and info["UIDeviceFamily"] == [4], "watch target")
    check(info["CFBundleSupportedPlatforms"] == ["WatchSimulator" if simulator else "WatchOS"], "watch platform")
    check((watch / "Assets.car").stat().st_size > 0, "watch icon")
    check(not (watch / "Frameworks" / "Flutter.framework").exists(), "watch should be native")
    binary = watch / info["CFBundleExecutable"]
    target = "WATCHOSSIMULATOR" if simulator else "WATCHOS"
    check(re.search(rf"platform\s+{target}\s", output("xcrun", "vtool", "-show-build", binary)), "watch SDK")
    archs = set(output("xcrun", "lipo", "-archs", binary).split())
    check(bool(archs & {"arm64", "x86_64"}) if simulator else {"arm64", "arm64_32"} <= archs, "watch CPU")
    if not simulator:
        check(not (watch / "_CodeSignature").exists() and not (watch / "embedded.mobileprovision").exists(),
              "expected unsigned watch app")
    baseline = None
    for language in app.glob("*.lproj"):
        if not (language / "Localizable.strings").exists():
            continue
        path = watch / language.name / "Localizable.strings"
        table = plistlib.loads(subprocess.check_output(["plutil", "-convert", "xml1", "-o", "-", path]))
        check({"Devices", "Play", "Pause", "Choose Device", "Playlists", "Songs",
               "Play All", "Load More", "Playlist Changed"} <= table.keys(), str(path))
        check(all(value.strip() for value in table.values()), str(path))
        baseline = baseline or table.keys()
        check(table.keys() == baseline, str(path) + " watch key set")
    print("Validated", info["CFBundleIdentifier"], "with", sorted(archs))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("platform", choices=["iphoneos", "iphonesimulator"])
    args = parser.parse_args()
    app = args.app
    simulator = args.platform == "iphonesimulator"
    info = plistlib.loads((app / "Info.plist").read_bytes())
    check(info["CFBundleDisplayName"] == "Sonara", "display name or QA build")
    check(info["CFBundleIdentifier"] == "com.Fclosesource.sonara", "bundle identifier")
    check(info["MinimumOSVersion"] == "26.0", "target OS")
    check(set(info["UIDeviceFamily"]) == {1, 2}, "device families")
    platform = "iPhoneSimulator" if simulator else "iPhoneOS"
    check(info["CFBundleSupportedPlatforms"] == [platform], "SDK")
    check("audio" in info["UIBackgroundModes"], "background playback")
    check_music_bridge(app, info)
    check(b"ypmtheme" not in plistlib.dumps(info).lower(), "unexpected theme document type")
    check(not list(app.rglob("*.ypmtheme")), "unexpected bundled theme packages")
    expected = {f"Pulse{i}" for i in range(1, 13) if i != 3}
    for key in ["CFBundleIcons", "CFBundleIcons~ipad"]:
        check(set(info[key]["CFBundleAlternateIcons"]) == expected, key)
    check(not list(app.rglob("*.xctest")), "test bundle")
    check(not list(app.rglob("*Plugin.zip")), "test plugin fixture")
    check(not list(app.rglob("Aurora 01.flac")), "silent test album")
    for item in ["Assets.car", "Notices.txt", "GPL-3.txt", "LGPL-2.1.txt",
                 "QuickJS.txt", "OFL.txt", "PrivacyInfo.xcprivacy"]:
        check((app / item).stat().st_size > 0, item)
    for table in ["Localizable", "InfoPlist"]:
        baseline = None
        for locale in "en zh-Hans zh-Hant ja ko fr de es ru pt id it tr vi th pl nl".split():
            path = app / (locale + ".lproj") / (table + ".strings")
            strings = checked_strings(path)
            check(strings and all(s.strip() for s in strings.values()), path)
            if baseline is None:
                baseline = strings
            check("Sonara Aurora" not in strings, "old wallpaper option")
            check(strings.keys() == baseline.keys(), f"{locale}: {table} key set")
            for key, text in strings.items():
                fmt = r"%(?:lld|d|@)"
                check(re.findall(fmt, text) == re.findall(fmt, baseline[key]), f"{locale}: {key}")
    check_watch(app, info, simulator)
    frameworks = app / "Frameworks"
    assets = frameworks / "App.framework/flutter_assets"
    check((assets / "assets/fonts/ArchivoExpanded-900.ttf").is_file(), "fonts")
    check((assets / "kernel_blob.bin").exists() == simulator, "Flutter runtime")
    if not simulator:
        check(not (app / "embedded.mobileprovision").exists(), "unexpected provisioning profile")
        check(not (app / "_CodeSignature").exists(), "expected an unsigned product")
        check(not (app / "Runner.debug.dylib").exists(), "debug library")
    libraries = {f.stem: f / f.stem for f in frameworks.glob("*.framework")}
    for lib in ["App", "Flutter", "Mpv", "Avcodec", "Avformat", "Avutil", "ypm_qjs"]:
        check(lib in libraries, lib)
    driver = output("xcrun", "otool", "-L", libraries["Mpv"])
    check("AudioToolbox.framework/" in driver, "AudioUnit")
    executable = app / info["CFBundleExecutable"]
    for binary in [executable, *app.glob("*.debug.dylib")]:
        check(b"wallpaper.aurora" not in binary.read_bytes(), "old wallpaper control")
    target = "IOSSIMULATOR" if simulator else "IOS"
    for binary in [executable, *libraries.values(), *app.glob("*.dylib")]:
        architectures = output("xcrun", "lipo", "-archs", binary).strip().split()
        check("arm64" in architectures or (simulator and "x86_64" in architectures), str(binary))
        builds = output("xcrun", "vtool", "-show-build", binary)
        # Older ARM64 iPhoneOS FFmpeg/mbedTLS slices predate LC_BUILD_VERSION.
        # An arm64 simulator slice always uses the newer platform identifier.
        older_device = (not simulator and architectures == ["arm64"]
                        and "cmd LC_VERSION_MIN_IPHONEOS" in builds)
        check(older_device or re.search(rf"platform\s+{target}\s", builds), str(binary) + " SDK")
        deps = dependencies(binary)
        for framework in re.findall(r"@rpath/([^/]+)\.framework/", deps):
            check(framework in libraries, f"{binary.name} needs {framework}")
    print("Validated", platform, info["CFBundleShortVersionString"], info["CFBundleVersion"],
          "and", len(libraries), "frameworks.")


if __name__ == "__main__":
    main()
