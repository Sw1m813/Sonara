#!/usr/bin/env python3
"""Build Sonara's AudioUnit-enabled libmpv for the iOS device and Simulator.

media_kit_libs_ios_audio 1.1.4 ships v0.6.0 with AudioUnit disabled for
Simulator. Use its exact FFmpeg frameworks and mpv version, with the upstream
session ownership option so AVAudioSession is managed by the Swift host.
The cache is per toolchain, architecture, SDK and source. No changes to Pods,
the Flutter SDK, Xcode or the global Pub cache.
"""
import argparse
import concurrent.futures
import fcntl
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CACHE = Path(os.environ.get("SONARA_AUDIO_CACHE", Path.home() / "Library/Caches/com.Fclosesource.sonara/AudioUnit"))
PATCH_BASE = ("https://raw.githubusercontent.com/media-kit/libmpv-darwin-build/"
              "aadae8ce295dd15a222839c361c4c984ce9befb2/patches/")
PACKAGES = {
    "mpv-0.36.0.tar.gz": (
        "https://codeload.github.com/mpv-player/mpv/tar.gz/refs/tags/v0.36.0",
        "29abc44f8ebee013bb2f9fe14d80b30db19b534c679056e4851ceadf5a5e8bf6"),
    "ffmpeg-6.0.tar.xz": (
        "https://ffmpeg.org/releases/ffmpeg-6.0.tar.xz",
        "57be87c22d9b49c112b6d24bc67d42508660e6b718b3db89c44e47e289137082"),
    "mpv-fix-missing-objc.patch": (PATCH_BASE + "mpv-fix-missing-objc.patch",
        "9affd0b9bf9a36ac57ba1ce211e2292ad7cda2050abb560909bafc585c908851"),
    "mpv-audiounit-shared-session.patch": (PATCH_BASE + "mpv-audiounit-shared-session.patch",
        "ff4774adeeff4ac8525b09cfc3fa1a3b1c214654676e22fdec3aa639aec9fdea"),
    "mpv-remove-libass.patch": (PATCH_BASE + "mpv-remove-libass.patch",
        "e2dd39224e1c471e032bca3d10391434f0df73460d368c8331c1501f0607fad1"),
}
LIBS = {"Avcodec": "60.3.100", "Avformat": "60.3.100", "Avfilter": "9.3.100",
        "Avutil": "58.2.100", "Swresample": "4.10.100", "Swscale": "7.1.100"}
TOOLS = ("meson", "ninja", "pkg-config")
os.environ["PATH"] = os.environ.get("PATH", "") + ":/opt/homebrew/bin:/usr/local/bin"
ENV = {key: os.environ[key] for key in ["HOME", "PATH", "DEVELOPER_DIR", "TMPDIR"] if key in os.environ}
ENV["LC_ALL"] = "en_US.UTF-8"


def run(*args, **kw):
    return subprocess.run([str(s) for s in args], check=True, env=ENV, **kw)


def output(*args):
    return run(*args, stdout=subprocess.PIPE, text=True).stdout.strip()


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def fetch(name):
    url, digest = PACKAGES[name]
    target = CACHE / name
    if target.exists() and sha(target) == digest:
        return
    print("Downloading verified source", name, flush=True)
    with tempfile.NamedTemporaryFile(dir=CACHE) as pending:
        run("/usr/bin/curl", "--fail", "--location", "--silent", "--show-error", "--retry", "3",
            "--connect-timeout", "20", "--max-time", "300", "--proto", "=https", "--proto-redir", "=https",
            url, "-o", pending.name)
        if sha(Path(pending.name)) != digest:
            raise RuntimeError(f"Unexpected checksum for {name}")
        shutil.copyfile(pending.name, target)


def framework(name, platform):
    variant = "ios-arm64" if platform == "iphoneos" else "ios-arm64_x86_64-simulator"
    source = ROOT / ".symlinks/plugins/media_kit_libs_ios_audio/ios/Frameworks"
    path = source / f"{name}.xcframework" / variant / f"{name}.framework"
    if not (path / name).is_file():
        raise RuntimeError(f"Missing {name} for {platform}. Run pod install in {ROOT}.")
    return path


def sources(work, platform):
    for name in PACKAGES:
        if name.endswith(".patch"):
            run("/usr/bin/patch", "-p1", "-s", "--batch", "-i", CACHE / name, cwd=work / "mpv-0.36.0")
        else:
            run("/usr/bin/tar", "-xf", CACHE / name, "-C", work)
    # Only use the matching FFmpeg headers. Both supported iOS architectures
    # are little-endian and support fast unaligned memory accesses.
    (work / "ffmpeg-6.0/libavutil/avconfig.h").write_text(
        "#define AV_HAVE_BIGENDIAN 0\n#define AV_HAVE_FAST_UNALIGNED 1\n")
    (work / "pc").mkdir()
    (work / "frameworks").mkdir()
    for name, version in LIBS.items():
        path = framework(name, platform)
        (work / "frameworks" / path.name).symlink_to(path.resolve())
        lib = "lib" + name.lower()
        (work / "pc" / f"{lib}.pc").write_text(
            f"Name: {lib}\nDescription: FFmpeg for iOS\nVersion: {version}\n"
            f"Cflags: -I{work}/ffmpeg-6.0\nLibs: -F{work}/frameworks -framework {name}\n")


