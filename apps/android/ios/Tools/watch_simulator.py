#!/usr/bin/env python3
"""Boot a dedicated, version-matched pair and run an embedded Sonara watch build."""
import argparse
import ctypes
import json
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile


def sim(*args):
    return subprocess.check_output(["xcrun", "simctl", *args], text=True).strip()


def device(name, kind, runtime):
    devices = json.loads(sim("list", "devices", "available", "-j"))["devices"].get(runtime, [])
    matches = [d for d in devices if d["name"] == name]
    if not matches:
        return sim("create", name, "com.apple.CoreSimulator.SimDeviceType." + kind, runtime)
    if len(matches) != 1 or not matches[0]["deviceTypeIdentifier"].endswith("." + kind):
        raise SystemExit("Ambiguous simulator name: " + name)
    return matches[0]["udid"]


def pair(size, version):
    # The 27.3 beta runtime has an identityservicesd crash on startup.
    installed = json.loads(sim("list", "runtimes", "-j"))["runtimes"]
    runtimes = {r["platform"]: r["identifier"] for r in installed
                if r["version"] == version and r["isAvailable"]}
    for platform in ("iOS", "watchOS"):
        if platform not in runtimes:
            raise SystemExit(f"Install the runtime with xcodebuild -downloadPlatform {platform} -buildVersion {version}")
    kinds = {40: "Apple-Watch-SE-3-40mm", 45: "Apple-Watch-Series-9-45mm",
             46: "Apple-Watch-Series-11-46mm", 49: "Apple-Watch-Ultra-3-49mm"}
    phone = device(f"Sonara Phone {size} · {version}", "iPhone-17", runtimes["iOS"])
    watch = device(f"Sonara Watch {size} · {version}", kinds[size], runtimes["watchOS"])
    pairs = json.loads(sim("list", "pairs", "-j"))["pairs"].values()
    if not any(p["phone"]["udid"] == phone and p["watch"]["udid"] == watch for p in pairs):
        if any(p["phone"]["udid"] == phone or p["watch"]["udid"] == watch for p in pairs):
            raise SystemExit("An existing pairing would be affected. Use another pair.")
        sim("pair", watch, phone)
    print("iPhone", phone, flush=True)
    print("Watch", watch, flush=True)
    return phone, watch


def missing_audio_output():
    # Read the Mac's default output without changing sound or routing.
    # The clocked null driver is only necessary for a missing host device.
    try:
        audio = ctypes.CDLL("/System/Library/Frameworks/CoreAudio.framework/CoreAudio")
        # kAudioHardwarePropertyDefaultOutputDevice, global scope, main element.
        address = (ctypes.c_uint32 * 3)(int.from_bytes(b"dOut", "big"), int.from_bytes(b"glob", "big"), 0)
        device = ctypes.c_uint32()
        size = ctypes.c_uint32(ctypes.sizeof(device))
        status = audio.AudioObjectGetPropertyData(
            1, address, 0, None, ctypes.byref(size), ctypes.byref(device))
        return status == 0 and device.value == 0
    except (OSError, AttributeError):
        return False


def install(app, ids):
    phone, watch = ids
    companion = app / "Watch" / "SonaraWatch.app"
    phone_info = plistlib.loads((app / "Info.plist").read_bytes())
    watch_info = plistlib.loads((companion / "Info.plist").read_bytes())
    bundle = phone_info["CFBundleIdentifier"]
    if (bundle not in {"com.Fclosesource.sonara", "com.Fclosesource.sonara.qa"}
            or phone_info["CFBundleSupportedPlatforms"] != ["iPhoneSimulator"]
            or watch_info["CFBundleSupportedPlatforms"] != ["WatchSimulator"]
            or watch_info["WKCompanionAppBundleIdentifier"] != bundle
            or watch_info["CFBundleIdentifier"] != bundle + ".watchkitapp"):
        raise SystemExit("Expected a matching Sonara simulator build.")
    # Let the phone finish first boot and migration before starting the watch.
    for target, path in [(phone, app), (watch, companion)]:
        print("Starting", target, flush=True)
        sim("bootstatus", target, "-b")
        sim("install", target, path)
    for target, identifier in [(phone, bundle), (watch, bundle + ".watchkitapp")]:
        args = []
        if target == phone and missing_audio_output():
            print("No default Mac output. Using silent, real-time playback on this iPhone simulator.", flush=True)
            args.append("--sonara-silent-clock")
        print(sim("launch", "--terminate-running-process", target, identifier, *args), flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("product", type=Path, nargs="?", help="Sonara simulator ZIP or .app")
    parser.add_argument("--size", type=int, choices=[40, 45, 46, 49], default=46, help="Watch case in mm")
    parser.add_argument("--version", default="27.2", help="Installed iOS and watchOS version")
    args = parser.parse_args()
    if not os.environ.get("DEVELOPER_DIR"):
        for dev in [subprocess.check_output(["xcode-select", "-p"], text=True).strip(),
                    "/Applications/Xcode.app/Contents/Developer", "/Applications/Xcode-beta.app/Contents/Developer"]:
            if (Path(dev) / "usr/bin/simctl").exists():
                os.environ["DEVELOPER_DIR"] = dev
                break
    ids = pair(args.size, args.version)
    if args.product:
        if args.product.suffix == ".zip":
            with tempfile.TemporaryDirectory() as folder:
                subprocess.run(["ditto", "-x", "-k", args.product, folder], check=True)
                install(Path(folder) / "Sonara.app", ids)
        else:
            install(args.product, ids)


if __name__ == "__main__":
    main()
