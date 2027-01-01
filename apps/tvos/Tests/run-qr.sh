#!/bin/bash
# Runs on a Mac with a private Wi-Fi or Ethernet address. No device needed.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/sonara-qr-tests.XXXXXXXX")
trap 'if [[ -d "$work" && ! -L "$work" && "${work##*/}" == sonara-qr-tests.???????? ]]; then rm -rf -- "$work"; fi' EXIT
export CLANG_MODULE_CACHE_PATH="$work/ModuleCache"
xcrun swiftc -swift-version 5 -O SonaraTV/ConnectProtocol.swift SonaraTV/ConnectQR.swift \
    ../android/ios/Runner/Native/TVPairing.swift Tests/QRTests.swift -o "$work/test"
"$work/test"
du -sk "$work"
