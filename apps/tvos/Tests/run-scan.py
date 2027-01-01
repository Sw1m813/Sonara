#!/usr/bin/env python3
"""Read only a fresh test simulator. Uses the iOS sender and an empty Connect service."""
import argparse
import json
from pathlib import Path
import plistlib
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[3]
cli = argparse.ArgumentParser(description=__doc__)
cli.add_argument("device", help="UDID of a new, booted Apple TV simulator named Sonara-QR-Isolated-*")
cli.add_argument("xctestrun", type=Path, help="SonaraTV_*.xctestrun from build-for-testing")
args = cli.parse_args()
devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))["devices"]
if not any(d["udid"] == args.device and d["name"].startswith("Sonara-QR-Isolated-") and d["state"] == "Booted"
           for runtime, entries in devices.items() if "tvOS" in runtime for d in entries):
    cli.error("Use a booted, disposable Sonara-QR-Isolated-* simulator.")
run = args.xctestrun.resolve()
config = plistlib.loads(run.read_bytes())
config["SonaraTVUITests"].setdefault("EnvironmentVariables", {})["SONARA_QR_FIXTURE"] = "1"
with tempfile.TemporaryDirectory(prefix="sonara-qr-scan-") as workdir:
    work = Path(workdir)
    sender = work / "sender"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-O", "-module-cache-path", str(work / "cache"),
                    "apps/tvos/SonaraTV/ConnectProtocol.swift", "apps/tvos/SonaraTV/ConnectQR.swift",
                    "apps/android/ios/Runner/Native/TVPairing.swift", "apps/tvos/Tests/ScanSender.swift",
                    "-o", str(sender)], cwd=root, check=True)
    with tempfile.NamedTemporaryFile(dir=run.parent, suffix=".xctestrun") as plan:
        plistlib.dump(config, plan)
        plan.flush()
        log = work / "scan.log"
        with log.open("wb") as stream:
            test = subprocess.Popen(["xcodebuild", "test-without-building", "-xctestrun", plan.name,
                                     "-parallel-testing-enabled", "NO", "-destination", f"id={args.device}",
                                     "-only-testing:SonaraTVUITests/ScanTests/testScanPhone",
                                     "-resultBundlePath", str(work / "scan.xcresult")],
                                    cwd=root, stdout=stream, stderr=subprocess.STDOUT)
            try:
                for _ in range(180):
                    if test.poll() is not None:
                        raise RuntimeError("The scan page did not open")
                    if b"Awaiting local QR scan" in log.read_bytes():
                        break
                    time.sleep(0.5)
                else:
                    raise TimeoutError("Timed out opening the TV scan page")
                subprocess.run([str(sender), args.device], cwd=root, check=True, timeout=70)
                if test.wait(timeout=45) != 0:
                    raise RuntimeError("The simulator did not confirm the phone")
            finally:
                if test.poll() is None:
                    test.terminate()
                    test.wait(timeout=15)
                for line in log.read_text(errors="replace").splitlines():
                    if "Test Case" in line or "TEST EXECUTE" in line:
                        print(line)
