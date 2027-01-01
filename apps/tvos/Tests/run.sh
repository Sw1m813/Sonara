#!/bin/bash
# From the project root or apps/tvos. No recording, audio output or network.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/sonara-tv-tests.XXXXXXXX")
trap 'if [[ -d "$work" && ! -L "$work" && "${work##*/}" == sonara-tv-tests.???????? ]]; then rm -rf -- "$work"; fi' EXIT
export CLANG_MODULE_CACHE_PATH="$work/ModuleCache"
compile_and_run() {
    local target="$1"
    shift
    xcrun swiftc -swift-version 5 -O "$@" "Tests/${target}Tests.swift" -o "$work/$target"
    "$work/$target"
}
core=(SonaraTV/RoomAcoustics.swift SonaraTV/RoomMeasurement.swift)
compile_and_run Connect SonaraTV/ConnectProtocol.swift
compile_and_run Relay SonaraTV/ConnectProtocol.swift SonaraTV/ConnectTransport.swift
compile_and_run Calibration "${core[@]}" SonaraTV/CalibrationSweep.swift
compile_and_run Room -D ROOM_OFFLINE "${core[@]}" SonaraTV/RoomEQ.swift
compile_and_run Direct "${core[@]}" SonaraTV/RoomBiquad.swift
compile_and_run Playback "${core[@]}" SonaraTV/RoomEQ.swift SonaraTV/PlaybackGraph.swift
du -sk "$work"
xcrun clang -O1 -std=gnu11 Tests/PluginTests.c SonaraTV/PluginRuntime.c SonaraTV/PluginEngine.c -o "$work/plugin"
"$work/plugin"
echo "TV plugin runtime passed"