def compile_slice(work, platform, sdk, arch):
    target = f"{arch}-apple-ios26.0" + ("-simulator" if platform == "iphonesimulator" else "")
    family = "aarch64" if arch == "arm64" else "x86_64"
    cc = output("xcrun", "--sdk", platform, "--find", "clang")
    cxx = output("xcrun", "--sdk", platform, "--find", "clang++")
    tools = {"c": cc, "cpp": cxx, "objc": cc, "objcpp": cxx,
             "ar": output("xcrun", "--find", "ar"), "strip": output("xcrun", "--find", "strip"),
             "pkg-config": shutil.which("pkg-config")}
    flags = ["-target", target, "-isysroot", sdk, "-Wno-deprecated-declarations"]
    cross = work / f"{arch}.ini"
    cross.write_text(
        f"[constants]\nargs = {flags!r}\n"
        f"[host_machine]\nsystem = 'darwin'\ncpu_family = '{family}'\ncpu = '{arch}'\nendian = 'little'\n"
        "[binaries]\n" + "\n".join(f"{key} = {value!r}" for key, value in tools.items()) + "\n"
        "[built-in options]\nc_args = args\nobjc_args = args\ncpp_args = args\nobjcpp_args = args\n"
        "c_link_args = args + ['-framework', 'AVFoundation', '-Wl,-headerpad_max_install_names']\n"
        "objc_link_args = args + ['-framework', 'AVFoundation', '-Wl,-headerpad_max_install_names']\n"
        f"[properties]\npkg_config_libdir = '{work}/pc'\ncmake_osx_sysroot = '{sdk}'\n")
    build = work / f"build-{arch}"
    log = CACHE / f"build-{platform}-{arch}.log"
    with log.open("w") as stream:
        try:
            run("meson", "setup", "--cross-file", cross, "--buildtype=release", "--wrap-mode=nofallback",
                "--auto-features", "disabled", "-Dgl=disabled", "-Dplain-gl=disabled", "-Dgl-cocoa=disabled",
                "-Dswift-build=disabled", "-Dlibplacebo=disabled", "-Dlibavdevice=disabled",
                "-Dgpl=false", "-Dcplayer=false", "-Dlibmpv=true", "-Diconv=enabled", "-Daudiounit=enabled",
                "-Dtests=false", "-Dbuild-date=false", build, work / "mpv-0.36.0",
                stdout=stream, stderr=subprocess.STDOUT, cwd=work)
            run("ninja", "-C", build, "-j", "6", stdout=stream, stderr=subprocess.STDOUT, cwd=work)
        except subprocess.CalledProcessError:
            print(f"AudioUnit build log: {log}", file=sys.stderr)
            print("\n".join(log.read_text().splitlines()[-24:]), file=sys.stderr)
            raise
    binary = build / "libmpv.2.dylib"
    run("xcrun", "install_name_tool", "-id", "@rpath/Mpv.framework/Mpv", binary)
    run("xcrun", "strip", "-x", binary)
    linked = output("xcrun", "otool", "-L", binary)
    if "AudioToolbox.framework/" not in linked or not all(f"{name}.framework/" in linked for name in LIBS):
        raise RuntimeError("The rebuilt libmpv has missing dependencies")
    return binary


def product(platform, archs):
    sdk = output("xcrun", "--sdk", platform, "--show-sdk-path")
    key = hashlib.sha256((sha(Path(__file__)) + platform + sdk + output("xcrun", "clang", "--version")
                          + " ".join(archs) + sha(framework("Avutil", platform) / "Avutil")).encode()).hexdigest()[:20]
    target = CACHE / f"{platform}-{key}" / "Mpv"
    if target.is_file():
        return target
    for cmd in TOOLS:
        if not shutil.which(cmd):
            raise RuntimeError(f"Missing {cmd}. Install the build tools with brew install meson ninja pkgconf")
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(fetch, PACKAGES))
    print("Building libmpv with AudioUnit for", platform, *archs, flush=True)
    with tempfile.TemporaryDirectory(dir="/tmp", prefix="sonara-audio-") as temp:
        work = Path(temp)
        sources(work, platform)
        parts = [compile_slice(work, platform, sdk, arch) for arch in archs]
        run("xcrun", "lipo", "-create", *parts, "-output", work / "Mpv")
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(work / "Mpv", target.with_suffix(".tmp"))
        target.with_suffix(".tmp").chmod(0o755)
        target.with_suffix(".tmp").replace(target)
    return target


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--platform", default=os.environ.get("PLATFORM_NAME"), choices=["iphoneos", "iphonesimulator"])
    parser.add_argument("--archs", default=os.environ.get("ARCHS", "arm64"))
    parser.add_argument("--embed", action="store_true", help="Run in Xcode after the CocoaPods embed step")
    args = parser.parse_args()
    archs = sorted(set(args.archs.split()))
    if args.platform is None or not archs or set(archs) - {"arm64", "x86_64"}:
        parser.error("Pass --platform and a supported architecture")
    CACHE.mkdir(parents=True, exist_ok=True)
    with (CACHE / "build.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        binary = product(args.platform, archs)
    print("Sonara AudioUnit", binary)
    if not args.embed:
        return
    folder = Path(os.environ["TARGET_BUILD_DIR"]) / os.environ["FRAMEWORKS_FOLDER_PATH"] / "Mpv.framework"
    if not (folder / "Info.plist").is_file() or folder.is_symlink() or (folder / "Mpv").is_symlink():
        raise RuntimeError("The embedded Mpv.framework is missing. Check the CocoaPods build phases.")
    shutil.copyfile(binary, folder / "Mpv")
    (folder / "Mpv").chmod(0o755)
    if os.environ.get("CODE_SIGNING_ALLOWED") != "NO":
        identity = os.environ.get("EXPANDED_CODE_SIGN_IDENTITY") or "-"
        run("/usr/bin/codesign", "--force", "--sign", identity, "--timestamp=none", folder)


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print("error: Sonara AudioUnit build failed.", error, file=sys.stderr)
        sys.exit(1)
