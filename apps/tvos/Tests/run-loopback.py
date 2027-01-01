#!/usr/bin/env python3
"""Exercise two independent local Connect peers on a disposable tvOS test host."""
import argparse
import json
from pathlib import Path
import plistlib
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("device", help="UDID of an unpaired Apple TV simulator")
parser.add_argument("xctestrun", type=Path, help="SonaraTV_*.xctestrun from build-for-testing")
parser.add_argument("--dart", default="dart", help="Dart SDK executable")
args = parser.parse_args()
runtimes = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))["devices"]
if not any(d["udid"] == args.device for runtime, devices in runtimes.items()
           if "tvOS" in runtime for d in devices):
    parser.error("Expected an available Apple TV simulator UDID.")
run = args.xctestrun.resolve()
config = plistlib.loads(run.read_bytes())
with tempfile.TemporaryDirectory(prefix="sonara-loopback-") as work:
    peers = [
        ("SONARA_TEST_LOOPBACK", Path(work) / "desktop", []),
        ("SONARA_TEST_LOOPBACK_PHONE", Path(work) / "phone", ["--phone"]),
    ]
    processes = []
    try:
        for _, invite, flags in peers:
            processes.append(subprocess.Popen(
                [args.dart, "--disable-dart-dev",
                 "--packages=packages/ypm_extensions_core/.dart_tool/package_config.json",
                 "apps/tvos/Tests/Loopback.dart", invite, *flags], cwd=root))
        for _ in range(300):
            if any(process.poll() is not None for process in processes):
                raise RuntimeError("A local Connect server exited before the tests started.")
            if all(invite.is_file() for _, invite, _ in peers):
                break
            time.sleep(0.1)
        else:
            raise TimeoutError("The local Connect servers did not become ready.")
        target = config["SonaraTVTests"]
        for key, invite, _ in peers:
            target.setdefault("EnvironmentVariables", {})[key] = invite.read_text().strip()
        target["CommandLineArguments"] = ["-silentUITest"]
        # Keep __TESTROOT__ relative paths valid. Never edit the original test plan.
        with tempfile.NamedTemporaryFile(dir=run.parent, suffix=".xctestrun") as plan:
            plistlib.dump(config, plan)
            plan.flush()
            subprocess.run(["xcodebuild", "test-without-building", "-xctestrun", plan.name,
                            "-parallel-testing-enabled", "NO", "-destination", f"platform=tvOS Simulator,id={args.device}",
                            "-only-testing:SonaraTVTests/PlayerTests/testLocalConnect",
                            "-resultBundlePath", str(Path(work) / "Connect.xcresult")], check=True)
        for process, (_, invite, _) in zip(processes, peers):
            if process.wait(timeout=12) != 0:
                raise RuntimeError(f"The {invite.name} fixture did not verify its session.")
    finally:
        for process in processes:
            if process.poll() is None:
                process.terminate()
        for process in processes:
            try:
                process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
